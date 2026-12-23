#include "all.h"
#include "sigil.h"

typedef struct Range Range;
typedef struct Store Store;
typedef struct Slot Slot;

/* Address copies of stack slots: `%p = copy %slot` (how sigIL lowers a
 * pointer bitcast) makes promote() and qsplit() give up on the slot, since
 * every use must be a load or store of the alloc itself. Replace each such
 * copy's uses by the slot. The rewritten accesses lose their source-level
 * pointer annotation (the slot's type need not be the bitcast's); a slot
 * that is then promoted has no accesses left to check. Requires use info. */
void
addrcopy(Fn *fn)
{
	Blk *b;
	Ins *i;
	Tmp *t;
	Use *u;
	Phi *p;
	Ref to, slot;
	uint n;
	int changed;

	/* a field offset named first (`%o = copy 8; %f = add %p, %o`): sroa
	 * and the address test below look for the constant itself */
	if (!skip("addroff"))
		for (b = fn->start; b; b = b->link)
			for (i = b->ins; i < &b->ins[b->nins]; i++) {
				if (i->op != Oadd || i->cls != Kl
				|| rtype(i->arg[1]) != RTmp)
					continue;
				t = &fn->tmp[i->arg[1].val];
				if (t->ndef != 1 || !t->def || t->def->op != Ocopy
				|| rtype(t->def->arg[0]) != RCon
				|| fn->con[t->def->arg[0].val].type != CBits)
					continue;
				i->arg[1] = t->def->arg[0];
				i->sigil_arg_ty[1] = NULL;
			}

	do {
		changed = 0;
		for (b = fn->start; b; b = b->link)
			for (i = b->ins; i < &b->ins[b->nins]; i++) {
				if (i->op != Ocopy || rtype(i->arg[0]) != RTmp
				|| rtype(i->to) != RTmp)
					continue;
				t = &fn->tmp[i->arg[0].val];
				if (t->ndef != 1 || !t->def || !isalloc(t->def->op)
				|| t->bid != fn->start->id)
					continue;
				to = i->to;
				slot = i->arg[0];
				if (fn->tmp[to.val].ndef != 1)
					continue;
				/* only when the copy is used purely as an address
				 * (a stored or passed pointer escapes anyway, and
				 * keeps its own type) */
				for (u = fn->tmp[to.val].use;
				     u < &fn->tmp[to.val].use[fn->tmp[to.val].nuse]; u++) {
					Ins *l = u->u.ins;
					if (u->type != UIns)
						break;
					if (!((isload(l->op) || l->op == Oqld)
					      && req(l->arg[0], to) && !req(l->arg[1], to))
					&& !((isstore(l->op) || l->op == Oqst)
					      && req(l->arg[1], to) && !req(l->arg[0], to))
					&& !(l->op == Oadd && req(l->arg[0], to)
					      && rtype(l->arg[1]) == RCon)
					/* a copy of the copy: its turn comes in the
					 * next round, as a copy of the slot */
					&& !(l->op == Ocopy && !skip("addrchain")))
						break;
				}
				if (u < &fn->tmp[to.val].use[fn->tmp[to.val].nuse])
					continue;
				for (u = fn->tmp[to.val].use;
				     u < &fn->tmp[to.val].use[fn->tmp[to.val].nuse]; u++) {
					if (u->type == UIns && u->u.ins->op == Ocopy)
						t->viacopy = 1;
					switch (u->type) {
					case UIns:
						for (n = 0; n < 2; n++)
							if (req(u->u.ins->arg[n], to)) {
								u->u.ins->arg[n] = slot;
								u->u.ins->sigil_arg_ty[n] = NULL;
							}
						break;
					case UPhi:
						p = u->u.phi;
						for (n = 0; n < p->narg; n++)
							if (req(p->arg[n], to))
								p->arg[n] = slot;
						break;
					case UJmp:
						if (req(fn->rpo[u->bid]->jmp.arg, to))
							fn->rpo[u->bid]->jmp.arg = slot;
						break;
					default:
						break;
					}
				}
				*i = (Ins){.op = Onop};
				changed = 1;
			}
		/* once per pass, not per copy: within a pass only the
		 * slot's use list (never consulted here) and the dead
		 * copy's are stale */
		if (changed)
			filluse(fn);
	} while (changed);
}

/* the chunk a use of slot temp t addresses, when it is a whole-chunk
 * qld/qst (directly, or through `add t, 16*c`); -1 otherwise */
static int
qchunk_use(Fn *fn, Ins *l, Ref t, int64_t size, int cb)
{
	Tmp *a;
	Use *u;
	Ins *m;
	int64_t c;

	if (l->op == Oqld && req(l->arg[0], t))
		return loadsz(l) == cb ? 0 : -1;
	if (l->op == Oqst && req(l->arg[1], t) && !req(l->arg[0], t))
		return storesz(l) == cb ? 0 : -1;
	if (l->op != Oadd || !req(l->arg[0], t) || rtype(l->arg[1]) != RCon
	|| fn->con[l->arg[1].val].type != CBits || rtype(l->to) != RTmp)
		return -1;
	c = fn->con[l->arg[1].val].bits.i;
	if (c < 0 || c % cb || c >= size)
		return -1;
	a = &fn->tmp[l->to.val];
	if (a->ndef != 1)
		return -1;
	for (u = a->use; u < &a->use[a->nuse]; u++) {
		if (u->type != UIns)
			return -1;
		m = u->u.ins;
		if (!(m->op == Oqld && req(m->arg[0], l->to) && loadsz(m) == cb)
		&& !(m->op == Oqst && req(m->arg[1], l->to)
		     && !req(m->arg[0], l->to) && storesz(m) == cb))
			return -1;
	}
	return (int)(c / cb);
}

/* the register size a slot's vector accesses use (16 or 32), or 0 */
static int
qchunk_size(Fn *fn, Tmp *t)
{
	Use *u, *v;
	Ins *l;
	Tmp *a;

	for (u = t->use; u < &t->use[t->nuse]; u++) {
		if (u->type != UIns)
			return 0;
		l = u->u.ins;
		if (l->op == Oqld)
			return loadsz(l);
		if (l->op == Oqst)
			return storesz(l);
		if (l->op == Oadd && rtype(l->to) == RTmp) {
			a = &fn->tmp[l->to.val];
			for (v = a->use; v < &a->use[a->nuse]; v++)
				if (v->type == UIns && v->u.ins->op == Oqld)
					return loadsz(v->u.ins);
				else if (v->type == UIns && v->u.ins->op == Oqst)
					return storesz(v->u.ins);
		}
	}
	return 0;
}

/* Split a vector slot used only by whole 16-byte chunk accesses (book
 * 29.15: wide vectors run chunk by chunk) into one slot per chunk, so
 * promote() can keep every chunk in a register. Requires use info. */
void
qsplit(Fn *fn)
{
	Blk *b = fn->start;
	Ins *i, *ni, *l, *m;
	Tmp *t;
	Use *u, *v;
	Ref *part;
	int64_t size;
	uint n, nadd, k, j;
	int c, cb, any = 0;

	for (n = 0; n < b->nins; n++) {
		i = &b->ins[n];
		if (!isalloc(i->op) || rtype(i->arg[0]) != RCon)
			continue;
		size = fn->con[i->arg[0].val].bits.i;
		t = &fn->tmp[i->to.val];
		if (t->ndef != 1 || !t->nuse)
			continue;
		cb = qchunk_size(fn, t);
		if (!cb || size <= cb || size % cb || size / cb > 1024)
			continue;
		for (u = t->use; u < &t->use[t->nuse]; u++)
			if (u->type != UIns
			|| qchunk_use(fn, u->u.ins, i->to, size, cb) < 0)
				break;
		if (u < &t->use[t->nuse])
			continue;
		/* one slot per chunk; chunk 0 keeps the alloc */
		k = (uint)(size / cb);
		part = emalloc(k * sizeof *part);
		part[0] = i->to;
		for (j = 1; j < k; j++)
			part[j] = newtmp("qs", i->cls, fn);
		for (u = t->use; u < &t->use[t->nuse]; u++) {
			l = u->u.ins;
			if (l->op != Oadd)
				continue;
			c = qchunk_use(fn, l, i->to, size, cb);
			for (v = fn->tmp[l->to.val].use;
			     v < &fn->tmp[l->to.val].use[fn->tmp[l->to.val].nuse]; v++) {
				m = v->u.ins;
				if (m->op == Oqld)
					m->arg[0] = part[c];
				else
					m->arg[1] = part[c];
			}
			*l = (Ins){.op = Onop};
		}
		i = &b->ins[n];
		i->arg[0] = getcon(cb, fn);
		i->op = Oalloc16;
		i->sigil_ty = NULL;
		fn->tmp[i->to.val].sigil_ty = NULL;
		nadd = k - 1;
		ni = vnew(b->nins + nadd, sizeof *ni, PFn);
		memcpy(ni, b->ins, (n + 1) * sizeof *ni);
		for (j = 1; j < k; j++)
			ni[n + j] = (Ins){ .op = Oalloc16, .cls = i->cls,
				.to = part[j], .arg = {getcon(cb, fn), R} };
		memcpy(ni + n + 1 + nadd, b->ins + n + 1,
			(b->nins - n - 1) * sizeof *ni);
		b->ins = ni;
		b->nins += nadd;
		n += nadd;
		free(part);
		any = 1;
		filluse(fn);
	}
	(void)any;
}

/* A word loaded only to be read as a float (a struct copied by words into a
 * slot that promote() then removed) is loaded as one: `cast (load)` is a
 * move between register files, and the reverse for a float stored as an
 * integer. Requires use info in ssa form; returns the changes made. */
int
castmem(Fn *fn)
{
	Blk *b;
	Ins *i, *d;
	Tmp *t;
	Use *u;
	int n;

	n = 0;
	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (i->op == Oload && KBASE(i->cls) == 0 && rtype(i->to) == RTmp) {
				t = &fn->tmp[i->to.val];
				if (t->ndef != 1 || !t->nuse)
					continue;
				for (u=t->use; u<&t->use[t->nuse]; u++)
					if (u->type != UIns || u->u.ins->op != Ocast
					|| KBASE(u->u.ins->cls) != 1
					|| KWIDE(u->u.ins->cls) != KWIDE(i->cls))
						break;
				if (u < &t->use[t->nuse])
					continue;
				i->cls = i->cls == Kl ? Kd : Ks;
				t->cls = i->cls;
				i->sigil_ty = NULL;
				t->sigil_ty = NULL;
				for (u=t->use; u<&t->use[t->nuse]; u++) {
					u->u.ins->op = Ocopy;
					u->u.ins->sigil_arg_ty[0] = NULL;
				}
				n++;
			} else if ((i->op == Ostorel || i->op == Ostorew)
			&& rtype(i->arg[0]) == RTmp) {
				t = &fn->tmp[i->arg[0].val];
				d = t->def;
				if (t->ndef != 1 || !d || d->op != Ocast
				|| rtype(d->arg[0]) != RTmp
				|| KWIDE(d->cls) != (i->op == Ostorel))
					continue;
				i->op = i->op == Ostorel ? Ostored : Ostores;
				i->arg[0] = d->arg[0];
				i->sigil_arg_ty[0] = NULL;
				n++;
			}
		}
	if (n)
		filluse(fn);
	return n;
}

/* require use, maintains use counts */
void
promote(Fn *fn)
{
	Blk *b;
	Ins *i, *l;
	Tmp *t;
	Use *u, *ue;
	SigilType *slot_ty;
	int s, k, ext;

	/* promote uniform stack slots to temporaries */
	b = fn->start;
	for (i=b->ins; i<&b->ins[b->nins]; i++) {
		if (Oalloc > i->op || i->op > Oalloc1 || rtype(i->arg[0]) != RCon)
			continue;
		/* specific to NAlign == 3 */
		assert(rtype(i->to) == RTmp);
		t = &fn->tmp[i->to.val];
		if (t->ndef != 1)
			goto Skip;
		k = -1;
		s = -1;
		ext = 0;
		slot_ty = NULL;
		for (u=t->use; u<&t->use[t->nuse]; u++) {
			if (u->type != UIns)
				goto Skip;
			l = u->u.ins;
			/* a SIMD slot: qld/qst of one register only (book 29.15) */
			if (l->op == Oqld && (s == -1 || s == loadsz(l))) {
				s = loadsz(l);
				continue;
			}
			if (l->op == Oqst && req(i->to, l->arg[1])
			&& !req(i->to, l->arg[0]) && (s == -1 || s == storesz(l))
			&& (k == -1 || k == Kd)
			&& sigil_is_qreg(l->sigil_ty)
			&& (!slot_ty || sigil_type_equal(slot_ty, l->sigil_ty))) {
				slot_ty = l->sigil_ty;
				s = storesz(l);
				k = Kd;
				continue;
			}
			if (s == 16 || s == 32)
				goto Skip;
			if (isload(l->op))
			if (s == -1 || s == loadsz(l)) {
				s = loadsz(l);
				ext |= l->cls == Kl && s == 4;
				continue;
			}
			if (isstore(l->op))
			if (req(i->to, l->arg[1]) && !req(i->to, l->arg[0]))
			if (s == -1 || s == storesz(l))
			/* stored both as an integer and as a float (a struct copied
			 * by words): a float, the integer accesses cast */
			if (k == -1 || k == optab[l->op].argcls[0][0]
			|| (s >= 4 && KWIDE(k) == KWIDE(optab[l->op].argcls[0][0]))) {
				if (slot_ty && l->sigil_ty
				&& (sigil_type_is_address(slot_ty)
				 || sigil_type_is_address(l->sigil_ty))
				&& !sigil_type_equal(slot_ty, l->sigil_ty))
					goto Skip;
				if (l->sigil_ty)
					slot_ty = l->sigil_ty;
				s = storesz(l);
				if (k == -1 || KBASE(k) == 0)
					k = optab[l->op].argcls[0][0];
				continue;
			}
			goto Skip;
		}
		/* only read, through a chain of copies: `(void)x;` in C, not the
		 * mistake reported below. The value is anything; leave it */
		if (k == -1 && s != -1 && t->viacopy)
			goto Skip;
		/* a word of a float extended to a long: no one instruction */
		if (ext && k == Ks)
			goto Skip;
		/* get rid of the alloc and replace uses */
		/* Promotion changes the alloca result from ptr(T) into the SSA
		 * value T. Update the source-level type before rewriting loads and
		 * stores so their new operands are checked as values, not addresses. */
		if (slot_ty)
			t->sigil_ty = slot_ty;
		*i = (Ins){.op = Onop};
		t->ndef--;
		t->unssa = 1;
		ue = &t->use[t->nuse];
		for (u=t->use; u!=ue; u++) {
			l = u->u.ins;
			if (isstore(l->op) || l->op == Oqst) {
				l->cls = k;
				l->op = isstore(l->op)
					&& KBASE(k) != KBASE(optab[l->op].argcls[0][0])
					? Ocast : Ocopy;
				l->to = l->arg[1];
				l->arg[1] = R;
				l->sigil_arg_ty[0] =
					sigil_type_is_address(slot_ty) ? slot_ty : NULL;
				l->sigil_arg_ty[1] = NULL;
				t->nuse--;
				t->ndef++;
			} else {
				if (k == -1)
					err("slot %%%s is read but never stored to",
						fn->tmp[l->arg[0].val].name);
				/* try to turn loads into copies so we
				 * can eliminate them later */
				switch(l->op) {
				case Oqld:
					l->op = Ocopy;
					l->cls = Kd;
					break;
				case Oloadsw:
				case Oloaduw:
					/* a long read of an integer word: extended */
					if (k == Kl || (k == Kw && l->cls == Kl))
						goto Extend;

					/* fall through */
				case Oload:
					if (KBASE(k) != KBASE(l->cls))
						l->op = Ocast;
					else
						l->op = Ocopy;
					l->sigil_arg_ty[0] =
						sigil_type_is_address(slot_ty) ? slot_ty : NULL;
					l->sigil_arg_ty[1] = NULL;
					break;
				default:
				Extend:
					l->op = Oextsb + (l->op - Oloadsb);
					break;
				}
				/* The load no longer dereferences the alloca: it now reads
				 * the promoted SSA value. Rebase the operand contract from
				 * ptr(T) to T, retaining it only for pointer-valued slots. */
				/* A slot that was stored another type than the load
				 * reads (C copies a struct holding a pointer in i64
				 * chunks) gives a copy that converts: no contract. */
				l->sigil_arg_ty[0] =
					sigil_type_is_address(l->sigil_ty)
					&& slot_ty && sigil_type_equal(slot_ty, l->sigil_ty)
					? l->sigil_ty : NULL;
				l->sigil_arg_ty[1] = NULL;
			}
		}
	Skip:;
	}
	if (debug['M']) {
		fprintf(stderr, "\n> After slot promotion:\n");
		printfn(fn, stderr);
	}
}

/* [a, b) with 0 <= a */
struct Range {
	int a, b;
};

struct Store {
	int ip;
	Ins *i;
};

struct Slot {
	int t;
	int sz;
	bits m;
	bits l;
	Range r;
	Slot *s;
	Store *st;
	int nst;
};

static inline int
rin(Range r, int n)
{
	return r.a <= n && n < r.b;
}

static inline int
rovlap(Range r0, Range r1)
{
	return r0.b && r1.b && r0.a < r1.b && r1.a < r0.b;
}

static void
radd(Range *r, int n)
{
	if (!r->b)
		*r = (Range){n, n+1};
	else if (n < r->a)
		r->a = n;
	else if (n >= r->b)
		r->b = n+1;
}

static int
slot(Slot **ps, int64_t *off, Ref r, Fn *fn, Slot *sl)
{
	Alias a;
	Tmp *t;

	getalias(&a, r, fn);
	if (a.type != ALoc)
		return 0;
	t = &fn->tmp[a.base];
	if (t->visit < 0)
		return 0;
	if (a.offset == AliasAnyOffset || a.offset < 0 || a.offset >= NBit) {
		*off = 0;
		*ps = &sl[t->visit];
		return 2; /* unknown byte: conservatively touch the whole slot */
	}
	*off = a.offset;
	*ps = &sl[t->visit];
	return 1;
}

static void
load(Ref r, bits x, int ip, Fn *fn, Slot *sl)
{
	int64_t off;
	Slot *s;

	int k = slot(&s, &off, r, fn, sl);
	if (k == 2) {
		s->l |= s->m;
		s->l &= s->m;
		if (s->l)
			radd(&s->r, ip);
	} else if (k == 1) {
		s->l |= x << off;
		s->l &= s->m;
		if (s->l)
			radd(&s->r, ip);
	}
}

static void
store(Ref r, bits x, int ip, Ins *i, Fn *fn, Slot *sl)
{
	int64_t off;
	Slot *s;

	int k = slot(&s, &off, r, fn, sl);
	if (k == 2) {
		/* A dynamic store may overwrite any byte.  Do not claim that it
		 * kills a particular earlier store; retain the current live-byte
		 * set and keep the entire access interval in the slot's range. */
		if (s->l)
			radd(&s->r, ip);
	} else if (k == 1) {
		if (s->l) {
			radd(&s->r, ip);
			s->l &= ~(x << off);
		} else {
			vgrow(&s->st, ++s->nst);
			s->st[s->nst-1].ip = ip;
			s->st[s->nst-1].i = i;
		}
	}
}

/* A live address phi is outside the byte-liveness model below.  Find it
 * through every known derived pointer (copy/add), not just direct uses of
 * the alloc temp.  Dead address phis can be unlinked when the slot dies. */
static void
marklivephis(Fn *fn)
{
	Use *u;
	Tmp *t;
	Phi *p;

	for (t=fn->tmp; t<&fn->tmp[fn->ntmp]; t++) {
		if (!astack(t->alias.type)
		|| t->alias.base < Tmp0 || t->alias.base >= fn->ntmp)
			continue;
		for (u=t->use; u<&t->use[t->nuse]; u++)
			if (u->type == UPhi) {
				p = u->u.phi;
				if (fn->tmp[p->to.val].nuse) {
					fn->tmp[t->alias.base].alias.addruse = 1;
					break;
				}
			}
	}
}

static int
scmp(const void *pa, const void *pb)
{
	Slot *a, *b;

	a = (Slot *)pa, b = (Slot *)pb;
	if (a->sz != b->sz)
		return b->sz - a->sz;
	return a->r.a - b->r.a;
}

static void
maxrpo(Blk *hd, Blk *b)
{
	if (hd->loop < (int)b->id)
		hd->loop = b->id;
}

void
coalesce(Fn *fn)
{
	Range r, *br;
	Slot *s, *s0, *sl;
	Blk *b;
	uint kk;
	Ins *i, **bl;
	Use *u;
	Tmp *t, *ts;
	Ref *arg;
	bits x;
	int64_t off0, off1;
	int n, m, ip, sz, nsl, nbl, *stk;
	uint total, freed, fused;

	/* minimize the stack usage
	 * by coalescing slots
	 */
	marklivephis(fn);
	nsl = 0;
	sl = vnew(0, sizeof sl[0], PHeap);
	for (n=Tmp0; n<fn->ntmp; n++) {
		t = &fn->tmp[n];
		t->visit = -1;
		if (t->alias.type == ALoc)
		if (t->alias.slot == &t->alias)
		if (!t->alias.addruse)
		if (t->bid == fn->start->id)
		if (t->alias.u.loc.sz != -1) {
			t->visit = nsl;
			vgrow(&sl, ++nsl);
			s = &sl[nsl-1];
			s->t = n;
			s->sz = t->alias.u.loc.sz;
			s->m = t->alias.u.loc.m;
			s->s = 0;
			s->st = vnew(0, sizeof s->st[0], PHeap);
			s->nst = 0;
		}
	}

	/* one-pass liveness analysis */
	for (b=fn->start; b; b=b->link)
		b->loop = -1;
	loopiter(fn, maxrpo);
	nbl = 0;
	bl = vnew(0, sizeof bl[0], PHeap);
	br = emalloc(fn->nblk * sizeof br[0]);
	ip = INT_MAX - 1;
	for (n=fn->nblk-1; n>=0; n--) {
		b = fn->rpo[n];
		br[n].b = ip--;
		for (s=sl; s<&sl[nsl]; s++) {
			s->l = 0;
			for (kk=0; kk<NSUCC(b); kk++) {
				if (!SUCC(b, kk))
					continue;
				m = SUCC(b, kk)->id;
				if (m > n && rin(s->r, br[m].a)) {
					s->l = s->m;
					radd(&s->r, ip);
				}
			}
		}
		if (b->jmp.type == Jretc)
			load(b->jmp.arg, -1, --ip, fn, sl);
		for (i=&b->ins[b->nins]; i!=b->ins;) {
			--i;
			arg = i->arg;
			if (i->op == Oargc) {
				load(arg[1], -1, --ip, fn, sl);
			}
			if (isload(i->op)) {
				x = BIT(loadsz(i)) - 1;
				load(arg[0], x, --ip, fn, sl);
			}
			if (isstore(i->op)) {
				x = BIT(storesz(i)) - 1;
				store(arg[1], x, ip--, i, fn, sl);
			}
			if (i->op == Oblit0) {
				assert((i+1)->op == Oblit1);
				assert(rtype((i+1)->arg[0]) == RInt);
				sz = abs(rsval((i+1)->arg[0]));
				x = sz >= NBit ? (bits)-1 : BIT(sz) - 1;
				store(arg[1], x, ip--, i, fn, sl);
				load(arg[0], x, ip, fn, sl);
				vgrow(&bl, ++nbl);
				bl[nbl-1] = i;
			}
		}
		for (s=sl; s<&sl[nsl]; s++)
			if (s->l) {
				radd(&s->r, ip);
				if (b->loop != -1) {
					assert(b->loop >= n);
					radd(&s->r, br[b->loop].b - 1);
				}
			}
		br[n].a = ip;
	}
	free(br);

	/* kill dead stores */
	for (s=sl; s<&sl[nsl]; s++)
		for (n=0; n<s->nst; n++)
			if (!rin(s->r, s->st[n].ip)) {
				i = s->st[n].i;
				if (i->op == Oblit0)
					*(i+1) = (Ins){.op = Onop};
				*i = (Ins){.op = Onop};
			}

	/* kill slots with an empty live range */
	total = 0;
	freed = 0;
	stk = vnew(0, sizeof stk[0], PHeap);
	n = 0;
	for (s=s0=sl; s<&sl[nsl]; s++) {
		total += s->sz;
		if (!s->r.b) {
			vfree(s->st);
			vgrow(&stk, ++n);
			stk[n-1] = s->t;
			freed += s->sz;
		} else
			*s0++ = *s;
	}
	nsl = s0-sl;
	if (debug['M']) {
		fputs("\n> Slot coalescing:\n", stderr);
		if (n) {
			fputs("\tkill [", stderr);
			for (m=0; m<n; m++)
				fprintf(stderr, " %%%s",
					fn->tmp[stk[m]].name);
			fputs(" ]\n", stderr);
		}
	}
	while (n--) {
		t = &fn->tmp[stk[n]];
		assert(t->ndef == 1 && t->def);
		i = t->def;
		if (isload(i->op)) {
			i->op = Ocopy;
			i->arg[0] = UNDEF;
			continue;
		}
		*i = (Ins){.op = Onop};
		for (u=t->use; u<&t->use[t->nuse]; u++) {
			if (u->type == UJmp) {
				b = fn->rpo[u->bid];
				assert(isret(b->jmp.type));
				b->jmp.type = Jret0;
				b->jmp.arg = R;
				continue;
			}
			if (u->type == UPhi) {
				Phi **pp, *p = u->u.phi;
				b = fn->rpo[u->bid];
				assert(fn->tmp[p->to.val].nuse == 0);
				for (pp=&b->phi; *pp && *pp != p; pp=&(*pp)->link)
					;
				if (*pp == p)
					*pp = p->link;
				continue;
			}
			assert(u->type == UIns);
			i = u->u.ins;
			if (!req(i->to, R)) {
				assert(rtype(i->to) == RTmp);
				vgrow(&stk, ++n);
				stk[n-1] = i->to.val;
			} else if (isarg(i->op) || i->op == Osysarg) {
				assert(i->op == Oargc || i->op == Osysarg);
				i->arg[1] = CON_Z;  /* crash */
			} else {
				if (i->op == Oblit0)
					*(i+1) = (Ins){.op = Onop};
				*i = (Ins){.op = Onop};
			}
		}
	}
	vfree(stk);

	/* fuse slots by decreasing size */
	qsort(sl, nsl, sizeof *sl, scmp);
	fused = 0;
	for (n=0; n<nsl; n++) {
		s0 = &sl[n];
		if (s0->s)
			continue;
		s0->s = s0;
		r = s0->r;
		for (s=s0+1; s<&sl[nsl]; s++) {
			if (s->s || !s->r.b)
				goto Skip;
			/* Fusing stack slots also aliases their address temporaries.
			 * Equal size/lifetime is insufficient when pointee types differ. */
			if ((sigil_type_is_address(fn->tmp[s0->t].sigil_ty)
			 || sigil_type_is_address(fn->tmp[s->t].sigil_ty))
			 && (!fn->tmp[s0->t].sigil_ty || !fn->tmp[s->t].sigil_ty
			 || !sigil_type_equal(fn->tmp[s0->t].sigil_ty,
				fn->tmp[s->t].sigil_ty)))
				goto Skip;
			if (rovlap(r, s->r))
				/* O(n); can be approximated
				 * by 'goto Skip;' if need be
				 */
				for (m=n; &sl[m]<s; m++)
					if (sl[m].s == s0)
					if (rovlap(sl[m].r, s->r))
						goto Skip;
			radd(&r, s->r.a);
			radd(&r, s->r.b - 1);
			s->s = s0;
			fused += s->sz;
		Skip:;
		}
	}

	/* substitute fused slots */
	for (s=sl; s<&sl[nsl]; s++) {
		t = &fn->tmp[s->t];
		/* the visit link is stale,
		 * reset it before the slot()
		 * calls below
		 */
		t->visit = s-sl;
		assert(t->ndef == 1 && t->def);
		if (s->s == s)
			continue;
		*t->def = (Ins){.op = Onop};
		ts = &fn->tmp[s->s->t];
		assert(t->bid == ts->bid);
		if (t->def < ts->def) {
			/* make sure the slot we
			 * selected has a def that
			 * dominates its new uses
			 */
			*t->def = *ts->def;
			*ts->def = (Ins){.op = Onop};
			ts->def = t->def;
		}
		for (u=t->use; u<&t->use[t->nuse]; u++) {
			if (u->type == UJmp) {
				b = fn->rpo[u->bid];
				b->jmp.arg = TMP(s->s->t);
				continue;
			}
			assert(u->type == UIns);
			arg = u->u.ins->arg;
			for (n=0; n<2; n++)
				if (req(arg[n], TMP(s->t)))
					arg[n] = TMP(s->s->t);
		}
	}

	/* fix newly overlapping blits */
	for (n=0; n<nbl; n++) {
		i = bl[n];
		if (i->op == Oblit0)
		if (slot(&s, &off0, i->arg[0], fn, sl) == 1)
		if (slot(&s0, &off1, i->arg[1], fn, sl) == 1)
		if (s->s == s0->s) {
			if (off0 < off1) {
				sz = rsval((i+1)->arg[0]);
				assert(sz >= 0);
				(i+1)->arg[0] = INT(-sz);
			} else if (off0 == off1) {
				*i = (Ins){.op = Onop};
				*(i+1) = (Ins){.op = Onop};
			}
		}
	}
	vfree(bl);

	if (debug['M']) {
		for (s0=sl; s0<&sl[nsl]; s0++) {
			if (s0->s != s0)
				continue;
			fprintf(stderr, "\tfuse (% 3db) [", s0->sz);
			for (s=s0; s<&sl[nsl]; s++) {
				if (s->s != s0)
					continue;
				fprintf(stderr, " %%%s", fn->tmp[s->t].name);
				if (s->r.b)
					fprintf(stderr, "[%d,%d)",
						s->r.a-ip, s->r.b-ip);
				else
					fputs("{}", stderr);
			}
			fputs(" ]\n", stderr);
		}
		fprintf(stderr, "\tsums %u/%u/%u (killed/fused/total)\n\n",
			freed, fused, total);
		printfn(fn, stderr);
	}

	for (s=sl; s<&sl[nsl]; s++)
		vfree(s->st);
	vfree(sl);
}

/* Lower volatile accesses to ordinary ones. Runs after the last pass that may
 * move, merge or delete memory operations, so the ordinary access keeps its
 * place in the block. Volatile ops must survive until then. */
int
devolatile(Fn *fn)
{
	Blk *b;
	Ins *i;
	int any = 0;

	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (isvstore(i->op)) {
				i->op = Ostoreb + (i->op - Ovstoreb);
				any = 1;
			} else if (isvload(i->op)) {
				i->op = Oloadsb + (i->op - Ovloadsb);
				any = 1;
			}
		}
	return any;
}
