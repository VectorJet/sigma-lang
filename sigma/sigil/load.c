#include "all.h"
#include "sigil.h"

#define MASK(w) (BIT(8*(w)-1)*2-1) /* must work when w==8 */

typedef struct Loc Loc;
typedef struct Slice Slice;
typedef struct Insert Insert;

struct Loc {
	enum {
		LRoot,   /* right above the original load */
		LLoad,   /* inserting a load is allowed */
		LNoLoad, /* only scalar operations allowed */
	} type;
	uint off;
	Blk *blk;
};

struct Slice {
	Ref ref;
	int off;
	short sz;
	short cls; /* load class */
	SigilType *ty; /* source-level type of the loaded value */
	SigilType *ptr_ty; /* declared pointer type used to access the slice */
};

struct Insert {
	uint isphi:1;
	uint num:31;
	uint bid;
	uint off;
	union {
		Ins ins;
		struct {
			Slice m;
			Phi *p;
		} phi;
	} new;
};

static Fn *curf;
static uint inum;    /* current insertion number */
static Insert *ilog; /* global insertion log */
static uint nlog;    /* number of entries in the log */

/* a temp holding a whole 128-bit SIMD register */
int
isqtmp(Tmp *t)
{
	return t->cls == Kd && sigil_is_qreg(t->sigil_ty);
}

/* 0, or 1 / 2 when slot r holds a 16- / 32-byte SIMD register */
int
isvslot(Fn *fn, Ref r)
{
	if (rtype(r) != RSlot || rsval(r) < 0 || rsval(r) >= fn->nvslot)
		return 0;
	return fn->vslot[rsval(r)];
}

/* the bytes a qld/qst moves: its type's size (16 or 32) */
static int
qsz(Ins *i)
{
	return i->sigil_ty && sigil_unalias(i->sigil_ty)->size == 32 ? 32 : 16;
}

int
loadsz(Ins *l)
{
	switch (l->op) {
	case Oloadsb: case Oloadub: return 1;
	case Oloadsh: case Oloaduh: return 2;
	case Oloadsw: case Oloaduw: return 4;
	case Oload: return KWIDE(l->cls) ? 8 : 4;
	case Oqld: return qsz(l);
	}
	die("unreachable");
}

int
storesz(Ins *s)
{
	switch (s->op) {
	case Ostoreb: return 1;
	case Ostoreh: return 2;
	case Ostorew: case Ostores: return 4;
	case Ostorel: case Ostored: return 8;
	case Oqst: return qsz(s);
	}
	die("unreachable");
}

static Ref
iins(int cls, int op, Ref a0, Ref a1, Loc *l)
{
	Insert *ist;

	vgrow(&ilog, ++nlog);
	ist = &ilog[nlog-1];
	ist->isphi = 0;
	ist->num = inum++;
	ist->bid = l->blk->id;
	ist->off = l->off;
	ist->new.ins = (Ins){op, cls, R, {a0, a1}, NULL, {NULL, NULL}};
	return ist->new.ins.to = newtmp("ld", cls, curf);
}

static void
cast(Ref *r, int cls, Loc *l)
{
	int cls0;

	if (rtype(*r) == RCon)
		return;
	assert(rtype(*r) == RTmp);
	cls0 = curf->tmp[r->val].cls;
	if (cls0 == cls || (cls == Kw && cls0 == Kl))
		return;
	if (KWIDE(cls0) < KWIDE(cls)) {
		if (cls0 == Ks)
			*r = iins(Kw, Ocast, *r, R, l);
		*r = iins(Kl, Oextuw, *r, R, l);
		if (cls == Kd)
			*r = iins(Kd, Ocast, *r, R, l);
	} else {
		/* narrowing: a cast keeps the width, so a 64-bit value
		 * read as a single is truncated to 32 bits first (arm64 has
		 * no move between x and s registers) */
		if (cls0 == Kd && cls != Kd) {
			*r = iins(Kl, Ocast, *r, R, l);
			cls0 = Kl;
		}
		if (cls0 == Kl && cls == Ks) {
			*r = iins(Kw, Ocopy, *r, R, l);
			cls0 = Kw;
		}
		if (cls0 != cls && !(cls == Kw && cls0 == Kl))
			*r = iins(cls, Ocast, *r, R, l);
	}
}

/* A forwarded value takes the load's sigIL type. Memory is untyped, so
 * a load may read what a store of another type wrote (C copies a struct
 * holding a pointer in i64 chunks, or reads a union through its other
 * member); a pointer must not then turn into an integer, or the
 * reverse, as far as the S071 metadata goes. */
static void
retype(Ref *r, Slice *sl, Loc *l)
{
	SigilType *ty;

	if (rtype(*r) != RTmp || !sl->ty)
		return;
	ty = curf->tmp[r->val].sigil_ty;
	if (ty && sigil_type_equal(ty, sl->ty))
		return;
	if (!sigil_type_is_address(sl->ty)
	&& !(ty && sigil_type_is_address(ty)))
		return;
	*r = iins(sl->cls, Ocopy, *r, R, l);
	curf->tmp[r->val].sigil_ty = sl->ty;
	ilog[nlog-1].new.ins.sigil_ty = sl->ty;
}

static inline void
mask(int cls, Ref *r, bits msk, Loc *l)
{
	cast(r, cls, l);
	*r = iins(cls, Oand, *r, getcon(msk, curf), l);
}

static Ref
load(Slice sl, bits msk, Loc *l)
{
	Alias *a;
	Ref r, r1;
	int64_t off;
	int ld, cls, all;
	Con c;

	ld = (int[]){
		[1] = Oloadub,
		[2] = Oloaduh,
		[4] = Oloaduw,
		[8] = Oload
	}[sl.sz];
	all = msk == MASK(sl.sz);
	if (all)
		cls = sl.cls;
	else
		cls = sl.sz > 4 ? Kl : Kw;
	if (KBASE(cls))
		ld = Oload;
	r = sl.ref;
	off = sl.off;
	/* sl.ref might not be live here,
	 * but its alias base ref will be
	 * (see killsl() below) */
	if (rtype(r) == RTmp) {
		a = &curf->tmp[r.val].alias;
		switch (a->type) {
		default:
			die("unreachable");
		case ALoc:
		case AEsc:
		case AUnk:
		case AGrp:
			/* Keep the original SSA pointer when its offset from the
			 * allocation is dynamic. */
			if (a->offset == AliasAnyOffset)
				break;
			/* Rebasing through an allocation can otherwise erase an
			 * explicit pointer bitcast (e.g. ptr(u8) -> ptr(i64)). Keep
			 * the original typed address unless the alias base is usable
			 * at the original access type. */
			if (sl.ptr_ty && sigil_type_is_address(sl.ptr_ty)) {
				SigilType *base_ty = curf->tmp[a->base].sigil_ty;
				if (!base_ty || !sigil_type_is_address(base_ty))
					break;
			}
			r = TMP(a->base);
			off += a->offset;
			break;
		case ACon:
		case ASym:
			memset(&c, 0, sizeof c);
			c.type = CAddr;
			c.sym = a->u.sym;
			c.bits.i = a->offset + off;
			r = newcon(&c, curf);
			off = 0;
			break;
		}
	}
	if (off) {
		r1 = getcon(off, curf);
		r = iins(PCLS, Oadd, r, r1, l);
		if (sl.ptr_ty && sigil_type_is_address(sl.ptr_ty)) {
			curf->tmp[r.val].sigil_ty = sl.ptr_ty;
			ilog[nlog-1].new.ins.sigil_ty = sl.ptr_ty;
			ilog[nlog-1].new.ins.sigil_arg_ty[0] = sl.ptr_ty;
		}
	}
	r = iins(cls, ld, r, R, l);
	if (sl.ptr_ty && sigil_type_is_address(sl.ptr_ty)
	&& nlog && !ilog[nlog-1].isphi)
		ilog[nlog-1].new.ins.sigil_arg_ty[0] = sl.ptr_ty;
	if (all && sl.ty) {
		curf->tmp[r.val].sigil_ty = sl.ty;
		/* iins() appends exactly one insertion for the load just made. */
		if (nlog && !ilog[nlog-1].isphi)
			ilog[nlog-1].new.ins.sigil_ty = sl.ty;
	}
	if (!all)
		mask(cls, &r, msk, l);
	return r;
}

static void
rebase(Slice *sl)
{
	Alias *a;

	if (rtype(sl->ref) != RTmp)
		return;
	a = &curf->tmp[sl->ref.val].alias;
	if (a->offset != AliasAnyOffset
	&& a->offset == (short)a->offset)
	if (a->type == ALoc
	|| a->type == AEsc
	|| a->type == AUnk
	|| a->type == AGrp) {
		if (sl->ptr_ty && sigil_type_is_address(sl->ptr_ty)) {
			SigilType *base_ty = curf->tmp[a->base].sigil_ty;
			if (!base_ty || !sigil_type_is_address(base_ty))
				return;
		}
		sl->ref = TMP(a->base);
		sl->off = a->offset;
	}
}

static int
killsl(Ref r, Slice sl)
{
	Alias *a;

	if (rtype(sl.ref) != RTmp)
		return 0;
	a = &curf->tmp[sl.ref.val].alias;
	/* a symbol's address is a constant load() rebuilds from the symbol:
	 * passing the definition of the temporary that holds it (C's
	 * `p = &g` before every access) does not end the search */
	if (a->type == ACon || a->type == ASym)
		return 0;
	if (req(sl.ref, r))
		return 1;
	switch (a->type) {
	default:   die("unreachable");
	case ALoc:
	case AEsc:
	case AUnk:
	case AGrp: return req(TMP(a->base), r);
	case ACon:
	case ASym: return 0;
	}
}

/* returns a ref containing the contents of the slice
 * passed as argument, all the bits set to 0 in the
 * mask argument are zeroed in the result;
 * the returned ref has an integer class when the
 * mask does not cover all the bits of the slice,
 * otherwise, it has class sl.cls
 * the procedure returns R when it fails */
static Ref
def(Slice sl, bits msk, Blk *b, Ins *i, Loc *il)
{
	Slice sl1;
	Blk *bp;
	bits msk1, msks;
	int off, cls, cls1, op, sz, ld;
	uint np, oldl, oldt;
	Ref r, r1;
	Phi *p;
	Insert *ist;
	Loc l;

	/* invariants:
	 * -1- b dominates il->blk; so we can use
	 *     temporaries of b in il->blk
	 * -2- if il->type != LNoLoad, then il->blk
	 *     postdominates the original load; so it
	 *     is safe to load in il->blk
	 * -3- if il->type != LNoLoad, then b
	 *     postdominates il->blk (and by 2, the
	 *     original load)
	 */
	assert(dom(b, il->blk));
	oldl = nlog;
	oldt = curf->ntmp;
	if (0) {
	Load:
		curf->ntmp = oldt;
		nlog = oldl;
		if (il->type != LLoad)
			return R;
		return load(sl, msk, il);
	}

	if (!i)
		i = &b->ins[b->nins];
	cls = sl.sz > 4 ? Kl : Kw;
	msks = MASK(sl.sz);

	while (i > b->ins) {
		--i;
		if (killsl(i->to, sl)
		|| ((i->op == Ocall || i->op == Osyscall || isvmem(i->op))
		    && escapes(sl.ref, curf)))
			goto Load;
		ld = isload(i->op);
		if (ld) {
			sz = loadsz(i);
			r1 = i->arg[0];
			r = i->to;
		} else if (isstore(i->op)) {
			sz = storesz(i);
			r1 = i->arg[1];
			r = i->arg[0];
		} else if (i->op == Oqst) {
			/* a 16-byte SIMD store: no forwarding through it */
			if (alias(sl.ref, sl.off, sl.sz, i->arg[1], storesz(i), &off, curf)
			!= NoAlias)
				goto Load;
			continue;
		} else if (i->op == Oblit1) {
			assert(rtype(i->arg[0]) == RInt);
			sz = abs(rsval(i->arg[0]));
			assert(i > b->ins);
			--i;
			assert(i->op == Oblit0);
			r1 = i->arg[1];
		} else
			continue;
		switch (alias(sl.ref, sl.off, sl.sz, r1, sz, &off, curf)) {
		case MustAlias:
			if (i->op == Oblit0) {
				sl1 = sl;
				sl1.ref = i->arg[0];
				if (off >= 0) {
					assert(off < sz);
					sl1.off = off;
					sz -= off;
					off = 0;
				} else {
					sl1.off = 0;
					sl1.sz += off;
				}
				if (sz > sl1.sz)
					sz = sl1.sz;
				assert(sz <= 8);
				sl1.sz = sz;
			}
			if (off < 0) {
				off = -off;
				msk1 = (MASK(sz) << 8*off) & msks;
				op = Oshl;
			} else {
				msk1 = (MASK(sz) >> 8*off) & msks;
				op = Oshr;
			}
			if ((msk1 & msk) == 0)
				continue;
			if (i->op == Oblit0) {
				r = def(sl1, MASK(sz), b, i, il);
				if (req(r, R))
					goto Load;
			}
			if (off) {
				cls1 = cls;
				if (op == Oshr && off + sl.sz > 4)
					cls1 = Kl;
				cast(&r, cls1, il);
				r1 = getcon(8*off, curf);
				r = iins(cls1, op, r, r1, il);
			}
			if ((msk1 & msk) != msk1 || off + sz < sl.sz)
				mask(cls, &r, msk1 & msk, il);
			if ((msk & ~msk1) != 0) {
				r1 = def(sl, msk & ~msk1, b, i, il);
				if (req(r1, R))
					goto Load;
				r = iins(cls, Oor, r, r1, il);
			}
			if (msk == msks) {
				cast(&r, sl.cls, il);
				retype(&r, &sl, il);
			}
			return r;
		case MayAlias:
			if (ld)
				continue;
			else
				goto Load;
		case NoAlias:
			continue;
		default:
			die("unreachable");
		}
	}

	for (ist=ilog; ist<&ilog[nlog]; ++ist)
		if (ist->isphi && ist->bid == b->id)
		if (req(ist->new.phi.m.ref, sl.ref))
		if (ist->new.phi.m.off == sl.off)
		if (ist->new.phi.m.sz == sl.sz) {
			r = ist->new.phi.p->to;
			if (msk != msks)
				mask(cls, &r, msk, il);
			else {
				cast(&r, sl.cls, il);
				retype(&r, &sl, il);
			}
			return r;
		}

	for (p=b->phi; p; p=p->link)
		if (killsl(p->to, sl))
			/* scanning predecessors in that
			 * case would be unsafe */
			goto Load;

	if (b->npred == 0)
		goto Load;
	if (b->npred == 1) {
		bp = b->pred[0];
		/* irreducible flow (a computed goto's dispatch) breaks the
		 * loop nesting this walk relies on: keep the load */
		if (bp->loop < il->blk->loop)
			goto Load;
		l = *il;
		if (bp->s2 || bp->nsw)
			l.type = LNoLoad;
		r1 = def(sl, msk, bp, 0, &l);
		if (req(r1, R))
			goto Load;
		return r1;
	}

	r = newtmp("ld", sl.cls, curf);
	p = alloc(sizeof *p);
	vgrow(&ilog, ++nlog);
	ist = &ilog[nlog-1];
	ist->isphi = 1;
	ist->bid = b->id;
	ist->new.phi.m = sl;
	ist->new.phi.p = p;
	p->to = r;
	p->cls = sl.cls;
	p->sigil_ty = sl.ty;
	curf->tmp[r.val].sigil_ty = sl.ty;
	p->narg = b->npred;
	p->arg = vnew(p->narg, sizeof p->arg[0], PFn);
	p->blk = vnew(p->narg, sizeof p->blk[0], PFn);
	for (np=0; np<b->npred; ++np) {
		bp = b->pred[np];
		if (!bp->s2 && !bp->nsw
		&& il->type != LNoLoad
		&& bp->loop < il->blk->loop)
			l.type = LLoad;
		else
			l.type = LNoLoad;
		l.blk = bp;
		l.off = bp->nins;
		r1 = def(sl, msks, bp, 0, &l);
		if (req(r1, R))
			goto Load;
		p->arg[np] = r1;
		p->blk[np] = bp;
		/* XXX - multiplicity in predecessors!!! */
	}
	if (msk != msks)
		mask(cls, &r, msk, il);
	return r;
}

static int
icmp(const void *pa, const void *pb)
{
	Insert *a, *b;
	int c;

	a = (Insert *)pa;
	b = (Insert *)pb;
	if ((c = a->bid - b->bid))
		return c;
	if (a->isphi && b->isphi)
		return 0;
	if (a->isphi)
		return -1;
	if (b->isphi)
		return +1;
	if ((c = a->off - b->off))
		return c;
	return a->num - b->num;
}

/* require rpo ssa alias */
int
loadopt(Fn *fn)
{
	Ins *i, *ib;
	Blk *b;
	int sz;
	uint n, ni, ext, nt, nrep;
	Insert *ist;
	Slice sl;
	Loc l;

	curf = fn;
	ilog = vnew(0, sizeof ilog[0], PHeap);
	nlog = 0;
	nrep = 0;
	inum = 0;
	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; ++i) {
			if (!isload(i->op))
				continue;
			sz = loadsz(i);
			sl = (Slice){i->arg[0], 0, sz, i->cls, i->sigil_ty,
				i->sigil_arg_ty[0]};
			l = (Loc){LRoot, i-b->ins, b};
			rebase(&sl);
			i->arg[1] = def(sl, MASK(sz), b, i, &l);
		}
	qsort(ilog, nlog, sizeof ilog[0], icmp);
	vgrow(&ilog, nlog+1);
	ilog[nlog].bid = fn->nblk; /* add a sentinel */
	ib = vnew(0, sizeof(Ins), PHeap);
	for (ist=ilog, n=0; n<fn->nblk; ++n) {
		b = fn->rpo[n];
		for (; ist->bid == n && ist->isphi; ++ist) {
			ist->new.phi.p->link = b->phi;
			b->phi = ist->new.phi.p;
		}
		ni = 0;
		nt = 0;
		for (;;) {
			if (ist->bid == n && ist->off == ni)
				i = &ist++->new.ins;
			else {
				if (ni == b->nins)
					break;
				i = &b->ins[ni++];
				if (isload(i->op)
				&& !req(i->arg[1], R)) {
					nrep++;
					ext = Oextsb + i->op - Oloadsb;
					switch (i->op) {
					default:
						die("unreachable");
					case Oloadsb:
					case Oloadub:
					case Oloadsh:
					case Oloaduh:
						i->op = ext;
						break;
					case Oloadsw:
					case Oloaduw:
						if (i->cls == Kl) {
							i->op = ext;
							break;
						}
						/* fall through */
					case Oload:
						i->op = Ocopy;
						break;
					}
						i->arg[0] = i->arg[1];
						if (rtype(i->arg[0]) == RTmp)
							i->sigil_arg_ty[0] =
								fn->tmp[i->arg[0].val].sigil_ty;
						i->arg[1] = R;
				}
			}
			vgrow(&ib, ++nt);
			ib[nt-1] = *i;
		}
		idup(b, ib, nt);
	}
	vfree(ib);
	vfree(ilog);
	if (debug['M']) {
		fprintf(stderr, "\n> After load elimination:\n");
		printfn(fn, stderr);
	}
	return nrep;
}
