#include "all.h"

/* Scalar replacement of aggregates, before slot promotion.
 *
 * After LLVM's SROA (llvm-project/llvm/lib/Transforms/Scalar/SROA.cpp: an
 * alloca's uses partition into slices; each slice that nothing else
 * overlaps becomes an alloca of its own, which mem2reg then promotes),
 * reduced to what sigil sees: a stack slot (a C struct or array local, a
 * Sigma record) whose address is only copied, offset by constants and
 * loaded from or stored to, never passed, stored or compared. Every
 * access is a slice (offset, size); when any two slices are either the
 * same or disjoint, each slice gets a slot of its own and promote() can
 * put the field in a register. A slot with overlapping slices (a union
 * read through another member, a struct copied in chunks that straddle
 * its fields) stays as it is.
 *
 * Requires use info; keeps nothing up to date but the instructions (the
 * caller runs filluse). */

enum { MaxSlice = 64, MaxSize = 4096 };

/* An access may span several atoms (C copies and zeroes a struct in i64
 * chunks while it reads its char fields one at a time): the atoms are
 * the pieces between every access boundary, and an integer access over
 * several of them becomes one per atom, shifted into place (little
 * endian, as every target is). A slot returned (retc) or passed (argc)
 * whole is rebuilt, a stored atom at a time, in a fresh slot just before
 * that use. The other way about, an integer load of a part of what is only
 * ever stored whole (the error byte of a T!E a call returned in a word) is
 * the whole atom shifted and cut (LLVM's extractInteger): splitting for it
 * takes the word apart and puts it together again at each copy.
 * Both rewrites insert instructions, so they are recorded here
 * and done once every slot has been split (use lists point into the
 * blocks until then). */

typedef struct {
	int off, sz;
	int stored;
} Slice;

typedef struct {
	Ref piece;
	int off, sz; /* off: relative to the access, or the slot */
} Part;

enum { RLoad, RStore, RArg, RRet };

typedef struct {
	Ins *i;      /* RRet: none */
	Blk *b;      /* RRet only */
	int kind;
	Ref fresh;   /* RArg, RRet */
	uint p0, np; /* in parts */
} Rec;

static Rec *recs;
static uint nrec;
static Part *parts;
static uint npart;

/* the new slots, prepended to the start block once every slot is done
 * (use lists point into its instructions until then) */
static Ins *newal;
static uint nnewal;

static char bnd[MaxSize + 1], cov[MaxSize];
static short atomat[MaxSize + 1];

/* the offset of an address derived from the slot, or -1 */
static int
offof(Fn *fn, Ref r, int *off, int n, Ref *der)
{
	int k;

	(void)fn;
	if (rtype(r) != RTmp)
		return -1;
	for (k=0; k<n; k++)
		if (req(der[k], r))
			return off[k];
	return -1;
}

static int
accsz(Ins *i)
{
	switch (i->op) {
	case Oloadsb: case Oloadub: case Ostoreb: return 1;
	case Oloadsh: case Oloaduh: case Ostoreh: return 2;
	case Oloadsw: case Oloaduw: case Ostorew: case Ostores: return 4;
	case Ostorel: case Ostored: return 8;
	case Oload: return KWIDE(i->cls) ? 8 : 4;
	}
	return 0;
}

/* an access that may be done one atom at a time */
static int
multiok(Ins *i)
{
	switch (i->op) {
	case Oload: return i->cls == Kw || i->cls == Kl;
	case Oloadsh: case Oloaduh: case Oloadsw: case Oloaduw:
	case Ostorel: case Ostorew: case Ostoreh:
		return 1;
	}
	return 0;
}

static Blk *
blkof(Fn *fn, uint id)
{
	Blk *b;

	for (b=fn->start; b; b=b->link)
		if (b->id == id)
			return b;
	return 0;
}

static void
addpart(Ref piece, int off, int sz)
{
	vgrow(&parts, ++npart);
	parts[npart-1] = (Part){piece, off, sz};
}

static void
addrec(Rec r)
{
	vgrow(&recs, ++nrec);
	recs[nrec-1] = r;
}

/* set for the round after the ABI lowering (main.c, abiregs) */
int sroa_abi;

/* split the slot defined by `a` (in the start block); 1 if it was */
static int
split(Fn *fn, Ins *a)
{
	Ref der[MaxSlice * 2];
	int off[MaxSlice * 2], nder, k, j, o, sz, size, nwhole, nload, p, e, s;
	int every, chg;
	Slice sl[MaxSlice];
	int nsl;
	Ref piece[MaxSlice], fresh, freshr;
	Tmp *t;
	Use *u;
	Ins *i;
	Blk *b;
	Con *c;
	uint p0;

	if (rtype(a->arg[0]) != RCon)
		return 0;
	c = &fn->con[a->arg[0].val];
	if (c->type != CBits || c->bits.i <= 0 || c->bits.i > MaxSize)
		return 0;
	size = c->bits.i;
	/* the ABI reads a small aggregate a register at a time, past its end */
	if (sroa_abi)
		size = (size + 7) & ~7;

	/* the addresses derived from the slot: copies and constant offsets */
	nder = 0;
	nwhole = 0;
	der[nder] = a->to;
	off[nder++] = 0;
	for (k=0; k<nder; k++) {
		t = &fn->tmp[der[k].val];
		if (t->ndef != 1)
			return 0;
		for (u=t->use; u<&t->use[t->nuse]; u++) {
			if (u->type == UJmp) {
				b = blkof(fn, u->bid);
				if (off[k] != 0 || !b || b->jmp.type != Jretc
				|| !req(b->jmp.arg, der[k]))
					return 0;
				nwhole++;
				continue;
			}
			if (u->type != UIns)
				return 0;
			i = u->u.ins;
			if (isload(i->op) && req(i->arg[0], der[k]))
				continue;
			if (isstore(i->op) && req(i->arg[1], der[k])
			&& !req(i->arg[0], der[k]))
				continue;
			if (i->op == Oargc && req(i->arg[1], der[k])
			&& off[k] == 0) {
				nwhole++;
				continue;
			}
			o = -1;
			if (i->op == Ocopy && i->cls == Kl)
				o = off[k];
			else if (i->op == Oadd && i->cls == Kl
			&& rtype(i->arg[1]) == RCon && req(i->arg[0], der[k])) {
				c = &fn->con[i->arg[1].val];
				if (c->type == CBits)
					o = off[k] + (int)c->bits.i;
			} else if (i->op == Oadd && i->cls == Kl
			&& rtype(i->arg[0]) == RCon && req(i->arg[1], der[k])) {
				c = &fn->con[i->arg[0].val];
				if (c->type == CBits)
					o = off[k] + (int)c->bits.i;
			}
			if (o < 0 || o >= size || rtype(i->to) != RTmp
			|| nder == MaxSlice * 2)
				return 0;
			if (offof(fn, i->to, off, nder, der) < 0) {
				der[nder] = i->to;
				off[nder++] = o;
			}
		}
	}

	/* the atoms: between any two boundaries of stores and the loads those
	 * cut; with every load's too (every = 1) when that leaves a load that
	 * is neither whole atoms nor inside one */
	every = skip("sroainner");
Again:
	memset(bnd, 0, size + 1);
	memset(cov, 0, size);
	nload = 0;
	for (k=0; k<nder; k++) {
		t = &fn->tmp[der[k].val];
		for (u=t->use; u<&t->use[t->nuse]; u++) {
			if (u->type != UIns)
				continue;
			i = u->u.ins;
			if (!isload(i->op) && !isstore(i->op))
				continue;
			sz = accsz(i);
			o = off[k];
			if (!sz || o + sz > size)
				return 0;
			if (every || isstore(i->op) || KBASE(i->cls))
				bnd[o] = bnd[o + sz] = 1;
			memset(&cov[o], 1, sz);
			nload += isload(i->op);
		}
	}
	do {
		chg = 0;
		for (k=0; k<nder; k++) {
			t = &fn->tmp[der[k].val];
			for (u=t->use; u<&t->use[t->nuse]; u++) {
				if (u->type != UIns || !isload(u->u.ins->op))
					continue;
				o = off[k];
				e = o + accsz(u->u.ins);
				if (bnd[o] && bnd[e])
					continue;
				for (p=o+1; p<e && !bnd[p]; p++)
					;
				if (p < e)
					bnd[o] = bnd[e] = chg = 1;
			}
		}
	} while (chg);
	/* written and then only passed on: nothing to gain (and the fresh
	 * slots made here are such) */
	if (nload == 0)
		return 0;
	nsl = 0;
	for (p=0; p<size;) {
		if (!cov[p]) {
			p++;
			continue;
		}
		for (e=p+1; e<size && cov[e] && !bnd[e]; e++)
			;
		/* power-of-two pieces */
		while (p < e) {
			for (s=8; s>e-p; s/=2)
				;
			if (nsl == MaxSlice)
				return 0;
			sl[nsl] = (Slice){p, s, 0};
			for (j=0; j<s; j++)
				atomat[p + j] = nsl;
			nsl++;
			p += s;
		}
	}

	/* every access starts on an atom and ends on one; one over several
	 * must be an integer access */
	for (k=0; k<nder; k++) {
		t = &fn->tmp[der[k].val];
		for (u=t->use; u<&t->use[t->nuse]; u++) {
			if (u->type != UIns)
				continue;
			i = u->u.ins;
			if (!isload(i->op) && !isstore(i->op))
				continue;
			o = off[k];
			e = o + accsz(i);
			j = atomat[o];
			p = atomat[e-1];
			if (j == p && isload(i->op) && !KBASE(i->cls))
				continue;
			if (sl[j].off != o || sl[p].off + sl[p].sz != e
			|| (j != p && !multiok(i))) {
				if (every)
					return 0;
				every = 1;
				goto Again;
			}
			if (isstore(i->op))
				for (; j<nsl && sl[j].off<e; j++)
					sl[j].stored = 1;
		}
	}
	/* an atom read and never written: padding that a copy of the whole
	 * value reads (the bytes after a T!E's tag), any value will do. A slot
	 * nothing is stored to is left for promote() to report */
	for (j=0; j<nsl && !sl[j].stored; j++)
		;
	if (j == nsl)
		return 0;
	/* one atom over the whole slot: promote() takes it as it is */
	if (nsl == 1 && sl[0].off == 0 && sl[0].sz == size
	&& nder == 1 && nwhole == 0)
		return 0;

	/* a slot per atom, in the start block (promote looks there) */
	for (j=0; j<nsl; j++)
		piece[j] = newtmp("sroa", Kl, fn);
	/* one fresh slot for the arguments, one for the returns (the ABI
	 * may make the latter the caller's buffer: arm64/abi.c nrvo) */
	fresh = freshr = R;
	for (k=0; k<nder; k++) {
		t = &fn->tmp[der[k].val];
		for (u=t->use; u<&t->use[t->nuse]; u++) {
			if (u->type == UJmp && req(freshr, R))
				freshr = newtmp("sroa", Kl, fn);
			else if (u->type == UIns && u->u.ins->op == Oargc
			&& req(fresh, R))
				fresh = newtmp("sroa", Kl, fn);
			t = &fn->tmp[der[k].val];
		}
	}
	for (k=0; k<nder; k++) {
		t = &fn->tmp[der[k].val];
		for (u=t->use; u<&t->use[t->nuse]; u++) {
			if (u->type == UJmp || (u->type == UIns
			&& u->u.ins->op == Oargc)) {
				/* rebuilt from the stored atoms just before */
				p0 = npart;
				for (j=0; j<nsl; j++)
					if (sl[j].stored)
						addpart(piece[j], sl[j].off, sl[j].sz);
				if (u->type == UJmp) {
					b = blkof(fn, u->bid);
					b->jmp.arg = freshr;
					addrec((Rec){0, b, RRet, freshr, p0, npart-p0});
				} else {
					u->u.ins->arg[1] = fresh;
					u->u.ins->sigil_arg_ty[1] = NULL;
					addrec((Rec){u->u.ins, 0, RArg, fresh, p0, npart-p0});
				}
				continue;
			}
			i = u->u.ins;
			if (!isload(i->op) && !isstore(i->op))
				continue;
			o = off[k];
			e = o + accsz(i);
			j = atomat[o];
			if (sl[j].off != o || sl[j].off + sl[j].sz != e) {
				p0 = npart;
				for (; j<nsl && sl[j].off<e; j++)
					if (sl[j].stored)
						addpart(piece[j], sl[j].off - o, sl[j].sz);
				addrec((Rec){i, 0, isload(i->op) ? RLoad : RStore,
					R, p0, npart-p0});
				continue;
			}
			/* the atom's own slot; it has no source-level pointer
			 * type to check (as addrcopy leaves its slots) */
			if (isload(i->op) && !sl[j].stored) {
				i->op = Ocopy;
				i->arg[0] = getcon(0, fn);
				i->sigil_arg_ty[0] = NULL;
			} else if (isload(i->op)) {
				i->arg[0] = piece[j];
				i->sigil_arg_ty[0] = NULL;
			} else {
				i->arg[1] = piece[j];
				i->sigil_arg_ty[1] = NULL;
			}
		}
	}
	if (!req(fresh, R)) {
		vgrow(&newal, ++nnewal);
		newal[nnewal-1] = (Ins){
			.op = a->op, .cls = Kl, .to = fresh,
			.arg = {a->arg[0], R}};
	}
	if (!req(freshr, R)) {
		vgrow(&newal, ++nnewal);
		newal[nnewal-1] = (Ins){
			.op = a->op, .cls = Kl, .to = freshr,
			.arg = {a->arg[0], R}};
	}
	/* the derived addresses and the old slot are dead */
	for (k=0; k<nder; k++)
		if (fn->tmp[der[k].val].def)
			*fn->tmp[der[k].val].def = (Ins){.op = Onop};
	for (j=0; j<nsl; j++) {
		vgrow(&newal, ++nnewal);
		newal[nnewal-1] = (Ins){
			.op = sl[j].sz <= 4 ? Oalloc4 : Oalloc8,
			.cls = Kl, .to = piece[j],
			.arg = {getcon(sl[j].sz, fn), R}};
	}
	return 1;
}

/* the instructions recorded by split() */

static Ins *buf;
static uint nbuf;

static Ref
put(Fn *fn, int op, int k, Ref to, Ref a0, Ref a1)
{
	if (req(to, R) && op != Ostoreb && op != Ostoreh && op != Ostorew
	&& op != Ostorel)
		to = newtmp("sroa", k, fn);
	vgrow(&buf, ++nbuf);
	buf[nbuf-1] = (Ins){.op = op, .cls = k, .to = to, .arg = {a0, a1}};
	return to;
}

static int
ldop(int sz)
{
	switch (sz) {
	case 1: return Oloadub;
	case 2: return Oloaduh;
	case 4: return Oload;
	}
	return Oload;
}

static int
stop(int sz)
{
	switch (sz) {
	case 1: return Ostoreb;
	case 2: return Ostoreh;
	case 4: return Ostorew;
	}
	return Ostorel;
}

/* the fresh slot of r, filled from its atoms */
static void
fill(Fn *fn, Rec *r)
{
	Part *p;
	Ref v, at;
	int k;

	for (p=&parts[r->p0]; p<&parts[r->p0+r->np]; p++) {
		k = p->sz == 8 ? Kl : Kw;
		v = put(fn, ldop(p->sz), k, R, p->piece, R);
		at = r->fresh;
		if (p->off)
			at = put(fn, Oadd, Kl, R, r->fresh, getcon(p->off, fn));
		put(fn, stop(p->sz), Kw, R, v, at);
	}
}

/* the access of r, an atom at a time */
static void
expand(Fn *fn, Rec *r)
{
	Ins *i = r->i;
	Part *p;
	Ref v, acc;
	int k, op;

	k = i->cls;
	if (r->kind == RStore) {
		k = i->op == Ostorel ? Kl : Kw;
		for (p=&parts[r->p0]; p<&parts[r->p0+r->np]; p++) {
			v = i->arg[0];
			if (p->off)
				v = put(fn, Oshr, k, R, v, getcon(p->off * 8, fn));
			put(fn, stop(p->sz), Kw, R, v, p->piece);
		}
		return;
	}
	acc = R;
	p = &parts[r->p0];
	if (r->np == 1 && p->off <= 0 && p->sz + p->off >= accsz(i)
	&& p->sz > accsz(i)) {
		/* inside one atom */
		k = p->sz == 8 ? Kl : Kw;
		v = put(fn, ldop(p->sz), k, R, p->piece, R);
		if (p->off)
			v = put(fn, Oshr, k, R, v, getcon(-p->off * 8, fn));
		switch (i->op) {
		case Oloadsb: op = Oextsb; break;
		case Oloadub: op = Oextub; break;
		case Oloadsh: op = Oextsh; break;
		case Oloaduh: op = Oextuh; break;
		case Oloadsw: op = i->cls == Kl ? Oextsw : Ocopy; break;
		case Oloaduw: op = i->cls == Kl ? Oextuw : Ocopy; break;
		default: op = Ocopy; break;
		}
		put(fn, op, i->cls, i->to, v, R);
		return;
	}
	for (; p<&parts[r->p0+r->np]; p++) {
		if (p->sz == 4 && k == Kl) {
			/* a word read as a word (its slot may hold a float),
			 * then widened */
			v = put(fn, Oload, Kw, R, p->piece, R);
			v = put(fn, Oextuw, Kl, R, v, R);
		} else
			v = put(fn, ldop(p->sz), k, R, p->piece, R);
		if (p->off)
			v = put(fn, Oshl, k, R, v, getcon(p->off * 8, fn));
		if (!req(acc, R))
			v = put(fn, Oor, k, R, acc, v);
		acc = v;
	}
	if (req(acc, R)) /* nothing of it was ever written */
		acc = getcon(0, fn);
	op = Ocopy;
	if (i->op == Oloadsh)
		op = Oextsh;
	else if (i->op == Oloadsw && k == Kl)
		op = Oextsw;
	put(fn, op, k, i->to, acc, R);
}

static int
reccmp(const void *a, const void *b)
{
	uintptr_t x = (uintptr_t)((Rec *)a)->i, y = (uintptr_t)((Rec *)b)->i;

	return x < y ? -1 : x > y;
}

static Rec *
recof(Ins *i)
{
	uint lo, hi, m;

	lo = 0;
	hi = nrec;
	while (lo < hi) {
		m = (lo + hi) / 2;
		if (recs[m].i < i)
			lo = m + 1;
		else
			hi = m;
	}
	if (lo < nrec && recs[lo].i == i)
		return &recs[lo];
	return 0;
}

static void
rewrite(Fn *fn)
{
	Blk *b;
	Rec *r;
	uint n, m, nr;

	qsort(recs, nrec, sizeof recs[0], reccmp);
	buf = vnew(0, sizeof(Ins), PHeap);
	for (b=fn->start; b; b=b->link) {
		nr = 0;
		for (n=0; n<b->nins; n++)
			nr += recof(&b->ins[n]) != 0;
		for (r=recs; r<&recs[nrec]; r++)
			nr += r->kind == RRet && r->b == b;
		if (!nr)
			continue;
		nbuf = 0;
		for (n=0; n<b->nins; n++) {
			/* the copies an argument list passes go before it */
			if (isarg(b->ins[n].op)
			&& (n == 0 || !isarg(b->ins[n-1].op)))
				for (m=n; m<b->nins && isarg(b->ins[m].op); m++)
					if ((r = recof(&b->ins[m])) && r->kind == RArg)
						fill(fn, r);
			r = recof(&b->ins[n]);
			if (r && (r->kind == RLoad || r->kind == RStore)) {
				expand(fn, r);
				continue;
			}
			vgrow(&buf, ++nbuf);
			buf[nbuf-1] = b->ins[n];
		}
		for (r=recs; r<&recs[nrec]; r++)
			if (r->kind == RRet && r->b == b)
				fill(fn, r);
		b->ins = vnew(nbuf, sizeof(Ins), PFn);
		icpy(b->ins, buf, nbuf);
		b->nins = nbuf;
	}
	vfree(buf);
}

/* Struct copies move a word at a time, over fields of 4 bytes (three f32
 * in a V3): split() would build the word from the fields and take it apart
 * again. A word loaded only to be stored is moved as two halves when either
 * end is a slot accessed at the middle of the word. */

typedef struct {
	Ref base;    /* the slot, or R */
	int off;
} SlotAt;

static uchar **sbnd;   /* by slot temporary: where its accesses start and end */
static int *sbsz;

static SlotAt
slotat(Fn *fn, Ref r)
{
	SlotAt a;
	Tmp *t;
	Con *c;
	int n;

	a.off = 0;
	for (n=0; n<8; n++) {
		a.base = R;
		if (rtype(r) != RTmp || r.val < Tmp0)
			return a;
		t = &fn->tmp[r.val];
		if (t->ndef != 1 || !t->def)
			return a;
		if (isalloc(t->def->op)) {
			if (sbnd[r.val] && a.off >= 0 && a.off < sbsz[r.val])
				a.base = r;
			return a;
		}
		if (t->def->op == Oadd && rtype(t->def->arg[1]) == RCon) {
			c = &fn->con[t->def->arg[1].val];
			if (c->type != CBits)
				return a;
			a.off += (int)c->bits.i;
		} else if (t->def->op != Ocopy)
			return a;
		r = t->def->arg[0];
	}
	a.base = R;
	return a;
}

/* is v (a loaded word) only stored whole */
static int
onlystored(Fn *fn, Ref v)
{
	Tmp *t;
	Use *u;

	t = &fn->tmp[v.val];
	if (t->ndef != 1 || !t->nuse)
		return 0;
	for (u=t->use; u<&t->use[t->nuse]; u++)
		if (u->type != UIns || u->u.ins->op != Ostorel
		|| !req(u->u.ins->arg[0], v) || req(u->u.ins->arg[1], v))
			return 0;
	return 1;
}

/* mark offset at in a's slot; 1 when it was not marked */
static int
setbnd(SlotAt a, int at)
{
	if (req(a.base, R) || a.off + at < 0 || a.off + at > sbsz[a.base.val]
	|| sbnd[a.base.val][a.off + at])
		return 0;
	sbnd[a.base.val][a.off + at] = 1;
	return 1;
}

static int
hasbnd(SlotAt a, int at)
{
	return !req(a.base, R) && a.off + at <= sbsz[a.base.val]
		&& sbnd[a.base.val][a.off + at];
}

static void
halves(Fn *fn)
{
	Blk *b;
	Ins *i, *ld, *nw;
	Tmp *t;
	Use *u;
	Con *c;
	uint n, nn, nslots, nt;
	int chg, any, sz, kp;
	char *half;
	Ref *hi, *lo, at;
	SlotAt a;

	/* an address: an aggregate parameter is a w where pointers are 32 bits */
	kp = T.ptrsz == 4 ? Kw : Kl;
	nt = fn->ntmp;
	nslots = 0;
	b = fn->start;
	for (i=b->ins; i<&b->ins[b->nins]; i++)
		nslots += isalloc(i->op);
	if (!nslots)
		return;
	any = 0;
	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (i->op == Oload && i->cls == Kl && onlystored(fn, i->to))
				any = 1;
	if (!any)
		return;
	sbnd = emalloc(nt * sizeof sbnd[0]);
	sbsz = emalloc(nt * sizeof sbsz[0]);
	memset(sbnd, 0, nt * sizeof sbnd[0]);
	b = fn->start;
	for (i=b->ins; i<&b->ins[b->nins]; i++) {
		if (!isalloc(i->op) || rtype(i->arg[0]) != RCon
		|| rtype(i->to) != RTmp)
			continue;
		c = &fn->con[i->arg[0].val];
		if (c->type != CBits || c->bits.i <= 4 || c->bits.i > MaxSize)
			continue;
		sbsz[i->to.val] = c->bits.i;
		sbnd[i->to.val] = emalloc(c->bits.i + 1);
		memset(sbnd[i->to.val], 0, c->bits.i + 1);
	}
	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if ((isload(i->op) || isstore(i->op)) && (sz = accsz(i))) {
				a = slotat(fn, i->arg[isstore(i->op) != 0]);
				setbnd(a, 0);
				setbnd(a, sz);
			}
	half = emalloc(nt);
	memset(half, 0, nt);
	any = 0;
	do {
		chg = 0;
		for (b=fn->start; b; b=b->link)
			for (ld=b->ins; ld<&b->ins[b->nins]; ld++) {
				if (ld->op != Oload || ld->cls != Kl
				|| half[ld->to.val] || !onlystored(fn, ld->to))
					continue;
				t = &fn->tmp[ld->to.val];
				n = hasbnd(slotat(fn, ld->arg[0]), 4);
				for (u=t->use; u<&t->use[t->nuse]; u++)
					n |= hasbnd(slotat(fn, u->u.ins->arg[1]), 4);
				if (!n)
					continue;
				half[ld->to.val] = 1;
				any = 1;
				chg |= setbnd(slotat(fn, ld->arg[0]), 4);
				for (u=t->use; u<&t->use[t->nuse]; u++)
					chg |= setbnd(slotat(fn, u->u.ins->arg[1]), 4);
			}
	} while (chg);
	if (any) {
		lo = emalloc(nt * sizeof lo[0]);
		hi = emalloc(nt * sizeof hi[0]);
		for (n=0; n<nt; n++)
			if (half[n]) {
				lo[n] = newtmp("sroa", Kw, fn);
				hi[n] = newtmp("sroa", Kw, fn);
			}
		for (b=fn->start; b; b=b->link) {
			nn = 0;
			for (i=b->ins; i<&b->ins[b->nins]; i++)
				if ((i->op == Oload && half[i->to.val])
				|| (i->op == Ostorel && rtype(i->arg[0]) == RTmp
				&& i->arg[0].val < nt && half[i->arg[0].val]))
					nn++;
			if (!nn)
				continue;
			nw = vnew(b->nins + 2 * nn, sizeof(Ins), PFn);
			nn = 0;
			for (i=b->ins; i<&b->ins[b->nins]; i++) {
				if (i->op == Oload && half[i->to.val]) {
					at = newtmp("sroa", kp, fn);
					nw[nn++] = (Ins){.op = Oload, .cls = Kw,
						.to = lo[i->to.val], .arg = {i->arg[0], R},
						.anyalias = 1};
					nw[nn++] = (Ins){.op = Oadd, .cls = kp, .to = at,
						.arg = {i->arg[0], getcon(4, fn)}};
					nw[nn++] = (Ins){.op = Oload, .cls = Kw,
						.to = hi[i->to.val], .arg = {at, R},
						.anyalias = 1};
				} else if (i->op == Ostorel && rtype(i->arg[0]) == RTmp
				&& i->arg[0].val < nt && half[i->arg[0].val]) {
					at = newtmp("sroa", kp, fn);
					nw[nn++] = (Ins){.op = Ostorew,
						.arg = {lo[i->arg[0].val], i->arg[1]},
						.anyalias = 1};
					nw[nn++] = (Ins){.op = Oadd, .cls = kp, .to = at,
						.arg = {i->arg[1], getcon(4, fn)}};
					nw[nn++] = (Ins){.op = Ostorew,
						.arg = {hi[i->arg[0].val], at},
						.anyalias = 1};
				} else
					nw[nn++] = *i;
			}
			b->ins = nw;
			b->nins = nn;
		}
		free(lo);
		free(hi);
	}
	for (n=0; n<nt; n++)
		free(sbnd[n]);
	free(sbnd);
	free(sbsz);
	free(half);
	if (any)
		filluse(fn);
}

/* 1 if it changed fn: the use info is stale then */
int
sroa(Fn *fn)
{
	int chg;

	Blk *b = fn->start;
	Ins *i, *ni;
	uint n, nins;

	if (!skip("halves"))
		halves(fn);

	newal = vnew(0, sizeof(Ins), PHeap);
	nnewal = 0;
	recs = vnew(0, sizeof(Rec), PHeap);
	nrec = 0;
	parts = vnew(0, sizeof(Part), PHeap);
	npart = 0;
	nins = b->nins;
	for (n=0; n<nins; n++) {
		i = &b->ins[n];
		if (isalloc(i->op) && rtype(i->to) == RTmp)
			split(fn, i);
	}
	if (nrec)
		rewrite(fn);
	if (nnewal) {
		/* after the parameters, which the ABI lowering expects first */
		uint np = 0;
		b = fn->start;
		while (np < b->nins && ispar(b->ins[np].op))
			np++;
		ni = vnew(b->nins + nnewal, sizeof(Ins), PFn);
		icpy(ni, b->ins, np);
		icpy(ni + np, newal, nnewal);
		icpy(ni + np + nnewal, b->ins + np, b->nins - np);
		b->ins = ni;
		b->nins += nnewal;
		if (debug['M']) {
			fprintf(stderr, "\n> After SROA:\n");
			printfn(fn, stderr);
		}
	}
	chg = nrec || nnewal;
	vfree(newal);
	vfree(recs);
	vfree(parts);
	return chg;
}
