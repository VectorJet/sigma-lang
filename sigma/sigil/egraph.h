#include "sigil.h"

/* egraph.h: what the e-graph pass (egraph.c) and its rule table, constant
 * folder and SMT-LIB obligations (egrules.c) share */

enum { EgMat = 3 };  /* new instructions per rewritten one, at most */

static inline void *
erealloc(void *p, size_t n)
{
	p = realloc(p, n);
	if (!p)
		die("egraph: out of memory");
	return p;
}

/* generic operations */
enum {
	Gadd, Gsub, Gneg, Gmul, Gdiv, Grem, Gudiv, Gurem,
	Gand, Gor, Gxor, Gsar, Gshr, Gshl,
	Gsmulh, Gumulh,  /* the high word of the product (l only) */
	Gextsw, Gextuw,  /* w operand, l result */
	Gtrunc,          /* the low word of an l value (a copy at w) */
	Gceq, Gcne, Gcsge, Gcsgt, Gcsle, Gcslt, Gcuge, Gcugt, Gcule, Gcult,
	Gpow2,
	NG
};

#define GCMP(g) ((g) >= Gceq && (g) <= Gcult)

/* the QBE op of g at class k (compares: of operands of class k) */
static inline int
gop(int g, int k)
{
	static const int arith[] = {
		[Gadd] = Oadd, [Gsub] = Osub, [Gneg] = Oneg, [Gmul] = Omul,
		[Gdiv] = Odiv, [Grem] = Orem, [Gudiv] = Oudiv, [Gurem] = Ourem,
		[Gand] = Oand, [Gor] = Oor, [Gxor] = Oxor, [Gsar] = Osar,
		[Gshr] = Oshr, [Gshl] = Oshl,
		[Gsmulh] = Osmulh, [Gumulh] = Oumulh,
		[Gextsw] = Oextsw, [Gextuw] = Oextuw, [Gtrunc] = Ocopy,
	};

	if (GCMP(g))
		return (k == Kl ? Oceql : Oceqw) + (g - Gceq);
	return arith[g];
}

/* the generic operation of a QBE op, -1 for none; *k the operands' class
 * of a compare */
static inline int
opg(int op, int *k)
{
	int g;

	if (op >= Oceqw && op <= Ocultw) {
		*k = Kw;
		return Gceq + (op - Oceqw);
	}
	if (op >= Oceql && op <= Ocultl) {
		*k = Kl;
		return Gceq + (op - Oceql);
	}
	/* not Gtrunc: a copy is one only when it changes the class */
	for (g = Gadd; g <= Gextuw; g++)
		if (gop(g, Kw) == op)
			return g;
	return -1;
}

/* a op b = b op a: the matcher tries both orders of these, and nodes keep
 * their operands in class order (the comm rules prove it) */
static inline int
gcomm(int g)
{
	return g == Gadd || g == Gmul || g == Gand || g == Gor || g == Gxor
		|| g == Gceq || g == Gcne || g == Gsmulh || g == Gumulh;
}

static inline int
gunary(int g)
{
	return g == Gneg || g == Gpow2 || g == Gextsw || g == Gextuw
		|| g == Gtrunc;
}

static inline uint64_t
trunc_k(uint64_t v, int k)
{
	return k == Kl ? v : (uint64_t)(uint32_t)v;
}

static inline int64_t
sext_k(uint64_t v, int k)
{
	return k == Kl ? (int64_t)v : (int64_t)(int32_t)v;
}

typedef struct ERule ERule;
struct ERule {
	char *fam, *name, *lhs, *rhs;
	char *cond[3];
	char *only;     /* "l" or "w": the one class the rule is for */
	char *smtenum;  /* SMT: a constant proven one value of 0..W-1 at a
	                 * time (symbolic, the solver is slow), or 0 */
};


/* patterns */
enum { PVar, PCon, PLit, POp };

typedef struct Pat Pat;
struct Pat {
	int kind;
	int g;          /* POp */
	int v;          /* PVar, PCon: variable number */
	char sym;       /* PLit: 0, or 'W', 'N' (MIN), 'X' (MAX) */
	int64_t lit;
	Pat *a, *b;
};

enum { NVar = 8 };

typedef struct CRule CRule;
struct CRule {
	Pat *lhs, *rhs, *cond[3];
	char *var[NVar];
	int iscon[NVar];
	int vk[NVar];   /* the variable's class: -1 the rule's, else Kw/Kl */
	int only;       /* -1, or the one class the rule runs at */
	int enumc;      /* SMT: one query per sample of this constant, -1 */
	int enumw;      /* SMT: one query per value 0..W-1 of it, -1 */
	int nvar;
	int off, mutant;
};

enum { EgNRules = 160 };  /* the table's size, at most */

extern ERule eg_rules[];
extern CRule eg_crules[];
extern int eg_nrules;
void eg_rules_init(void);
int eg_fold(int g, int k, uint64_t a, uint64_t b, uint64_t *r);
int eg_pconst(Pat *);

/* the value of literal p, of class k, in a rule run at class rk: W, MIN
 * and MAX are always the rule's (its width, as the SMT obligations read
 * them), also where the value is a shift amount, of class w */
static inline uint64_t
plit(Pat *p, int rk, int k)
{
	switch (p->sym) {
	case 'W': return trunc_k(rk == Kl ? 64 : 32, k);
	case 'N': return trunc_k(rk == Kl ? 1ull << 63 : 0x80000000ull, k);
	case 'X': return trunc_k(rk == Kl ? (1ull << 63) - 1 : 0x7fffffffull, k);
	}
	return trunc_k(p->lit, k);
}

/* the operands' class of g's operand i at class k (shift amounts are w) */
static inline int
argk(int g, int i, int k)
{
	if (i == 1 && (g == Gshl || g == Gshr || g == Gsar))
		return Kw;
	if (g == Gextsw || g == Gextuw)
		return Kw;
	if (g == Gtrunc)
		return Kl;
	return k;
}


/* ---- the e-graph (egraph.c) ---------------------------------------------- */

enum {
	NLeaf = NG,      /* an opaque value: tmp at class cls */
	NConst,          /* the constant val (truncated to cls) */
	NAlias,          /* the temp `tmp` defined by an operation: never
	                  * extracted, only a place the value is available */
};

typedef struct ENode ENode;
struct ENode {
	int g;        /* a G* operation, or NLeaf, NConst, NAlias */
	int cls;      /* the result's class */
	int k;        /* the operands' class (compares; else cls) */
	int a, b;     /* children, classes (canonical when hashed) */
	uint64_t val; /* NConst */
	int tmp;      /* NLeaf, NAlias: the temp; else -1 */
	int next;     /* circular list of the class's nodes */
};

typedef struct EG EG;
struct EG {
	int round;
	int fires[EgNRules];     /* this round */
	int banned[EgNRules];    /* until this round */
	int bans[EgNRules];      /* so far */
	int skipped;           /* a rule was banned this round */
	int stale[EgNRules];     /* missed matches: match every node */
	uchar *dirt;           /* by class root: changed this round */
	uchar *hot;            /* by node: to match in this round */
	uint64_t *ops;         /* by class root: opbit()s of its nodes */
	int *roots;            /* eround(): by node, its class, its operands' */
	Fn *fn;
	ENode *n;
	int nn, cap;
	int *parent;
	int *hash;      /* open addressing: node + 1, 0 empty */
	uint nhash;
	int *cst;       /* the class's constant node, -1 none (by root) */
	int maxn;
	long work, maxwork;
	int pend, npend, cpend;
	int (*pu)[2];   /* unions waiting for the end of the round */
	int bad;
	int seeded;
	int last;
	int seen;    /* nodes before this one were matched last round */    /* the node eadd last found or made */  /* the seed is made: leaves leave the hash table */
};

typedef struct EgStats EgStats;
struct EgStats {
	long fns, seeds, nodes, rounds, work, rewrites, made, placed;
	long stopn, stopw, stopr;
	long fired[EgNRules];
	long rwork[EgNRules];  /* matching work, by rule */
};
extern EgStats eg_st;

/* a node kind's bit in EG.ops */
static inline uint64_t
opbit(int g)
{
	return 1ull << g;
}

static inline int
efind(EG *e, int c)
{
	int r, t;

	for (r = c; e->parent[r] != r; r = e->parent[r])
		;
	while (e->parent[c] != r) {
		t = e->parent[c];
		e->parent[c] = r;
		c = t;
	}
	return r;
}

/* the constant of class c: 1 and *v, or 0 */
static inline int
ecval(EG *e, int c, uint64_t *v)
{
	int n;

	n = e->cst[efind(e, c)];
	if (n < 0)
		return 0;
	*v = e->n[n].val;
	return 1;
}

static inline int
isaddr(Fn *fn, uint t)
{
	return sigil_type_is_address(fn->tmp[t].sigil_ty);
}

int eg_rewrite(EG *, int *tcls, int *tnode, uint ntmp);
int eg_place(EG *, int *tcls, int *tnode, uint ntmp);
