#include "all.h"

/* regalloc's copy propagation, split from rega.c: the copies left by the
 * allocator, propagated per block and across blocks (regcprop, cpglobal) */
enum { NCp = 64, CpW = 0x80 };

static Fn *cfn_rega;      /* regcprop's function (Mem refs) */

typedef struct {
	uchar cp[NCp];  /* cp[a] = b + 1 (| CpW for a w copy), 0: none */
	bits has;       /* the a with cp[a] */
	bits src;       /* a superset of the b in use */
} CpSt;

static bits rcsave;  /* caller-saved registers */

static bits
rbit(Fn *fn, Ref r)
{
	Mem *m;

	switch (rtype(r)) {
	case RTmp:
		return r.val < Tmp0 ? BIT(r.val) : 0;
	case RMem:
		m = &fn->mem[r.val];
		return rbit(fn, m->base) | rbit(fn, m->index);
	}
	return 0;
}

static void
cpkill(CpSt *c, bits k)
{
	bits h;
	int x;

	bits g;

	h = c->has & k;
	if (c->src & k)
		for (g=c->has; g; g&=g-1) {
			x = __builtin_ctzll(g);
			if (BIT((c->cp[x] & ~CpW) - 1) & k)
				h |= BIT(x);
		}
	for (; h; h&=h-1) {
		x = __builtin_ctzll(h);
		c->cp[x] = 0;
		c->has &= ~BIT(x);
	}
	if (!c->has)
		c->src = 0;
}

/* c, on entry to a block, from another predecessor's o */
static void
cpmeet(CpSt *c, CpSt *o)
{
	bits g;
	int x;

	for (g=c->has; g; g&=g-1) {
		x = __builtin_ctzll(g);
		if (c->cp[x] != o->cp[x]) {
			c->cp[x] = 0;
			c->has &= ~BIT(x);
		}
	}
}

/* the effect of i on c */
static void
cpstep(CpSt *c, Ins *i)
{
	int a, b;

	if (i->op == Ocall || i->op == Osyscall) {
		cpkill(c, rcsave);
		return;
	}
	if (i->op == Oswap || i->op == Oswitch) {
		cpkill(c, rbit(cfn_rega, i->arg[0]) | rbit(cfn_rega, i->arg[1]));
		return;
	}
	if (rtype(i->to) != RTmp || i->to.val >= Tmp0)
		return;
	a = i->to.val;
	if (c->has || c->src)
		cpkill(c, BIT(a));
	if (i->op == Ocopy && rtype(i->arg[0]) == RTmp
	&& (b = i->arg[0].val) < Tmp0 && b != a && KBASE(i->cls) == 0
	&& !((BIT(a) | BIT(b)) & T.rglob)) {
		c->cp[a] = (b + 1) | (i->cls == Kw ? CpW : 0);
		c->has |= BIT(a);
		c->src |= BIT(b);
	}
}

static int
cpto(CpSt *c, int a, int wonly)
{
	if (a >= NCp || !(c->has & BIT(a)) || ((c->cp[a] & CpW) && !wonly))
		return -1;
	return (c->cp[a] & ~CpW) - 1;
}

/* reads in i take the copies' sources */
static void
cpuse(Fn *fn, CpSt *c, Ins *i)
{
	int b, k, nb, ni;
	Mem *m, *m1;
	Ref *r;

	if (!c->has || i->op == Oswitch || i->op == Oswap)
		return;
	for (k=0; k<2; k++) {
		r = &i->arg[k];
		if ((i->op == Ocall || i->op == Osyscall) && k == 1)
			break;
		if (rtype(*r) == RTmp) {
			if ((b = cpto(c, r->val, argcls(i, k) == Kw)) >= 0)
				*r = TMP(b);
		} else if (rtype(*r) == RMem) {
			m = &fn->mem[r->val];
			nb = rtype(m->base) == RTmp ? cpto(c, m->base.val, 0) : -1;
			ni = rtype(m->index) == RTmp ? cpto(c, m->index.val, 0) : -1;
			if (nb < 0 && ni < 0)
				continue;
			/* a Mem of its own: another instruction may share it */
			vgrow(&fn->mem, ++fn->nmem);
			m = &fn->mem[r->val];
			m1 = &fn->mem[fn->nmem-1];
			*m1 = *m;
			if (nb >= 0)
				m1->base = TMP(nb);
			if (ni >= 0)
				m1->index = TMP(ni);
			*r = MEM(fn->nmem-1);
		}
	}
}

static void
cpglobal(Fn *fn)
{
	CpSt *out, c;
	Blk *b, *p;
	Ins *i;
	uchar *seen;
	uint n, k;
	int x, first, chg;

	out = emalloc(fn->nblk * sizeof out[0]);
	seen = emalloc(fn->nblk);
	do {
		chg = 0;
		for (n=0; n<fn->nblk; n++) {
			b = fn->rpo[n];
			memset(&c, 0, sizeof c);
			first = 1;
			for (k=0; n && k<b->npred; k++) {
				p = b->pred[k];
				if (!seen[p->id])
					continue;
				if (first) {
					c = out[p->id];
					first = 0;
					continue;
				}
				cpmeet(&c, &out[p->id]);
			}
			for (i=b->ins; i<&b->ins[b->nins]; i++)
				cpstep(&c, i);
			if (!seen[b->id] || c.has != out[b->id].has
			|| memcmp(c.cp, out[b->id].cp, NCp) != 0) {
				seen[b->id] = 1;
				out[b->id] = c;
				chg = 1;
			}
		}
	} while (chg);
	/* rewrite with the fixpoint's in states */
	for (n=0; n<fn->nblk; n++) {
		b = fn->rpo[n];
		memset(&c, 0, sizeof c);
		first = 1;
		for (k=0; n && k<b->npred; k++) {
			p = b->pred[k];
			if (first) {
				c = out[p->id];
				first = 0;
				continue;
			}
			cpmeet(&c, &out[p->id]);
		}
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			cpuse(fn, &c, i);
			cpstep(&c, i);
		}
		if (b->jmp.type != Jswitch && rtype(b->jmp.arg) == RTmp
		&& (x = cpto(&c, b->jmp.arg.val, 0)) >= 0)
			b->jmp.arg = TMP(x);
	}
	free(out);
	free(seen);
}

/* the registers live into b, from v, those live out of it */
static bits
rlivein(Fn *fn, Blk *b, bits v)
{
	Ins *i;

	if (rtype(b->jmp.arg) == RCall)
		v |= T.retregs(b->jmp.arg, 0);
	else if (isret(b->jmp.type))
		/* simpljmp's shared ret has no RCall: any return register */
		v |= rcsave;
	else
		v |= rbit(fn, b->jmp.arg);
	for (i=&b->ins[b->nins]; i!=b->ins;) {
		i--;
		if (i->op == Ocall || i->op == Osyscall) {
			v &= ~rcsave;
			if (rtype(i->arg[1]) == RCall)
				v |= T.argregs(i->arg[1], 0);
			else
				v = ~(bits)0;
			v |= rbit(fn, i->arg[0]);
			continue;
		}
		if (i->op != Oswap && rtype(i->to) == RTmp && i->to.val < Tmp0)
			v &= ~BIT(i->to.val);
		v |= rbit(fn, i->arg[0]) | rbit(fn, i->arg[1]);
	}
	return v | T.rglob;
}

static int
isrcopy(Ins *i)
{
	return i->op == Ocopy && rtype(i->to) == RTmp && rtype(i->arg[0]) == RTmp
		&& i->to.val < Tmp0 && i->arg[0].val < Tmp0 && KBASE(i->cls) == 0
		&& !((BIT(i->to.val) | BIT(i->arg[0].val)) & T.rglob);
}

/* backward over b with the registers live out of it: dead copies go,
 * `b = op; ...; a = b` (b dead after) becomes `a = op` */
static void
cpback(Fn *fn, Blk *bk, bits live)
{
	Ins *i, *j;
	int a, b, n, back;
	bits u;

	back = !skip("cpback");
	if (rtype(bk->jmp.arg) == RCall)
		live |= T.retregs(bk->jmp.arg, 0);
	else if (isret(bk->jmp.type))
		live |= rcsave;
	else
		live |= rbit(fn, bk->jmp.arg);
	live |= T.rglob;
	for (i=&bk->ins[bk->nins]; i!=bk->ins;) {
		i--;
		if (isrcopy(i)) {
			a = i->to.val;
			b = i->arg[0].val;
			if (a == b || !(live & BIT(a))) {
				*i = (Ins){.op = Onop};
				continue;
			}
			if (back && !(live & BIT(b)))
				for (j=i, n=0; j>bk->ins && n<16; n++) {
					j--;
					if (j->op == Ocall || j->op == Osyscall
					|| j->op == Oswap || j->op == Oswitch)
						break;
					u = rbit(fn, j->arg[0]) | rbit(fn, j->arg[1]);
					if (rtype(j->to) == RTmp && j->to.val == (uint)b) {
						if (!(u & BIT(a)) && KBASE(j->cls) == 0
						&& !(j->cls == Kl && i->cls == Kw)) {
							j->to = TMP(a);
							*i = (Ins){.op = Onop};
						}
						break;
					}
					if ((u & (BIT(a) | BIT(b)))
					|| (rtype(j->to) == RTmp && j->to.val == (uint)a))
						break;
				}
			if (i->op == Onop)
				continue;
		}
		if (i->op == Ocall || i->op == Osyscall) {
			live &= ~rcsave;
			if (rtype(i->arg[1]) == RCall)
				live |= T.argregs(i->arg[1], 0);
			else
				live = ~(bits)0;
			live |= rbit(fn, i->arg[0]);
			continue;
		}
		if (i->op != Oswap && rtype(i->to) == RTmp && i->to.val < Tmp0)
			live &= ~BIT(i->to.val);
		live |= rbit(fn, i->arg[0]) | rbit(fn, i->arg[1]);
	}
}

void
regcprop(Fn *fn)
{
	Blk *b, *s;
	Ins *i;
	bits *in, v;
	uint n, k;
	int r, chg, any;

	if (skip("regcprop"))
		return;
	any = 0;
	for (b=fn->start; b && !any; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (isrcopy(i)) {
				any = 1;
				break;
			}
	if (!any)
		return;
	cfn_rega = fn;
	rcsave = 0;
	for (r=0; T.rsave[r]>=0; r++)
		rcsave |= BIT(T.rsave[r]);
	if (!skip("cpglobal"))
		cpglobal(fn);
	/* registers live into each block */
	in = emalloc(fn->nblk * sizeof in[0]);
	do {
		chg = 0;
		for (n=fn->nblk; n-->0;) {
			b = fn->rpo[n];
			v = 0;
			for (k=0; k<NSUCC(b); k++)
				if ((s = SUCC(b, k)))
					v |= in[s->id];
			v = rlivein(fn, b, v);
			if (v != in[b->id]) {
				in[b->id] = v;
				chg = 1;
			}
		}
	} while (chg);
	for (n=0; n<fn->nblk; n++) {
		b = fn->rpo[n];
		v = 0;
		for (k=0; k<NSUCC(b); k++)
			if ((s = SUCC(b, k)))
				v |= in[s->id];
		cpback(fn, b, v);
	}
	free(in);
}
