/*
 * consteval.c — a call whose arguments are all constants, run now.
 *
 * inline.c keeps the bodies of small functions, and of larger ones that only
 * compute (no memory, no calls but to others of the kind: a cosine). A call
 * of one with constant arguments is its result. The integer cases mostly
 * fold once the body is inlined; a polynomial over floats would not go in,
 * and its caller may be a loop (LLVM's ConstantFolding.cpp knows the C
 * library's functions by name for this).
 *
 * The arithmetic is the host's, IEEE 754 single and double as on every
 * target. A result that is not the same everywhere is not folded: a NaN
 * (its sign and payload), a conversion out of range.
 */
#include "all.h"

enum {
	MaxStep = 2000, /* instructions run for one call */
	MaxDepth = 4,   /* calls inside it */
	MaxChain = 8,   /* a constant expression in the caller, its depth */
};

/* one instruction over constants; 1 and *res */
static int
evalins(Con *res, int op, int cls, Con *l, Con *r)
{
	Con c;
	double d, lim;

	if (l->type != CBits || r->type != CBits)
		return 0;
	memset(&c, 0, sizeof c);
	c.type = CBits;
	if (KBASE(cls) == 0) {
		if (!optab[op].canfold)
			return 0;
		switch (op) {
		case Ostosi: case Ostoui: case Odtosi: case Odtoui:
			d = op == Ostosi || op == Ostoui ? l->bits.s : l->bits.d;
			lim = cls == Kl ? 9.2e18 : 2.1e9;
			if (!(d > (op == Ostosi || op == Odtosi ? -lim : -1) && d < lim))
				return 0;
		}
		if (foldint(&c, op, cls == Kl, l, r) || c.type != CBits)
			return 0;
		if (cls == Kw)
			c.bits.i &= 0xffffffff;
	} else if (cls == Kd) {
		switch (op) {
		case Oadd: d = l->bits.d + r->bits.d; break;
		case Osub: d = l->bits.d - r->bits.d; break;
		case Omul: d = l->bits.d * r->bits.d; break;
		case Odiv: d = l->bits.d / r->bits.d; break;
		case Oneg: d = -l->bits.d; break;
		case Oswtof: d = (int32_t)l->bits.i; break;
		case Ouwtof: d = (uint32_t)l->bits.i; break;
		case Osltof: d = l->bits.i; break;
		case Oultof: d = (uint64_t)l->bits.i; break;
		case Oexts: d = l->bits.s; break;
		default: return 0;
		}
		if (d != d)
			return 0;
		c.bits.d = d;
		c.flt = 2;
	} else if (cls == Ks) {
		float s;
		switch (op) {
		case Oadd: s = l->bits.s + r->bits.s; break;
		case Osub: s = l->bits.s - r->bits.s; break;
		case Omul: s = l->bits.s * r->bits.s; break;
		case Odiv: s = l->bits.s / r->bits.s; break;
		case Oneg: s = -l->bits.s; break;
		case Oswtof: s = (int32_t)l->bits.i; break;
		case Ouwtof: s = (uint32_t)l->bits.i; break;
		case Osltof: s = l->bits.i; break;
		case Oultof: s = (uint64_t)l->bits.i; break;
		case Otruncd: s = l->bits.d; break;
		default: return 0;
		}
		if (s != s)
			return 0;
		c.bits.s = s;
		c.flt = 1;
	} else
		return 0;
	*res = c;
	return 1;
}

/* the value of r in a run of fn */
static int
value(Fn *fn, Con *val, char *has, Ref r, Con *c)
{
	if (req(r, R)) {
		memset(c, 0, sizeof *c);
		c->type = CBits;
		return 1;
	}
	if (rtype(r) == RCon) {
		*c = fn->con[r.val];
		return c->type == CBits;
	}
	if (rtype(r) != RTmp || r.val < Tmp0 || !has[r.val])
		return 0;
	*c = val[r.val];
	return 1;
}

/* fn, a kept body, over the constants in; 1 and *res */
static int
run(Fn *fn, Con *in, uint nin, Con *res, uint *step, int depth)
{
	Con *val, *phi, l, r, arg[8];
	char *has, *known;
	Blk *b, *from;
	Ins *i;
	Phi *p;
	Fn *f;
	uint n, npar, narg;
	int ok;

	val = emalloc(fn->ntmp * sizeof val[0]);
	phi = emalloc(fn->ntmp * sizeof phi[0]);
	has = emalloc(fn->ntmp);
	memset(has, 0, fn->ntmp);
	known = emalloc(fn->ntmp);
	ok = 0;
	npar = narg = 0;
	from = 0;
	b = fn->start;
	while (b) {
		n = 0;
		for (p=b->phi; p; p=p->link, n++) {
			uint a;
			for (a=0; a<p->narg && p->blk[a] != from; a++)
				;
			if (a == p->narg)
				goto out;
			known[n] = value(fn, val, has, p->arg[a], &phi[n]);
		}
		n = 0;
		for (p=b->phi; p; p=p->link, n++) {
			val[p->to.val] = phi[n];
			has[p->to.val] = known[n];
		}
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (i->op == Onop)
				continue;
			if (++*step > MaxStep)
				goto out;
			if (i->op == Opar) {
				if (npar == nin || rtype(i->to) != RTmp)
					goto out;
				l = in[npar++];
			} else if (i->op == Oarg) {
				if (narg == 8 || !value(fn, val, has, i->arg[0], &arg[narg++]))
					goto out;
				continue;
			} else if (i->op == Ocall) {
				if (depth == MaxDepth || !req(i->arg[1], R)
				|| !(f = inl_fn(fn, i->arg[0]))
				|| !run(f, arg, narg, &l, step, depth+1))
					goto out;
				narg = 0;
			} else if (!value(fn, val, has, i->arg[0], &l)
			|| !value(fn, val, has, i->arg[1], &r)) {
				/* an address (of a panic's file name): no matter
				 * until something is decided by it */
				if (rtype(i->to) != RTmp || i->to.val < Tmp0
				|| (i->op != Ocopy && !optab[i->op].canfold)
				|| i->op == Odiv || i->op == Orem
				|| i->op == Oudiv || i->op == Ourem)
					goto out;
				has[i->to.val] = 0;
				continue;
			} else if (i->op != Ocopy && !evalins(&l, i->op, i->cls, &l, &r))
				goto out;
			if (rtype(i->to) != RTmp || i->to.val < Tmp0)
				goto out;
			val[i->to.val] = l;
			has[i->to.val] = 1;
		}
		from = b;
		switch (b->jmp.type) {
		case Jjmp:
			b = b->s1;
			break;
		case Jjnz:
			if (!value(fn, val, has, b->jmp.arg, &l))
				goto out;
			b = l.bits.i & 0xffffffff ? b->s1 : b->s2;
			break;
		case Jretw: case Jretl: case Jrets: case Jretd:
			ok = npar == nin && value(fn, val, has, b->jmp.arg, res);
			goto out;
		default:
			goto out;
		}
	}
out:
	free(val);
	free(phi);
	free(has);
	free(known);
	return ok;
}

/* r of fn, in ssa form, when it is a constant expression */
static int
chain(Fn *fn, Ref r, Con *c, int depth)
{
	Tmp *t;
	Con a, b;

	if (req(r, R) || rtype(r) == RCon)
		return value(fn, 0, 0, r, c);
	if (rtype(r) != RTmp || r.val < Tmp0 || depth == MaxChain)
		return 0;
	t = &fn->tmp[r.val];
	if (t->ndef != 1 || !t->def || !req(t->def->to, r))
		return 0;
	if (t->def->op == Ocopy)
		return chain(fn, t->def->arg[0], c, depth+1);
	if (!optab[t->def->op].canfold)
		return 0;
	return chain(fn, t->def->arg[0], &a, depth+1)
		&& chain(fn, t->def->arg[1], &b, depth+1)
		&& evalins(c, t->def->op, t->def->cls, &a, &b);
}

/* the calls of fn that are constants; use info and ssa form on entry, and
 * kept but for the uses the calls had. 1 when there was one */
int
consteval(Fn *fn)
{
	Blk *b;
	Ins *i;
	Fn *f;
	Con in[8], c;
	uint k, n, step;
	int any;

	any = 0;
	for (b=fn->start; b; b=b->link)
		for (k=0; k<b->nins; k++) {
			i = &b->ins[k];
			if (i->op != Ocall || rtype(i->to) != RTmp || i->to.val < Tmp0
			|| !req(i->arg[1], R))
				continue;
			for (n=0; n<k && n<8 && b->ins[k-n-1].op == Oarg; n++)
				if (!chain(fn, b->ins[k-n-1].arg[0], &in[n], 0))
					break;
			if (!n || (n < k && isarg(b->ins[k-n-1].op)))
				continue;
			for (uint m=0; m<n/2; m++) {
				c = in[m];
				in[m] = in[n-1-m];
				in[n-1-m] = c;
			}
			step = 0;
			if (!(f = inl_fn(fn, i->arg[0])) || !run(f, in, n, &c, &step, 0))
				continue;
			inl_unref(str(fn->con[i->arg[0].val].sym.id));
			for (uint m=1; m<=n; m++)
				b->ins[k-m] = (Ins){.op = Onop};
			i->op = Ocopy;
			i->arg[0] = newcon(&c, fn);
			any = 1;
		}
	return any;
}
