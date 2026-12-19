/* Loop vectorizer (-O2, amd64 SysV / arm64): innermost counted loops of
 * unit-stride loads and stores and lane-wise arithmetic run 16 bytes at a
 * time.
 *
 *   P:  ...                         P:  ...
 *       jmp H                           jmp G
 *   H:  i = phi P:i0, B:i1          G:  hoisted invariant loads
 *       c = cslt i, n                   nm = sub n, VF-1
 *       jnz c, B, X                     ok = n can lose VF-1, bounds hold,
 *   B:  x = load a + i*s                     no overlap
 *       (check -> panic block)          splats of loop invariants
 *       ...                             jnz ok, VH, H
 *       store y, b + i*s            VH: v = phi G:i0, VB:v1
 *       i1 = add i, 1                   jnz (cslt v, nm), VB, VX
 *       jmp H                       VB: the body on 16-byte vectors
 *                                       v1 = add v, VF ; jmp VH
 *                                   VX: jmp H
 *                                   H:  i = phi G:i0, B:i1, VX:v
 *
 * The scalar loop is left as it was: it runs the remaining iterations (or
 * all of them when the guard fails), so nothing about it needs proving, and
 * it still raises every panic it would have.
 *
 * The body is a chain of blocks whose side exits go to panic blocks (they
 * end in hlt).  The checks allowed on those exits are the two Sigma emits
 * for a counted loop over a slice or array:
 *   bounds    jnz (cuge i, len), panic, next      len loop-invariant
 *   overflow  of i + 1: (i ^ i1) & (i1 ^ 1) < 0     never true while i < n
 * The vector loop drops both: G requires i0 >= 0 and n <=u len for every
 * bounds check, so every index the vector loop touches is in bounds.
 *
 * Loop-invariant loads in the body (a slice's pointer and length, read
 * from the stack slot the frontend keeps the slice in) move to G when the
 * slot's address never escapes and nothing in the loop stores to it.
 *
 * Legality: every address is base + i*s with a loop-invariant base and s
 * the access size (one lane size per loop); every other value is lane-wise
 * in i or loop-invariant (splatted); no value of the body is used outside
 * it except by its panic blocks.  Accesses through one base touch the same
 * element in the same iteration, so they keep their scalar order lane by
 * lane.  Two different bases, one of them stored through, must be 16 or
 * more bytes apart (|b - a| >= VF*s): distinct stack allocations are;
 * otherwise G tests it.  Lane-wise float arithmetic rounds exactly as the
 * scalar code does (no reassociation: reductions are not vectorized).
 *
 * SIGIL_NOLV=1 turns the pass off; SIGIL_LV_DEBUG=1 prints its decisions. */
#include "all.h"
#include "sigil.h"

enum {
	KNone,
	KIdx,   /* the index i */
	KOff,   /* i * s */
	KAddr,  /* base + i * s */
	KVec,   /* a lane-wise value */
	KInv,   /* loop-invariant, computed in the body: hoisted to G */
	KChk,   /* a check's condition (or a part of one) */
	KOv1,   /* i ^ i1 */
	KOv2,   /* i1 ^ 1 */
	KOv3,   /* (i ^ i1) & (i1 ^ 1) */
	KMask,  /* a lane-wise compare: a mask (inv: of the opposite) */
	KRed,   /* a reduction's accumulator (a phi of H) */
	KRedOp, /* acc' = op(acc, x): the reduction step */
};

typedef struct {
	int kind;
	int scale;      /* KOff / KAddr: bytes per element */
	Ref base;       /* KAddr */
	int64_t off;    /* KAddr: base + i * s + off */
	Ref nv;         /* the value in G (KInv) or the vector loop */
	int inv;        /* KMask: nv holds the negated condition */
} LV;

enum { NBody = 16, NAcc = 32, NBnd = 8, NDia = 4, NSt = 8, NRed = 4 };

/* a reduction: acc = phi P:a0, B:a1 in H, a1 = op(acc, x) in the body,
 * x lane-wise.  The vector loop keeps VF partial results in v (from the
 * identity) and VX folds them into a0.  Wrapping integer add / and / or /
 * xor are exact in any order; a float sum only with --reassoc */
enum { NStep = 4 };

typedef struct {
	Phi *p;
	Ref a0;
	Ins *step;      /* the last step, whose value the phi takes */
	Ins *stp[NStep]; /* acc1 = op(acc, x1), acc2 = op(acc1, x2), ... */
	int nstp;
	int op;
	Ref v, vn;      /* the vector accumulator in VH and after the steps */
	Ref vs[NStep];  /* after each step but the last */
} Red;

/* an if/else (or a one-armed if) in the body, if-converted: both arms run
 * lane-wise, the join's phis become selects, and the arms' stores (one to
 * the same element in each arm, in the same order) one store of a select */
typedef struct {
	Ref cond;       /* the branch's KMask: true goes to arm t */
	Blk *t, *f, *j; /* arms (one may be 0) and the join */
	Blk *hd;        /* the block that branches */
	Ins *st[2][NSt]; /* stores of the true / false arm */
	int nst[2];
} Dia;

typedef struct { Ref base; int st; int64_t off; } Acc;

/* one candidate loop.  shape() fills the first group from the CFG,
 * classify() and legal() the second, transform() the third; a REJECT()
 * anywhere in the analysis leaves the function untouched */
typedef struct {
	Fn *fn;
	int debug;
	int *root;      /* the alloc a temp's address derives from, or 0 */
	char *escaped;

	/* shape: H, the body chain, its diamonds, the index and reductions */
	Blk *h, *x, *pb, *last;
	Blk *body[NBody];
	int nbody;
	int arm[NBody];  /* body[k] is arm 0 (true) / 1 (false) of
	                  * dia[armd[k]], or -1 */
	int armd[NBody];
	int joind[NBody]; /* body[k] joins dia[joind[k]], or -1 */
	Dia dia[NDia];
	int ndia;
	Ins *cmp;
	Ref iphi, inext, i0, n;
	int sgn;        /* the bound is signed */
	Red red[NRed];
	int nred;

	/* classification of the body's values */
	LV *lv;
	int lane;       /* lane bytes, 0 until the first vector value */
	int lfloat;
	int bail[NBody]; /* body[k]'s panic exit is lane-wise: the vector
	                  * loop leaves to the scalar one when any lane
	                  * would take it */
	Acc acc[NAcc];
	int nacc;
	Ref bnd[NBnd];
	int nbnd;
	Ins *inc;
	int nst;

	/* transform */
	int vf;
	SigilType *vty;
	Blk *g, *vh, *vb, *vx; /* G is where splats go */
	Ref iv, ivn, nm;
	int uidx;       /* the index is a lane value: vi = [i, i+1, ...] */
	int uidx1;      /* so is i + 1 */
	Ref vi, vin, vi1;
	Ref *sp;        /* invariant, its splat; pairs */
	int nsp;
} LoopVec;

static int
reject(LoopVec *L, int line)
{
	if (L->debug)
		fprintf(stderr, "loopvec %s: reject line %d\n", L->fn->name, line);
	return 0;
}
#define REJECT() return reject(L, __LINE__)

static int
inbody(LoopVec *L, uint bid)
{
	int k;

	if (bid == L->h->id)
		return 1;
	for (k=0; k<L->nbody; k++)
		if (L->body[k]->id == bid)
			return 1;
	return 0;
}

/* a value that does not change in the loop */
static int
invariant(LoopVec *L, Ref r)
{
	Fn *fn = L->fn;

	if (rtype(r) == RCon)
		return fn->con[r.val].type == CBits;
	if (rtype(r) != RTmp || r.val < Tmp0)
		return 0;
	if (req(r, L->iphi))
		return 0;
	if (L->lv && L->lv[r.val].kind == KInv)
		return 1;
	return fn->tmp[r.val].ndef == 1 && !inbody(L, fn->tmp[r.val].bid);
}

/* an invariant as it is known outside the loop */
static Ref
vref(LoopVec *L, Ref r)
{
	if (rtype(r) == RTmp && L->lv[r.val].kind == KInv)
		return L->lv[r.val].nv;
	return r;
}

static int
setlane(LoopVec *L, int bytes, int fl)
{
	if (!L->lane) {
		L->lane = bytes;
		L->lfloat = fl;
		return 1;
	}
	return L->lane == bytes && L->lfloat == fl;
}

static int
kbytes(int k)
{
	return KWIDE(k) ? 8 : 4;
}

/* the 16-byte op of a lane-wise scalar op, or -1 */
static int
qop(LoopVec *L, int op)
{
	int ix = L->lane == 4 ? 0 : 1;

	if (L->lfloat)
		switch (op) {
		case Oadd: return ix ? Oqaddd : Oqadds;
		case Osub: return ix ? Oqsubd : Oqsubs;
		case Omul: return ix ? Oqmuld : Oqmuls;
		case Odiv: return ix ? Oqdivd : Oqdivs;
		default: return -1;
		}
	switch (op) {
	case Oadd: return ix ? Oqaddl : Oqaddw;
	case Osub: return ix ? Oqsubl : Oqsubw;
	case Oand: return Oqand;
	case Oor:  return Oqor;
	case Oxor: return Oqxor;
	default: return -1;
	}
}

static int
qsplat(LoopVec *L)
{
	if (L->lfloat)
		return L->lane == 4 ? Oqsplats : Oqsplatd;
	return L->lane == 4 ? Oqsplatw : Oqsplatl;
}

static int
isvec(LoopVec *L, Ref r)
{
	return rtype(r) == RTmp && r.val >= Tmp0 && L->lv[r.val].kind == KVec;
}

/* the index i or i + 1 as a lane value (integer lanes; a 4-byte lane
 * holds its low 32 bits, as a w instruction reads it) */
static int
isidx(LoopVec *L, Ref r)
{
	if (!L->lane || L->lfloat || skip("lvidx"))
		return 0;
	if (req(r, L->iphi)) {
		L->uidx = 1;
		return 1;
	}
	if (!req(L->inext, R) && req(r, L->inext)) {
		L->uidx = L->uidx1 = 1;
		return 1;
	}
	return 0;
}

static int
isvecx(LoopVec *L, Ref r)
{
	return isvec(L, r) || isidx(L, r);
}

/* a vector operand: a vector value of the body or an invariant */
static int
vecarg(LoopVec *L, Ref r)
{
	return isvecx(L, r) || invariant(L, r);
}

static int
kindof(LoopVec *L, Ref r)
{
	if (rtype(r) != RTmp || r.val < Tmp0)
		return KNone;
	return L->lv[r.val].kind;
}

static Ins *
add(Blk *b, int op, int k, Ref to, Ref a0, Ref a1)
{
	Ins i;

	i = (Ins){.op = op, .cls = k, .to = to, .arg = {a0, a1}};
	addins(&b->ins, &b->nins, &i);
	return &b->ins[b->nins-1];
}

/* add a 16-byte instruction (its value of the loop's vector type) */
static Ins *
addq(LoopVec *L, Blk *b, int op, Ref to, Ref a0, Ref a1)
{
	Ins *ni;

	ni = add(b, op, Kd, to, a0, a1);
	ni->sigil_ty = L->vty;
	return ni;
}

static Ref
tmp(LoopVec *L, int k)
{
	return newtmp("lv", k, L->fn);
}

static Ref
vtmp(LoopVec *L)
{
	Ref r = newtmp("lvq", Kd, L->fn);

	L->fn->tmp[r.val].sigil_ty = L->vty;
	return r;
}

static Phi *
newphi(Ref to, int cls, int n)
{
	Phi *p;

	p = alloc(sizeof *p);
	memset(p, 0, sizeof *p);
	p->to = to;
	p->cls = cls;
	p->arg = vnew(n, sizeof p->arg[0], PFn);
	p->blk = vnew(n, sizeof p->blk[0], PFn);
	p->narg = n;
	return p;
}

static int
isallocdef(Fn *fn, Ref r)
{
	Ins *d;

	if (rtype(r) != RTmp)
		return 0;
	d = fn->tmp[r.val].def;
	return d && isalloc(d->op);
}

/* root[t]: the alloc temp t's value is an address in (through copies and
 * constant adds); escaped[a]: a's address is used other than to load or
 * store through it, so a store through any pointer may reach it */
static void
fillroots(Fn *fn, int **rootp, char **escapedp)
{
	Blk *b;
	Ins *i;
	Phi *p;
	int it, k, a, rt, *root;
	char *escaped;
	uint n;
	int64_t c;

	root = emalloc(fn->ntmp * sizeof root[0]);
	escaped = emalloc(fn->ntmp);
	memset(root, 0, fn->ntmp * sizeof root[0]);
	memset(escaped, 0, fn->ntmp);
	for (it=0; it<2; it++)
		for (b=fn->start; b; b=b->link)
			for (i=b->ins; i<&b->ins[b->nins]; i++) {
				if (rtype(i->to) != RTmp)
					continue;
				/* a stack slot, or the callee's own copy of an
				 * aggregate argument (a slice's pointer + length) */
				if (isalloc(i->op) || i->op == Oparc)
					root[i->to.val] = i->to.val;
				else if (i->op == Ocopy && rtype(i->arg[0]) == RTmp)
					root[i->to.val] = root[i->arg[0].val];
				else if (i->op == Oadd && i->cls == Kl
				&& rtype(i->arg[0]) == RTmp
				&& isconbits(fn, i->arg[1], &c))
					root[i->to.val] = root[i->arg[0].val];
			}
	for (b=fn->start; b; b=b->link) {
		for (p=b->phi; p; p=p->link)
			for (n=0; n<p->narg; n++)
				if (rtype(p->arg[n]) == RTmp && root[p->arg[n].val])
					escaped[root[p->arg[n].val]] = 1;
		if (rtype(b->jmp.arg) == RTmp && root[b->jmp.arg.val])
			escaped[root[b->jmp.arg.val]] = 1;
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			for (k=0; k<2; k++) {
				if (rtype(i->arg[k]) != RTmp
				|| !(a = root[i->arg[k].val]))
					continue;
				if (isload(i->op) && k == 0)
					continue;
				if (isstore(i->op) && k == 1)
					continue;
				rt = rtype(i->to) == RTmp ? root[i->to.val] : 0;
				if (rt == a && (i->op == Ocopy
				|| (i->op == Oadd && k == 0)))
					continue;
				escaped[a] = 1;
			}
	}
	*rootp = root;
	*escapedp = escaped;
}

/* the lane-wise compare of a scalar compare: *qo the q op, *sw to swap
 * its operands, *inv when the mask is of the opposite condition (integer
 * lanes only: a float compare with a NaN is false both ways) */
static int
qcmpinfo(LoopVec *L, int op, int *qo, int *sw, int *inv)
{
	int ix = L->lane == 4 ? 0 : 1;

	*sw = *inv = 0;
	if (L->lfloat) {
		int lt = ix ? Oqcltd : Oqclts, le = ix ? Oqcled : Oqcles;

		switch (op) {
		case Oclts: case Ocltd: *qo = lt; return 1;
		case Ocles: case Ocled: *qo = le; return 1;
		case Ocgts: case Ocgtd: *qo = lt; *sw = 1; return 1;
		case Ocges: case Ocged: *qo = le; *sw = 1; return 1;
		case Oceqs: case Oceqd: *qo = ix ? Oqceqd : Oqceqs; return 1;
		case Ocnes: case Ocned: *qo = ix ? Oqcned : Oqcnes; return 1;
		default: return 0;
		}
	}
	/* 8-byte lanes: pcmpgtq / pcmpeqq are not SSE2 */
	if (ix && strncmp(T.name, "arm64", 5) != 0)
		return 0;
	{
		int gt = ix ? Oqcmpgtl : Oqcmpgtw, eq = ix ? Oqcmpeql : Oqcmpeqw;

		switch (op) {
		case Ocsgtw: case Ocsgtl: *qo = gt; return 1;
		case Ocsltw: case Ocsltl: *qo = gt; *sw = 1; return 1;
		case Ocslew: case Ocslel: *qo = gt; *inv = 1; return 1;
		case Ocsgew: case Ocsgel: *qo = gt; *sw = 1; *inv = 1; return 1;
		case Oceqw: case Oceql: *qo = eq; return 1;
		case Ocnew: case Ocnel: *qo = eq; *inv = 1; return 1;
		default: return 0;
		}
	}
}

/* a compare the vector loop can make lane-wise, on this loop's lanes */
static int
qcmpok(LoopVec *L, Ins *i)
{
	int qo, sw, inv, w, fl;

	if (!iscmp(i->op, &w, &qo))
		return 0;
	w = argcls(i, 0);
	fl = KBASE(w) == 1;
	/* a vector operand has set the lanes already */
	if (!L->lane || L->lane != kbytes(w) || L->lfloat != fl)
		return 0;
	return qcmpinfo(L, i->op, &qo, &sw, &inv);
}

/* a reduction op whose order does not matter */
static int
redok(LoopVec *L, int op)
{
	if (L->lfloat)
		return reassoc && (op == Oadd || op == Omul);
	return op == Oadd || op == Oand || op == Oor || op == Oxor;
}

/* uses of r outside the body (after the loop) */
static uint
usesout(LoopVec *L, Ref r)
{
	Tmp *t = &L->fn->tmp[r.val];
	Use *u;
	uint m, n;
	int k;

	n = 0;
	for (u=t->use, m=0; m<t->nuse; m++, u++) {
		for (k=0; k<L->nbody; k++)
			if (L->body[k]->id == u->bid)
				break;
		if (k == L->nbody)
			n++;
	}
	return n;
}

/* op's identity, as a constant of the loop's lanes */
static Ref
redid(LoopVec *L, int op)
{
	Con c;

	if (L->lfloat) {
		double d = op == Omul ? 1.0 : 0.0;
		float f = (float)d;

		c = (Con){.type = CBits};
		if (L->lane == 8)
			c.bits.d = d;
		else {
			c.bits.i = 0;
			c.bits.s = f;
		}
		return newcon(&c, L->fn);
	}
	return getcon(op == Oand ? -1 : 0, L->fn);
}

static int
ispanic(Blk *b)
{
	return b && b->jmp.type == Jhlt;
}

/* ---- shape: the CFG around H ---- */

/* body[nbody++] = b */
static int
addbody(LoopVec *L, Blk *b, int arm, int armd, int joind)
{
	if (L->nbody == NBody)
		return 0;
	L->arm[L->nbody] = arm;
	L->armd[L->nbody] = armd;
	L->joind[L->nbody] = joind;
	L->body[L->nbody++] = b;
	return 1;
}

/* b ends in jnz c, T, F where T and F jump to J (or one of them is J
 * itself): record the diamond, add its arms to the body, and set *jn */
static int
shape_diamond(LoopVec *L, Blk *b, Blk **jn)
{
	Blk *bt = b->s1, *bf = b->s2, *ab;
	int j;

	if (L->ndia == NDia || ispanic(bf))
		REJECT();
	if (bt->jmp.type == Jjmp && bf->jmp.type == Jjmp
	&& bt->s1 == bf->s1 && bt->s1 != L->h)
		*jn = bt->s1;
	else if (bt->jmp.type == Jjmp && bt->s1 == bf) {
		*jn = bf;
		bf = 0;
	} else if (bf->jmp.type == Jjmp && bf->s1 == bt) {
		*jn = bt;
		bt = 0;
	} else
		REJECT();
	L->dia[L->ndia] = (Dia){.cond = b->jmp.arg, .t = bt, .f = bf,
		.j = *jn, .hd = b};
	for (j=0; j<2; j++) {
		ab = j ? bf : bt;
		if (!ab)
			continue;
		if (ab->npred != 1 || ab->phi || ab == L->h || ab == L->x
		|| !addbody(L, ab, j, L->ndia, -1))
			REJECT();
	}
	L->ndia++;
	return 1;
}

/* the body: a chain from H's true edge back to H whose side exits panic,
 * with if/else diamonds (and one-armed ifs) in it */
static int
shape_body(LoopVec *L)
{
	Blk *b, *jn;
	int k;

	for (b=L->h->s1, k=-1;;) {
		/* k: the diamond b joins, or -1 */
		if (!b || b == L->h || b == L->x
		|| b->npred != (k >= 0 ? 2u : 1u) || (b->phi && k < 0)
		|| !addbody(L, b, -1, 0, k))
			REJECT();
		k = -1;
		if (b->jmp.type == Jjmp && b->s1 == L->h)
			return 1;
		if (b->jmp.type != Jjnz)
			REJECT();
		if (ispanic(b->s1)) {
			if (b->s2 == L->h)
				return 1;
			b = b->s2;
			continue;
		}
		if (!shape_diamond(L, b, &jn))
			return 0;
		k = L->ndia - 1;
		b = jn;
	}
}

/* H: its preheader P, its one compare i < n, the index phi and the
 * reductions' phis */
static int
shape_header(LoopVec *L)
{
	Blk *h = L->h, *pb;
	Ins *i, *cmp;
	Phi *vp, *ph;

	L->last = L->body[L->nbody-1];
	pb = h->pred[0] == L->last ? h->pred[1] : h->pred[0];
	L->pb = pb;
	if (h->pred[0] != L->last && h->pred[1] != L->last)
		REJECT();
	/* P may branch: G takes its edge to H */
	if (inbody(L, pb->id) || pb->nsw || (pb->s1 == h && pb->s2 == h)
	|| (pb->jmp.type != Jjmp && pb->jmp.type != Jjnz
	    && !INRANGE(pb->jmp.type, Jjf, Jjf1)))
		REJECT();
	cmp = 0;
	for (i=h->ins; i<&h->ins[h->nins]; i++)
		if (i->op != Onop) {
			if (cmp)
				REJECT();
			cmp = i;
		}
	if (!cmp || !req(cmp->to, h->jmp.arg))
		REJECT();
	L->cmp = cmp;
	/* the index phi, and reductions */
	ph = 0;
	for (vp=h->phi; vp; vp=vp->link) {
		if (vp->narg != 2)
			REJECT();
		if (req(vp->to, cmp->arg[0])) {
			ph = vp;
			continue;
		}
		if (L->nred == NRed)
			REJECT();
		L->red[L->nred++] = (Red){.p = vp,
			.a0 = vp->blk[0] == pb ? vp->arg[0] : vp->arg[1]};
	}
	if (!ph || ph->cls != Kl)
		REJECT();
	L->iphi = ph->to;
	L->i0 = ph->blk[0] == pb ? ph->arg[0] : ph->arg[1];
	L->inext = ph->blk[0] == L->last ? ph->arg[0] : ph->arg[1];
	if (cmp->op == Ocsltl)
		L->sgn = 1;
	else if (cmp->op == Ocultl)
		L->sgn = 0;
	else
		REJECT();
	L->n = cmp->arg[1];
	if (!invariant(L, L->n) || !invariant(L, L->i0))
		REJECT();
	if (L->fn->tmp[cmp->to.val].nuse != 1)
		REJECT();
	return 1;
}

static int
shape(LoopVec *L)
{
	Blk *h = L->h;

	if (h->npred != 2 || h->jmp.type != Jjnz || !h->phi)
		REJECT();
	L->x = h->s2;
	return shape_body(L) && shape_header(L);
}

/* ---- classify: what each value of the body is ---- */

/* a join: its phis select, the arms' stores pair up */
static int
classify_join(LoopVec *L, Blk *b, Dia *d)
{
	LV *lv = L->lv;
	Phi *p;
	Ins *s0, *s1;
	int k;

	for (p=b->phi; p; p=p->link) {
		if (p->narg != 2 || !setlane(L, kbytes(p->cls), KBASE(p->cls) == 1)
		|| !vecarg(L, p->arg[0]) || !vecarg(L, p->arg[1]))
			REJECT();
		lv[p->to.val].kind = KVec;
	}
	if (d->nst[0] != d->nst[1])
		REJECT();
	for (k=0; k<d->nst[0]; k++) {
		s0 = d->st[0][k];
		s1 = d->st[1][k];
		if (s0->op != s1->op
		|| !req(lv[s0->arg[1].val].base, lv[s1->arg[1].val].base)
		|| lv[s0->arg[1].val].off != lv[s1->arg[1].val].off)
			REJECT();
	}
	return 1;
}

/* a store to base + i*s of a lane-wise value */
static int
classify_store(LoopVec *L, int bi, Ins *i)
{
	Ref r = i->arg[1];
	int sz = storesz(i), fl, arm;
	Dia *d;

	if (kindof(L, r) != KAddr || L->lv[r.val].scale != sz || sz < 4)
		REJECT();
	fl = i->op == Ostores || i->op == Ostored;
	if (!setlane(L, sz, fl) || !vecarg(L, i->arg[0]) || L->nacc == NAcc)
		REJECT();
	L->acc[L->nacc++] = (Acc){L->lv[r.val].base, 1, L->lv[r.val].off};
	L->nst++;
	arm = L->arm[bi];
	if (arm >= 0) {
		d = &L->dia[L->armd[bi]];
		if (d->nst[arm] == NSt)
			REJECT();
		d->st[arm][d->nst[arm]++] = i;
	}
	return 1;
}

/* a reduction step: acc' = op(acc, x), one of a chain of the same op */
static int
redarg(LoopVec *L, Ref r)
{
	int k = kindof(L, r);
	return k == KRed || k == KRedOp;
}

static int
classify_redstep(LoopVec *L, Ins *i)
{
	Fn *fn = L->fn;
	Red *rd;
	Ref r, a;
	int j, k;

	j = redarg(L, i->arg[0]) ? 0 : 1;
	r = i->arg[j];
	for (k=0; k<L->nred; k++) {
		rd = &L->red[k];
		if (rd->step)
			continue;
		if (rd->nstp ? req(rd->stp[rd->nstp-1]->to, r) : req(rd->p->to, r))
			break;
	}
	if (k == L->nred)
		REJECT();
	rd = &L->red[k];
	a = rd->p->blk[0] == L->last ? rd->p->arg[0] : rd->p->arg[1];
	if (rd->nstp == NStep || rd->p->cls != i->cls
	|| !setlane(L, kbytes(i->cls), KBASE(i->cls) == 1)
	|| !isvecx(L, i->arg[j^1])
	|| !redok(L, i->op) || (rd->nstp && i->op != rd->op)
	|| fn->tmp[i->to.val].nuse != 1
	|| fn->tmp[r.val].nuse != 1 + (rd->nstp ? 0 : usesout(L, r)))
		REJECT();
	rd->stp[rd->nstp++] = i;
	rd->op = i->op;
	if (req(a, i->to))
		rd->step = i;
	L->lv[i->to.val].kind = KRedOp;
	return 1;
}

/* the parts of i + 1's overflow check, (i ^ i1) & (i1 ^ 1) < 0: the
 * kind i has as one of them, or KNone */
static int
ovkind(LoopVec *L, Ins *i)
{
	int64_t cv;
	int j;

	if (i->op == Oxor && i->cls == Kl) {
		if ((req(i->arg[0], L->iphi) && req(i->arg[1], L->inext))
		|| (req(i->arg[1], L->iphi) && req(i->arg[0], L->inext)))
			return KOv1;
		for (j=0; j<2; j++)
			if (req(i->arg[j], L->inext)
			&& isconbits(L->fn, i->arg[j^1], &cv) && cv == 1)
				return KOv2;
	}
	if (i->op == Oand && i->cls == Kl
	&& ((kindof(L, i->arg[0]) == KOv1 && kindof(L, i->arg[1]) == KOv2)
	 || (kindof(L, i->arg[0]) == KOv2 && kindof(L, i->arg[1]) == KOv1)))
		return KOv3;
	if (i->op == Ocsltl && kindof(L, i->arg[0]) == KOv3
	&& isconbits(L->fn, i->arg[1], &cv) && cv == 0)
		return KChk;
	return KNone;
}

/* an instruction of body[bi] other than a store */
static int
classify_ins(LoopVec *L, int bi, Ins *i)
{
	Fn *fn = L->fn;
	LV *lv = L->lv;
	Ref r, a;
	int t, sz, j, k;
	int64_t cv;

	/* an arm runs for every lane: nothing in it may fault */
	if (L->arm[bi] >= 0 && isload(i->op))
		REJECT();
	if (rtype(i->to) == RTmp && i->to.val >= Tmp0 && L->arm[bi] < 0
	&& (redarg(L, i->arg[0]) || redarg(L, i->arg[1])))
		return classify_redstep(L, i);
	if (rtype(i->to) == RTmp && i->to.val >= Tmp0
	&& qcmpok(L, i) && vecarg(L, i->arg[0]) && vecarg(L, i->arg[1])
	&& (isvec(L, i->arg[0]) || isvec(L, i->arg[1]))) {
		lv[i->to.val].kind = KMask;
		return 1;
	}
	if (rtype(i->to) != RTmp || i->to.val < Tmp0)
		REJECT();
	t = i->to.val;
	if (req(i->to, L->inext)) {
		if (i->op != Oadd || i->cls != Kl || !req(i->arg[0], L->iphi)
		|| !isconbits(fn, i->arg[1], &cv) || cv != 1)
			REJECT();
		L->inc = i;
		return 1;
	}
	/* loop invariants computed in the body: copies, constant
	 * offsets, and loads from a slot nothing in the loop stores */
	if ((i->op == Ocopy && invariant(L, i->arg[0]))
	|| (i->op == Oadd && invariant(L, i->arg[0]) && invariant(L, i->arg[1]))) {
		lv[t].kind = KInv;
		return 1;
	}
	if (i->op == Oload && invariant(L, i->arg[0])
	&& rtype(i->arg[0]) == RTmp && L->root[i->arg[0].val]
	&& !L->escaped[L->root[i->arg[0].val]]) {
		lv[t].kind = KInv;
		return 1;
	}
	/* the checks: bounds (cuge i, len) and i + 1's overflow */
	if (i->op == Ocugel && req(i->arg[0], L->iphi) && invariant(L, i->arg[1])
	&& L->nbnd < NBnd) {
		lv[t].kind = KChk;
		L->bnd[L->nbnd++] = i->arg[1];
		return 1;
	}
	if ((k = ovkind(L, i)) != KNone) {
		lv[t].kind = k;
		return 1;
	}
	/* i * s, as a shift or a multiply */
	if ((i->op == Oshl || i->op == Omul) && i->cls == Kl
	&& (req(i->arg[0], L->iphi) || req(i->arg[0], L->inext))
	&& isconbits(fn, i->arg[1], &cv)) {
		sz = i->op == Oshl ? (cv >= 2 && cv <= 3 ? 1 << cv : 0) : (int)cv;
		if (sz != 4 && sz != 8)
			REJECT();
		/* (i + 1) * s is i * s + s */
		lv[t] = (LV){.kind = KOff, .scale = sz,
			.off = req(i->arg[0], L->inext) ? sz : 0};
		return 1;
	}
	if (i->op == Oadd && i->cls == Kl)
		for (j=0; j<2; j++) {
			r = i->arg[j];
			a = i->arg[j^1];
			if (kindof(L, r) == KOff && invariant(L, a)) {
				lv[t] = (LV){.kind = KAddr,
					.scale = lv[r.val].scale, .base = a,
					.off = lv[r.val].off};
				return 1;
			}
			/* x[i + 1]: a displacement (idxwide.c) */
			if (kindof(L, r) == KAddr && isconbits(fn, a, &cv)
			&& cv == (int32_t)cv) {
				lv[t] = lv[r.val];
				lv[t].off += cv;
				return 1;
			}
		}
	if (i->op == Ocopy && kindof(L, i->arg[0]) == KAddr) {
		lv[t] = lv[i->arg[0].val];
		return 1;
	}
	if (i->op == Oload) {
		r = i->arg[0];
		sz = kbytes(i->cls);
		if (kindof(L, r) != KAddr || lv[r.val].scale != sz
		|| !setlane(L, sz, KBASE(i->cls) == 1) || L->nacc == NAcc)
			REJECT();
		L->acc[L->nacc++] = (Acc){lv[r.val].base, 0, lv[r.val].off};
		lv[t].kind = KVec;
		return 1;
	}
	if (!setlane(L, kbytes(i->cls), KBASE(i->cls) == 1)
	|| qop(L, i->op) < 0 || !vecarg(L, i->arg[0]) || !vecarg(L, i->arg[1])
	|| (!isvecx(L, i->arg[0]) && !isvecx(L, i->arg[1])))
		REJECT();
	lv[t].kind = KVec;
	return 1;
}

/* a side exit on a check; or on a lane-wise condition before any store,
 * where the vector loop bails out to the scalar one (which redoes the
 * iteration and panics at the right element); a diamond on a mask */
static int
classify_exit(LoopVec *L, int bi)
{
	Blk *b = L->body[bi];
	int k = kindof(L, b->jmp.arg);

	if (b->jmp.type == Jjnz && ispanic(b->s1)) {
		if (k == KMask && !L->nst)
			L->bail[bi] = 1;
		else if (k != KChk)
			REJECT();
	} else if (b->jmp.type == Jjnz && k != KMask)
		REJECT();
	return 1;
}

static int
classify(LoopVec *L)
{
	Blk *b;
	Ins *i;
	int bi, k;

	/* copies of the index (ivwiden leaves `%e =l copy %i` where an
	 * extension was) read the index itself in the body */
	for (bi=0; bi<L->nbody; bi++)
		for (i=L->body[bi]->ins; i<&L->body[bi]->ins[L->body[bi]->nins]; i++) {
			Ref t;
			Blk *b2;
			Ins *j;
			uint inb, m;
			int bj, a;
			if (i->op != Ocopy || i->cls != Kl || !req(i->arg[0], L->iphi)
			|| rtype(i->to) != RTmp)
				continue;
			t = i->to;
			inb = 0;
			for (bj=0; bj<L->nbody; bj++) {
				b2 = L->body[bj];
				for (j=b2->ins; j<&b2->ins[b2->nins]; j++)
					for (a=0; a<2; a++)
						if (req(j->arg[a], t)) {
							j->arg[a] = L->iphi;
							inb++;
						}
				if (req(b2->jmp.arg, t)) {
					b2->jmp.arg = L->iphi;
					inb++;
				}
				for (Phi *ph=b2->phi; ph; ph=ph->link)
					for (m=0; m<ph->narg; m++)
						if (req(ph->arg[m], t)) {
							ph->arg[m] = L->iphi;
							inb++;
						}
			}
			if (inb == L->fn->tmp[t.val].nuse)
				*i = (Ins){.op = Onop};
		}
	L->lv[L->iphi.val].kind = KIdx;
	for (k=0; k<L->nred; k++)
		L->lv[L->red[k].p->to.val].kind = KRed;
	for (bi=0; bi<L->nbody; bi++) {
		b = L->body[bi];
		L->bail[bi] = 0;
		if (L->joind[bi] >= 0
		&& !classify_join(L, b, &L->dia[L->joind[bi]]))
			return 0;
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (i->op == Onop || i->op == Odbgloc)
				continue;
			if (isstore(i->op) ? !classify_store(L, bi, i)
			: !classify_ins(L, bi, i))
				return 0;
		}
		if (!classify_exit(L, bi))
			return 0;
	}
	return 1;
}

/* ---- legal: the conditions on the whole loop ---- */

/* a value of the body used outside it, other than by its panic blocks
 * (the index's own uses are fine: H merges the vector loop's index) */
static int
usedoutside(LoopVec *L, Ins *i)
{
	Tmp *t = &L->fn->tmp[i->to.val];
	Use *u;
	uint m;
	int j;

	for (u=t->use, m=0; m<t->nuse; m++, u++) {
		if (inbody(L, u->bid) && u->bid != L->h->id)
			continue;
		for (j=0; j<L->nbody; j++)
			if (L->body[j]->s1 && ispanic(L->body[j]->s1)
			&& L->body[j]->s1->id == u->bid)
				break;
		if (j == L->nbody)
			return 1;
	}
	return 0;
}

static int
legal(LoopVec *L)
{
	Ins *i;
	Ref a;
	int k, bi;

	if (!L->inc || !L->lane || (!L->nacc && !L->nred))
		REJECT();
	for (k=0; k<L->nacc; k++)
		if (L->acc[k].st)
			break;
	if (k == L->nacc && !L->nred)
		REJECT(); /* nothing to do */
	for (k=0; k<L->nred; k++)
		if (!L->red[k].step)
			REJECT();
	/* one base, two displacements, one of them stored through: 16 bytes
	 * apart the vector iterations do not overlap; nearer, a load before
	 * the store of what a later iteration stores reads the old value
	 * either way (x[i] = x[i+1]) */
	for (k=0; k<L->nacc; k++)
		for (bi=k+1; bi<L->nacc; bi++) {
			int64_t df = L->acc[bi].off - L->acc[k].off;

			if ((!L->acc[k].st && !L->acc[bi].st) || df == 0
			|| !req(L->acc[k].base, L->acc[bi].base)
			|| df >= 16 || df <= -16)
				continue;
			if (!L->acc[k].st && L->acc[bi].st && df < 0)
				continue;
			REJECT();
		}
	/* hoisted loads: nothing in the loop stores to their slot */
	for (k=0; k<L->nacc; k++) {
		if (!L->acc[k].st || rtype(L->acc[k].base) != RTmp)
			continue;
		a = L->acc[k].base;
		if (!L->root[a.val])
			continue;
		for (bi=0; bi<L->nbody; bi++)
			for (i=L->body[bi]->ins; i<&L->body[bi]->ins[L->body[bi]->nins]; i++)
				if (i->op == Oload && kindof(L, i->to) == KInv
				&& rtype(i->arg[0]) == RTmp
				&& L->root[i->arg[0].val] == L->root[a.val])
					REJECT();
	}
	/* values of the body stay in it, or in its panic blocks */
	for (bi=0; bi<L->nbody; bi++)
		for (i=L->body[bi]->ins; i<&L->body[bi]->ins[L->body[bi]->nins]; i++) {
			if (rtype(i->to) != RTmp || i->to.val < Tmp0 || i == L->inc
			|| kindof(L, i->to) == KRedOp)
				continue;
			if (usedoutside(L, i))
				REJECT();
		}
	if (kindof(L, L->inext) != KNone)
		REJECT();
	/* i0, the vector index's start, must not be a body value */
	if (rtype(L->i0) == RTmp && L->lv[L->i0.val].kind != KNone)
		REJECT();
	return 1;
}

/* ---- transform: build G, VH, VB, VX ---- */

/* a vector operand in the vector loop: a body vector, or a splat of an
 * invariant (made once, in G) */
static Ref
vval(LoopVec *L, Ref r)
{
	Ref *sp = L->sp;
	int k;

	if (isvec(L, r))
		return L->lv[r.val].nv;
	if (L->uidx && req(r, L->iphi))
		return L->vi;
	if (L->uidx1 && req(r, L->inext))
		return L->vi1;
	for (k=0; k<L->nsp; k+=2)
		if (req(sp[k], r))
			return sp[k+1];
	sp[L->nsp] = r;
	sp[L->nsp+1] = vtmp(L);
	addq(L, L->g, qsplat(L), sp[L->nsp+1], vref(L, r), R);
	L->nsp += 2;
	return sp[L->nsp-1];
}

/* mask ? a : b, lane by lane: (a & m) | (~m & b) */
static Ref
vselect(LoopVec *L, Blk *b, Dia *d, Ref a, Ref c)
{
	Ref m, t1, t2, r, x;

	m = L->lv[d->cond.val].nv;
	if (L->lv[d->cond.val].inv) {
		x = a;
		a = c;
		c = x;
	}
	t1 = vtmp(L);
	t2 = vtmp(L);
	r = vtmp(L);
	addq(L, b, Oqand, t1, a, m);
	addq(L, b, Oqandn, t2, m, c);
	addq(L, b, Oqor, r, t1, t2);
	return r;
}

/* store v (a vector) to the vector loop's address of addr */
static void
vstore(LoopVec *L, Blk *b, Ref v, Ref addr)
{
	Ins *ni;

	ni = add(b, Oqst, Kw, R, v, L->lv[addr.val].nv);
	ni->sigil_ty = L->vty;
	ni->sigil_arg_ty[0] = L->vty;
}

/* end cb with "any lane takes the panic exit: leave to VX" and return
 * the block the vector body continues in */
static Blk *
bailout(LoopVec *L, Blk *cb, Ref cond)
{
	Fn *fn = L->fn;
	Ref m, r, c;
	Ins *ni;
	Blk *nb;
	int inv, arm64;

	m = L->lv[cond.val].nv;
	inv = L->lv[cond.val].inv;
	arm64 = strncmp(T.name, "arm64", 5) == 0;
	r = tmp(L, Kw);
	c = tmp(L, Kw);
	if (arm64) {
		/* umaxv / uminv: some / every byte set (lanes are all ones
		 * or all zeros) */
		add(cb, inv ? Oqminv : Oqmaxv, Kw, r, m, R);
		add(cb, inv ? Oceqw : Ocnew, Kw, c, r, getcon(0, fn));
	} else {
		ni = add(cb, Oqmovmsk, Kw, r, m, R);
		ni->sigil_arg_ty[0] = sigil_type_mask(L->vf);
		add(cb, Ocnew, Kw, c, r, getcon(inv ? 0xffff : 0, fn));
	}
	nb = newblk();
	nb->name = strf(PFn, "%s.c", cb->name);
	nb->link = cb->link;
	cb->link = nb;
	cb->jmp.type = Jjnz;
	cb->jmp.arg = c;
	cb->s1 = L->vx;
	cb->s2 = nb;
	return nb;
}

static Blk *
lvblk(LoopVec *L, char *sfx)
{
	Blk *b = newblk();

	b->name = strf(PFn, "%s.%s", L->h->name ? L->h->name : "loop", sfx);
	return b;
}

/* ok = ok & (op a b) in G */
static Ref
gand(LoopVec *L, Ref ok, int op, Ref a, Ref b)
{
	Ref p, o2;

	p = tmp(L, Kw);
	o2 = tmp(L, Kw);
	add(L->g, op, Kw, p, a, b);
	add(L->g, Oand, Kw, o2, ok, p);
	return o2;
}

/* G: the hoisted invariants, the guard, the bounds, the overlap tests */
static void
emit_guard(LoopVec *L)
{
	Fn *fn = L->fn;
	Blk *g = L->g;
	Acc *acc = L->acc;
	Ins *i;
	Ref ok, o2, d, e, f;
	int bi, k, j, t, vf = L->vf;

	/* hoisted invariants, in body order: they use each other */
	for (bi=0; bi<L->nbody; bi++)
		for (i=L->body[bi]->ins; i<&L->body[bi]->ins[L->body[bi]->nins]; i++) {
			if (rtype(i->to) != RTmp || kindof(L, i->to) != KInv)
				continue;
			t = i->to.val;
			L->lv[t].nv = tmp(L, i->cls);
			add(g, i->op, i->cls, L->lv[t].nv, vref(L, i->arg[0]),
				req(i->arg[1], R) ? R : vref(L, i->arg[1]));
		}
	L->nm = tmp(L, Kl);
	add(g, Osub, Kl, L->nm, L->n, getcon(vf - 1, fn));
	ok = tmp(L, Kw);
	if (L->sgn)
		add(g, Ocsgel, Kw, ok, L->n, getcon(INT64_MIN + vf - 1, fn));
	else
		add(g, Ocugel, Kw, ok, L->n, getcon(vf - 1, fn));
	if (L->nbnd && L->sgn)
		ok = gand(L, ok, Ocsgel, L->i0, getcon(0, fn));
	for (k=0; k<L->nbnd; k++)
		ok = gand(L, ok, Oculel, L->n, vref(L, L->bnd[k]));
	for (k=0; k<L->nacc; k++)
		for (j=k+1; j<L->nacc; j++) {
			if ((!acc[k].st && !acc[j].st) || req(acc[k].base, acc[j].base))
				continue;
			if (isallocdef(fn, acc[k].base) && isallocdef(fn, acc[j].base))
				continue;
			/* |b - a| >= 16  <=>  (b - a) + 15 >u 30 */
			d = tmp(L, Kl);
			e = tmp(L, Kl);
			f = tmp(L, Kw);
			o2 = tmp(L, Kw);
			add(g, Osub, Kl, d, vref(L, acc[k].base), vref(L, acc[j].base));
			add(g, Oadd, Kl, e, d, getcon(acc[k].off - acc[j].off + 15, fn));
			add(g, Ocugtl, Kw, f, e, getcon(30, fn));
			add(g, Oand, Kw, o2, ok, f);
			ok = o2;
		}
	g->jmp.type = Jjnz;
	g->jmp.arg = ok;
	g->s1 = L->vh;
	g->s2 = L->h;
}

/* VH: the vector index, the vector accumulators, the trip test */
static void
emit_header(LoopVec *L)
{
	Blk *vh = L->vh;
	Phi *vp, *rp;
	Red *rd;
	Ref c;
	int k;

	L->iv = tmp(L, Kl);
	L->ivn = tmp(L, Kl);
	vp = newphi(L->iv, Kl, 2);
	vp->blk[0] = L->g;
	vp->arg[0] = L->i0;
	vp->blk[1] = L->vb;
	vp->arg[1] = L->ivn;
	vh->phi = vp;
	if (L->uidx) {
		/* vi = splat(i0) + [0, 1, ...], made in G */
		Ref b0, st, z;
		Phi *ip;
		int lanes = 16 / L->lane, l, hw = L->lane / 2;
		b0 = vtmp(L);
		addq(L, L->g, qsplat(L), b0, vref(L, L->i0), R);
		z = vtmp(L);
		addq(L, L->g, qsplat(L), z, getcon(0, L->fn), R);
		for (l=1; l<lanes; l++) {
			Ref c = tmp(L, Kw);
			add(L->g, Ocopy, Kw, c, getcon(l, L->fn), R);
			st = vtmp(L);
			addq(L, L->g, Oqins0 + l * hw, st, z, c);
			z = st;
		}
		st = vtmp(L);
		addq(L, L->g, qop(L, Oadd), st, b0, z);
		L->vi = vtmp(L);
		L->vin = vtmp(L);
		ip = newphi(L->vi, Kd, 2);
		ip->sigil_ty = L->vty;
		ip->blk[0] = L->g;
		ip->arg[0] = st;
		ip->blk[1] = L->vb;
		ip->arg[1] = L->vin;
		ip->link = vh->phi;
		vh->phi = ip;
	}
	for (k=0; k<L->nred; k++) {
		rd = &L->red[k];
		rd->v = vtmp(L);
		rd->vn = vtmp(L);
		rp = newphi(rd->v, Kd, 2);
		rp->sigil_ty = L->vty;
		rp->blk[0] = L->g;
		rp->arg[0] = vtmp(L);
		addq(L, L->g, qsplat(L), rp->arg[0], redid(L, rd->op), R);
		rp->arg[1] = rd->vn;
		rp->link = vh->phi;
		vh->phi = rp;
	}
	c = tmp(L, Kw);
	add(vh, L->sgn ? Ocsltl : Ocultl, Kw, c, L->iv, L->nm);
	vh->jmp.type = Jjnz;
	vh->jmp.arg = c;
	vh->s1 = L->vb;
	vh->s2 = L->vx;
}

/* a join of the vector body: its phis and the arms' paired stores
 * become selects on the diamond's mask */
static void
emit_join(LoopVec *L, Blk *cb, Blk *b, Dia *d)
{
	Phi *p;
	Ins *s0, *s1;
	Ref vt, vf;
	int j, k;

	for (p=b->phi; p; p=p->link) {
		j = p->blk[0] == d->t || (!d->t && p->blk[0] == d->hd) ? 0 : 1;
		vt = vval(L, p->arg[j]);
		vf = vval(L, p->arg[j^1]);
		L->lv[p->to.val].nv = vselect(L, cb, d, vt, vf);
	}
	for (k=0; k<d->nst[0]; k++) {
		s0 = d->st[0][k];
		s1 = d->st[1][k];
		vt = vval(L, s0->arg[0]);
		vf = vval(L, s1->arg[0]);
		vstore(L, cb, vselect(L, cb, d, vt, vf), s0->arg[1]);
	}
}

/* the vector form of an instruction of body[bi], in cb */
static void
emit_ins(LoopVec *L, Blk *cb, int bi, Ins *i)
{
	Fn *fn = L->fn;
	LV *lv = L->lv;
	Ins *ni;
	Ref r, v0, v1;
	int t, j, k, qo, sw, inv;

	if (isstore(i->op)) {
		if (L->arm[bi] < 0) /* else merged at the join */
			vstore(L, cb, vval(L, i->arg[0]), i->arg[1]);
		return;
	}
	t = i->to.val;
	switch (lv[t].kind) {
	case KRedOp: {
		Red *rd = 0;
		int st = 0;
		Ref in, out;
		for (k=0; k<L->nred && !rd; k++)
			for (st=0; st<L->red[k].nstp; st++)
				if (L->red[k].stp[st] == i) {
					rd = &L->red[k];
					break;
				}
		j = redarg(L, i->arg[0]) ? 1 : 0;
		in = st ? rd->vs[st-1] : rd->v;
		out = st == rd->nstp - 1 ? rd->vn : (rd->vs[st] = vtmp(L));
		addq(L, cb, qop(L, i->op), out, in, vval(L, i->arg[j]));
		break;
	}
	case KInv:
	case KChk:
	case KOv1:
	case KOv2:
	case KOv3:
		break;
	case KOff:
		lv[t].nv = tmp(L, Kl);
		add(cb, i->op, Kl, lv[t].nv, L->iv, i->arg[1]);
		break;
	case KAddr:
		if (i->op == Ocopy) {
			lv[t].nv = lv[i->arg[0].val].nv;
			break;
		}
		lv[t].nv = tmp(L, Kl);
		for (j=0; j<2; j++)
			if (kindof(L, i->arg[j]) == KAddr) {
				add(cb, Oadd, Kl, lv[t].nv, lv[i->arg[j].val].nv, i->arg[j^1]);
				break;
			}
		if (j < 2)
			break;
		r = kindof(L, i->arg[0]) == KOff ? i->arg[0] : i->arg[1];
		if (lv[t].off) {
			/* through i + 1: KOff left the + s to here */
			Ref a1 = tmp(L, Kl);
			add(cb, Oadd, Kl, a1, lv[r.val].nv, vref(L, lv[t].base));
			add(cb, Oadd, Kl, lv[t].nv, a1, getcon(lv[t].off, fn));
		} else
			add(cb, Oadd, Kl, lv[t].nv, lv[r.val].nv, vref(L, lv[t].base));
		break;
	case KMask:
		qcmpinfo(L, i->op, &qo, &sw, &inv);
		v0 = vval(L, i->arg[sw]);
		v1 = vval(L, i->arg[!sw]);
		lv[t].nv = newtmp("lvm", Kd, fn);
		fn->tmp[lv[t].nv.val].sigil_ty = sigil_type_mask(L->vf);
		ni = add(cb, qo, Kd, lv[t].nv, v0, v1);
		ni->sigil_ty = sigil_type_mask(L->vf);
		lv[t].inv = inv;
		break;
	case KVec:
		lv[t].nv = vtmp(L);
		if (i->op == Oload) {
			addq(L, cb, Oqld, lv[t].nv, lv[i->arg[0].val].nv, R);
			break;
		}
		v0 = vval(L, i->arg[0]);
		v1 = vval(L, i->arg[1]);
		addq(L, cb, qop(L, i->op), lv[t].nv, v0, v1)->contract = i->contract;
		break;
	default:
		die("loopvec: unclassified value");
	}
}

/* VB: the body on vectors, split where it bails out */
static void
emit_body(LoopVec *L)
{
	Blk *cb, *b;
	Ins *i;
	Phi *vp;
	int bi, k;

	/* splats are made in G as the vector body asks for them */
	k = 0;
	for (bi=0; bi<L->nbody; bi++)
		k += L->body[bi]->nins + 4;
	L->sp = emalloc(2 * (k + 1) * sizeof L->sp[0]);
	L->nsp = 0;

	cb = L->vb;
	if (L->uidx1) {
		L->vi1 = vtmp(L);
		addq(L, cb, qop(L, Oadd), L->vi1, L->vi, vval(L, getcon(1, L->fn)));
	}
	for (bi=0; bi<L->nbody; bi++) {
		b = L->body[bi];
		if (L->joind[bi] >= 0)
			emit_join(L, cb, b, &L->dia[L->joind[bi]]);
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (i->op != Onop && i->op != Odbgloc && i != L->inc)
				emit_ins(L, cb, bi, i);
		if (L->bail[bi])
			cb = bailout(L, cb, b->jmp.arg);
	}
	add(cb, Oadd, Kl, L->ivn, L->iv, getcon(L->vf, L->fn));
	if (L->uidx)
		addq(L, cb, qop(L, Oadd), L->vin, L->vi, vval(L, getcon(L->vf, L->fn)));
	cb->jmp.type = Jjmp;
	cb->s1 = L->vh;
	for (vp=L->vh->phi; vp; vp=vp->link)
		vp->blk[1] = cb;
	free(L->sp);
	L->sp = 0;
}

/* VX: fold each reduction's lanes into its start value, pairwise:
 * (e0 op e1) op (e2 op e3) */
static void
emit_exit(LoopVec *L)
{
	Blk *vx = L->vx;
	Red *rd;
	Ref e[4], f;
	int k, j, t, kc, xo;

	vx->jmp.type = Jjmp;
	vx->s1 = L->h;
	for (k=0; k<L->nred; k++) {
		rd = &L->red[k];
		kc = rd->p->cls;
		xo = kc == Kw ? Oqextw : kc == Kl ? Oqextl : kc == Ks ? Oqexts : Oqextd;
		for (j=0; j<L->vf; j++) {
			e[j] = tmp(L, kc);
			add(vx, xo, kc, e[j], rd->v, getcon(j, L->fn));
		}
		for (t=L->vf; t>1; t/=2)
			for (j=0; j<t/2; j++) {
				f = tmp(L, kc);
				add(vx, rd->op, kc, f, e[2*j], e[2*j+1]);
				e[j] = f;
			}
		f = tmp(L, kc);
		add(vx, rd->op, kc, f, rd->a0, e[0]);
		rd->vn = f; /* now: the value H continues with */
	}
}

/* P enters G; H gains the vector loop's exit */
static void
rewire(LoopVec *L)
{
	Blk *pb = L->pb;
	Phi *vp;
	int j, k;

	if (pb->s1 == L->h)
		pb->s1 = L->g;
	else
		pb->s2 = L->g;
	for (vp=L->h->phi; vp; vp=vp->link) {
		for (j=0; j<(int)vp->narg; j++)
			if (vp->blk[j] == pb)
				vp->blk[j] = L->g;
		vgrow(&vp->arg, vp->narg + 1);
		vgrow(&vp->blk, vp->narg + 1);
		vp->arg[vp->narg] = L->iv;
		for (k=0; k<L->nred; k++)
			if (L->red[k].p == vp)
				vp->arg[vp->narg] = L->red[k].vn;
		vp->blk[vp->narg] = L->vx;
		vp->narg++;
	}
}

static void
transform(LoopVec *L)
{
	int lane = L->lane;

	L->vf = 16 / lane;
	L->vty = sigil_type_vec(L->lfloat ? (lane == 4 ? stype_f32 : stype_f64)
		: sigil_type_int_new(lane * 8, 1), L->vf);
	L->g = lvblk(L, "lvg");
	L->vh = lvblk(L, "lvh");
	L->vb = lvblk(L, "lvb");
	L->vx = lvblk(L, "lvx");
	L->vx->link = L->pb->link;
	L->vb->link = L->vx;
	L->vh->link = L->vb;
	L->g->link = L->vh;
	L->pb->link = L->g;
	emit_guard(L);
	emit_header(L);
	emit_body(L);
	emit_exit(L);
	rewire(L);
}

/* vectorize the loop headed by h, if it is one this pass handles */
static int
one(LoopVec *L, Blk *h)
{
	Fn *fn = L->fn;
	int ok;

	L->h = h;
	if (!shape(L))
		return 0;
	L->lv = emalloc(fn->ntmp * sizeof L->lv[0]);
	memset(L->lv, 0, fn->ntmp * sizeof L->lv[0]);
	ok = classify(L) && legal(L);
	if (ok) {
		transform(L);
		if (L->debug)
			fprintf(stderr, "loopvec %s: vectorized %s, %d x %d bytes, "
				"%d blocks, %d bounds\n", fn->name,
				h->name ? h->name : "?", L->vf, L->lane,
				L->nbody, L->nbnd);
	}
	free(L->lv);
	return ok;
}

/* ---- rotated loops ----
 *
 * sigcc emits `for (; c; )` rotated, as `if (c) do body while (c)`:
 *
 *   G:  jnz (cslt i0, n), P, ...       the guard, on the first index
 *   P:  jmp L
 *   L:  i = phi P:i0, L:i1 ...  body ...  i1 = add i, 1
 *       jnz (cslt i1, n), L, X
 *
 * one() wants the test at the top. With the guard proving the first test,
 * L runs exactly as
 *
 *   P:  jmp H
 *   H:  i = phi P:i0, L:i1 ... ; jnz (cslt i, n), L, X
 *   L:  body ; jmp H
 *
 * so the loop is turned that way, tried, and turned back when it does not
 * vectorize. After ivwiden the guard compares the 32-bit index and bound
 * (cslt w) and the latch their extensions (cslt l): accepted for a
 * constant i0. */
typedef struct {
	Blk *l, *h, *p, *x;
	Ins cmp;        /* the latch test, as it was */
	uint icmp;
	Ref **site;     /* uses outside L rewritten, and what they read */
	Ref *old;
	Blk ***xblk;    /* X's phi args from L: their blk slot */
	uint nsite, nxblk;
} Rot;

/* r is the 32-bit value w extended (as op says) */
static int
extof(Fn *fn, Ref r, Ref w, int op)
{
	Ins *d;

	if (rtype(r) != RTmp || fn->tmp[r.val].ndef != 1)
		return 0;
	d = fn->tmp[r.val].def;
	return d && d->op == op && req(d->arg[0], w);
}

/* does some test above P prove the latch test op (cslt / cult, w or l)
 * on the first index, i0 < n, wherever P runs? A dominator of P that
 * branches on a compare, P under one of its edges only; the compare may
 * be either polarity, either operand order, and on the 32-bit values the
 * 64-bit i0 and n extend (ivwiden's form). Also loopdel.c. */
static int
same(Fn *fn, Ref a, Ref want, int wide, int ext)
{
	int64_t ca, cw;

	if (req(a, want))
		return 1;
	if (isconbits(fn, a, &ca) && isconbits(fn, want, &cw)) {
		if (!wide)
			return ca == cw;
		return (ext == Oextsw ? (int64_t)(int32_t)ca : (int64_t)(uint32_t)ca) == cw;
	}
	return wide && extof(fn, want, a, ext);
}

int
first_test(Fn *fn, Blk *p, int op, Ref i0, Ref n)
{
	static const int neg[10] = {1, 0, 5, 4, 3, 2, 9, 8, 7, 6};
	static const int swp[10] = {0, 1, 4, 5, 2, 3, 8, 9, 6, 7};
	Blk *g, *in;
	Ins *gc;
	int rel, want, wide, ext, w, pol;
	Ref a, b;

	want = op == Ocsltl || op == Ocsltw ? 5 : 9;
	ext = want == 5 ? Oextsw : Oextuw;
	for (in=p, g=p->idom; g; in=g, g=g->idom) {
		if (g->jmp.type != Jjnz || g->s1 == g->s2 || rtype(g->jmp.arg) != RTmp
		|| fn->tmp[g->jmp.arg.val].bid != g->id)
			continue;
		gc = fn->tmp[g->jmp.arg.val].def;
		if (!gc)
			continue;
		if (dom(g->s1, p) && !dom(g->s2, p) && g->s1->npred == 1)
			pol = 1;
		else if (dom(g->s2, p) && !dom(g->s1, p) && g->s2->npred == 1)
			pol = 0;
		else
			continue;
		if (INRANGE(gc->op, Oceqw, Ocultw)) {
			rel = gc->op - Oceqw;
			w = 1;
		} else if (INRANGE(gc->op, Oceql, Ocultl)) {
			rel = gc->op - Oceql;
			w = 0;
		} else
			continue;
		wide = w && (op == Ocsltl || op == Ocultl);
		if (!w && (op == Ocsltw || op == Ocultw))
			continue;
		if (rel < 2)
			continue;
		if (!pol)
			rel = neg[rel];
		a = gc->arg[0];
		b = gc->arg[1];
		if (rel == swp[want]) {
			Ref t = a;
			a = b;
			b = t;
			rel = want;
		}
		if (rel != want)
			continue;
		if (same(fn, a, i0, wide, ext) && same(fn, b, n, wide, ext))
			return 1;
	}
	(void)in;
	return 0;
}

/* the phi of l whose latch value is r, or 0 */
static Phi *
latchphi(Blk *l, Phi *phis, Ref r)
{
	Phi *ph;

	for (ph=phis; ph; ph=ph->link)
		if (req(ph->arg[ph->blk[0] == l ? 0 : 1], r))
			return ph;
	return 0;
}

/* every use outside l of a temporary of l: a latch value (then add the
 * site to S when S is given); 0 if another one is used */
static int
outside(Fn *fn, Blk *l, Rot *S)
{
	Blk *b;
	Ins *i;
	Phi *p;
	uint n;
	int k;

#define USE(rp) do { \
	Ref *_r = (rp); \
	if (rtype(*_r) == RTmp && _r->val >= Tmp0 \
	&& fn->tmp[_r->val].bid == l->id) { \
		if (!latchphi(l, l->phi, *_r)) \
			return 0; \
		if (S) { \
			vgrow(&S->site, S->nsite + 1); \
			vgrow(&S->old, S->nsite + 1); \
			S->site[S->nsite] = _r; \
			S->old[S->nsite++] = *_r; \
		} \
	} } while (0)
	for (b=fn->start; b; b=b->link) {
		if (b == l)
			continue;
		for (p=b->phi; p; p=p->link)
			for (n=0; n<p->narg; n++)
				USE(&p->arg[n]);
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			for (k=0; k<2; k++)
				USE(&i->arg[k]);
		USE(&b->jmp.arg);
	}
#undef USE
	return 1;
}

static int
unrotate(Fn *fn, Blk *l, Rot *S)
{
	Blk *p, *x, *h;
	Ins *cmp;
	Phi *ph, *iv, *q;
	Ref i0, n;
	uint k, m;
	int64_t one;

	if (l->npred != 2 || l->jmp.type != Jjnz || l->s1 != l || l->s2 == l
	|| !l->phi)
		return 0;
	x = l->s2;
	p = l->pred[0] == l ? l->pred[1] : l->pred[0];
	if (p->jmp.type != Jjmp || p->s1 != l)
		return 0;
	/* the latch test: the last instruction, i1 < n */
	cmp = 0;
	for (k=l->nins; k-- > 0;)
		if (l->ins[k].op != Onop) {
			cmp = &l->ins[k];
			break;
		}
	if (!cmp || !req(cmp->to, l->jmp.arg) || fn->tmp[cmp->to.val].nuse != 1
	|| (cmp->op != Ocsltl && cmp->op != Ocultl))
		return 0;
	n = cmp->arg[1];
	if (rtype(n) == RTmp && fn->tmp[n.val].bid == l->id)
		return 0;
	iv = 0;
	for (ph=l->phi; ph; ph=ph->link) {
		if (ph->narg != 2)
			return 0;
		if (req(ph->arg[ph->blk[0] == l ? 0 : 1], cmp->arg[0]))
			iv = ph;
	}
	if (!iv || iv->cls != Kl)
		return 0;
	{
		Ins *d;
		m = iv->blk[0] == l ? 0 : 1;
		d = rtype(iv->arg[m]) == RTmp ? fn->tmp[iv->arg[m].val].def : 0;
		if (!d || d->op != Oadd || !req(d->arg[0], iv->to)
		|| !isconbits(fn, d->arg[1], &one) || one != 1)
			return 0;
		i0 = iv->arg[1 - m];
	}
	{
		/* the first test holds: constants, or the guard says so */
		int64_t ci, cn;
		int first = isconbits(fn, i0, &ci) && isconbits(fn, n, &cn)
			&& (cmp->op == Ocsltl ? ci < cn : (uint64_t)ci < (uint64_t)cn);
		if (!first && !first_test(fn, p, cmp->op, i0, n))
			return 0;
	}
	if (!outside(fn, l, 0))
		return 0;

	/* turn it */
	memset(S, 0, sizeof *S);
	S->site = vnew(0, sizeof S->site[0], PHeap);
	S->old = vnew(0, sizeof S->old[0], PHeap);
	S->xblk = vnew(0, sizeof S->xblk[0], PHeap);
	outside(fn, l, S);
	h = newblk();
	h->name = strf(PFn, "%s.top", l->name ? l->name : "loop");
	S->l = l;
	S->h = h;
	S->p = p;
	S->x = x;
	S->cmp = *cmp;
	S->icmp = cmp - l->ins;
	/* uses outside L read the phi: the value it has when H leaves */
	for (k=0; k<S->nsite; k++)
		*S->site[k] = latchphi(l, l->phi, S->old[k])->to;
	for (q=x->phi; q; q=q->link)
		for (m=0; m<q->narg; m++)
			if (q->blk[m] == l) {
				vgrow(&S->xblk, S->nxblk + 1);
				S->xblk[S->nxblk++] = &q->blk[m];
				q->blk[m] = h;
			}
	h->phi = l->phi;
	l->phi = 0;
	{
		Ins c = {.op = cmp->op, .cls = Kw, .to = newtmp("rot", Kw, fn),
			.arg = {iv->to, n}};
		addins(&h->ins, &h->nins, &c);
		h->jmp.type = Jjnz;
		h->jmp.arg = c.to;
	}
	h->s1 = l;
	h->s2 = x;
	*cmp = (Ins){.op = Onop};
	l->jmp = (typeof(l->jmp)){.type = Jjmp};
	l->s1 = h;
	l->s2 = 0;
	p->s1 = h;
	/* in the block list just before L */
	for (Blk **bp = &fn->start; *bp; bp = &(*bp)->link)
		if (*bp == l) {
			h->link = l;
			*bp = h;
			break;
		}
	fn->nblk++;
	return 1;
}

static void
rot_free(Rot *S)
{
	vfree(S->site);
	vfree(S->old);
	vfree(S->xblk);
}

static void
rerotate(Fn *fn, Rot *S)
{
	Blk *l = S->l, *h = S->h;
	uint k;

	l->phi = h->phi;
	h->phi = 0;
	l->ins[S->icmp] = S->cmp;
	l->jmp = (typeof(l->jmp)){.type = Jjnz, .arg = S->cmp.to};
	l->s1 = l;
	l->s2 = S->x;
	S->p->s1 = l;
	for (k=0; k<S->nsite; k++)
		*S->site[k] = S->old[k];
	for (k=0; k<S->nxblk; k++)
		*S->xblk[k] = l;
	for (Blk **bp = &fn->start; *bp; bp = &(*bp)->link)
		if (*bp == h) {
			*bp = h->link;
			break;
		}
	fn->nblk--;
	rot_free(S);
}

static void
refresh(Fn *fn)
{
	fillcfg(fn);
	filluse(fn);
	filldom(fn);
}

static int
target_ok(void)
{
	if (T.windows || T.apple)
		return 0;
	return strncmp(T.name, "amd64", 5) == 0 || strncmp(T.name, "arm64", 5) == 0;
}

int
loopvec(Fn *fn)
{
	Blk *h, **hs;
	uint nh, k;
	int ch, debug, *root;
	char *escaped;

	if (!target_ok() || getenv("SIGIL_NOLV"))
		return 0;
	debug = getenv("SIGIL_LV_DEBUG") != 0;
	/* candidate headers first: one() adds blocks to the list */
	nh = 0;
	for (h=fn->start; h; h=h->link)
		nh++;
	hs = emalloc(nh * sizeof hs[0]);
	nh = 0;
	for (h=fn->start; h; h=h->link)
		hs[nh++] = h;
	ch = 0;
	fillroots(fn, &root, &escaped);
	for (k=0; k<nh; k++) {
		LoopVec L = {.fn = fn, .debug = debug,
			.root = root, .escaped = escaped};

		int got = one(&L, hs[k]);
		if (!got && !skip("lvrot")) {
			Rot S;
			if (unrotate(fn, hs[k], &S)) {
				refresh(fn);
				LoopVec L2 = {.fn = fn, .debug = debug,
					.root = root, .escaped = escaped};
				got = one(&L2, S.h);
				if (got)
					rot_free(&S);
				else {
					rerotate(fn, &S);
					refresh(fn);
				}
			}
		}
		if (got) {
			/* fresh preds and uses for the next candidate */
			fillcfg(fn);
			filluse(fn);
			filldom(fn);
			free(root);
			free(escaped);
			fillroots(fn, &root, &escaped);
			ch = 1;
		}
	}
	free(root);
	free(escaped);
	free(hs);
	return ch;
}
