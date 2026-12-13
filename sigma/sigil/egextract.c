#include "all.h"
#include "egraph.h"

/* egextract.c: the e-graph pass's extraction (each class's cheapest form)
 * and the rewrite of the function into it (egraph.c builds and saturates
 * the e-graph). */

/* ---- extraction -------------------------------------------------------- */

static int
gcost(int g)
{
	switch (g) {
	case NLeaf:
	case NConst:
		return 0;
	case NAlias:
		return 1 << 20;
	case Gmul:
		return 3;
	case Gdiv: case Grem: case Gudiv: case Gurem:
		return 20;
	}
	return 1;
}

/* best[c] for every root: its cheapest node; cost[c] the tree cost */
static void
extract(EG *e, int *cost, int *best)
{
	int i, c, x, ch;
	ENode *n;

	for (i = 0; i < e->nn; i++) {
		cost[i] = 1 << 28;
		best[i] = -1;
	}
	do {
		ch = 0;
		for (i = 0; i < e->nn; i++) {
			n = &e->n[i];
			x = gcost(n->g);
			if (n->g < NLeaf) {
				x += cost[efind(e, n->a)];
				if (n->b >= 0)
					x += cost[efind(e, n->b)];
			}
			if (x >= 1 << 20)
				continue;
			c = efind(e, i);
			if (x < cost[c] || (x == cost[c] && best[c] > i)) {
				if (x < cost[c])
					ch = 1;
				cost[c] = x;
				best[c] = i;
			}
		}
	} while (ch);
}

/* ---- rewriting --------------------------------------------------------- */

typedef struct RW RW;
struct RW {
	Fn *fn;
	EG *e;
	int *cost, *best;
	uint *dblk;    /* the block defining the temp + 1, 0 not seen yet */
	int *dpos;     /* its position in the block's new instructions */
	uint ntmp;     /* of the maps */
	Blk *b;
	Ins *out;
	uint nout, cout;
	int budget;
};

static void
rpush(RW *w, Ins i)
{
	if (w->nout == w->cout) {
		w->cout = w->cout ? 2 * w->cout : 64;
		w->out = erealloc(w->out, w->cout * sizeof w->out[0]);
	}
	w->out[w->nout++] = i;
}

static void
rdef(RW *w, uint t, int pos)
{
	uint n;

	if (t >= w->ntmp) {
		n = 2 * t + 16;
		w->dblk = erealloc(w->dblk, n * sizeof w->dblk[0]);
		w->dpos = erealloc(w->dpos, n * sizeof w->dpos[0]);
		memset(&w->dblk[w->ntmp], 0, (n - w->ntmp) * sizeof w->dblk[0]);
		w->ntmp = n;
	}
	w->dblk[t] = w->b->id + 1;
	w->dpos[t] = pos;
}

/* is temp t defined where the next instruction of w->b goes? */
static int
ravail(RW *w, uint t)
{
	if (t >= w->ntmp || !w->dblk[t])
		return 0;
	if (w->dblk[t] == w->b->id + 1)
		return 1;  /* earlier in this block (positions only grow) */
	/* ids are rpo numbers (checked in egraph()) */
	return sdom(w->fn->rpo[w->dblk[t] - 1], w->b);
}

static Ref rmat(RW *w, int c, int k);

/* the tree cost of node i */
static int
ncost(RW *w, int i)
{
	ENode *n;
	int x;

	n = &w->e->n[i];
	x = gcost(n->g);
	if (n->g < NLeaf) {
		x += w->cost[efind(w->e, n->a)];
		if (n->b >= 0)
			x += w->cost[efind(w->e, n->b)];
	}
	return x;
}

/* placement (Fides ME8): an operation node of class c (result class k),
 * cheaper than lim and other than own, whose operands can be had where
 * the next instruction goes; the cheapest first (extraction's best when
 * it is one). Its operands' references in *a, *b; the node, or -1 with
 * nothing made. One budget unit for the node itself. */
static int
rplace(RW *w, int c, int k, int lim, int own, Ref *a, Ref *b)
{
	EG *e;
	ENode *n;
	int i, j, x, bx, tried[4], nt, t;
	uint nout0;
	int bud0;

	e = w->e;
	nt = 0;
	for (;;) {
		/* the cheapest untried candidate */
		bx = lim;
		j = -1;
		i = c;
		do {
			n = &e->n[i];
			if (n->g < NLeaf && i != own && n->cls == k
			&& ((x = ncost(w, i)) < bx || (x == bx && j >= 0 && i < j))) {
				for (t = 0; t < nt && tried[t] != i; t++)
					;
				if (t == nt) {
					bx = x;
					j = i;
				}
			}
			i = n->next;
		} while (i != c);
		if (j < 0 || nt == 4 || w->budget <= 0)
			return -1;
		tried[nt++] = j;
		nout0 = w->nout;
		bud0 = w->budget;
		w->budget--;
		n = &e->n[j];
		*a = rmat(w, n->a, argk(n->g, 0, n->k));
		*b = R;
		if (!req(*a, R) && e->n[j].b >= 0)
			*b = rmat(w, e->n[j].b, argk(e->n[j].g, 1, e->n[j].k));
		if (!req(*a, R) && (e->n[j].b < 0 || !req(*b, R)))
			return j;
		/* take back what was made for it */
		while (w->nout > nout0)
			w->dblk[w->out[--w->nout].to.val] = 0;
		w->budget = bud0;
	}
}

/* a reference to the value of class c (operands' class k) where the next
 * instruction goes, making at most w->budget instructions; R when none */
static Ref
rmat(RW *w, int c, int k)
{
	EG *e;
	ENode *n;
	Ref a, b, t;
	uint64_t v;
	int i;

	e = w->e;
	c = efind(e, c);
	if (ecval(e, c, &v))
		return getcon(sext_k(v, k), w->fn);
	i = c;
	do {
		n = &e->n[i];
		if ((n->g == NLeaf || n->g == NAlias) && ravail(w, n->tmp)
		&& !isaddr(w->fn, n->tmp)
		&& (n->g == NLeaf || w->fn->tmp[n->tmp].cls == k))
			return TMP(n->tmp);
		i = n->next;
	} while (i != c);
	/* the cheapest operation of the class that can be made here: the
	 * best form may be a value defined where it does not dominate */
	if (w->budget <= 0)
		return R;
	i = rplace(w, c, k, 1 << 28, -1, &a, &b);
	if (i < 0)
		return R;
	n = &e->n[i];
	t = newtmp("eg", n->cls, w->fn);
	rpush(w, (Ins){.op = gop(n->g, n->k), .cls = n->cls, .to = t,
		.arg = {a, b}});
	rdef(w, t.val, w->nout - 1);
	eg_st.made++;
	return t;
}

static void
rset(Ins *i, int op, Ref a, Ref b)
{
	i->op = op;
	i->arg[0] = a;
	i->arg[1] = b;
	i->sigil_arg_ty[0] = i->sigil_arg_ty[1] = 0;
}

/* i (defining t, a node of class c whose own node is nd) as its class's
 * cheapest form, when that is cheaper; new instructions go to w->out */
static int
rewrite(RW *w, Ins *i, int c, int nd)
{
	EG *e;
	ENode *n;
	Ref a, b;
	uint64_t v;
	int x, j, t;

	e = w->e;
	c = efind(e, c);
	x = 1 << 28;
	/* nd < 0: collapsed when the seed was made (a rule's right side was
	 * one of its operands or a constant): a copy of that, if there is one */
	if (nd >= 0) {
		n = &e->n[nd];
		x = gcost(n->g) + w->cost[efind(e, n->a)];
		if (n->b >= 0)
			x += w->cost[efind(e, n->b)];
		if (w->cost[c] >= x)
			return 0;
	}
	t = i->to.val;
	if (ecval(e, c, &v)) {
		rset(i, Ocopy, getcon(sext_k(v, i->cls), w->fn), R);
		return 1;
	}
	/* an equal value already there */
	j = c;
	do {
		n = &e->n[j];
		if ((n->g == NLeaf || n->g == NAlias) && n->tmp != t
		&& ravail(w, n->tmp) && !isaddr(w->fn, n->tmp)
		&& w->fn->tmp[n->tmp].cls == i->cls) {
			rset(i, Ocopy, TMP(n->tmp), R);
			return 1;
		}
		j = n->next;
	} while (j != c);
	if (nd < 0)
		return 0;
	/* the cheapest operation cheaper than i's own that can be made
	 * here: the class's best may be a value of a block that does not
	 * dominate i (then a cheaper operation is placed here instead) */
	w->budget = EgMat + 1;
	j = rplace(w, c, i->cls, x, nd, &a, &b);
	if (j < 0)
		return 0;
	rset(i, gop(e->n[j].g, e->n[j].k), a, b);
	return 1;
}

/* the definition of r among b's instructions before end, or 0 */
static Ins *
bdefore(Blk *b, Ins *end, Ref r)
{
	Ins *i;

	if (rtype(r) != RTmp)
		return 0;
	for (i = end; i > b->ins;)
		if (req((--i)->to, r))
			return i;
	return 0;
}

static int
single(Fn *fn, Ref r)
{
	return rtype(r) == RTmp && fn->tmp[r.val].nuse == 1;
}

/* The arm backends (arm64/isel.c, arm32/isel.c ovfjmp) turn sigma's
 * overflow tests into flag tests (cmn/cmp + b.vs or b.cs) when b's branch
 * condition has the front end's shape: r < a with r = a + b, or
 * ((p^r) & (q^r)) < 0 with r = p + q (sub: ((a^b) & (a^r)) with r = a - b).
 * The e-graph's range compare for the same test would need its constant
 * in a register, and a cheaper form of any part (r reassociated, say)
 * breaks the shape: keep gets the temps of the shape, left alone. */
static int
kept(uint *keep, int n, uint t)
{
	while (n--)
		if (keep[n] == t)
			return 1;
	return 0;
}

static int
armkeep(Fn *fn, Blk *b, uint keep[6])
{
	Ins *c, *r, *x, *t1, *t2;
	int64_t z;
	int n, u, v;

	if (strncmp(T.name, "arm", 3) != 0 || skip("armfuse")
	|| b->jmp.type != Jjnz || !single(fn, b->jmp.arg))
		return 0;
	c = bdefore(b, &b->ins[b->nins], b->jmp.arg);
	if (!c || c->cls != Kw)
		return 0;
	n = 0;
	keep[n++] = c->to.val;
	if (c->op == Ocultl || c->op == Ocultw) {
		r = bdefore(b, c, c->arg[0]);
		if (!r || r->op != Oadd || r->cls != (c->op == Ocultl ? Kl : Kw)
		|| !(req(c->arg[1], r->arg[0]) || req(c->arg[1], r->arg[1]))
		|| (rtype(r->arg[0]) == RCon && rtype(r->arg[1]) == RCon))
			return 0;
		keep[n++] = r->to.val;
		return n;
	}
	if (c->op != Ocsltl && c->op != Ocsltw)
		return 0;
	if (!isconbits(fn, c->arg[1], &z) || z != 0 || !single(fn, c->arg[0]))
		return 0;
	x = bdefore(b, c, c->arg[0]);
	if (!x || x->op != Oand || !single(fn, x->arg[0]) || !single(fn, x->arg[1]))
		return 0;
	t1 = bdefore(b, x, x->arg[0]);
	t2 = bdefore(b, x, x->arg[1]);
	if (!t1 || !t2 || t1->op != Oxor || t2->op != Oxor)
		return 0;
	keep[n++] = x->to.val;
	keep[n++] = t1->to.val;
	keep[n++] = t2->to.val;
	/* r: the add the xors share, or the sub one of them reads */
	for (u = 0; u < 2; u++)
		for (v = 0; v < 2; v++)
			if (req(t1->arg[u], t2->arg[v])) {
				r = bdefore(b, t1, t1->arg[u]);
				if (r && (r->op == Oadd || r->op == Osub))
					keep[n++] = r->to.val;
				else {
					r = bdefore(b, t1, t1->arg[!u]);
					if (!r || r->op != Osub)
						r = bdefore(b, t1, t2->arg[!v]);
					if (r && r->op == Osub)
						keep[n++] = r->to.val;
				}
				return n;
			}
	return 0;
}

/* the function of e as its classes' cheapest forms: 1 when it changed */
int
eg_rewrite(EG *e, int *tcls, int *tnode, uint ntmp)
{
	Fn *fn;
	Blk *b;
	Ins *i;
	Phi *p;
	RW w;
	int *cost, *best;
	uint bi;
	int ch, chg, nkeep;
	uint keep[6];

	fn = e->fn;
	chg = 0;
	cost = emalloc(e->nn * sizeof cost[0]);
	best = emalloc(e->nn * sizeof best[0]);
	extract(e, cost, best);

	memset(&w, 0, sizeof w);
	w.fn = fn;
	w.e = e;
	w.cost = cost;
	w.best = best;
	w.ntmp = ntmp;
	w.dblk = emalloc(ntmp * sizeof w.dblk[0]);
	w.dpos = emalloc(ntmp * sizeof w.dpos[0]);
	for (bi = 0; bi < fn->nblk; bi++) {
		b = fn->rpo[bi];
		w.b = b;
		w.nout = 0;
		for (p = b->phi; p; p = p->link)
			if (rtype(p->to) == RTmp)
				rdef(&w, p->to.val, -1);
		ch = 0;
		nkeep = armkeep(fn, b, keep);
		for (i = b->ins; i < &b->ins[b->nins]; i++) {
			Ins ni = *i;
			if (rtype(ni.to) == RTmp && ni.to.val < ntmp
			&& tnode[ni.to.val] != -1 && tcls[ni.to.val] >= 0
			&& !kept(keep, nkeep, ni.to.val)) {
				uint n0 = w.nout;
				if (rewrite(&w, &ni, tcls[ni.to.val], tnode[ni.to.val])) {
					eg_st.rewrites++;
					ch = 1;
				} else if (w.nout != n0)
					ch = 1;
			}
			rpush(&w, ni);
			if (rtype(ni.to) == RTmp)
				rdef(&w, ni.to.val, w.nout - 1);
		}
		if (ch) {
			idup(b, w.out, w.nout);
			chg = 1;
		}
	}
	free(w.out);
	free(w.dblk);
	free(w.dpos);
	free(cost);
	free(best);
	return chg;
}

/* ---- placement (Fides ME8) ----------------------------------------------
 * A class computed by instructions in blocks none of which dominates the
 * others (the two arms of an if, a branch and the join after it) is
 * computed once at the latest block dominating them all, and each of
 * them becomes a copy of that: the rewrite can only reuse a value whose
 * definition dominates. Not for an operation that can trap (divisions:
 * the new block may run where none of them did) nor a compare (it fuses
 * with the branch that reads it), not into a deeper loop
 * than the instructions', and only where the operands of one of them
 * are defined at the new block's end.
 *
 * Off unless SIGIL_EG_PLACE=1: over the module corpus (-O2) it saves 4
 * of 2.26 M arm64 instructions and costs ~1.1 k on amd64 (a hoisted
 * value lives longer: moves, spills; gcm and licm, after this pass, do
 * the loop-invariant and sinking part of Fides's ME8 already). Variants
 * measured: no call filter (+218 arm64, +1765 amd64), placing only
 * right below L (+0, +72), compares hoisted too (their branch fusion
 * and rotloops' guard folding lost). */

typedef struct PDef PDef;
struct PDef {
	Blk *b;
	uint ins;    /* the instruction's index in b */
	int next;    /* the class's next PDef, -1 */
};

/* the latest block dominating b1 and b2 (ids are rpo numbers) */
static Blk *
domlca(Blk *b1, Blk *b2)
{
	while (b1 != b2)
		if (b1->id > b2->id)
			b1 = b1->idom;
		else
			b2 = b2->idom;
	return b1;
}

/* is r defined where L ends (dblk: temp -> its block + 1) */
static int
pavail(Fn *fn, uint *dblk, uint ntmp, Blk *L, Ref r)
{
	if (rtype(r) == RCon || req(r, R))
		return 1;
	if (rtype(r) != RTmp || r.val >= ntmp || !dblk[r.val])
		return 0;
	return dom(fn->rpo[dblk[r.val] - 1], L);
}

/* is there a call in b before instruction n, or in a block on the
 * dominator path from b up to L (L excluded) */
static int
callpath(Blk *L, Blk *b, uint n)
{
	uint k;

	for (; b != L; b = b->idom, n = b->nins)
		for (k = 0; k < n; k++)
			if (b->ins[k].op == Ocall)
				return 1;
	return 0;
}

int
eg_place(EG *e, int *tcls, int *tnode, uint ntmp)
{
	Fn *fn;
	Blk *b, *L;
	Ins *i, *src, *ni;
	Phi *p;
	PDef *d;
	uint *dblk, bi, n, nd, keep[6];
	int *first, c, j, k, g, nkeep, minloop, nindep, chg, loops;
	Ref h;
	static int on = -1;

	if (on < 0)
		on = getenv("SIGIL_EG_PLACE") && strcmp(getenv("SIGIL_EG_PLACE"), "1") == 0;
	if (!on)
		return 0;
	fn = e->fn;
	chg = 0;
	loops = 0;
	dblk = emalloc(ntmp * sizeof dblk[0]);
	first = emalloc(e->nn * sizeof first[0]);
	for (j = 0; j < e->nn; j++)
		first[j] = -1;
	d = 0;
	nd = 0;
	for (bi = 0; bi < fn->nblk; bi++) {
		b = fn->rpo[bi];
		for (p = b->phi; p; p = p->link)
			if (rtype(p->to) == RTmp && p->to.val < ntmp)
				dblk[p->to.val] = b->id + 1;
		nkeep = armkeep(fn, b, keep);
		for (n = 0; n < b->nins; n++) {
			i = &b->ins[n];
			if (rtype(i->to) != RTmp || i->to.val >= ntmp)
				continue;
			dblk[i->to.val] = b->id + 1;
			if (tnode[i->to.val] < 0 || tcls[i->to.val] < 0
			|| kept(keep, nkeep, i->to.val))
				continue;
			g = e->n[tnode[i->to.val]].g;
			/* compares stay by their branches (the flags fuse) */
			if (g >= NLeaf || (g >= Gdiv && g <= Gurem) || GCMP(g))
				continue;
			c = efind(e, tcls[i->to.val]);
			if (ecval(e, c, &(uint64_t){0}))
				continue;
			if ((nd & (nd - 1)) == 0)
				d = erealloc(d, (nd ? 2 * nd : 16) * sizeof d[0]);
			d[nd] = (PDef){b, n, first[c]};
			first[c] = nd++;
		}
	}
	for (c = 0; c < e->nn; c++) {
		if (first[c] < 0 || d[first[c]].next < 0)
			continue;
		/* the instructions no other one of the class dominates */
		L = 0;
		nindep = 0;
		for (j = first[c]; j >= 0; j = d[j].next) {
			for (k = first[c]; k >= 0; k = d[k].next)
				if (k != j && (sdom(d[k].b, d[j].b)
				|| (d[k].b == d[j].b && d[k].ins < d[j].ins)))
					break;
			if (k >= 0)
				continue;
			nindep++;
			L = L ? domlca(L, d[j].b) : d[j].b;
		}
		if (nindep < 2)
			continue;
		/* no call between L and them (a value live across a call
		 * takes a callee-saved register or a spill: more than the
		 * instruction saved), checked on the dominator path */
		for (j = first[c]; j >= 0; j = d[j].next)
			if (callpath(L, d[j].b, d[j].ins))
				break;
		if (j >= 0)
			continue;
		if (!loops) {
			fillloop(fn);
			loops = 1;
		}
		minloop = INT_MAX;
		for (j = first[c]; j >= 0; j = d[j].next)
			if (d[j].b->loop < minloop)
				minloop = d[j].b->loop;
		if (L->loop > minloop)
			continue;
		/* one whose operands are there at L's end */
		src = 0;
		for (j = first[c]; j >= 0 && !src; j = d[j].next) {
			i = &d[j].b->ins[d[j].ins];
			if (pavail(fn, dblk, ntmp, L, i->arg[0])
			&& pavail(fn, dblk, ntmp, L, i->arg[1]))
				src = i;
		}
		if (!src)
			continue;
		h = newtmp("egp", src->cls, fn);
		ni = vnew(L->nins + 1, sizeof ni[0], PFn);
		memcpy(ni, L->ins, L->nins * sizeof ni[0]);
		ni[L->nins] = *src;
		ni[L->nins].to = h;
		/* the defs below index into the blocks: L's array is replaced,
		 * its instructions keep their indices */
		L->ins = ni;
		L->nins++;
		for (j = first[c]; j >= 0; j = d[j].next) {
			i = &d[j].b->ins[d[j].ins];
			if (i->cls != src->cls)
				continue;
			tnode[i->to.val] = -1;
			rset(i, Ocopy, h, R);
		}
		eg_st.placed++;
		chg = 1;
	}
	free(d);
	free(first);
	free(dblk);
	return chg;
}
