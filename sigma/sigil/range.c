#include "all.h"
#include "sigil.h"

/* Value-range analysis (-O2).
 *
 * Every integer temporary gets an unsigned interval [lo, hi] in its own
 * class's domain (32 bits for Kw, 64 for Kl).  Intervals flow through
 * arithmetic, masks, shifts, extensions, unsigned loads and phis, and are
 * narrowed inside blocks dominated by a conditional edge (the true/false
 * edge of a `jnz` on an integer compare fixes bounds on the compared
 * temporaries for everything the edge's target dominates).
 *
 * Next to the interval, every value carries tz: a count of low bits known
 * to be zero (it is a multiple of 2^tz).  A narrowed interval is rounded to
 * that alignment, so `i < 1024` for an i stepping by 8 from 0 gives
 * i <= 1016, which proves the check of an 8-lane access at i.
 *
 * The checked arithmetic that sigma emits (add/sub/mul overflow tests)
 * is plain compare-and-branch IL, so once intervals show a test can never
 * fire, the compare is replaced by a constant and gvn's jnz folding
 * deletes the trap.  Only provable facts are used: the fixpoint is reached
 * ascending with widening and then refined by a few descending sweeps, and
 * if the ascent does not converge no rewrite is done.
 *
 * requires rpo pred ssa use dom
 */

typedef struct {
	uint64_t lo, hi;
	char set;    /* 0: bottom (no value seen yet) */
	char nowrap; /* add whose operand sum fits the class: r >= each arg */
	char tz;     /* low bits known zero (0 .. the class width) */
} Rng;

static Rng *rng;
/* ascending sweeps after the first skip an instruction none of whose
 * inputs changed: chg (this sweep) and pchg (the last one), per temp;
 * factop: the temps the fact compares read (a change there may narrow
 * every fact-narrowed operand) */
static uchar *chg, *pchg, *factop;
/* per block: the nearest dominator (itself included) entered by one edge
 * of a jnz, which is where a branch fact holds, and the roots of the
 * temps its compare reads (-1u when none) */
static Blk **factup;
static uint (*factroot)[2];
static uint nfact;
/* per temp: 1 when it is the root a fact block's compare reads (only
 * those temps can be narrowed, so viewval skips the walk for the rest) */
static uchar *factany;

/* per temp: its root (root()), cached for the analysis; per root: the
 * fact blocks whose compare reads it (factlist[factoff[t] ..
 * factoff[t+1]]); per block: its dominator tree interval, so that a
 * fact's dominance is one test */
static uint *rootc;
static uint *factoff;
static Blk **factlist;
static uint *dpre, *dpost;

static uint root(Fn *, uint);
static uint rootcalc(Fn *, uint);

static void
factinit(Fn *fn)
{
	Blk *c, *p;
	Ins *d;
	uint n, k;
	int x, y;

	nfact = fn->nblk;
	rootc = 0;
	{
		uint *rc = emalloc(fn->ntmp * sizeof rc[0]);
		for (n=0; n<fn->ntmp; n++)
			rc[n] = n < Tmp0 ? n : rootcalc(fn, n);
		rootc = rc;
	}
	factup = emalloc(nfact * sizeof factup[0]);
	factroot = emalloc(nfact * sizeof factroot[0]);
	factany = emalloc(fn->ntmp);
	memset(factany, 0, fn->ntmp);
	factop = emalloc(fn->ntmp);
	chg = emalloc(fn->ntmp);
	pchg = emalloc(fn->ntmp);
	for (n=0; n<fn->nblk; n++) {
		c = fn->rpo[n];
		factroot[c->id][0] = factroot[c->id][1] = -1u;
		p = c->npred == 1 ? c->pred[0] : NULL;
		if (p && p->jmp.type == Jjnz && p->s1 != p->s2
		&& (c == p->s1 || c == p->s2)) {
			factup[c->id] = c;
			if (rtype(p->jmp.arg) == RTmp
			&& (d = fn->tmp[p->jmp.arg.val].def) && iscmp(d->op, &x, &y))
				for (k=0; k<2; k++)
					if (rtype(d->arg[k]) == RTmp) {
						factany[factroot[c->id][k] = root(fn, d->arg[k].val)] = 1;
						factop[d->arg[k].val] = 1;
					}
		} else
			factup[c->id] = c->idom && c->idom != c ? factup[c->idom->id] : NULL;
	}
	/* the fact blocks of every root, in rpo (dominators first) */
	factoff = emalloc((fn->ntmp + 1) * sizeof factoff[0]);
	for (n=0; n<fn->nblk; n++) {
		c = fn->rpo[n];
		if (factup[c->id] != c)
			continue;
		for (k=0; k<2; k++)
			if (factroot[c->id][k] != -1u
			&& (k == 0 || factroot[c->id][1] != factroot[c->id][0]))
				factoff[factroot[c->id][k] + 1]++;
	}
	for (n=0; n<fn->ntmp; n++)
		factoff[n + 1] += factoff[n];
	factlist = emalloc((factoff[fn->ntmp] + 1) * sizeof factlist[0]);
	{
		uint *at = emalloc(fn->ntmp * sizeof at[0]);
		for (n=0; n<fn->nblk; n++) {
			c = fn->rpo[n];
			if (factup[c->id] != c)
				continue;
			for (k=0; k<2; k++)
				if (factroot[c->id][k] != -1u
				&& (k == 0 || factroot[c->id][1] != factroot[c->id][0])) {
					uint r = factroot[c->id][k];
					factlist[factoff[r] + at[r]++] = c;
				}
		}
		free(at);
	}
	/* dominator tree intervals: an iterative walk (b->dom: first child,
	 * b->dlink: next sibling) */
	dpre = emalloc(nfact * sizeof dpre[0]);
	dpost = emalloc(nfact * sizeof dpost[0]);
	{
		Blk **st = emalloc((nfact + 1) * sizeof st[0]);
		uint sp = 0, clock = 0;
		st[sp++] = fn->start;
		dpre[fn->start->id] = clock++;
		while (sp) {
			Blk *top = st[sp - 1], *ch;
			/* the next child not entered yet: children are entered in
			 * dlink order, so the one after the last entered */
			ch = top->dom;
			while (ch && dpre[ch->id] && ch != fn->start)
				ch = ch->dlink;
			if (ch && sp <= nfact) {
				dpre[ch->id] = clock++;
				st[sp++] = ch;
			} else {
				dpost[top->id] = clock++;
				sp--;
			}
		}
		free(st);
	}
}

/* does a dominate b (a == b included)? */
static int
fdom(Blk *a, Blk *b)
{
	return dpre[a->id] <= dpre[b->id] && dpost[b->id] <= dpost[a->id];
}

static uint64_t
dmax(int cls)
{
	return cls == Kw ? 0xffffffffull : ~0ull;
}

static uint64_t
dsign(int cls)
{
	return cls == Kw ? 0x80000000ull : 1ull << 63;
}

static Rng
top(int cls)
{
	return (Rng){0, dmax(cls), 1, 0, 0};
}

static int
ctz64(uint64_t v)
{
	return v ? __builtin_ctzll(v) : 64;
}

static Rng
exact(uint64_t v)
{
	return (Rng){v, v, 1, 0, ctz64(v)};
}

/* round r's bounds inward to its alignment */
static void
align(Rng *r)
{
	uint64_t a;

	if (r->tz <= 0 || r->tz >= 64 || !r->set)
		return;
	a = (1ull << r->tz) - 1;
	r->hi &= ~a;
	if (r->lo & a) {
		if ((r->lo | a) == ~0ull) {
			r->lo = 1;
			r->hi = 0; /* contradictory: no aligned value fits */
			return;
		}
		r->lo = (r->lo | a) + 1;
	}
}

static int
isint(int cls)
{
	return cls == Kw || cls == Kl;
}

static uint64_t
pow2m1(uint64_t x)
{
	x |= x >> 1;
	x |= x >> 2;
	x |= x >> 4;
	x |= x >> 8;
	x |= x >> 16;
	x |= x >> 32;
	return x;
}

/* intersect r with [lo, hi] */
static void
meet(Rng *r, uint64_t lo, uint64_t hi)
{
	if (lo > r->lo)
		r->lo = lo;
	if (hi < r->hi)
		r->hi = hi;
}

static Rng baseval(Fn *, Ref, int);

/* temp x's interval r (in x's own class) read as class cls: an l value
 * read as w is its low 32 bits, exact only when it fits them; a w value
 * read as l has undefined upper bits */
static Rng
fitcls(Fn *fn, Ref x, Rng r, int cls)
{
	int xc;

	if (rtype(x) != RTmp || !r.set)
		return r;
	xc = fn->tmp[x.val].cls;
	if (xc == cls || !isint(xc))
		return r;
	if (xc == Kl && cls == Kw && r.hi <= 0xffffffffull) {
		r.nowrap = 0;
		return r;
	}
	return top(cls);
}

/* the temp a chain of plain copies starts from */
static uint
root(Fn *fn, uint t)
{
	if (rootc && t < fn->ntmp)
		return rootc[t];
	return rootcalc(fn, t);
}

static uint
rootcalc(Fn *fn, uint t)
{
	Ins *d;
	int n;

	for (n=0; n<16; n++) {
		d = fn->tmp[t].def;
		if (!d || d->op != Ocopy || rtype(d->arg[0]) != RTmp)
			break;
		/* a copy across classes truncates or leaves upper bits
		 * undefined: a fact about one is not a fact about the other */
		if (fn->tmp[d->arg[0].val].cls != fn->tmp[t].cls)
			break;
		t = d->arg[0].val;
	}
	return t;
}

/* apply the fact "cond is `sense`" (cond = compare temp) to temp t */
static void
edgefact(Fn *fn, Rng *r, int t, Ref cond, int sense)
{
	Ins *d;
	Rng a0, a1, *ot;
	int k, c, mine, strict, lt, signedcmp;
	uint64_t sg;
	Ref ra, rb;

	if (rtype(cond) != RTmp)
		return;
	d = fn->tmp[cond.val].def;
	if (!d || !iscmp(d->op, &k, &c) || !isint(k))
		return;
	/* a w compare of an l temp sees only its low 32 bits: what it
	 * proves bounds those bits, not the temp (2^32 + 3 <u 5 in w) */
	if (fn->tmp[t].cls != k)
		return;
	ra = d->arg[0];
	rb = d->arg[1];
	mine = -1;
	if (rtype(ra) == RTmp && root(fn, ra.val) == (uint)t)
		mine = 0;
	else if (rtype(rb) == RTmp && root(fn, rb.val) == (uint)t)
		mine = 1;
	if (mine < 0)
		return;
	a0 = baseval(fn, ra, k);
	a1 = baseval(fn, rb, k);
	if (!a0.set || !a1.set)
		return;
	ot = mine ? &a0 : &a1;
	sg = dsign(k);
	if (c == Cieq || c == Cine) {
		if ((c == Cieq) == (sense != 0))
			meet(r, ot->lo, ot->hi);
		return;
	}
	/* signed compares are the unsigned ones when both sides are known
	 * non-negative; otherwise only a lower bound against a non-negative
	 * value survives (x >= y >= 0 puts x in [y, 2^(n-1)-1]) */
	signedcmp = 0;
	if (c == Cisge || c == Cisgt || c == Cisle || c == Cislt) {
		signedcmp = a0.hi >= sg || a1.hi >= sg;
		c += Ciuge - Cisge;
	}
	/* normalise to "x < y" / "x <= y" over (arg0, arg1) */
	switch (c) {
	case Ciult: strict = 1; lt = 1; break; /* a0 < a1 */
	case Ciule: strict = 0; lt = 1; break; /* a0 <= a1 */
	case Ciugt: strict = 1; lt = 0; break; /* a1 < a0 */
	case Ciuge: strict = 0; lt = 0; break; /* a1 <= a0 */
	default: return;
	}
	if (!sense) {
		/* !(x < y) == y <= x ;  !(x <= y) == y < x */
		strict = !strict;
		lt = !lt;
	}
	/* now: lt ? (a0 REL a1) : (a1 REL a0), REL strict or not.
	 * `mine` is the smaller side when (lt && mine==0) or (!lt && mine==1) */
	if (signedcmp) {
		/* only "me >(=) other" with other non-negative is sound */
		if ((lt != 0) == (mine == 0) || ot->hi >= sg)
			return;
		if (strict) {
			if (ot->lo >= sg - 1)
				return;
			meet(r, ot->lo + 1, sg - 1);
		} else
			meet(r, ot->lo, sg - 1);
		return;
	}
	if ((lt != 0) == (mine == 0)) {
		/* me REL other: me <(=) other */
		if (strict) {
			if (ot->hi == 0)
				return;
			meet(r, 0, ot->hi - 1);
		} else
			meet(r, 0, ot->hi);
	} else {
		/* other REL me: me >(=) other */
		if (strict) {
			if (ot->lo == ~0ull)
				return;
			meet(r, ot->lo + 1, ~0ull);
		} else
			meet(r, ot->lo, ~0ull);
	}
}

/* the interval of ref x as seen from block b: the temp's own interval
 * narrowed by every dominating single-predecessor jnz edge */
static Rng
viewval(Fn *fn, Blk *b, Ref x, int cls)
{
	Rng r;
	Blk *c, *p;
	uint t;

	if (rtype(x) == RCon) {
		Con *cn = &fn->con[x.val];
		if (cn->type != CBits)
			return top(cls);
		r = exact(cls == Kw ? (uint32_t)cn->bits.i : (uint64_t)cn->bits.i);
		return r;
	}
	if (rtype(x) != RTmp)
		return top(cls);
	r = rng[x.val];
	if (!r.set)
		return r;
	t = root(fn, x.val);
	if (!factany[t])
		goto nofact;
	/* only the dominating blocks that bring a fact, and of those only
	 * the ones whose compare names t (factinit) */
	/* at most 24 fact blocks up: a fact only narrows, so stopping early
	 * stays sound, and a long chain of guarded calls made this walk
	 * quadratic in the function's size */
	uint fi, used = 0;
	for (fi = factoff[t]; fi < factoff[t + 1] && used < 24; fi++) {
		c = factlist[fi];
		if (!fdom(c, b))
			continue;
		used++;
		p = c->pred[0];
		/* the fold phase turns jnz into jmp as it goes */
		if (c->npred != 1 || p->jmp.type != Jjnz || p->s1 == p->s2
		|| (c != p->s1 && c != p->s2))
			continue;
		edgefact(fn, &r, t, p->jmp.arg, c == p->s1);
	}
nofact:
	align(&r);
	if (r.lo > r.hi) {
		/* contradictory facts: the block is dead; keep a sound value */
		r = top(cls);
	}
	return fitcls(fn, x, r, cls);
}

/* interval of a phi input on its incoming CFG edge.  Unlike a block's
 * ordinary view, this edge can be critical: the predecessor may have
 * multiple successors and the phi block multiple predecessors.  The
 * branch fact is nevertheless valid for this one incoming value. */
static Rng
edgeval(Fn *fn, Blk *p, Blk *to, Ref x, int cls)
{
	Rng r;
	uint t;

	r = viewval(fn, p, x, cls);
	if (!r.set || rtype(x) != RTmp || p->jmp.type != Jjnz)
		return r;
	/* r is in cls; the edge's facts are in x's own class */
	if (fn->tmp[x.val].cls != cls)
		return r;
	if (p->s1 == p->s2 || (to != p->s1 && to != p->s2))
		return r;
	t = root(fn, x.val);
	edgefact(fn, &r, t, p->jmp.arg, to == p->s1);
	align(&r);
	if (r.lo > r.hi)
		return top(cls);
	return r;
}

/* operand interval without edge narrowing (used to decide when a fact
 * applies) */
static Rng
baseval(Fn *fn, Ref x, int cls)
{
	Con *cn;

	if (rtype(x) == RCon) {
		cn = &fn->con[x.val];
		if (cn->type != CBits)
			return top(cls);
		return exact(cls == Kw ? (uint32_t)cn->bits.i : (uint64_t)cn->bits.i);
	}
	if (rtype(x) == RTmp)
		return fitcls(fn, x, rng[x.val], cls);
	return top(cls);
}

/* decide the unsigned relation a < b (strict) / a <= b over intervals:
 * 1 true, 0 false, -1 unknown */
static int
decide(Rng a, Rng b, int strict)
{
	if (strict) {
		if (a.hi < b.lo)
			return 1;
		if (a.lo >= b.hi)
			return 0;
	} else {
		if (a.hi <= b.lo)
			return 1;
		if (a.lo > b.hi)
			return 0;
	}
	return -1;
}

static Rng
join(Rng a, Rng b)
{
	if (!a.set)
		return b;
	if (!b.set)
		return a;
	if (b.lo < a.lo)
		a.lo = b.lo;
	if (b.hi > a.hi)
		a.hi = b.hi;
	if (b.tz < a.tz)
		a.tz = b.tz;
	a.nowrap = 0;
	return a;
}

/* ascending-phase update: join with the old value; a growing upper bound
 * jumps to the next threshold (a constant of the function, the signed
 * maximum, or the top of the domain), so loops over masked or bounded
 * values converge on the bound the program itself states */
static uint64_t *thr;
static uint nthr;

static int
u64cmp(const void *a, const void *b)
{
	uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;

	return x < y ? -1 : x > y;
}

static uint64_t
nextthr(uint64_t h, int cls)
{
	uint lo, hi, mid;

	lo = 0;
	hi = nthr;
	while (lo < hi) {
		mid = (lo + hi) / 2;
		if (thr[mid] < h)
			lo = mid + 1;
		else
			hi = mid;
	}
	if (lo == nthr || thr[lo] > dmax(cls))
		return dmax(cls);
	return thr[lo];
}

/* past NStep sweeps a bound that still grows no longer stops at each
 * constant on its way (a function with many never got to the end, and lost
 * the whole analysis): it goes to the signed maximum, then to the top */
enum { NStep = 5, MaxSweep = 16 };
static int leap;

static Rng
widen(Rng old, Rng nw, int cls)
{
	nw = join(old, nw);
	if (nw.hi > old.hi)
		nw.hi = !leap ? nextthr(nw.hi, cls)
			: nw.hi < dsign(cls) ? dsign(cls) - 1 : dmax(cls);
	if (nw.lo < old.lo)
		nw.lo = 0;
	return nw;
}

static Rng evalrng(Fn *, Blk *, Ins *);

/* the low zero bits of a value of class cls: the operands' bits survive
 * add, sub and mul modulo 2^n whether or not the interval wraps */
static int
optz(Fn *fn, Blk *b, Ins *i, int cls)
{
	Rng x, y;
	int n, w;

	w = cls == Kw ? 32 : 64;
	switch (i->op) {
	case Ocopy:
	case Oadd:
	case Osub:
	case Omul:
	case Oand:
	case Oshl:
		break;
	default:
		return 0;
	}
	if (i->op == Ocopy && rtype(i->arg[0]) == RTmp
	&& fn->tmp[i->arg[0].val].cls != cls)
		return 0;
	x = viewval(fn, b, i->arg[0], cls);
	if (!x.set)
		return 0;
	if (i->op == Ocopy)
		n = x.tz;
	else {
		y = viewval(fn, b, i->arg[1], cls);
		if (!y.set)
			return 0;
		switch (i->op) {
		case Oadd:
		case Osub: n = x.tz < y.tz ? x.tz : y.tz; break;
		case Omul: n = x.tz + y.tz; break;
		case Oand: n = x.tz > y.tz ? x.tz : y.tz; break;
		default:   /* shl */
			if (y.lo != y.hi)
				return 0;
			n = x.tz + (int)(y.lo & (w - 1));
		}
	}
	return n < w ? n : w;
}

static Rng
evalins(Fn *fn, Blk *b, Ins *i)
{
	Rng r;
	int n;

	r = evalrng(fn, b, i);
	if (r.set && isint(i->cls) && !iscmp(i->op, &n, &n)) {
		n = optz(fn, b, i, i->cls);
		if (r.lo == r.hi)
			n = ctz64(r.lo) > n ? ctz64(r.lo) : n;
		r.tz = n;
		align(&r);
		if (r.lo > r.hi)
			r = top(i->cls);
	}
	return r;
}

static Rng
evalrng(Fn *fn, Blk *b, Ins *i)
{
	Rng x, y;
	Rng bot = {0, 0, 0, 0, 0};
	int cls, k, c, n, dec;
	uint64_t m, v, lo, hi;
	unsigned __int128 w;
	Ins *d;

	cls = i->cls;
	if (!isint(cls))
		return bot;
	m = dmax(cls);

	if (iscmp(i->op, &k, &c)) {
		if (!isint(k))
			return (Rng){0, 1, 1, 0, 0};
		x = viewval(fn, b, i->arg[0], k);
		y = viewval(fn, b, i->arg[1], k);
		if (!x.set || !y.set)
			return bot;
		dec = -1;
		switch (c) {
		case Cieq:
		case Cine:
			if (x.hi < y.lo || y.hi < x.lo)
				dec = 0;
			else if (x.lo == x.hi && y.lo == y.hi && x.lo == y.lo)
				dec = 1;
			if (c == Cine && dec >= 0)
				dec ^= 1;
			break;
		default:
			if (c == Cisge || c == Cisgt || c == Cisle || c == Cislt) {
				if (x.hi >= dsign(k) || y.hi >= dsign(k))
					break;
				c += Ciuge - Cisge;
			}
			switch (c) {
			case Ciult: dec = decide(x, y, 1); break;
			case Ciule: dec = decide(x, y, 0); break;
			case Ciugt: dec = decide(y, x, 1); break;
			case Ciuge: dec = decide(y, x, 0); break;
			}
		}
		/* r = a + x (no wrap) is never below a: the unsigned add check */
		if (dec < 0 && c == Ciult && rtype(i->arg[0]) == RTmp) {
			d = fn->tmp[i->arg[0].val].def;
			if (d && d->op == Oadd && rng[i->arg[0].val].nowrap
			&& (req(d->arg[0], i->arg[1]) || req(d->arg[1], i->arg[1])))
				dec = 0;
		}
		if (dec >= 0)
			return exact(dec);
		return (Rng){0, 1, 1, 0, 0};
	}

	if (isload(i->op)) {
		switch (i->op) {
		case Oloadub: return (Rng){0, 0xff, 1, 0, 0};
		case Oloaduh: return (Rng){0, 0xffff, 1, 0, 0};
		case Oloaduw: return (Rng){0, 0xffffffffull, 1, 0, 0};
		}
		return top(cls);
	}

	if (isext(i->op)) {
		static const int ebits[] = {8, 8, 16, 16, 32, 32};
		n = ebits[i->op - Oextsb];
		/* only the operand's low n bits matter: read it in its own
		 * class (a w temp's interval covers its low 32 bits) */
		x = viewval(fn, b, i->arg[0],
			rtype(i->arg[0]) == RTmp ? fn->tmp[i->arg[0].val].cls : Kl);
		if (!x.set)
			return bot;
		v = (i->op - Oextsb) & 1; /* odd: unsigned */
		if (x.hi < (v ? 1ull << n : 1ull << (n - 1)))
			return (Rng){x.lo, x.hi, 1, 0, 0};
		if (v)
			return (Rng){0, (1ull << n) - 1, 1, 0, 0};
		return top(cls);
	}

	switch (i->op) {
	case Ocopy:
		/* a copy across classes truncates (w from l) or leaves the
		 * upper half undefined (l from w) */
		if (rtype(i->arg[0]) == RTmp && fn->tmp[i->arg[0].val].cls != cls)
			return top(cls);
		x = viewval(fn, b, i->arg[0], cls);
		x.nowrap = 0;
		return x;
	case Oadd:
	case Osub:
	case Omul:
	case Oumulh:
	case Osmulh:
	case Osar:
	case Oand:
	case Oor:
	case Oxor:
	case Oshr:
	case Oshl:
	case Oudiv:
	case Ourem:
		break;
	default:
		return top(cls);
	}
	x = viewval(fn, b, i->arg[0], cls);
	y = viewval(fn, b, i->arg[1], cls);
	if (!x.set || !y.set)
		return bot;
	switch (i->op) {
	case Oadd:
		w = (unsigned __int128)x.hi + y.hi;
		if (w > m)
			return top(cls);
		return (Rng){x.lo + y.lo, (uint64_t)w, 1, 1, 0};
	case Osub:
		if (x.lo < y.hi)
			return top(cls);
		return (Rng){x.lo - y.hi, x.hi - y.lo, 1, 0, 0};
	case Omul:
		w = (unsigned __int128)x.hi * y.hi;
		if (w > m)
			return top(cls);
		return (Rng){x.lo * y.lo, (uint64_t)w, 1, 0, 0};
	case Osmulh:
		/* high half of a signed product of non-negative values */
		if (cls != Kl || x.hi >= dsign(cls) || y.hi >= dsign(cls))
			return top(cls);
		lo = (uint64_t)(((unsigned __int128)x.lo * y.lo) >> 64);
		hi = (uint64_t)(((unsigned __int128)x.hi * y.hi) >> 64);
		return (Rng){lo, hi, 1, 0, 0};
	case Osar:
		/* arithmetic shift of a non-negative value */
		if (x.hi >= dsign(cls) || y.lo != y.hi)
			return top(cls);
		n = y.lo & (cls == Kw ? 31 : 63);
		return (Rng){x.lo >> n, x.hi >> n, 1, 0, 0};
	case Oumulh:
		if (cls != Kl)
			return top(cls);
		lo = (uint64_t)(((unsigned __int128)x.lo * y.lo) >> 64);
		hi = (uint64_t)(((unsigned __int128)x.hi * y.hi) >> 64);
		return (Rng){lo, hi, 1, 0, 0};
	case Oand:
		return (Rng){0, x.hi < y.hi ? x.hi : y.hi, 1, 0, 0};
	case Oor:
	case Oxor:
		return (Rng){0, pow2m1(x.hi | y.hi), 1, 0, 0};
	case Oshr:
		if (y.lo != y.hi)
			return (Rng){0, x.hi, 1, 0, 0};
		n = y.lo & (cls == Kw ? 31 : 63);
		return (Rng){x.lo >> n, x.hi >> n, 1, 0, 0};
	case Oshl:
		if (y.lo != y.hi)
			return top(cls);
		n = y.lo & (cls == Kw ? 31 : 63);
		if (x.hi > (m >> n))
			return top(cls);
		return (Rng){x.lo << n, x.hi << n, 1, 0, 0};
	case Oudiv:
		if (y.lo != y.hi || y.lo == 0)
			return top(cls);
		return (Rng){x.lo / y.lo, x.hi / y.lo, 1, 0, 0};
	case Ourem:
		if (y.lo != y.hi || y.lo == 0)
			return top(cls);
		return (Rng){0, x.hi < y.lo - 1 ? x.hi : y.lo - 1, 1, 0, 0};
	}
	return top(cls);
}

/* one sweep over the function in rpo; mode 0: ascending (join with the
 * old value, widen on growth), mode 1: descending (plain recompute).
 * returns whether anything changed */
/* must i be evaluated again? (all: every instruction; fd: a fact
 * compare's operand changed) */
static int
rneed(Fn *fn, Ins *i, int fd)
{
	int k;
	uint t;

	for (k=0; k<2; k++) {
		if (rtype(i->arg[k]) != RTmp)
			continue;
		t = i->arg[k].val;
		if (chg[t] || pchg[t])
			return 1;
		if (fd && factany[root(fn, t)])
			return 1;
	}
	return 0;
}

static int
sweep(Fn *fn, int mode, int all)
{
	Blk *b, *p;
	Phi *ph;
	Ins *i;
	Rng nw, old, a;
	uint n, k, t;
	int ch, cls, fd;

	ch = 0;
	/* chg becomes pchg; a changed fact operand dirties the facts */
	{
		uchar *x = pchg;
		pchg = chg;
		chg = x;
		memset(chg, 0, fn->ntmp);
	}
	fd = 0;
	for (t=Tmp0; t<fn->ntmp && !all; t++)
		if (pchg[t] && factop[t]) {
			fd = 1;
			break;
		}
	for (n=0; n<fn->nblk; n++) {
		b = fn->rpo[n];
		for (ph=b->phi; ph; ph=ph->link) {
			cls = ph->cls;
			if (!isint(cls))
				continue;
			nw = (Rng){0, 0, 0, 0, 0};
			for (k=0; k<ph->narg; k++) {
				p = ph->blk[k];
				a = edgeval(fn, p, b, ph->arg[k], cls);
				nw = join(nw, a);
			}
			nw.nowrap = 0;
			old = rng[ph->to.val];
			if (!nw.set)
				continue;
			if (mode == 0 && old.set)
				nw = widen(old, nw, cls);
			if (old.set != nw.set || old.lo != nw.lo || old.hi != nw.hi
			|| old.tz != nw.tz) {
				rng[ph->to.val] = nw;
				chg[ph->to.val] = 1;
				ch = 1;
			}
		}
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (rtype(i->to) != RTmp || !isint(i->cls))
				continue;
			if (!all && !rneed(fn, i, fd))
				continue;
			nw = evalins(fn, b, i);
			old = rng[i->to.val];
			if (!nw.set)
				continue;
			if (mode == 0 && old.set)
				nw = widen(old, nw, i->cls);
			if (old.set != nw.set || old.lo != nw.lo || old.hi != nw.hi
			|| old.nowrap != nw.nowrap || old.tz != nw.tz) {
				rng[i->to.val] = nw;
				chg[i->to.val] = 1;
				ch = 1;
			}
		}
	}
	return ch;
}

/* (x % 2^k) == 0 and != 0 only need the low bits: when a signed remainder
 * by a power of two feeds nothing but such a test, make it a mask */
void
remtests(Fn *fn)
{
	Blk *b;
	Ins *i, *d;
	int64_t v, z;
	int k, c;

	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (!iscmp(i->op, &k, &c) || !isint(k)
			|| (c != Cieq && c != Cine))
				continue;
			if (!isconbits(fn, i->arg[1], &z) || z != 0
			|| rtype(i->arg[0]) != RTmp)
				continue;
			if (fn->tmp[i->arg[0].val].nuse != 1)
				continue;
			d = fn->tmp[i->arg[0].val].def;
			if (!d || d->op != Orem || !isint(d->cls)
			|| !isconbits(fn, d->arg[1], &v)
			|| v < 2 || (v & (v - 1)) != 0)
				continue;
			d->op = Oand;
			d->arg[1] = getcon(v - 1, fn);
		}
}

static void
rangefini(void)
{
	free(thr);
	free(rng);
	free(factup);
	free(factroot);
	free(factany);
	free(factop);
	free(chg);
	free(pchg);
	factop = chg = pchg = 0;
	free(rootc);
	free(factoff);
	free(factlist);
	free(dpre);
	free(dpost);
	rootc = 0;
	factoff = 0;
	factlist = 0;
	dpre = dpost = 0;
	factup = 0;
	factroot = 0;
	factany = 0;
	thr = 0;
	rng = 0;
	nthr = 0;
}

/* Set up the interval solution shared by ranges() and rangejmp(). */
static int
rangeinit(Fn *fn)
{
	int s, t;

	if (fn->ntmp <= Tmp0)
		return 0;
	if (debug['R'] && debug['V'])
		printfn(fn, stderr);
	thr = emalloc((fn->ncon + 2) * sizeof thr[0]);
	nthr = 0;
	for (t=0; t<fn->ncon; t++)
		if (fn->con[t].type == CBits)
			thr[nthr++] = (uint64_t)fn->con[t].bits.i;
	thr[nthr++] = (1ull << 63) - 1;
	thr[nthr++] = ~0ull;
	qsort(thr, nthr, sizeof thr[0], u64cmp);
	rng = emalloc(fn->ntmp * sizeof rng[0]);
	memset(rng, 0, fn->ntmp * sizeof rng[0]);
	factinit(fn);
	/* ascending phase with widening; widening is two-level, so this
	 * converges quickly or not at all: on std most functions take 1-2
	 * sweeps, and those that ran to the old 40 never converged */
	memset(chg, 0, fn->ntmp);
	for (s=0; s<MaxSweep; s++) {
		leap = s >= NStep && !skip("leap");
		if (!sweep(fn, 0, s == 0))
			break;
	}
	if (s == MaxSweep) {
		rangefini();
		return 0;
	}
	/* one narrowing sweep (it only tightens: fewer is less precise, never
	 * unsound); the x509 module came out byte-identical with three */
	sweep(fn, 1, 1);

	if (debug['R'] && debug['V'])
		for (t=Tmp0; t<fn->ntmp; t++)
			if (rng[t].set)
				fprintf(stderr, "  %%%s [%llu, %llu]%s\n", fn->tmp[t].name,
					(unsigned long long)rng[t].lo, (unsigned long long)rng[t].hi,
					rng[t].nowrap ? " nowrap" : "");
	return 1;
}

/* Fold a conditional in a single-predecessor block when its condition is
 * known to be zero or nonzero on that incoming path.  In contrast to
 * replacing a temporary globally, this uses viewval()'s edge-sensitive
 * interval and is therefore safe for values that are only narrowed here. */
void
rangejmp(Fn *fn)
{
	Blk *b;
	Rng r;
	int zero;

	/* the analysis only for a function with a branch it could fold */
	for (b=fn->start; b; b=b->link)
		if (b->npred == 1 && b->jmp.type == Jjnz && b->s1 != b->s2
		&& rtype(b->jmp.arg) == RTmp)
			break;
	if (!b)
		return;
	if (!rangeinit(fn))
		return;
	for (b=fn->start; b; b=b->link) {
		if (b->npred != 1 || b->jmp.type != Jjnz || b->s1 == b->s2)
			continue;
		r = viewval(fn, b, b->jmp.arg, Kw);
		if (!r.set)
			continue;
		if (r.hi == 0)
			zero = 1;
		else if (r.lo != 0)
			zero = 0;
		else
			continue;
		if (debug['R'])
			fprintf(stderr, "rangejmp: %s: %s condition in @%s\n",
				fn->name, zero ? "zero" : "nonzero", b->name);
		if (zero)
			b->s1 = b->s2;
		b->s2 = 0;
		b->jmp.type = Jjmp;
		b->jmp.arg = R;
	}
	rangefini();
}

void
ranges(Fn *fn)
{
	Blk *b;
	Ins *i;
	Rng r;
	Ref c;
	int nrep;
	char *dead;
	int t;

	if (!rangeinit(fn))
		return;
	/* replace temporaries pinned to a single value by that constant */
	dead = emalloc(fn->ntmp);
	memset(dead, 0, fn->ntmp);
	nrep = 0;
	for (b=fn->start; b; b=b->link) {
		Phi *ph;
		for (ph=b->phi; ph; ph=ph->link) {
			t = ph->to.val;
			if (sigil_type_is_address(fn->tmp[t].sigil_ty))
				continue;
			r = rng[t];
			if (!r.set || r.lo != r.hi || fn->tmp[t].nuse == 0)
				continue;
			c = getcon(ph->cls == Kw ? (int64_t)(int32_t)r.lo : (int64_t)r.lo, fn);
			replaceuses(fn, ph->to, c);
			nrep++;
		}
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (rtype(i->to) != RTmp || !isint(i->cls))
				continue;
			t = i->to.val;
			if (sigil_type_is_address(fn->tmp[t].sigil_ty))
				continue;
			r = rng[t];
			if (!r.set || r.lo != r.hi)
				continue;
			if (isload(i->op) || isalloc(i->op) || ispar(i->op)
			|| i->op == Ocall || i->op == Ocopy || pinned(i))
				continue;
			if (fn->tmp[t].nuse == 0)
				continue;
			c = getcon(i->cls == Kw ? (int64_t)(int32_t)r.lo : (int64_t)r.lo, fn);
			replaceuses(fn, i->to, c);
			dead[t] = 1;
			nrep++;
		}
	}
	free(dead);
	rangefini();
	if (debug['R'])
		fprintf(stderr, "ranges: %s: %d temps made constant\n", fn->name, nrep);
}
