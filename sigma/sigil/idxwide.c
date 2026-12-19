#include "all.h"

/* Array indexes as 64-bit arithmetic, after LLVM's IndVarSimplify and
 * LoopStrengthReduce, cut down to what C's a[i*n + j] needs.
 *
 * nswext, before any pass reassociates: the sign extension of a 32-bit
 * sum, difference or product that C says does not overflow (sigIL `add
 * nsw`) is the same operation on the extended operands:
 *
 *     %v =w mul nsw %i, %n             %a =l extsw %i
 *     %w =w add nsw %v, %j      ->     %b =l extsw %n
 *     %x =l extsw %w                   %c =l extsw %j
 *                                      %x =l add (mul %a, %b), %c
 *
 * so the part that does not change in a loop leaves it (licm), and the
 * counter's extension is the widened counter itself (licm.c widen).
 * Nothing reads the nsw flag after this pass: the rewrites after it are
 * free to regroup the 32-bit operations.
 *
 * idxgroup, after licm: an address computed in a loop is a sum of terms,
 * all but one of them loop invariant:
 *
 *     base + (inv + i) * 4 + 4   ->   p = base + inv * 4    (preheader)
 *                                     q = p + (i << 2)
 *                                     q + 4
 *
 * which is one addressing mode, shared by neighbours (x[i-1], x[i+1]), and
 * the shape loopvec.c takes. Exact modulo 2^64: no flag is needed. */

enum { NTerm = 8, NDepth = 10, NScan = 256, NLeaf = 16 };

/* ---- nswext ---- */

static int
nswdef(Fn *fn, Ref r, Ins **pd)
{
	Ins *d;

	if (rtype(r) != RTmp || r.val < Tmp0 || fn->tmp[r.val].ndef != 1)
		return 0;
	d = fn->tmp[r.val].def;
	if (!d || !d->nsw || d->cls != Kw
	|| (d->op != Oadd && d->op != Osub && d->op != Omul))
		return 0;
	*pd = d;
	return 1;
}

/* the non-constant leaves of the nsw tree under r */
static int
nswleaves(Fn *fn, Ref r, int depth)
{
	Ins *d;
	int64_t c;

	if (isconbits(fn, r, &c))
		return 0;
	if (depth == NDepth || !nswdef(fn, r, &d))
		return 1;
	return nswleaves(fn, d->arg[0], depth+1) + nswleaves(fn, d->arg[1], depth+1);
}

static Ins *iv; /* the block being rebuilt */
static uint niv;

static void
push(Ins i)
{
	vgrow(&iv, ++niv);
	iv[niv-1] = i;
}

/* the 64-bit form each value already has in the block being rebuilt: one
 * block's addresses share most of their trees */
static struct Wide {
	uint bid;       /* block id + 1 */
	Ref r;
} *wide;
static uint nwide;

static void
setwide(Fn *fn, Blk *blk, Ref r, Ref w)
{
	if (rtype(r) == RTmp && r.val >= Tmp0 && r.val < nwide
	&& fn->tmp[r.val].ndef == 1)
		wide[r.val] = (struct Wide){blk->id + 1, w};
}

static Ref
nswwide(Fn *fn, Blk *blk, Ref r, int depth)
{
	Ins *d;
	Ref a, b, t;
	int64_t c;

	if (isconbits(fn, r, &c))
		return getcon((int32_t)c, fn);
	if (rtype(r) == RTmp && r.val < nwide && wide[r.val].bid == blk->id + 1)
		return wide[r.val].r;
	if (depth < NDepth && nswdef(fn, r, &d)) {
		a = nswwide(fn, blk, d->arg[0], depth+1);
		b = nswwide(fn, blk, d->arg[1], depth+1);
		t = newtmp("wid", Kl, fn);
		push((Ins){.op = d->op, .cls = Kl, .to = t, .arg = {a, b}});
		setwide(fn, blk, r, t);
		return t;
	}
	t = newtmp("wid", Kl, fn);
	push((Ins){.op = Oextsw, .cls = Kl, .to = t, .arg = {r, R}});
	setwide(fn, blk, r, t);
	return t;
}

void
nswext(Fn *fn)
{
	Blk *b;
	Ins *i, *d;
	Ref r;
	int n, any, all;

	any = 0;
	for (b=fn->start; b && !any; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (i->op == Oextsw && nswdef(fn, i->arg[0], &d)) {
				any = 1;
				break;
			}
	if (!any)
		return;
	fillloop(fn);
	nwide = fn->ntmp;
	wide = emalloc(nwide * sizeof wide[0]);
	memset(wide, 0, nwide * sizeof wide[0]);
	all = 0;
	for (b=fn->start; b; b=b->link) {
		any = 0;
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (i->op == Oextsw && nswdef(fn, i->arg[0], &d)) {
				any = 1;
				break;
			}
		if (!any)
			continue;
		any = 0;
		iv = vnew(0, sizeof iv[0], PHeap);
		niv = 0;
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (i->op == Oextsw && i->cls == Kl && nswdef(fn, i->arg[0], &d)) {
				n = nswleaves(fn, i->arg[0], 0);
				/* outside loops only x + c is worth it: it costs no
				 * more and the address takes the constant */
				if (n >= 1 && n <= NLeaf && (b->loop > 1 || n == 1)) {
					r = nswwide(fn, b, i->arg[0], 0);
					push(*i);
					iv[niv-1].op = Ocopy;
					iv[niv-1].arg[0] = r;
					any = all = 1;
					continue;
				}
			}
			push(*i);
			if (i->op == Oextsw && i->cls == Kl)
				setwide(fn, b, i->arg[0], i->to);
		}
		/* defs of other blocks still point into their own arrays; this
		 * block's old array stays readable (it is the function's) */
		if (any) {
			Ins *ni = vnew(niv, sizeof ni[0], PFn);
			icpy(ni, iv, niv);
			b->ins = ni;
			b->nins = niv;
		}
		vfree(iv);
	}
	free(wide);
	wide = 0;
	nwide = 0;
	if (all)
		filluse(fn);
}

/* ---- idxgroup ---- */

typedef struct {
	Ref r;
	int64_t c;
} Term;

typedef struct {
	Term inv[NTerm], var[NTerm];
	int ninv, nvar;
	int64_t k;
	int64_t kout;   /* the part of k the loop does not add: in a pointer */
	int bad;
	int go;         /* to rewrite */
	int64_t at;     /* the instruction's index in its block */
} Lin;

typedef struct {
	Fn *fn;
	Blk **hdr;     /* block id -> innermost loop's header, or 0 */
	Blk **up;      /* header id -> the loop around it */
	Blk **pre;     /* header id -> preheader, or 0 */
	Blk **blk;     /* block id -> block */
	int nblk;
	uint *nuse;
} Grp;

/* is the block with id bid in the loop of header h? */
static int
inloop(Grp *g, uint bid, Blk *h)
{
	Blk *x;

	if (bid >= (uint)g->nblk)
		return 1;
	for (x=g->hdr[bid]; x; x=g->up[x->id])
		if (x == h)
			return 1;
	return 0;
}

static void
term(Term *t, int *n, Ref r, int64_t c, int *bad)
{
	int k;

	for (k=0; k<*n; k++)
		if (req(t[k].r, r)) {
			t[k].c = (int64_t)((uint64_t)t[k].c + (uint64_t)c);
			return;
		}
	if (*n == NTerm) {
		*bad = 1;
		return;
	}
	t[(*n)++] = (Term){r, c};
}

/* add c * r to l, r seen from the loop of h */
static void
lin(Grp *g, Blk *h, Lin *l, Ref r, int64_t c, int depth)
{
	Fn *fn = g->fn;
	Ins *d;
	int64_t v;

	if (l->bad)
		return;
	if (rtype(r) == RCon) {
		if (isconbits(fn, r, &v))
			l->k = (int64_t)((uint64_t)l->k + (uint64_t)c * (uint64_t)v);
		else
			term(l->inv, &l->ninv, r, c, &l->bad);
		return;
	}
	if (rtype(r) != RTmp || r.val < Tmp0) {
		l->bad = 1;
		return;
	}
	if (fn->tmp[r.val].ndef != 1) {
		l->bad = 1;
		return;
	}
	d = fn->tmp[r.val].def;
	if (!inloop(g, fn->tmp[r.val].bid, h)) {
		/* an offset from a pointer made outside: p + 8 */
		if (d && d->op == Oadd && d->cls == Kl && c == 1 && depth < NDepth
		&& isconbits(fn, d->arg[1], &v) && rtype(d->arg[0]) == RTmp
		&& d->arg[0].val >= Tmp0) {
			l->k = (int64_t)((uint64_t)l->k + (uint64_t)v);
			l->kout = (int64_t)((uint64_t)l->kout + (uint64_t)v);
			r = d->arg[0];
		}
		term(l->inv, &l->ninv, r, c, &l->bad);
		return;
	}
	if (d && d->cls == Kl && depth < NDepth)
		switch (d->op) {
		case Ocopy:
			lin(g, h, l, d->arg[0], c, depth+1);
			return;
		case Oadd:
			lin(g, h, l, d->arg[0], c, depth+1);
			lin(g, h, l, d->arg[1], c, depth+1);
			return;
		case Osub:
			lin(g, h, l, d->arg[0], c, depth+1);
			lin(g, h, l, d->arg[1], (int64_t)(0 - (uint64_t)c), depth+1);
			return;
		case Omul:
			if (isconbits(fn, d->arg[1], &v)) {
				lin(g, h, l, d->arg[0],
					(int64_t)((uint64_t)c * (uint64_t)v), depth+1);
				return;
			}
			break;
		case Oshl:
			if (isconbits(fn, d->arg[1], &v) && v >= 0 && v < 64) {
				lin(g, h, l, d->arg[0],
					(int64_t)((uint64_t)c << v), depth+1);
				return;
			}
			break;
		default:
			break;
		}
	term(l->var, &l->nvar, r, c, &l->bad);
}

/* op a, b (l) at the end of v[], or an equal one already there */
static Ref
mk(Fn *fn, Ins **pv, uint *pn, int op, Ref a, Ref b)
{
	Ins *v = *pv, *i;
	uint n;
	Ref t;

	for (n=*pn; n>0 && *pn-n<NScan; n--) {
		i = &v[n-1];
		if (i->op == (uint)op && i->cls == Kl && rtype(i->to) == RTmp
		&& i->to.val >= Tmp0 && req(i->arg[0], a) && req(i->arg[1], b))
			return i->to;
	}
	t = newtmp("idx", Kl, fn);
	vgrow(pv, ++*pn);
	(*pv)[*pn-1] = (Ins){.op = op, .cls = Kl, .to = t, .arg = {a, b}};
	return t;
}

/* t.r * t.c */
static Ref
scaled(Fn *fn, Ins **pv, uint *pn, Term t)
{
	int lg;

	if (t.c == 1)
		return t.r;
	if (t.c > 0 && (t.c & (t.c-1)) == 0) {
		for (lg=0; (1ll<<lg) < t.c; lg++)
			;
		return mk(fn, pv, pn, Oshl, t.r, getcon(lg, fn));
	}
	return mk(fn, pv, pn, Omul, t.r, getcon(t.c, fn));
}

/* a load's or store's address somewhere */
static int
isaddr(Fn *fn, Ref r)
{
	Tmp *t = &fn->tmp[r.val];
	Use *u;

	for (u=t->use; u<&t->use[t->nuse]; u++)
		if (u->type == UIns
		&& ((isload(u->u.ins->op) && req(u->u.ins->arg[0], r))
		|| (isstore(u->u.ins->op) && req(u->u.ins->arg[1], r))))
			return 1;
	return 0;
}

static int
bycon(const void *a, const void *b)
{
	const Term *x = a, *y = b;

	/* the pointer (or symbol) first, then by scale and name: the same
	 * sum is the same instructions */
	if ((x->c == 1) != (y->c == 1))
		return x->c == 1 ? -1 : 1;
	if (x->c != y->c)
		return x->c < y->c ? -1 : 1;
	if (x->r.type != y->r.type)
		return x->r.type < y->r.type ? -1 : 1;
	return x->r.val < y->r.val ? -1 : x->r.val > y->r.val;
}

/* the sum an address add i of the loop of h stands for; 0 when it is not
 * one changing term and something invariant with a base first */
static int
addrlin(Grp *g, Blk *h, Ins *i, Lin *l)
{
	Fn *fn = g->fn;
	int k, n;

	if (i->op != Oadd || i->cls != Kl || rtype(i->to) != RTmp
	|| i->to.val < Tmp0 || fn->tmp[i->to.val].ndef != 1
	|| !isaddr(fn, i->to))
		return 0;
	memset(l, 0, sizeof *l);
	lin(g, h, l, i->arg[0], 1, 0);
	lin(g, h, l, i->arg[1], 1, 0);
	for (k=n=0; k<l->ninv; k++)
		if (l->inv[k].c != 0)
			l->inv[n++] = l->inv[k];
	l->ninv = n;
	for (k=n=0; k<l->nvar; k++)
		if (l->var[k].c != 0)
			l->var[n++] = l->var[k];
	l->nvar = n;
	if (l->bad || l->nvar != 1 || l->ninv < 1 || l->k != (int32_t)l->k)
		return 0;
	qsort(l->inv, l->ninv, sizeof l->inv[0], bycon);
	return l->inv[0].c == 1;
}

/* address add i scales a value a phi takes too: i + 1 as the next index */
static int
nextidx(Fn *fn, Ins *i)
{
	Ins *d;
	Tmp *t;
	Use *u;
	int k;

	for (k=0; k<2; k++) {
		if (rtype(i->arg[k]) != RTmp || i->arg[k].val < Tmp0)
			continue;
		d = fn->tmp[i->arg[k].val].def;
		if (!d || (d->op != Oshl && d->op != Omul) || rtype(d->arg[0]) != RTmp)
			continue;
		t = &fn->tmp[d->arg[0].val];
		for (u=t->use; u<&t->use[t->nuse]; u++)
			if (u->type == UPhi)
				return 1;
	}
	return 0;
}

/* equal but for the constant */
static int
samelin(Lin *a, Lin *b)
{
	int k;

	if (a->ninv != b->ninv || a->var[0].c != b->var[0].c
	|| !req(a->var[0].r, b->var[0].r))
		return 0;
	for (k=0; k<a->ninv; k++)
		if (a->inv[k].c != b->inv[k].c || !req(a->inv[k].r, b->inv[k].r))
			return 0;
	return 1;
}

static int
grpblk(Grp *g, Blk *b)
{
	Fn *fn = g->fn;
	Blk *h, *pre;
	Ins *i, *pv, *ni, in;
	Lin *ls, *l;
	Ref p, v;
	uint npv, n, m, nl;
	int k, any;

	h = g->hdr[b->id];
	if (!h || !(pre = g->pre[h->id]))
		return 0;
	ls = vnew(0, sizeof ls[0], PHeap);
	nl = 0;
	any = 0;
	for (i=b->ins; i<&b->ins[b->nins]; i++) {
		Lin t;
		if (!addrlin(g, h, i, &t))
			continue;
		t.at = i - b->ins;
		/* x[i + 8] alone: as many instructions either way, and the
		 * shape loopvec takes; the loop's own next index is free, and
		 * so is a constant the base pointer already has (s->x[i]) */
		t.go = t.ninv >= 2 || (t.k != t.kout && !nextidx(fn, i));
		any |= t.go;
		vgrow(&ls, ++nl);
		ls[nl-1] = t;
	}
	/* x[i] and x[i+1]: two or more constants off one base and index */
	for (n=0; n<nl; n++)
		for (m = n > 32 ? n-32 : 0; m<n; m++)
			if (ls[n].k != ls[m].k
			&& (ls[n].k != ls[n].kout || ls[m].k != ls[m].kout)
			&& samelin(&ls[n], &ls[m]))
				any = ls[n].go = ls[m].go = 1;
	if (!any) {
		vfree(ls);
		return 0;
	}
	iv = vnew(0, sizeof iv[0], PHeap);
	niv = 0;
	pv = vnew(pre->nins, sizeof pv[0], PHeap);
	icpy(pv, pre->ins, pre->nins);
	npv = pre->nins;
	l = ls;
	for (i=b->ins; i<&b->ins[b->nins]; i++) {
		in = *i;
		if (l == &ls[nl] || l->at != i - b->ins) {
			push(in);
			continue;
		}
		if (l->go) {
			p = l->inv[0].r;
			for (k=1; k<l->ninv; k++)
				p = mk(fn, &pv, &npv, Oadd, p,
					scaled(fn, &pv, &npv, l->inv[k]));
			v = scaled(fn, &iv, &niv, l->var[0]);
			v = mk(fn, &iv, &niv, Oadd, p, v);
			in.sigil_arg_ty[0] = in.sigil_arg_ty[1] = 0;
			if (l->k == 0) {
				in.op = Ocopy;
				in.arg[0] = v;
				in.arg[1] = R;
			} else {
				in.arg[0] = v;
				in.arg[1] = getcon(l->k, fn);
			}
		}
		l++;
		push(in);
	}
	ni = vnew(npv, sizeof ni[0], PFn);
	icpy(ni, pv, npv);
	pre->ins = ni;
	pre->nins = npv;
	ni = vnew(niv, sizeof ni[0], PFn);
	icpy(ni, iv, niv);
	b->ins = ni;
	b->nins = niv;
	vfree(iv);
	vfree(pv);
	vfree(ls);
	return 1;
}

/* drop pure instructions nothing uses (filluse first) */
void
sweepaddr(Fn *fn)
{
	Blk *b;
	Ins *i;
	uint n;
	int k, chg;

	do {
		chg = 0;
		for (n=fn->nblk; n-- > 0;) {
			b = fn->rpo[n];
			for (i=&b->ins[b->nins]; i-- > b->ins;) {
				if (i->op == Onop || rtype(i->to) != RTmp
				|| i->to.val < Tmp0 || fn->tmp[i->to.val].nuse
				|| i->cls != Kl
				|| (i->op != Oadd && i->op != Osub && i->op != Omul
				&& i->op != Oshl && i->op != Oextsw && i->op != Ocopy))
					continue;
				for (k=0; k<2; k++)
					if (rtype(i->arg[k]) == RTmp)
						fn->tmp[i->arg[k].val].nuse--;
				*i = (Ins){.op = Onop};
				chg = 1;
			}
		}
	} while (chg);
	for (b=fn->start; b; b=b->link) {
		Ins *j;

		for (i=j=b->ins; i<&b->ins[b->nins]; i++)
			if (i->op != Onop)
				*j++ = *i;
		b->nins = j - b->ins;
	}
	filluse(fn);
}

/* needs cfg, dom and use; keeps them */
int
idxgroup(Fn *fn)
{
	Grp g;
	Blk *h, *b, *p, *out, **stack;
	uchar *in;
	uint n, k, sp;
	int any, nout;

	g.fn = fn;
	g.nblk = fn->nblk;
	g.hdr = emalloc(fn->nblk * sizeof g.hdr[0]);
	g.up = emalloc(fn->nblk * sizeof g.up[0]);
	g.pre = emalloc(fn->nblk * sizeof g.pre[0]);
	stack = emalloc(fn->nblk * sizeof stack[0]);
	in = emalloc(fn->nblk);
	any = 0;
	/* outer loops come first: an inner one's blocks end up with it */
	for (n=0; n<fn->nblk; n++) {
		h = fn->rpo[n];
		memset(in, 0, fn->nblk);
		sp = 0;
		out = 0;
		nout = 0;
		for (k=0; k<h->npred; k++) {
			b = h->pred[k];
			if (dom(h, b)) {
				if (!in[b->id]) {
					in[b->id] = 1;
					stack[sp++] = b;
				}
			} else if (b != out) {
				out = b;
				nout++;
			}
		}
		if (!sp)
			continue;
		any = 1;
		in[h->id] = 1;
		while (sp) {
			b = stack[--sp];
			if (b == h)
				continue;
			for (k=0; k<b->npred; k++) {
				p = b->pred[k];
				if (!in[p->id]) {
					in[p->id] = 1;
					stack[sp++] = p;
				}
			}
		}
		g.up[h->id] = g.hdr[h->id];
		for (k=0; k<fn->nblk; k++)
			if (in[k])
				g.hdr[k] = h;
		if (nout == 1 && !out->s2 && !out->nsw && out->s1 == h
		&& out->jmp.type == Jjmp)
			g.pre[h->id] = out;
	}
	if (any) {
		any = 0;
		for (n=0; n<fn->nblk; n++)
			if (grpblk(&g, fn->rpo[n])) {
				any = 1;
				/* new temps and moved instructions */
				filluse(fn);
			}
		if (any)
			sweepaddr(fn);
	}
	free(g.hdr);
	free(g.up);
	free(g.pre);
	free(stack);
	free(in);
	return any;
}
