#include "all.h"

static Ref
stripcopy(Ref r, Fn *fn)
{
	Ins *i;
	uint n;

	for (n=0; n<fn->ntmp && rtype(r) == RTmp; n++) {
		i = fn->tmp[r.val].def;
		if (!i || i->op != Ocopy)
			break;
		r = i->arg[0];
	}
	return r;
}

void
getalias(Alias *a, Ref r, Fn *fn)
{
	Con *c;

	switch (rtype(r)) {
	default:
		die("unreachable");
	case RTmp:
		*a = fn->tmp[r.val].alias;
		if (astack(a->type))
			a->type = a->slot->type;
		assert(a->type != ABot);
		break;
	case RCon:
		c = &fn->con[r.val];
		if (c->type == CAddr) {
			a->type = ASym;
			a->u.sym = c->sym;
		} else
			a->type = ACon;
		a->offset = c->bits.i;
		a->slot = 0;
		break;
	}
}

/* the data objects of this module and a lower bound of their sizes
 * (string items count 0), by interned name; 0 for none */
static int64_t *dsz;
static uint32_t ndsz;
static int64_t dcur;

void
datsize_note(Dat *d)
{
	uint32_t id, n;

	switch (d->type) {
	case DStart: dcur = 0; return;
	case DB: dcur += d->isstr ? 0 : 1; return;
	case DH: dcur += 2; return;
	case DW: dcur += 4; return;
	case DL: dcur += 8; return;
	case DO: dcur += 16; return;
	case DZ: dcur += d->u.num; return;
	case DEnd: break;
	}
	if (!d->name || skip("datalias"))
		return;
	id = intern(d->name);
	if (id >= ndsz) {
		n = id + 1024;
		dsz = realloc(dsz, n * sizeof dsz[0]);
		if (!dsz)
			die("out of memory");
		memset(dsz + ndsz, 0, (n - ndsz) * sizeof dsz[0]);
		ndsz = n;
	}
	dsz[id] = dcur;
}

int64_t
datsize(uint32_t id)
{
	return id < ndsz ? dsz[id] : 0;
}

int
alias(Ref p, int op, int sp, Ref q, int sq, int *delta, Fn *fn)
{
	Alias ap, aq;
	int ovlap;

	getalias(&ap, p, fn);
	getalias(&aq, q, fn);
	/* Identical pointer values have a known relative offset even when
	 * both carry a dynamic offset from their allocation base. */
	if (req(p, q) || req(stripcopy(p, fn), stripcopy(q, fn))) {
		*delta = op;
		return (int64_t)op < sq && (int64_t)op + sp > 0
			? MustAlias : NoAlias;
	}
	/* Distinct non-zero alias groups never overlap (see `prov`). */
	if (ap.type == AGrp && aq.type == AGrp && ap.u.grp != aq.u.grp) {
		*delta = 0;
		return NoAlias;
	}
	if (ap.offset == AliasAnyOffset || aq.offset == AliasAnyOffset) {
		*delta = 0;
		if (astack(ap.type) && astack(aq.type)
		&& ap.base != aq.base)
			return NoAlias;
		return MayAlias;
	}
	ap.offset += op;
	/* when delta is meaningful (ovlap == 1),
	 * we do not overflow int because sp and
	 * sq are bounded by 2^28 */
	*delta = ap.offset - aq.offset;
	ovlap = ap.offset < aq.offset + sq && aq.offset < ap.offset + sp;

	if (astack(ap.type) && astack(aq.type)) {
		/* if both are offsets of the same
		 * stack slot, they alias iif they
		 * overlap */
		if (ap.base == aq.base && ovlap)
			return MustAlias;
		return NoAlias;
	}

	if (ap.type == ASym && aq.type == ASym) {
		/* they conservatively alias if the
		 * symbols are different, or they
		 * alias for sure if they overlap */
		if (!symeq(ap.u.sym, aq.u.sym)) {
			/* two objects this module defines never overlap
			 * while each access stays inside its own */
			int64_t zp = datsize(ap.u.sym.id), zq = datsize(aq.u.sym.id);
			if (zp && zq && ap.offset >= 0 && ap.offset + sp <= zp
			&& aq.offset >= 0 && aq.offset + sq <= zq)
				return NoAlias;
			return MayAlias;
		}
		if (ovlap)
			return MustAlias;
		return NoAlias;
	}

	if ((ap.type == ACon && aq.type == ACon)
	|| (ap.type == aq.type && ap.base == aq.base)) {
		assert(ap.type == ACon || ap.type == AUnk || ap.type == AGrp);
		/* if they have the same base, we
		 * can rely on the offsets only */
		if (ovlap)
			return MustAlias;
		return NoAlias;
	}

	/* if one of the two is unknown
	 * there may be aliasing unless
	 * the other is provably local */
	if ((ap.type == AUnk || ap.type == AGrp) && aq.type != ALoc)
		return MayAlias;
	if ((aq.type == AUnk || aq.type == AGrp) && ap.type != ALoc)
		return MayAlias;

	return NoAlias;
}

int
escapes(Ref r, Fn *fn)
{
	Alias *a;

	if (rtype(r) != RTmp)
		return 1;
	a = &fn->tmp[r.val].alias;
	return !astack(a->type) || a->slot->type == AEsc;
}

static void
esc(Ref r, Fn *fn)
{
	Alias *a;

	assert(rtype(r) <= RType);
	if (rtype(r) == RTmp) {
		a = &fn->tmp[r.val].alias;
		if (astack(a->type))
			a->slot->type = AEsc;
	}
}

static void
addruse(Ref r, Fn *fn)
{
	Alias *a;

	if (rtype(r) != RTmp)
		return;
	a = &fn->tmp[r.val].alias;
	if (astack(a->type) && a->base >= Tmp0
	&& a->base < fn->ntmp)
		fn->tmp[a->base].alias.addruse = 1;
}

static void
store(Ref r, int sz, Fn *fn)
{
	Alias *a;
	int64_t off;
	bits m;

	if (rtype(r) == RTmp) {
		a = &fn->tmp[r.val].alias;
		if (a->slot) {
			assert(astack(a->type));
			off = a->offset;
			if (sz >= NBit
			|| (off < 0 || off >= NBit))
				m = -1;
			else
				m = (BIT(sz) - 1) << off;
			a->slot->u.loc.m |= m;
		}
	}
}

/* Resolve only phis whose incoming pointers are all derived from one
 * stack allocation.  Different constant offsets become an unknown offset
 * within that allocation; different allocations remain unknown.  Self
 * references and unresolved back-edge values are intentionally rejected. */
static void
phialias(Phi *p, Fn *fn)
{
	Alias a, merged;
	uint n;
	int first, offdiff;

	first = 1;
	offdiff = 0;
	for (n=0; n<p->narg; n++) {
		if (req(p->arg[n], p->to))
			return;
		if (rtype(p->arg[n]) == RTmp
		&& fn->tmp[p->arg[n].val].alias.type == ABot)
			return;
		getalias(&a, p->arg[n], fn);
		if (!astack(a.type))
			return;
		if (first) {
			merged = a;
			first = 0;
		} else {
			if (a.base != merged.base || a.slot != merged.slot)
				return;
			if (a.offset != merged.offset)
				offdiff = 1;
		}
	}
	if (!first) {
		if (offdiff)
			merged.offset = AliasAnyOffset;
		fn->tmp[p->to.val].alias = merged;
	}
}

void
fillalias(Fn *fn)
{
	uint n;
	int t, sz;
	int64_t x;
	Blk *b;
	Phi *p;
	Ins *i;
	Con *c;
	Alias *a, a0, a1;

	for (t=0; t<fn->ntmp; t++) {
		fn->tmp[t].alias.type = ABot;
		fn->tmp[t].alias.addruse = 0;
	}
	for (n=0; n<fn->nblk; ++n) {
		b = fn->rpo[n];
		for (p=b->phi; p; p=p->link) {
			assert(rtype(p->to) == RTmp);
			a = &fn->tmp[p->to.val].alias;
			assert(a->type == ABot);
			a->type = AUnk;
			a->base = p->to.val;
			a->offset = 0;
			a->slot = 0;
		}
		/* Predecessors earlier in RPO have already had their aliases
		 * assigned.  A simple local merge here is enough for the common
		 * branch-join case and does not need a points-to fixed point. */
		for (p=b->phi; p; p=p->link)
			phialias(p, fn);
		for (i=b->ins; i<&b->ins[b->nins]; ++i) {
			a = 0;
			if (!req(i->to, R)) {
				assert(rtype(i->to) == RTmp);
				a = &fn->tmp[i->to.val].alias;
				assert(a->type == ABot);
				if (Oalloc <= i->op && i->op <= Oalloc1) {
					a->type = ALoc;
					a->slot = a;
					a->u.loc.sz = -1;
					if (rtype(i->arg[0]) == RCon) {
						c = &fn->con[i->arg[0].val];
						x = c->bits.i;
						if (c->type == CBits)
						if (0 <= x && x <= NBit)
							a->u.loc.sz = x;
					}
				} else {
					a->type = AUnk;
					a->slot = 0;
				}
				a->base = i->to.val;
				a->offset = 0;
			}
			if (i->op == Ocopy) {
				assert(a);
				getalias(a, i->arg[0], fn);
			}
			if (i->op == Oprov) {
				assert(a);
				getalias(a, i->arg[0], fn);
				/* a stack pointer is already as precise as it gets */
				if (!astack(a->type) && rtype(i->arg[1]) == RCon
				&& fn->con[i->arg[1].val].type == CBits
				&& fn->con[i->arg[1].val].bits.i > 0
				&& fn->con[i->arg[1].val].bits.i <= INT_MAX) {
					a->type = AGrp;
					a->u.grp = fn->con[i->arg[1].val].bits.i;
					a->slot = 0;
					a->base = i->to.val;
					a->offset = 0;
				}
			}
			if (i->op == Oadd) {
				getalias(&a0, i->arg[0], fn);
				getalias(&a1, i->arg[1], fn);
				if (a0.type == ACon) {
					*a = a1;
					if (a->offset != AliasAnyOffset) {
						if ((a0.offset > 0 && a->offset > INT64_MAX-a0.offset)
						|| (a0.offset < 0 && a->offset < INT64_MIN-a0.offset))
							a->type = AUnk, a->slot = 0;
						else
							a->offset += a0.offset;
					}
				}
				else if (a1.type == ACon) {
					*a = a0;
					if (a->offset != AliasAnyOffset) {
						if ((a1.offset > 0 && a->offset > INT64_MAX-a1.offset)
						|| (a1.offset < 0 && a->offset < INT64_MIN-a1.offset))
							a->type = AUnk, a->slot = 0;
						else
							a->offset += a1.offset;
					}
				}
				else if (a0.type == AGrp && !astack(a1.type) && a1.type != AGrp) {
					*a = a0;
					a->offset = AliasAnyOffset;
				}
				else if (a1.type == AGrp && !astack(a0.type) && a0.type != AGrp) {
					*a = a1;
					a->offset = AliasAnyOffset;
				}
				else if (astack(a0.type) && !astack(a1.type)) {
					*a = a0;
					a->offset = AliasAnyOffset;
				}
				else if (astack(a1.type) && !astack(a0.type)) {
					*a = a1;
					a->offset = AliasAnyOffset;
				}
			}
			if (req(i->to, R) || a->type == AUnk)
			if (i->op != Oblit0) {
				int x, y;
				/* Comparisons consume pointer values but do not make
				 * them escape.  This matters for the frontend's null /
				 * wraparound checks on a stack-backed fat pointer. */
				if (iscmp(i->op, &x, &y)) {
					addruse(i->arg[0], fn);
					addruse(i->arg[1], fn);
					goto NoEscape;
				}
				if (!isload(i->op))
					esc(i->arg[0], fn);
				if (!isstore(i->op))
				if (i->op != Oargc)
					esc(i->arg[1], fn);
			}
		NoEscape:
			if (i->op == Oblit0) {
				++i;
				assert(i->op == Oblit1);
				assert(rtype(i->arg[0]) == RInt);
				sz = abs(rsval(i->arg[0]));
				store((i-1)->arg[1], sz, fn);
			}
			if (isstore(i->op))
				store(i->arg[1], storesz(i), fn);
		}
		if (b->jmp.type != Jretc)
			esc(b->jmp.arg, fn);
	}
	for (b=fn->start; b; b=b->link)
		for (p=b->phi; p; p=p->link)
			if (!astack(fn->tmp[p->to.val].alias.type))
				for (n=0; n<p->narg; n++)
					esc(p->arg[n], fn);
}

/* Tags have done their job once the memory passes are finished: turn
 * every `prov` into a plain copy so later passes and the backends never
 * see it. */
void
lowerprov(Fn *fn)
{
	Blk *b;
	Ins *i;

	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (i->op == Oprov) {
				i->op = Ocopy;
				i->arg[1] = R;
			}
}
