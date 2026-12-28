#include "all.h"
#include "sigil.h"

/* Pairs of f64 values that go through the same arithmetic share a 16-byte
 * register, after LLVM's SLPVectorizer (llvm-project/llvm/lib/Transforms/
 * Vectorize), cut down to one kind of seed: the two products of a sum,
 *
 *   s = add (mul dx, dx), (mul dy, dy)
 *
 * as a length or a dot product has them. From there the graph grows down
 * through the operands, across blocks and through phis, for as long as
 * both lanes do the same operation: (dx, dy) = (x1, y1) - (x2, y2), the
 * loop's phis of (x1, y1), what they take on the back edge... A pair whose
 * lanes differ is put together from scalars (a splat when they are one
 * value), before the loop if it can be. When the graph is worth it
 * (gain()) the scalars go; a lane something scalar still reads is taken
 * out again. Each lane is the scalar operation on the scalar's operands:
 * no result changes.
 *
 * Both lanes of a node are in one block, and the block is put in order
 * again around the new instructions (order()); a graph that would need
 * itself first, through its operands or memory, stays scalar.
 *
 * arm64 and amd64. SIGIL_SKIP=slp; SIGIL_SLP_DEBUG=1 prints the graphs. */

enum {
	MaxNode = 400,
	MaxIns = 4000,   /* in a block */
	MaxSeed = 64,    /* graphs tried in a function */
};

enum { PGather, POp, PPhi };

typedef struct {
	Ref a, b;        /* the lanes */
	int kind;
	int op;
	Blk *blk;        /* where it is computed (PGather: where it is read) */
	Ins *i;          /* POp: lane a's instruction */
	Phi *p, *q;
	int k[2];        /* POp: operands */
	int *pk;         /* PPhi: operands, one per argument of p */
	Ref v;
	int folded;      /* PGather: some node takes the scalar */
} Node;

typedef struct {
	Fn *fn;
	Blk **at;        /* by temporary: its block, */
	Ins **def;       /* its instruction */
	Phi **phi;       /* or phi */
	int *in;         /* by temporary: 1 + its node (POp, PPhi) */
	uint nt;
	Node *n;
	int nn;
	int full;
	int neon;
	SigilType *vty;
} Slp;

static int
vecop(int op)
{
	switch (op) {
	case Oadd: return Oqaddd;
	case Osub: return Oqsubd;
	case Omul: return Oqmuld;
	case Odiv: return Oqdivd;
	}
	return 0;
}

static int
known(Slp *S, Ref r)
{
	return rtype(r) == RTmp && r.val >= Tmp0 && r.val < S->nt
		&& S->at[r.val];
}

/* can a and b be the lanes of an operation or a phi */
static int
matching(Slp *S, Ref a, Ref b)
{
	Ins *i, *j;
	Phi *p, *q;

	if (!known(S, a) || !known(S, b) || req(a, b)
	|| S->at[a.val] != S->at[b.val])
		return 0;
	p = S->phi[a.val];
	q = S->phi[b.val];
	if (p || q)
		return p && q && p->cls == Kd && q->cls == Kd
			&& p->narg == q->narg
			&& !isqtmp(&S->fn->tmp[a.val])
			&& !isqtmp(&S->fn->tmp[b.val]);
	i = S->def[a.val];
	j = S->def[b.val];
	return i->op == j->op && i->cls == Kd && j->cls == Kd
		&& vecop(i->op) && i->contract == j->contract;
}

static int
fit(Slp *S, Ref a, Ref b)
{
	int n;

	if (req(a, b))
		return 2;
	if (!matching(S, a, b))
		return 0;
	n = S->in[a.val];
	if (n || S->in[b.val])
		return n && n == S->in[b.val] && req(S->n[n-1].a, a) ? 3 : 0;
	return 2;
}

static int
node(Slp *S, Ref a, Ref b, Blk *user)
{
	Ins *i, *j;
	Phi *p, *q;
	Node *N;
	uint x, y;
	int k, n, sw;

	n = known(S, a) ? S->in[a.val] : 0;
	if (n && req(S->n[n-1].a, a) && req(S->n[n-1].b, b))
		return n - 1;
	if (S->nn == MaxNode) {
		S->full = 1;
		return 0;
	}
	if (n || !matching(S, a, b) || S->in[b.val]) {
		for (k=0; k<S->nn; k++)
			if (S->n[k].kind == PGather && S->n[k].blk == user
			&& req(S->n[k].a, a) && req(S->n[k].b, b))
				return k;
		n = S->nn++;
		S->n[n] = (Node){.a = a, .b = b, .kind = PGather, .blk = user};
		return n;
	}
	n = S->nn++;
	N = &S->n[n];
	*N = (Node){.a = a, .b = b, .blk = S->at[a.val], .k = {-1, -1}};
	S->in[a.val] = S->in[b.val] = n + 1;
	if ((p = S->phi[a.val])) {
		q = S->phi[b.val];
		N->kind = PPhi;
		N->p = p;
		N->q = q;
		N->pk = vnew(p->narg, sizeof N->pk[0], PFn);
		for (x=0; x<p->narg; x++) {
			for (y=0; y<q->narg && q->blk[y] != p->blk[x]; y++)
				;
			if (y == q->narg) {
				S->full = 1;
				return n;
			}
			k = node(S, p->arg[x], q->arg[y], p->blk[x]);
			S->n[n].pk[x] = k;
		}
		return n;
	}
	i = S->def[a.val];
	j = S->def[b.val];
	N->kind = POp;
	N->op = i->op;
	N->i = i;
	sw = (i->op == Oadd || i->op == Omul)
		&& fit(S, i->arg[0], j->arg[1]) + fit(S, i->arg[1], j->arg[0])
		 > fit(S, i->arg[0], j->arg[0]) + fit(S, i->arg[1], j->arg[1]);
	k = node(S, i->arg[0], j->arg[sw], N->blk);
	S->n[n].k[0] = k;
	k = node(S, i->arg[1], j->arg[!sw], S->n[n].blk);
	S->n[n].k[1] = k;
	return n;
}

/* the least nested block where a value made of a and b alone can stand:
 * b0, or one before the loops b0 is in */
static Blk *
place0(Slp *S, Ref a, Ref b, Blk *b0)
{
	Blk *c, *best;
	int k;
	Ref r;

	best = b0;
	for (c=b0; c; c=c->idom) {
		if (c->loop < best->loop)
			best = c;
		for (k=0; k<2; k++) {
			r = k ? b : a;
			if (rtype(r) == RTmp && (!known(S, r) || S->at[r.val] == c))
				return best;
		}
	}
	return best;
}

/* the block r's lane is taken out in: where all that is scalar and reads
 * it can have it, if that runs less often than the node; else the node's */
static Blk *
lanein(Slp *S, Node *n, Ref r)
{
	Fn *fn = S->fn;
	Tmp *t = &fn->tmp[r.val];
	Use *u;
	Blk *b, *c;
	Phi *p;
	Ref to;
	uint k;
	int m;

	b = 0;
	for (u=t->use; u<&t->use[t->nuse]; u++) {
		to = u->type == UIns ? u->u.ins->to
			: u->type == UPhi ? u->u.phi->to : R;
		if (rtype(to) == RTmp && to.val < S->nt && S->in[to.val])
			continue;
		if (u->type == UPhi) {
			p = u->u.phi;
			for (k=0; k<p->narg; k++)
				if (req(p->arg[k], r))
					b = b ? lca(b, p->blk[k]) : p->blk[k];
		} else {
			c = fn->rpo[u->bid];
			b = b ? lca(b, c) : c;
		}
	}
	for (m=0; m<S->nn; m++)
		if (S->n[m].kind == PGather
		&& (req(S->n[m].a, r) || req(S->n[m].b, r))) {
			c = place0(S, S->n[m].a, S->n[m].b, S->n[m].blk);
			b = b ? lca(b, c) : c;
		}
	for (c=b; c && c != n->blk; c=c->idom)
		if (c->loop < b->loop)
			b = c;
	return c && b->loop < n->blk->loop ? b : n->blk;
}

/* does something scalar read r once the graph is vectors */
static int
isread(Slp *S, Ref r)
{
	Tmp *t = &S->fn->tmp[r.val];
	Use *u;
	Ref to;
	int k;

	for (u=t->use; u<&t->use[t->nuse]; u++) {
		if (u->type == UIns)
			to = u->u.ins->to;
		else if (u->type == UPhi)
			to = u->u.phi->to;
		else
			return 1;
		if (rtype(to) != RTmp || to.val >= S->nt || !S->in[to.val])
			return 1;
	}
	for (k=0; k<S->nn; k++)
		if (S->n[k].kind == PGather
		&& (req(S->n[k].a, r) || req(S->n[k].b, r)))
			return 1;
	return 0;
}

/* instructions saved, by how often they run */
static double
gain(Slp *S)
{
	Node *n;
	double g;
	int k;

	g = 0;
	for (k=0; k<S->nn; k++) {
		n = &S->n[k];
		if (n->kind == PGather) {
			g -= place0(S, n->a, n->b, n->blk)->loop;
			continue;
		}
		if (n->kind == POp)
			g += n->blk->loop;
		/* lane 0 is where a scalar would be */
		if (isread(S, n->b))
			g -= lanein(S, n, n->b)->loop;
	}
	return g;
}

typedef struct {
	Ins *ins;
	uint nins;
	int *def;        /* by temporary: 1 + its instruction */
	int *chain;      /* the memory access or call before it, or -1 */
	char *st;        /* 0 new, 1 on the stack, 2 placed */
	Ins *out;
	uint nout;
} Order;

/* i after everything it needs; 0 on a cycle */
static int
place(Order *O, int i)
{
	int k, d;

	if (O->st[i])
		return O->st[i] == 2;
	O->st[i] = 1;
	if (O->chain[i] >= 0 && !place(O, O->chain[i]))
		return 0;
	for (k=0; k<2; k++) {
		if (rtype(O->ins[i].arg[k]) != RTmp)
			continue;
		d = O->def[O->ins[i].arg[k].val] - 1;
		if (d >= 0 && !place(O, d))
			return 0;
	}
	O->st[i] = 2;
	O->out[O->nout++] = O->ins[i];
	return 1;
}

/* computes a value from its operands and no more: it may move */
static int
pure(Ins *i)
{
	if (pinned(i) || isload(i->op) || isstore(i->op) || isvload(i->op)
	|| isvstore(i->op) || i->op == Oqld || i->op == Oqst
	|| isalloc(i->op) || i->op == Odbgloc || rtype(i->to) != RTmp
	|| isreg(i->to))
		return 0;
	return !isreg(i->arg[0]) && !isreg(i->arg[1]);
}

/* ins in an order that has each value before its uses and the rest as it
 * was, in place; 0 if there is none */
static int
order(Fn *fn, Ins *ins, uint nins)
{
	Order O = {.ins = ins, .nins = nins};
	uint k;
	int last, ok;

	O.def = emalloc(fn->ntmp * sizeof O.def[0]);
	memset(O.def, 0, fn->ntmp * sizeof O.def[0]);
	O.chain = emalloc((nins + 1) * sizeof O.chain[0]);
	O.st = emalloc(nins + 1);
	memset(O.st, 0, nins + 1);
	O.out = emalloc((nins + 1) * sizeof O.out[0]);
	last = -1;
	for (k=0; k<nins; k++) {
		if (rtype(ins[k].to) == RTmp)
			O.def[ins[k].to.val] = k + 1;
		O.chain[k] = -1;
		if (!pure(&ins[k])) {
			O.chain[k] = last;
			last = k;
		}
	}
	ok = 1;
	/* a lane is taken out where it is first read */
	for (k=0; k<nins && ok; k++)
		if (ins[k].op != Oqextd)
			ok = place(&O, k);
	for (k=0; k<nins && ok; k++)
		ok = place(&O, k);
	if (ok)
		memcpy(ins, O.out, nins * sizeof ins[0]);
	free(O.def);
	free(O.chain);
	free(O.st);
	free(O.out);
	return ok;
}

/* arm64 multiplies a vector by a scalar: the operand of n that is a splat
 * made where n is, or -1 */
static int
splatarg(Slp *S, Node *n)
{
	Node *g;
	int x;

	if (n->op != Omul || !S->neon)
		return -1;
	for (x=0; x<2; x++) {
		g = &S->n[n->k[x]];
		if (g->kind == PGather && req(g->a, g->b)
		&& S->n[n->k[!x]].kind != PGather
		&& rtype(g->a) == RTmp && known(S, g->a) && !S->in[g->a.val]
		&& place0(S, g->a, g->b, g->blk) == n->blk) {
			g->folded = 1;
			return x;
		}
	}
	return -1;
}

/* does a node take gather m as a vector */
static int
usedwhole(Slp *S, int m)
{
	Node *n;
	uint y;
	int k;

	for (k=0; k<S->nn; k++) {
		n = &S->n[k];
		if (n->kind == PPhi) {
			for (y=0; y<n->p->narg; y++)
				if (n->pk[y] == m)
					return 1;
		} else if (n->kind == POp && (n->k[0] == m || n->k[1] == m)) {
			y = splatarg(S, n);
			if ((int)y < 0 || n->k[y] != m || n->k[!y] == m)
				return 1;
		}
	}
	return 0;
}

typedef struct {
	Ins *ins;        /* 0: the block stays as it is */
	uint nins;
	uint cap;
} New;

static void
put(Slp *S, Ins **pi, uint *pn, int op, Ref to, Ref a0, Ref a1, SigilType *ty)
{
	Ins i;

	(void)S;
	memset(&i, 0, sizeof i);
	i.op = op;
	i.cls = Kd;
	i.to = to;
	i.arg[0] = a0;
	i.arg[1] = a1;
	i.sigil_ty = ty;
	addins(pi, pn, &i);
}

/* the lanes of n that go in block b */
static void
lanes(Slp *S, Node *n, Blk *b, Ins **pi, uint *pn)
{
	Ref r;
	int l;

	for (l=0; l<2; l++) {
		r = l ? n->b : n->a;
		if (!isread(S, r) || lanein(S, n, r) != b)
			continue;
		put(S, pi, pn, Oqextd, r, n->v, getcon(l, S->fn),
			S->fn->tmp[r.val].sigil_ty);
		(*pi)[*pn-1].sigil_arg_ty[0] = S->vty;
	}
}

/* the graph's scalars out, its vectors in; 0, and no change, if some block
 * has no order for that */
static int
rewrite(Slp *S)
{
	Fn *fn = S->fn;
	Blk *b, **where;
	Node *n;
	Ins **ins, *i;
	uint *nins, k;
	Phi *p, **pp;
	int m, x, ok;
	uint y;

	ins = emalloc(fn->nblk * sizeof ins[0]);
	nins = emalloc(fn->nblk * sizeof nins[0]);
	where = emalloc(S->nn * sizeof where[0]);
	for (k=0; k<fn->nblk; k++)
		ins[k] = 0;
	for (m=0; m<S->nn; m++) {
		n = &S->n[m];
		n->v = newtmp("slp", Kd, fn);
		fn->tmp[n->v.val].sigil_ty = S->vty;
		where[m] = n->kind == PGather
			? place0(S, n->a, n->b, n->blk) : n->blk;
		ins[where[m]->id] = (Ins *)1;
		if (n->kind != PGather) {
			if (isread(S, n->a))
				ins[lanein(S, n, n->a)->id] = (Ins *)1;
			if (isread(S, n->b))
				ins[lanein(S, n, n->b)->id] = (Ins *)1;
		}
	}
	ok = 1;
	for (b=fn->start; b && ok; b=b->link) {
		if (!ins[b->id])
			continue;
		i = vnew(0, sizeof(Ins), PFn);
		k = 0;
		for (m=0; m<S->nn; m++)
			if (S->n[m].kind == PPhi || (S->n[m].kind == POp
			&& where[m] != b))
				lanes(S, &S->n[m], b, &i, &k);
		for (y=0; y<b->nins; y++) {
			Ref to = b->ins[y].to;

			if (rtype(to) != RTmp || to.val >= S->nt || !S->in[to.val]) {
				addins(&i, &k, &b->ins[y]);
				continue;
			}
			/* the vector stands where its first lane did */
			n = &S->n[S->in[to.val]-1];
			if (!req(n->a, to))
				continue;
			x = splatarg(S, n);
			if (x >= 0)
				put(S, &i, &k, Oqmuled, n->v, S->n[n->k[!x]].v,
					S->n[n->k[x]].a, S->vty);
			else {
				put(S, &i, &k, vecop(n->op), n->v,
					S->n[n->k[0]].v, S->n[n->k[1]].v, S->vty);
				i[k-1].contract = n->i->contract;
			}
			lanes(S, n, b, &i, &k);
		}
		for (m=0; m<S->nn; m++) {
			n = &S->n[m];
			if (n->kind != PGather || where[m] != b
			|| (n->folded && !usedwhole(S, m)))
				continue;
			x = req(n->a, n->b);
			put(S, &i, &k, x ? Oqsplatd : Oqunpcklq, n->v, n->a,
				x ? R : n->b, S->vty);
		}
		ok = order(fn, i, k);
		ins[b->id] = i;
		nins[b->id] = k;
	}
	if (ok) {
		for (b=fn->start; b; b=b->link) {
			if (!ins[b->id])
				continue;
			idup(b, ins[b->id], nins[b->id]);
			for (pp=&b->phi; (p=*pp);)
				if (p->to.val < S->nt && S->in[p->to.val])
					*pp = p->link;
				else
					pp = &p->link;
		}
		for (m=0; m<S->nn; m++) {
			n = &S->n[m];
			if (n->kind != PPhi)
				continue;
			p = alloc(sizeof *p);
			memset(p, 0, sizeof *p);
			p->to = n->v;
			p->cls = Kd;
			p->sigil_ty = S->vty;
			p->narg = n->p->narg;
			p->arg = vnew(p->narg, sizeof p->arg[0], PFn);
			p->blk = vnew(p->narg, sizeof p->blk[0], PFn);
			for (y=0; y<p->narg; y++) {
				p->arg[y] = S->n[n->pk[y]].v;
				p->blk[y] = n->p->blk[y];
			}
			p->link = n->blk->phi;
			n->blk->phi = p;
		}
	}
	free(ins);
	free(nins);
	free(where);
	return ok;
}

static void
init(Slp *S)
{
	Fn *fn = S->fn;
	Blk *b;
	Phi *p;
	uint k;

	S->nt = fn->ntmp;
	S->at = emalloc(S->nt * sizeof S->at[0]);
	S->def = emalloc(S->nt * sizeof S->def[0]);
	S->phi = emalloc(S->nt * sizeof S->phi[0]);
	S->in = emalloc(S->nt * sizeof S->in[0]);
	memset(S->at, 0, S->nt * sizeof S->at[0]);
	memset(S->def, 0, S->nt * sizeof S->def[0]);
	memset(S->phi, 0, S->nt * sizeof S->phi[0]);
	memset(S->in, 0, S->nt * sizeof S->in[0]);
	for (b=fn->start; b; b=b->link) {
		for (p=b->phi; p; p=p->link) {
			S->at[p->to.val] = b;
			S->phi[p->to.val] = p;
		}
		for (k=0; k<b->nins; k++)
			if (rtype(b->ins[k].to) == RTmp) {
				S->at[b->ins[k].to.val] = b;
				S->def[b->ins[k].to.val] = &b->ins[k];
			}
	}
}

static void
fini(Slp *S)
{
	free(S->at);
	free(S->def);
	free(S->phi);
	free(S->in);
}

static int
seed(Slp *S, Ins *i)
{
	Ref a = i->arg[0], b = i->arg[1];

	return i->op == Oadd && i->cls == Kd && matching(S, a, b)
		&& S->def[a.val] && S->def[a.val]->op == Omul
		&& S->at[a.val] == S->at[i->to.val];
}

/* the other sums of products of what the graph has in pairs */
static void
others(Slp *S)
{
	Blk *b;
	Ins *i, *m0, *m1;
	uint k;
	int n;

	for (b=S->fn->start; b; b=b->link)
		for (k=0; k<b->nins && !S->full; k++) {
			i = &b->ins[k];
			if (!seed(S, i) || S->in[i->arg[0].val]
			|| S->in[i->arg[1].val])
				continue;
			m0 = S->def[i->arg[0].val];
			m1 = S->def[i->arg[1].val];
			for (n=0; n<2; n++)
				if (fit(S, m0->arg[n], m1->arg[n]) < 3)
					break;
			if (n == 2)
				node(S, i->arg[0], i->arg[1], b);
		}
}

/* sums of a pair's two lanes, as one instruction */
static int
sumlanes(Fn *fn)
{
	Blk *b;
	Ins *i, *x, *y;
	int64_t l, m;
	int any = 0;

	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (i->op != Oadd || i->cls != Kd
			|| rtype(i->arg[0]) != RTmp || rtype(i->arg[1]) != RTmp
			|| fn->tmp[i->arg[0].val].nuse != 1
			|| fn->tmp[i->arg[1].val].nuse != 1)
				continue;
			x = fn->tmp[i->arg[0].val].def;
			y = fn->tmp[i->arg[1].val].def;
			if (!x || !y || x->op != Oqextd || y->op != Oqextd
			|| !req(x->arg[0], y->arg[0])
			|| !isconbits(fn, x->arg[1], &l)
			|| !isconbits(fn, y->arg[1], &m) || l + m != 1)
				continue;
			i->op = Oqsumd;
			i->arg[0] = x->arg[0];
			i->arg[1] = R;
			i->sigil_arg_ty[0] = x->sigil_arg_ty[0];
			i->sigil_arg_ty[1] = NULL;
			*x = (Ins){.op = Onop};
			*y = (Ins){.op = Onop};
			any = 1;
		}
	return any;
}

/* requires cfg, ssa form, use info, dominators, their depths and loop
 * weights; the use
 * info it leaves is right */
int
slp(Fn *fn)
{
	Slp S;
	Blk *b;
	Ins *i;
	uint k;
	int any, tried, dbg;
	double g;

	if (T.windows || T.apple || (strncmp(T.name, "amd64", 5) != 0
	&& strncmp(T.name, "arm64", 5) != 0))
		return 0;
	for (b=fn->start; b; b=b->link) {
		if (b->nins > MaxIns)
			return 0;
		for (k=0; k<b->nins; k++)
			if (b->ins[k].op == Omul && b->ins[k].cls == Kd)
				goto Some;
	}
	return 0;
Some:
	dbg = getenv("SIGIL_SLP_DEBUG") != 0;
	memset(&S, 0, sizeof S);
	S.fn = fn;
	S.neon = strncmp(T.name, "arm64", 5) == 0;
	S.vty = sigil_type_vec(stype_f64, 2);
	S.n = emalloc(MaxNode * sizeof S.n[0]);
	any = 0;
	tried = 0;
	init(&S);
	for (b=fn->start; b; b=b->link)
		for (k=0; k<b->nins && tried<MaxSeed; k++) {
			i = &b->ins[k];
			if (!seed(&S, i))
				continue;
			tried++;
			S.nn = S.full = 0;
			memset(S.in, 0, S.nt * sizeof S.in[0]);
			node(&S, i->arg[0], i->arg[1], b);
			others(&S);
			g = S.full ? 0 : gain(&S);
			if (dbg)
				fprintf(stderr, "slp: %s @%s: %d nodes, gain %g\n",
					fn->name, b->name, S.nn, g);
			if (g < 2.0 * b->loop || !rewrite(&S))
				continue;
			any = 1;
			filluse(fn);
			fini(&S);
			init(&S);
		}
	fini(&S);
	free(S.n);
	if (any && S.neon && sumlanes(fn))
		filluse(fn);
	return any;
}
