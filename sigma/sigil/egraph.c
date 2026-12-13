#include "all.h"
#include "sigil.h"
#include "egraph.h"

/* egraph.c: bounded equality saturation over a function's pure integer
 * values, after Fides's compiler/egraph.fd.
 *
 * Every pure integer operation (add .. shl and the integer compares of
 * class w or l) becomes an e-node; every other value (phis, loads, calls,
 * parameters, an l temp read at w) is a leaf. The rules of eg_rules[] (egrules.c)
 * are applied until nothing changes or a budget runs out (rounds, nodes,
 * work: all in proportion to the function's size, so the pass is linear).
 * Extraction gives each class its cheapest form; an instruction whose
 * class has a form cheaper than its own (tree cost) is rewritten in place
 * into it: a constant, a copy of an equal value that dominates it, or the
 * cheaper operation, made of values that dominate it (at most EgMat new
 * instructions are added before it for operands nothing computes yet).
 *
 * The rules, their pattern language and the SMT-LIB obligations proving
 * them are in egrules.c.
 *
 * Cost control: commutative nodes keep their operands in class order and
 * the matcher tries both orders (the comm rules are proven, not run); a
 * class with a constant matches only as that constant (folded operations
 * pile up in it); matching is semi-naive (a node is matched again only
 * when a class within three levels below it changed); a rule matching
 * more than EgMatchLimit times a round is banned for a while, longer each
 * time (egg's backoff scheduler), so the associative rules do not use up
 * the budget. -dE prints each function after the pass, with its budget.
 *
 * Switches: SIGIL_SKIP=egraph; SIGIL_EG_OFF=<rule|family>,... turns rules
 * off; SIGIL_EG_MUTATE=<rule> breaks one on purpose (for the SMT check:
 * its obligation must come back sat); SIGIL_EG_STATS=1 prints totals;
 * SIGIL_EG_PLACE=1 turns placement on (egextract.c eg_place, off by
 * default: it does not pay here). */

enum {
	EgMaxNodes = 20000,
	EgMaxRounds = 12,
	EgMatchLimit = 64,  /* fires of a rule per round before its ban */
	EgBanRounds = 2,    /* the first ban; each next one twice as long */
	EgGrowPerSeed = 16,
	EgGrowBase = 512,
	EgWorkPerSeed = 400,
	EgWorkBase = 20000,
	EgMaxWork = 4000000,
};

/* ---- the e-graph ------------------------------------------------------- */

static uint
nhashf(ENode *n)
{
	uint64_t h;

	h = n->g * 0x9e3779b1u + n->cls * 31 + n->k * 7;
	h = h * 0x100000001b3ull ^ (uint)n->a;
	h = h * 0x100000001b3ull ^ (uint)n->b;
	h = h * 0x100000001b3ull ^ n->val;
	h = h * 0x100000001b3ull ^ (uint)n->tmp;
	h ^= h >> 33;
	h *= 0xff51afd7ed558ccdull;
	h ^= h >> 33;
	return (uint)h;
}

static int
nsame(ENode *x, ENode *y)
{
	return x->g == y->g && x->cls == y->cls && x->k == y->k
		&& x->a == y->a && x->b == y->b && x->val == y->val
		&& x->tmp == y->tmp;
}

static void
hput(EG *e, int id)
{
	uint h;

	for (h = nhashf(&e->n[id]) & (e->nhash - 1); e->hash[h];
	h = (h + 1) & (e->nhash - 1))
		;
	e->hash[h] = id + 1;
}

static int
hget(EG *e, ENode *n)
{
	uint h;
	int id;

	for (h = nhashf(n) & (e->nhash - 1); (id = e->hash[h]); h = (h + 1) & (e->nhash - 1))
		if (nsame(&e->n[id - 1], n))
			return id - 1;
	return -1;
}

/* is node i in the hash table? An alias is never looked up (one per
 * temp), and leaves only while the seed is made */
static int
hashed(EG *e, int i)
{
	int g;

	g = e->n[i].g;
	return g != NAlias && (g != NLeaf || !e->seeded);
}

static void
hrehash(EG *e, uint size)
{
	int i;

	free(e->hash);
	e->nhash = size;
	e->hash = emalloc(size * sizeof e->hash[0]);
	for (i = 0; i < e->nn; i++)
		if (hashed(e, i))
			hput(e, i);
}

/* the class of node n, added unless it is there; -1 when the budget is
 * used up */
static int
eadd(EG *e, ENode n)
{
	int id;

	if (n.g < NLeaf) {
		n.a = n.a >= 0 ? efind(e, n.a) : -1;
		n.b = n.b >= 0 ? efind(e, n.b) : -1;
		n.tmp = -1;
		if (gcomm(n.g) && n.b < n.a) {
			id = n.a;
			n.a = n.b;
			n.b = id;
		}
	}
	if (n.g == NConst)
		n.val = trunc_k(n.val, n.cls);
	if (n.g != NAlias) {
		id = hget(e, &n);
		if (id >= 0) {
			e->last = id;
			return efind(e, id);
		}
	}
	if (e->nn >= e->maxn)
		return -1;
	if (e->nn == e->cap) {
		e->cap *= 2;
		e->n = erealloc(e->n, e->cap * sizeof e->n[0]);
		e->parent = erealloc(e->parent, e->cap * sizeof e->parent[0]);
		e->cst = erealloc(e->cst, e->cap * sizeof e->cst[0]);
		e->dirt = erealloc(e->dirt, e->cap);
		e->ops = erealloc(e->ops, e->cap * sizeof e->ops[0]);
	}
	id = e->nn++;
	e->last = id;
	n.next = id;
	e->n[id] = n;
	e->parent[id] = id;
	e->cst[id] = n.g == NConst ? id : -1;
	e->dirt[id] = 1;
	e->ops[id] = opbit(n.g);
	if ((uint)e->nn * 2 > e->nhash)
		hrehash(e, e->nhash * 2);
	else if (hashed(e, id))
		hput(e, id);
	return id;
}

static int
econst(EG *e, uint64_t v, int k)
{
	return eadd(e, (ENode){.g = NConst, .cls = k, .k = k, .a = -1, .b = -1,
		.val = v, .tmp = -1});
}

static int
eunion(EG *e, int a, int b)
{
	int t;

	a = efind(e, a);
	b = efind(e, b);
	if (a == b)
		return 0;
	if (e->cst[a] >= 0 && e->cst[b] >= 0
	&& e->n[e->cst[a]].val != e->n[e->cst[b]].val) {
		/* two constants equal: a rule is wrong */
		e->bad = 1;
		return 0;
	}
	if (b < a) {
		t = a;
		a = b;
		b = t;
	}
	e->parent[b] = a;
	e->dirt[a] = 1;
	if (e->cst[a] < 0)
		e->cst[a] = e->cst[b];
	e->ops[a] |= e->ops[b];
	t = e->n[a].next;
	e->n[a].next = e->n[b].next;
	e->n[b].next = t;
	return 1;
}

/* congruence: rehash with canonical children until no two nodes of
 * different classes are the same */
static void
erebuild(EG *e)
{
	int i, j, again;
	ENode *n;

	do {
		again = 0;
		memset(e->hash, 0, e->nhash * sizeof e->hash[0]);
		for (i = 0; i < e->nn; i++) {
			e->work++;
			n = &e->n[i];
			if (!hashed(e, i))
				continue;
			if (n->g < NLeaf) {
				n->a = n->a >= 0 ? efind(e, n->a) : -1;
				n->b = n->b >= 0 ? efind(e, n->b) : -1;
				if (gcomm(n->g) && n->b < n->a) {
					j = n->a;
					n->a = n->b;
					n->b = j;
				}
			}
			j = hget(e, n);
			if (j >= 0) {
				if (eunion(e, i, j))
					again = 1;
			} else
				hput(e, i);
		}
	} while (again && !e->bad);
}

/* ---- matching ---------------------------------------------------------- */

typedef struct Bind Bind;
struct Bind {
	int cls[NVar];   /* -1 unbound; PCon: its class */
	uint64_t val[NVar];
	int set[NVar];
};

typedef struct Goal Goal;
struct Goal {
	Pat *p;
	int c;   /* the class it must match */
	int k;   /* the class (width) of the value */
};

enum { NGoal = 16 };

static EG *me;
static CRule *mr;
static int mk, mroot;
static int allconst;  /* eg_selftest: peval reads variables too */

static void fire(Bind *);
static int mcls, mres;  /* collapse(): the result's class, the right side */

static void solve1(Goal *gs, int ng, Bind *b, Goal g);

/* match the goals gs[0..ng) (a stack: the last first). The stack is
 * shared down the recursion, not copied: a call writes its subgoals
 * over the goal it takes off and at the slot above it, and puts that
 * goal back before it returns, so its caller's goals are as they were */
static void
solve(Goal *gs, int ng, Bind *b)
{
	Goal g;

	if (me->work >= me->maxwork || me->bad)
		return;
	me->work++;
	eg_st.rwork[mr - eg_crules]++;
	if (ng == 0) {
		fire(b);
		return;
	}
	g = gs[ng - 1];
	solve1(gs, ng - 1, b, g);
	gs[ng - 1] = g;
}

static void
solve1(Goal *gs, int ng, Bind *b, Goal g)
{
	ENode n;
	uint64_t v;
	int c, i, s;

	c = efind(me, g.c);
	switch (g.p->kind) {
	case PVar:
		if (b->set[g.p->v]) {
			if (efind(me, b->cls[g.p->v]) == c)
				solve(gs, ng, b);
			return;
		}
		b->set[g.p->v] = 1;
		b->cls[g.p->v] = c;
		solve(gs, ng, b);
		b->set[g.p->v] = 0;
		return;
	case PCon:
		if (!ecval(me, c, &v))
			return;
		if (b->set[g.p->v]) {
			if (b->val[g.p->v] == trunc_k(v, g.k))
				solve(gs, ng, b);
			return;
		}
		b->set[g.p->v] = 1;
		b->cls[g.p->v] = c;
		b->val[g.p->v] = trunc_k(v, g.k);
		solve(gs, ng, b);
		b->set[g.p->v] = 0;
		return;
	case PLit:
		if (ecval(me, c, &v) && trunc_k(v, g.k) == plit(g.p, mk, g.k))
			solve(gs, ng, b);
		return;
	}
	if (g.p->g == Gpow2) {
		/* a constant 1 << s */
		if (!ecval(me, c, &v) || !v || (v & (v - 1)))
			return;
		for (s = 0; (1ull << s) != v; s++)
			;
		g.p = g.p->a;
		if (b->set[g.p->v]) {
			if (b->val[g.p->v] == (uint64_t)s)
				solve(gs, ng, b);
			return;
		}
		b->set[g.p->v] = 1;
		b->cls[g.p->v] = -1;
		b->val[g.p->v] = s;
		solve(gs, ng, b);
		b->set[g.p->v] = 0;
		return;
	}
	if (ng + 2 > NGoal)
		return;
	/* a constant's class holds every operation folded into it: those
	 * forms are never cheaper than the constant, and matching them
	 * costs much (constants match PCon and PLit) */
	if (me->cst[c] >= 0)
		return;
	/* every node of the class with the operation */
	i = c;
	do {
		n = me->n[i];
		if (n.g == g.p->g && n.k == g.k && (GCMP(n.g) || n.cls == g.k)) {
			gs[ng] = (Goal){g.p->a, n.a, argk(n.g, 0, g.k)};
			if (g.p->b) {
				gs[ng + 1] = (Goal){g.p->b, n.b, argk(n.g, 1, g.k)};
				solve(gs, ng + 2, b);
				if (gcomm(n.g) && n.a != n.b) {
					gs[ng] = (Goal){g.p->a, n.b, g.k};
					gs[ng + 1] = (Goal){g.p->b, n.a, g.k};
					solve(gs, ng + 2, b);
				}
			} else
				solve(gs, ng + 1, b);
		}
		/* the class's list may have grown meanwhile (new nodes are
		 * classes of their own until the round's end): next of i */
		i = me->n[i].next;
	} while (i != c && me->work < me->maxwork);
}

/* a constant expression's value: 1 and *v, or 0 */
static int
peval(Pat *p, Bind *b, int k, uint64_t *v)
{
	uint64_t x, y;

	switch (p->kind) {
	case PLit:
		*v = plit(p, mk, k);
		return 1;
	case PCon:
		*v = trunc_k(b->val[p->v], k);
		return 1;
	case PVar:
		/* eg_selftest: every variable has a value */
		if (!allconst)
			return 0;
		*v = trunc_k(b->val[p->v], k);
		return 1;
	}
	if (p->g == Gpow2) {
		/* eg_selftest: the constant (pow2 s) matched */
		if (!allconst)
			return 0;
		*v = trunc_k(1ull << (b->val[p->a->v] & 63), k);
		return 1;
	}
	if (!peval(p->a, b, argk(p->g, 0, k), &x))
		return 0;
	y = 0;
	if (p->b && !peval(p->b, b, argk(p->g, 1, k), &y))
		return 0;
	return eg_fold(p->g, k, x, y, v);
}

/* the class of the right side p at class k (cls: the root's result
 * class), -1 when it cannot be made */
static int
pinst(Pat *p, Bind *b, int k, int cls)
{
	uint64_t v;
	int a, c;

	if (eg_pconst(p)) {
		if (!peval(p, b, k, &v))
			return -1;
		return econst(me, v, p->kind == POp && GCMP(p->g) ? cls : k);
	}
	if (p->kind == PVar)
		return b->cls[p->v];
	a = pinst(p->a, b, argk(p->g, 0, k), cls);
	if (a < 0)
		return -1;
	c = -1;
	if (p->b) {
		c = pinst(p->b, b, argk(p->g, 1, k), cls);
		if (c < 0)
			return -1;
	}
	return eadd(me, (ENode){.g = p->g, .cls = GCMP(p->g) ? cls : k, .k = k,
		.a = a, .b = c, .tmp = -1});
}

static void
fire(Bind *b)
{
	uint64_t v;
	int c, r, cls;

	for (c = 0; c < 3 && mr->cond[c]; c++)
		if (!peval(mr->cond[c], b, mk, &v) || !v)
			return;
	cls = mroot >= 0 ? me->n[mroot].cls : mcls;
	if (GCMP(mr->lhs->g) && eg_pconst(mr->rhs)
	&& !(mr->rhs->kind == POp && GCMP(mr->rhs->g))) {
		/* a compare's constant: 1 unless 0, of the result's class */
		if (!peval(mr->rhs, b, mk, &v))
			return;
		r = econst(me, v != 0, cls);
	} else
		r = pinst(mr->rhs, b, mk, cls);
	if (r < 0)
		return;
	if (mroot < 0) {
		/* collapse(): the first right side found */
		if (mres < 0)
			mres = r;
		return;
	}
	if (me->npend == me->cpend) {
		me->cpend = me->cpend ? 2 * me->cpend : 256;
		me->pu = erealloc(me->pu, me->cpend * sizeof me->pu[0]);
	}
	me->pu[me->npend][0] = mroot;
	me->pu[me->npend][1] = r;
	me->npend++;
	eg_st.fired[mr - eg_crules]++;
	me->fires[mr - eg_crules]++;
}

/* the rules whose right side is an operand of the left one or a
 * constant: an instruction they match needs no node of its own */
static uchar collapses[EgNRules];

static int
pvarconst(Pat *p)
{
	return p->kind == PVar || eg_pconst(p);
}

/* the rules that run, by the operation at their left side's root:
 * byrule[byop[g] .. byop[g+1]] */
static int byop[NG + 1], byrule[EgNRules];

/* the multiply overflow tests stay products where the target multiplies
 * wide natively (arm64: smulh/umulh, smull + cmp sxtw): the range test's
 * two constants cost more there than the multiply */
static int
mulhoff(int r)
{
	return strcmp(eg_rules[r].fam, "mulh") == 0
		&& strncmp(T.name, "arm64", 5) == 0;
}

/* what a class must hold for a pattern to match it: an operation's
 * bit (opbit), the constant bit for a constant, 0 for anything */
static uint64_t needa[EgNRules], needb[EgNRules];

static uint64_t
pneed(Pat *p)
{
	switch (p->kind) {
	case PCon:
	case PLit:
		return opbit(NConst);
	case POp:
		return opbit(p->g == Gpow2 ? NConst : p->g);
	}
	return 0;
}

/* rule r's left side can match operands whose classes hold the
 * operations ma and mb (EG.ops): they hold what its operand patterns
 * start with (a superset: solve() decides) */
static inline int
canmatch(int r, uint64_t ma, uint64_t mb)
{
	return (!needa[r] || (ma & needa[r])) && (!needb[r] || (mb & needb[r]));
}

static void
byop_init(void)
{
	static int done;
	int g, r, n;

	if (done)
		return;
	done = 1;
	n = 0;
	for (g = 0; g < NG; g++) {
		byop[g] = n;
		for (r = 0; r < eg_nrules; r++)
			if (!eg_crules[r].off && !mulhoff(r) && eg_crules[r].lhs->g == g)
				byrule[n++] = r;
	}
	byop[NG] = n;
	for (r = 0; r < eg_nrules; r++) {
		collapses[r] = pvarconst(eg_crules[r].rhs);
		needa[r] = pneed(eg_crules[r].lhs->a);
		needb[r] = eg_crules[r].lhs->b ? pneed(eg_crules[r].lhs->b) : 0;
	}
}

/* the class an instruction g(a, b) (operands' class k, result class cls)
 * equals by a collapsing rule, or -1: what combine() did by hand for
 * a+b-b, x^x, x*1, ... done with the proven rules, before the node is
 * made, so the e-graph stays as small as the IR combine left */
static int
collapse(EG *e, int g, int k, int cls, int a, int b)
{
	Goal gs[NGoal];  /* solve() pushes subgoals onto it */
	Bind bd;
	int ri, r, s;

	me = e;
	mroot = -1;
	mcls = cls;
	mres = -1;
	mk = k;
	for (ri = byop[g]; ri < byop[g + 1] && mres < 0; ri++) {
		r = byrule[ri];
		if (!collapses[r])
			continue;
		mr = &eg_crules[r];
		if (mr->only >= 0 && mr->only != k)
			continue;
		for (s = 0; s < (gcomm(g) && a != b ? 2 : 1) && mres < 0; s++) {
			memset(&bd, 0, sizeof bd);
			gs[0] = (Goal){mr->lhs->a, s ? b : a, s ? k : argk(g, 0, k)};
			if (mr->lhs->b) {
				gs[1] = (Goal){mr->lhs->b, s ? a : b, s ? k : argk(g, 1, k)};
				solve(gs, 2, &bd);
			} else
				solve(gs, 1, &bd);
		}
	}
	return mres;
}

/* one round: every rule on every node there was at its start */
static int
eround(EG *e)
{
	int ri;
	Goal gs[NGoal];
	Bind b;
	ENode n;
	int i, r, nn, any, k, anystale;
	uint64_t ma, mb;
	int *rt;

	me = e;
	nn = e->nn;
	e->npend = 0;
	e->skipped = 0;
	memset(e->fires, 0, sizeof e->fires);
	/* semi-naive: a match is new only where some class it reads
	 * changed in the last round; the deepest left side reads four
	 * levels down, so the change goes three classes up */
	e->hot = erealloc(e->hot, nn);
	/* the classes of each node and of its operands (no union happens
	 * until the round's end); an operand-less node reads its own */
	e->roots = erealloc(e->roots, 3 * nn * sizeof e->roots[0]);
	rt = e->roots;
	for (i = 0; i < nn; i++) {
		n = e->n[i];
		rt[3 * i] = efind(e, i);
		if (n.g < NLeaf) {
			rt[3 * i + 1] = efind(e, n.a);
			rt[3 * i + 2] = n.b >= 0 ? efind(e, n.b) : rt[3 * i + 1];
		} else
			rt[3 * i + 1] = rt[3 * i + 2] = -1;
	}
	for (i = 0; i < nn; i++)
		e->dirt[i] = e->dirt[rt[3 * i]];
	for (r = 0; r < 3; r++)
		for (i = 0; i < nn; i++)
			if (rt[3 * i + 1] >= 0 && (e->dirt[rt[3 * i + 1]]
			|| e->dirt[rt[3 * i + 2]]))
				e->dirt[rt[3 * i]] = 1;
	for (i = 0; i < nn; i++)
		/* a node made in the last round is new to every rule */
		e->hot[i] = rt[3 * i + 1] >= 0 && (e->dirt[rt[3 * i + 1]]
			|| e->dirt[rt[3 * i + 2]] || e->round == 0 || i >= e->seen);
	memset(e->dirt, 0, (uint)nn);
	e->seen = nn;
	/* a rule cut off last round (stale) matches every node; else only
	 * hot nodes match, and only they can fold: a node whose operands
	 * did not change folded (or did not) last round already */
	anystale = 0;
	for (r = 0; r < eg_nrules; r++)
		if (e->stale[r])
			anystale = 1;
	for (i = 0; i < nn && e->work < e->maxwork; i++) {
		if (!e->hot[i] && !anystale)
			continue;
		n = e->n[i];
		if (n.g >= NLeaf || e->cst[efind(e, i)] >= 0)
			continue;
		/* constant folding of the node's operands */
		if (n.a >= 0 && e->hot[i]) {
			uint64_t x, y, v;
			y = 0;
			if (ecval(e, n.a, &x) && (n.b < 0 || ecval(e, n.b, &y))
			&& eg_fold(n.g, n.k, x, y, &v)) {
				int c = econst(e, v, n.cls);
				if (c >= 0) {
					if (e->npend == e->cpend) {
						e->cpend = e->cpend ? 2 * e->cpend : 256;
						e->pu = erealloc(e->pu, e->cpend * sizeof e->pu[0]);
					}
					e->pu[e->npend][0] = i;
					e->pu[e->npend][1] = c;
					e->npend++;
				}
			}
		}
		ma = e->ops[efind(e, n.a)];
		mb = n.b >= 0 ? e->ops[efind(e, n.b)] : 0;
		for (ri = byop[n.g]; ri < byop[n.g + 1]; ri++) {
			r = byrule[ri];
			mr = &eg_crules[r];
			if (!e->hot[i] && !e->stale[r])
				continue;
			/* backoff (egg's scheduler): a rule that matches too
			 * often this round is banned for a while, so the
			 * associative ones do not take the whole budget */
			if (e->banned[r] > e->round) {
				e->skipped = 1;
				e->stale[r] = 2;
				continue;
			}
			if (e->fires[r] > EgMatchLimit << e->bans[r]) {
				e->banned[r] = e->round + 1 + (EgBanRounds << e->bans[r]);
				e->bans[r]++;
				e->skipped = 1;
				e->stale[r] = 2;
				continue;
			}
			k = n.k;
			if ((!GCMP(n.g) && n.cls != k) || (mr->only >= 0 && mr->only != k))
				continue;
			mk = k;
			mroot = i;
			if (canmatch(r, ma, mb)) {
				memset(&b, 0, sizeof b);
				gs[0] = (Goal){mr->lhs->a, n.a, argk(n.g, 0, k)};
				if (mr->lhs->b) {
					gs[1] = (Goal){mr->lhs->b, n.b, argk(n.g, 1, k)};
					solve(gs, 2, &b);
				} else
					solve(gs, 1, &b);
			}
			if (mr->lhs->b) {
				if (gcomm(n.g) && n.a != n.b && canmatch(r, mb, ma)) {
					memset(&b, 0, sizeof b);
					gs[0] = (Goal){mr->lhs->a, n.b, k};
					gs[1] = (Goal){mr->lhs->b, n.a, k};
					solve(gs, 2, &b);
				}
			}
		}
	}
	any = 0;
	for (i = 0; i < e->npend; i++)
		if (eunion(e, e->pu[i][0], e->pu[i][1]))
			any = 1;
	if (any)
		erebuild(e);
	/* a rule cut off or banned this round matches everything the next
	 * round it runs, and then only what changed */
	for (r = 0; r < eg_nrules; r++)
		if (e->stale[r] == 1)
			e->stale[r] = 0;
		else if (e->stale[r] == 2 && e->banned[r] <= e->round + 1)
			e->stale[r] = 1;
	if (e->work >= e->maxwork)
		memset(e->stale, 0, sizeof e->stale);
	e->round++;
	/* a banned rule may still have something to say */
	return any || e->skipped;
}

EgStats eg_st;

/* ---- the pass ---------------------------------------------------------- */

static void
eg_stats(void)
{
	int r;

	fprintf(stderr, "egraph: %ld functions, %ld seed nodes, %ld nodes, %ld rounds, "
		"%ld work, %ld rewritten, %ld made, %ld placed; stopped by rounds %ld nodes %ld work %ld\n",
		eg_st.fns, eg_st.seeds, eg_st.nodes, eg_st.rounds, eg_st.work,
		eg_st.rewrites, eg_st.made, eg_st.placed, eg_st.stopr, eg_st.stopn, eg_st.stopw);
	for (r = 0; r < eg_nrules; r++)
		if (eg_st.fired[r] || eg_st.rwork[r])
			fprintf(stderr, "egraph:   %-14s %8ld fired %10ld work\n", eg_rules[r].name,
				eg_st.fired[r], eg_st.rwork[r]);
}

static int
icls(int k)
{
	return k == Kw || k == Kl;
}

void
egraph(Fn *fn)
{
	static int statson = -1;
	EG e;
	Blk *b;
	Ins *i;
	Phi *p;
	uchar *ndef;
	int *tcls, *tnode;
	uint t, ntmp, bi, nins;
	int g, k, ka, a, bb, c, nd, rounds, seed, ch, sat, chg;

	a = bb = -1;
	sat = chg = 0;
	nins = 0;

	eg_rules_init();
	byop_init();
	if (statson < 0) {
		statson = getenv("SIGIL_EG_STATS") != 0;
		if (statson)
			atexit(eg_stats);
	}
	for (bi = 0; bi < fn->nblk; bi++)
		if (fn->rpo[bi]->id != bi)
			return;
	ntmp = fn->ntmp;
	/* SSA values only: a temp defined twice is no single value */
	ndef = emalloc(ntmp);
	for (b = fn->start; b; b = b->link) {
		for (p = b->phi; p; p = p->link)
			if (rtype(p->to) == RTmp && ndef[p->to.val] < 2)
				ndef[p->to.val]++;
		for (i = b->ins; i < &b->ins[b->nins]; i++)
			if (rtype(i->to) == RTmp && ndef[i->to.val] < 2)
				ndef[i->to.val]++;
		nins += b->nins;
	}
	for (t = Tmp0; t < ntmp; t++)
		if (ndef[t] > 1 && icls(fn->tmp[t].cls)) {
			free(ndef);
			return;
		}

	memset(&e, 0, sizeof e);
	e.fn = fn;
	/* a seed node or two per instruction, then growth */
	e.cap = 64;
	while ((uint)e.cap < 3 * nins)
		e.cap *= 2;
	e.n = emalloc(e.cap * sizeof e.n[0]);
	e.parent = emalloc(e.cap * sizeof e.parent[0]);
	e.cst = emalloc(e.cap * sizeof e.cst[0]);
	e.dirt = emalloc(e.cap);
	e.ops = emalloc(e.cap * sizeof e.ops[0]);
	e.nhash = 2 * e.cap;
	e.hash = emalloc(e.nhash * sizeof e.hash[0]);
	e.maxn = EgMaxNodes;
	e.maxwork = EgMaxWork;
	tcls = emalloc(ntmp * sizeof tcls[0]);
	tnode = emalloc(ntmp * sizeof tnode[0]);
	for (t = 0; t < ntmp; t++)
		tcls[t] = tnode[t] = -1;

	/* the seed: one node per pure operation, a leaf per other value */
#define LEAF(tv, kk) eadd(&e, (ENode){.g = NLeaf, .cls = (kk), .k = (kk), \
	.a = -1, .b = -1, .tmp = (tv)})
	for (bi = 0; bi < fn->nblk; bi++) {
		b = fn->rpo[bi];
		for (p = b->phi; p; p = p->link)
			if (rtype(p->to) == RTmp && icls(p->cls))
				tcls[p->to.val] = LEAF(p->to.val, p->cls);
		for (i = b->ins; i < &b->ins[b->nins]; i++) {
			if (rtype(i->to) != RTmp || !icls(i->cls))
				continue;
			t = i->to.val;
			g = opg(i->op, &ka);
			if (isaddr(fn, t))
				g = -1;
			if (g >= 0) {
				k = GCMP(g) ? ka : i->cls;
				for (c = 0; c < 2; c++) {
					Ref r = i->arg[c];
					int kk = argk(g, c, k), v = -1;
					int64_t x;
					if (c == 1 && gunary(g))
						break;
					if (isconbits(fn, r, &x))
						v = econst(&e, (uint64_t)x, kk);
					else if (rtype(r) == RTmp && r.val >= Tmp0
					&& !isaddr(fn, r.val)) {
						if (tcls[r.val] >= 0 && fn->tmp[r.val].cls == kk)
							v = tcls[r.val];
						else if (tcls[r.val] >= 0 && kk == Kw
						&& fn->tmp[r.val].cls == Kl
						&& (g == Gextsw || g == Gextuw))
							/* the low word of an l value */
							v = eadd(&e, (ENode){.g = Gtrunc, .cls = Kw,
								.k = Kw, .a = tcls[r.val], .b = -1,
								.tmp = -1});
						else
							v = LEAF(r.val, kk);
					}
					if (v < 0) {
						g = -1;
						break;
					}
					if (c == 0)
						a = v;
					else
						bb = v;
				}
			}
			if (g >= 0 && (c = collapse(&e, g, k, i->cls, a,
			gunary(g) ? -1 : bb)) >= 0) {
				nd = eadd(&e, (ENode){.g = NAlias, .cls = i->cls, .k = i->cls,
					.a = -1, .b = -1, .tmp = t});
				if (nd < 0)
					goto out;
				eunion(&e, nd, c);
				tcls[t] = efind(&e, nd);
				tnode[t] = -2;
				sat = 1;
			} else if (g >= 0) {
				nd = eadd(&e, (ENode){.g = g, .cls = i->cls, .k = k,
					.a = a, .b = gunary(g) ? -1 : bb, .tmp = -1});
				/* the node made from the instruction itself (its
				 * operands may have been swapped into class order) */
				tnode[t] = e.last;
				c = eadd(&e, (ENode){.g = NAlias, .cls = i->cls, .k = i->cls,
					.a = -1, .b = -1, .tmp = t});
				if (nd < 0 || c < 0)
					goto out;
				eunion(&e, nd, c);
				tcls[t] = efind(&e, c);
			} else if (i->op == Ocopy && !isaddr(fn, t)) {
				int64_t x;
				Ref r = i->arg[0];
				c = eadd(&e, (ENode){.g = NAlias, .cls = i->cls, .k = i->cls,
					.a = -1, .b = -1, .tmp = t});
				if (c < 0)
					goto out;
				if (isconbits(fn, r, &x))
					eunion(&e, c, econst(&e, x, i->cls));
				else if (rtype(r) == RTmp && r.val >= Tmp0
				&& tcls[r.val] >= 0 && fn->tmp[r.val].cls == i->cls
				&& !isaddr(fn, r.val))
					eunion(&e, c, tcls[r.val]);
				else if (rtype(r) == RTmp && r.val >= Tmp0
				&& tcls[r.val] >= 0 && i->cls == Kw
				&& fn->tmp[r.val].cls == Kl && !isaddr(fn, r.val)) {
					/* a w copy of an l value: its low word */
					nd = eadd(&e, (ENode){.g = Gtrunc, .cls = Kw,
						.k = Kw, .a = tcls[r.val], .b = -1, .tmp = -1});
					if (nd < 0)
						goto out;
					eunion(&e, c, nd);
				} else {
					eunion(&e, c, LEAF(t, i->cls));
				}
				tcls[t] = efind(&e, c);
			} else
				tcls[t] = LEAF(t, i->cls);
			if (tcls[t] < 0)
				goto out;
		}
	}
#undef LEAF
	if (e.bad)
		goto out;

	/* the budgets, in proportion to the seed */
	seed = e.nn;
	e.seeded = 1;
	e.maxn = seed * EgGrowPerSeed + EgGrowBase;
	if (e.maxn > EgMaxNodes)
		e.maxn = EgMaxNodes;
	e.maxwork = (long)seed * EgWorkPerSeed + EgWorkBase;
	if (e.maxwork > EgMaxWork)
		e.maxwork = EgMaxWork;
	eg_st.fns++;
	eg_st.seeds += seed;
	for (rounds = 0; rounds < EgMaxRounds; rounds++) {
		ch = eround(&e);
		if (e.bad)
			goto out;
		if (!ch)
			break;
		sat = 1;
		if (e.nn >= e.maxn) {
			eg_st.stopn++;
			break;
		}
		if (e.work >= e.maxwork) {
			eg_st.stopw++;
			break;
		}
	}
	if (rounds == EgMaxRounds)
		eg_st.stopr++;
	eg_st.rounds += rounds;
	eg_st.nodes += e.nn;
	eg_st.work += e.work;

	/* nothing learnt: the seed's own forms are what extraction gives */
	if (!sat)
		goto out;
	chg = eg_place(&e, tcls, tnode, ntmp);
	chg |= eg_rewrite(&e, tcls, tnode, ntmp);
	if (chg)
		filluse(fn);
	if (debug['E']) {
		fprintf(stderr, "\n> After e-graph rewrites (%d seed nodes, %d nodes of %d, "
			"%d rounds, work %ld of %ld):\n", seed, e.nn, e.maxn, rounds,
			e.work, e.maxwork);
		printfn(fn, stderr);
	}
out:
	free(e.n);
	free(e.parent);
	free(e.cst);
	free(e.dirt);
	free(e.ops);
	free(e.roots);
	free(e.hot);
	free(e.hash);
	free(e.pu);
	free(tcls);
	free(tnode);
	free(ndef);
}

static int
powvar(Pat *p)
{
	int v;

	if (p->kind != POp)
		return -1;
	if (p->g == Gpow2)
		return p->a->v;
	if ((v = powvar(p->a)) >= 0)
		return v;
	return p->b ? powvar(p->b) : -1;
}

/* The pass's own reading of the rule table against the SMT obligations'
 * one: for every rule and class, random operands meeting the conditions
 * give equal values on both sides when evaluated as the pass evaluates
 * them (peval: operand classes, W/MIN/MAX, folding). The obligations
 * prove the rules as written; this checks the pass applies those rules
 * (a shift amount's (sub W 1) once came out at w, 31 for 63). The number
 * of rules that disagree (mutants excepted), each reported. */
int
eg_selftest(void)
{
	static const int64_t samp[] = {
		0, 1, 2, 3, 7, 31, 32, 63, 64, -1, -2, -7, 127, -128, 255,
		2147483647, -2147483647 - 1, 4294967295ll, INT64_MAX, INT64_MIN,
	};
	enum { NS = sizeof samp / sizeof samp[0], NTry = 3000 };
	CRule *r;
	Bind b;
	uint64_t seed, lv, rv, cv;
	int n, k, t, v, c, ok, bad, nbad, w, lb, rb;

	eg_rules_init();
	seed = 0x9e3779b97f4a7c15ull;
	nbad = 0;
	allconst = 1;
	for (n = 0; n < eg_nrules; n++) {
		r = &eg_crules[n];
		bad = 0;
		for (k = Kw; k <= Kl && !bad; k++) {
			if (r->only >= 0 && r->only != k)
				continue;
			w = k == Kl ? 64 : 32;
			mk = k;
			for (t = 0; t < NTry && !bad; t++) {
				memset(&b, 0, sizeof b);
				for (v = 0; v < r->nvar; v++) {
					seed ^= seed << 13;
					seed ^= seed >> 7;
					seed ^= seed << 17;
					switch (seed % 3) {
					case 0: b.val[v] = (seed >> 8) % (w + 3); break;
					case 1: b.val[v] = samp[(seed >> 8) % NS]; break;
					default: b.val[v] = seed * 0x2545f4914f6cdd1dull;
					}
					/* x, y the same now and then (x - x, x ^ x ...) */
					if (v && (seed >> 40) % 5 == 0)
						b.val[v] = b.val[v - 1];
				}
				/* (pow2 s) matches only a constant 1 << s, s < W */
				if ((v = powvar(r->lhs)) >= 0)
					b.val[v] %= w;
				ok = 1;
				for (c = 0; c < 3 && r->cond[c] && ok; c++)
					ok = peval(r->cond[c], &b, k, &cv) && cv;
				if (!ok)
					continue;
				lb = peval(r->lhs, &b, k, &lv);
				rb = peval(r->rhs, &b, k, &rv);
				if (!lb || !rb)
					continue;  /* a division that traps */
				if (GCMP(r->lhs->g)) {
					lv = lv != 0;
					rv = rv != 0;
				} else {
					lv = trunc_k(lv, k);
					rv = trunc_k(rv, k);
				}
				if (lv != rv) {
					bad = 1;
					if (!r->mutant) {
						fprintf(stderr, "egraph: rule %s at %c: the pass "
							"makes %llu of %llu", eg_rules[n].name,
							k == Kl ? 'l' : 'w', (unsigned long long)rv,
							(unsigned long long)lv);
						for (v = 0; v < r->nvar; v++)
							fprintf(stderr, " %s=%llu", r->var[v],
								(unsigned long long)b.val[v]);
						fprintf(stderr, "\n");
					}
				}
			}
		}
		if (bad && !r->mutant)
			nbad++;
	}
	allconst = 0;
	return nbad;
}
