#include "all.h"

enum Imm {
	Iother,
	Iplo12,
	Iphi12,
	Iplo24,
	Inlo12,
	Inhi12,
	Inlo24
};

static enum Imm
imm(Con *c, int k, int64_t *pn)
{
	int64_t n;
	int i;

	if (c->type != CBits)
		return Iother;
	n = c->bits.i;
	if (k == Kw)
		n = (int32_t)n;
	i = Iplo12;
	if (n < 0) {
		i = Inlo12;
		n = -(uint64_t)n;
	}
	*pn = n;
	if ((n & 0x000fff) == n)
		return i;
	if ((n & 0xfff000) == n)
		return i + 1;
	if ((n & 0xffffff) == n)
		return i + 2;
	return Iother;
}

int
arm64_logimm(uint64_t x, int k)
{
	uint64_t n;

	if (k == Kw)
		x = (x & 0xffffffff) | x << 32;
	if (x & 1)
		x = ~x;
	if (x == 0)
		return 0;
	if (x == 0xaaaaaaaaaaaaaaaa)
		return 1;
	n = x & 0xf;
	if (0x1111111111111111 * n == x)
		goto Check;
	n = x & 0xff;
	if (0x0101010101010101 * n == x)
		goto Check;
	n = x & 0xffff;
	if (0x0001000100010001 * n == x)
		goto Check;
	n = x & 0xffffffff;
	if (0x0000000100000001 * n == x)
		goto Check;
	n = x;
Check:
	return (n & (n + (n & -n))) == 0;
}

/* big stack arrays: one address temp defined at function entry instead of
 * an address computation at every use (index loops reuse it) */
static Ref *hoist;
static int nh;	/* allocs hoisted in the function being selected */

/* fp constants used inside loops, materialized once in the start block */
/* constants used in loops, made once in the start block: fp ones (a
 * literal load) and integers that take several instructions (used: an
 * integer one is made only if some use needed a register for it) */
typedef struct { int64_t bits; int k; Ref t; int used; } FpHoist;
static FpHoist *fph;
static uint nfph;
static Blk *curblk;
static char *dirty;	/* upperdirty() */
static uint ndirty;

static Ref
fphoisted(Con *c, int k)
{
	uint n;

	if (!curblk || curblk->loop <= 1)
		return R;
	for (n=0; n<nfph; n++)
		if (fph[n].k == k && fph[n].bits == c->bits.i) {
			fph[n].used = 1;
			return fph[n].t;
		}
	return R;
}

int arm64_logimm(uint64_t, int);

/* an integer constant a mov makes in several instructions */
static int
intcostly(int64_t bits, int k)
{
	uint64_t v = bits;
	int j, nz, nf;

	if (k == Kw)
		v &= 0xffffffffu;
	if (arm64_logimm(v, k) || skip("inthoist"))
		return 0;
	nz = nf = 0;
	for (j=0; j<(k == Kw ? 2 : 4); j++) {
		nz += ((v >> 16*j) & 0xffff) != 0;
		nf += ((v >> 16*j) & 0xffff) != 0xffff;
	}
	return nz > 1 && nf > 1;
}

int a64_fpimm8(double);

/* an fp constant fmov can make without a load: +0.0 (from zr) or an
 * 8-bit immediate */
int
arm64_fpcon(Con *c, int k)
{
	double v;

	if (c->type != CBits)
		return 0;
	if (k == Kd) {
		if (c->bits.i == 0)
			return 1;
		v = c->bits.d;
	} else {
		if ((uint32_t)c->bits.i == 0)
			return 1;
		v = c->bits.s;
	}
	return a64_fpimm8(v) >= 0;
}

static void
fixarg(Ref *pr, int k, int phi, Fn *fn)
{
	char buf[32];
	Con *c, cc;
	Ref r0, r1, r2, r3;
	int s, n;

	r0 = *pr;
	switch (rtype(r0)) {
	case RCon:
		c = &fn->con[r0.val];
		if (c->type == CAddr && ((c->sym.type & SExt)
		 || (T.apple && (c->sym.type & SThr)))) {
			r1 = newtmp("isel", Kl, fn);
			*pr = r1;
			if (c->bits.i) {
				r2 = newtmp("isel", Kl, fn);
				cc = (Con){.type = CBits};
				cc.bits.i = c->bits.i;
				r3 = newcon(&cc, fn);
				emit(Oadd, Kl, r1, r2, r3);
				r1 = r2;
			}
			if (T.apple && (c->sym.type & SThr)) {
				emit(Ocopy, Kl, r1, TMP(R0), R);
				r1 = newtmp("isel", Kl, fn);
				r2 = newtmp("isel", Kl, fn);
				emit(Ocall, 0, R, r1, CALL(33));
				emit(Ocopy, Kl, TMP(R0), r2, R);
				emit(Oload, Kl, r1, r2, R);
				r1 = r2;
			}
			cc = *c;
			cc.bits.i = 0;
			r3 = newcon(&cc, fn);
			emit(Ocopy, Kl, r1, r3, R);
			break;
		}
		if (KBASE(k) == 0 && phi)
			return;
		if (!phi && c->type == CBits
		&& !req(r1 = fphoisted(c, k), R)) {
			*pr = r1;
			break;
		}
		r1 = newtmp("isel", k, fn);
		if (KBASE(k) == 0 || arm64_fpcon(c, k)) {
			/* fmov #imm8 / fmov from zr: no literal load */
			emit(Ocopy, k, r1, r0, R);
		} else {
			n = stashbits(c->bits.i, KWIDE(k) ? 8 : 4);
			vgrow(&fn->con, ++fn->ncon);
			c = &fn->con[fn->ncon-1];
			sprintf(buf, "\"%sfp%d\"", T.asloc, n);
			*c = (Con){.type = CAddr};
			c->sym.id = intern(buf);
			r2 = newtmp("isel", Kl, fn);
			emit(Oload, k, r1, r2, R);
			emit(Ocopy, Kl, r2, CON(c-fn->con), R);
		}
		*pr = r1;
		break;
	case RTmp:
		s = fn->tmp[r0.val].slot;
		if (s == -1)
			break;
		if (hoist && !req(hoist[r0.val], R)) {
			*pr = hoist[r0.val];
			break;
		}
		r1 = newtmp("isel", Kl, fn);
		emit(Oaddr, Kl, r1, SLOT(s), R);
		*pr = r1;
		break;
	}
}

static int
selcmp(Ref arg[2], int k, Fn *fn)
{
	Ref r, *iarg;
	Con *c;
	int swap, cmp, fix;
	int64_t n;

	if (KBASE(k) == 1) {
		emit(Oafcmp, k, R, arg[0], arg[1]);
		iarg = curi->arg;
		fixarg(&iarg[0], k, 0, fn);
		fixarg(&iarg[1], k, 0, fn);
		return 0;
	}
	swap = rtype(arg[0]) == RCon;
	if (swap) {
		r = arg[1];
		arg[1] = arg[0];
		arg[0] = r;
	}
	fix = 1;
	cmp = Oacmp;
	r = arg[1];
	if (rtype(r) == RCon) {
		c = &fn->con[r.val];
		switch (imm(c, k, &n)) {
		default:
			break;
		case Iplo12:
		case Iphi12:
			fix = 0;
			break;
		case Inlo12:
		case Inhi12:
			cmp = Oacmn;
			r = getcon(n, fn);
			fix = 0;
			break;
		}
	}
	emit(cmp, k, R, arg[0], r);
	iarg = curi->arg;
	fixarg(&iarg[0], k, 0, fn);
	if (fix)
		fixarg(&iarg[1], k, 0, fn);
	return swap;
}

static int
callable(Ref r, Fn *fn)
{
	Con *c;

	if (rtype(r) == RTmp)
		return 1;
	if (rtype(r) == RCon) {
		c = &fn->con[r.val];
		if (c->type == CAddr)
		if (c->bits.i == 0)
			return 1;
	}
	return 0;
}


/* the instruction of block b defining temp r, if any */
static Ins *
bdef(Blk *b, Ref r)
{
	Ins *i;

	if (rtype(r) != RTmp)
		return 0;
	for (i=&b->ins[b->nins]; i>b->ins;)
		if (req((--i)->to, r))
			return i;
	return 0;
}

static int
single(Fn *fn, Ref r)
{
	return rtype(r) == RTmp && fn->tmp[r.val].nuse == 1;
}

static void	sel(Ins i, Fn *fn)
{
	Ref *iarg;
	Ins *i0;
	int ck, cc, n;

	if (isqop(i.op)) {
		/* 128-bit NEON (ops.h q*): addresses and scalars in
		 * registers; a lane index or pshufd selector stays constant */
		emiti(i);
		iarg = curi->arg;
		if (rtype(iarg[0]) != RMem)
			fixarg(&iarg[0], i.op == Oqld ? Kl : argcls(&i, 0), 0, fn);
		if (i.op == Oqst && rtype(iarg[1]) != RMem)
			fixarg(&iarg[1], Kl, 0, fn);
		else if (!isqext(i.op) && i.op != Oqshuf && !req(iarg[1], R))
			fixarg(&iarg[1], argcls(&i, 1), 0, fn);
		return;
	}
	if (INRANGE(i.op, Oalloc, Oalloc1)) {
		i0 = curi - 1;
		salloc(i.to, i.arg[0], fn);
		fixarg(&i0->arg[0], Kl, 0, fn);
		return;
	}
	if (iscmp(i.op, &ck, &cc)) {
		emit(Oflag, i.cls, i.to, R, R);
		i0 = curi;
		if (selcmp(i.arg, ck, fn))
			i0->op += cmpop(cc);
		else
			i0->op += cc;
		return;
	}
	if (i.op == Ocall)
	if (callable(i.arg[0], fn)) {
		emiti(i);
		return;
	}
	/* peephole (book 29.12 favorite): mul by 2^k -> lsl by k */
	if (i.op == Omul && KBASE(i.cls) == 0 && optlevel >= 2 && !skip("mul2k"))
	for (n=0; n<2; n++) {
		Ref cr = i.arg[n];
		int64_t v;
		if (rtype(cr) != RCon)
			continue;
		if (fn->con[cr.val].type != CBits)
			continue;
		v = fn->con[cr.val].bits.i;
		if (v > 0 && (v & (v-1)) == 0) {
			int sh = 0;
			while ((1LL<<sh) < v)
				sh++;
			if (sh < 64) {
				i.op = Oshl;
				i.arg[0] = i.arg[n^1];
				i.arg[1] = getcon(sh, fn);
				break;
			}
		}
	}
	/* (x << k1) | (x >> k2) or + with k1 + k2 == bits -> ror x, k2 */
	if ((i.op == Oor || i.op == Oadd) && KBASE(i.cls) == 0 && curblk
	&& optlevel >= 2 && !skip("ror")) {
		Ins *s0 = bdef(curblk, i.arg[0]);
		Ins *s1 = bdef(curblk, i.arg[1]);

		if (s0 && s1 && s0 != s1 && s0->cls == i.cls && s1->cls == i.cls
		&& single(fn, i.arg[0]) && single(fn, i.arg[1])) {
			Ins *shl = 0, *shr = 0;
			if (s0->op == Oshl && s1->op == Oshr) {
				shl = s0;
				shr = s1;
			} else if (s1->op == Oshl && s0->op == Oshr) {
				shl = s1;
				shr = s0;
			}
			if (shl && req(shl->arg[0], shr->arg[0])
			&& rtype(shl->arg[1]) == RCon && rtype(shr->arg[1]) == RCon) {
				Con *c1 = &fn->con[shl->arg[1].val];
				Con *c2 = &fn->con[shr->arg[1].val];
				int bits = i.cls == Kw ? 32 : 64;
				if (c1->type == CBits && c2->type == CBits) {
					uint64_t k1 = (uint64_t)c1->bits.i & (bits - 1);
					uint64_t k2 = (uint64_t)c2->bits.i & (bits - 1);
					if (k1 > 0 && k2 > 0 && k1 + k2 == (uint64_t)bits) {
						Ref base = shl->arg[0];
						*shl = (Ins){.op = Onop};
						*shr = (Ins){.op = Onop};
						i.op = Oror;
						i.arg[0] = base;
						i.arg[1] = getcon(k2, fn);
						emiti(i);
						iarg = curi->arg;
						fixarg(&iarg[0], i.cls, 0, fn);
						return;
					}
				}
			}
		}
	}
	/* and a, (xor b, -1)  ->  bic a, b */
	if (i.op == Oand && KBASE(i.cls) == 0 && curblk && optlevel >= 2 && !skip("andn")) {
		int u;

		for (u=0; u<2; u++) {
			Ins *n = bdef(curblk, i.arg[u]);
			int64_t v;

			if (!n || n->op != Oxor || n->cls != i.cls || !single(fn, i.arg[u])
			|| !isconbits(fn, n->arg[1], &v)
			|| (i.cls == Kw ? (uint32_t)v != 0xffffffffu : v != -1)
			|| rtype(n->arg[0]) != RTmp || rtype(i.arg[u^1]) != RTmp)
				continue;
			i.op = Oandn;
			i.arg[0] = i.arg[u^1];
			i.arg[1] = n->arg[0];
			*n = (Ins){.op = Onop};
			emiti(i);
			iarg = curi->arg;
			fixarg(&iarg[0], i.cls, 0, fn);
			fixarg(&iarg[1], i.cls, 0, fn);
			return;
		}
	}
	/* add base, idx << k  ->  add base, idx, lsl #k */
	if (i.op == Oadd && KBASE(i.cls) == 0 && curblk && optlevel >= 2 && !skip("addlsl")) {
		int u, kk;

		for (u=0; u<2; u++) {
			Ins *sh = bdef(curblk, i.arg[u]);

			if (!sh || sh->op != Oshl || sh->cls != i.cls || !single(fn, i.arg[u])
			|| rtype(sh->arg[1]) != RCon || rtype(sh->arg[0]) != RTmp
			|| rtype(i.arg[u^1]) != RTmp)
				continue;
			kk = fn->con[sh->arg[1].val].bits.i;
			if (fn->con[sh->arg[1].val].type != CBits || kk < 1 || kk > 4)
				continue;
			i.op = Oaddsl1 + kk - 1;
			i.arg[0] = i.arg[u^1];
			i.arg[1] = sh->arg[0];
			*sh = (Ins){.op = Onop};
			emiti(i);
			iarg = curi->arg;
			fixarg(&iarg[0], i.cls, 0, fn);
			fixarg(&iarg[1], i.cls, 0, fn);
			return;
		}
	}
	/* constant right operands that fit the instruction's immediate form */
	if (KBASE(i.cls) == 0 && rtype(i.arg[1]) == RCon
	&& fn->con[i.arg[1].val].type == CBits) {
		int64_t n, v = fn->con[i.arg[1].val].bits.i;
		int bits = i.cls == Kw ? 32 : 64, ok = 0;

		switch (i.op) {
		case Oadd:
		case Osub:
			switch (imm(&fn->con[i.arg[1].val], i.cls, &n)) {
			case Iplo12:
				ok = 1;
				break;
			case Inlo12:
				i.op = i.op == Oadd ? Osub : Oadd;
				i.arg[1] = getcon(n, fn);
				ok = 1;
				break;
			default:
				break;
			}
			break;
		case Osar:
		case Oshr:
		case Oshl:
		case Oror:
			if (v >= 0 && v < bits)
				ok = 1;
			break;
		case Oand:
		case Oor:
		case Oxor:
			if (arm64_logimm((uint64_t)v, i.cls))
				ok = 1;
			break;
		}
		if (ok) {
			emiti(i);
			iarg = curi->arg;
			fixarg(&iarg[0], argcls(&i, 0), 0, fn);
			return;
		}
	}
	/* every write of a w register clears the upper half: a word tmp's
	 * register already holds it zero-extended, but for upperdirty() */
	if (i.op == Oextuw && rtype(i.arg[0]) == RTmp && i.arg[0].val >= Tmp0
	&& fn->tmp[i.arg[0].val].cls == Kw && fn->tmp[i.arg[0].val].slot == -1
	&& (i.arg[0].val >= ndirty || !dirty[i.arg[0].val])
	&& optlevel >= 2 && !skip("extuw")) {
		i.op = Ocopy;
		i.cls = Kl;
	}
	/* an integer store of 0 stores the zero register (emit: wzr/xzr) */
	if (i.op >= Ostoreb && i.op <= Ostorel && rtype(i.arg[0]) == RCon
	&& fn->con[i.arg[0].val].type == CBits && fn->con[i.arg[0].val].bits.i == 0
	&& optlevel >= 1 && !skip("strzr")) {
		emiti(i);
		iarg = curi->arg;
		fixarg(&iarg[1], argcls(&i, 1), 0, fn);
		return;
	}
	if (i.op != Onop) {
		emiti(i);
		iarg = curi->arg; /* fixarg() can change curi */
		fixarg(&iarg[0], argcls(&i, 0), 0, fn);
		fixarg(&iarg[1], argcls(&i, 1), 0, fn);
	}
}

/* cmn/cmp a, b for the overflow tests; small constants stay immediates.
 * signedonly: a+(-n) and a-n agree on V (not on C), so a negative
 * constant may become a cmp */
static void
ovfcmp(int k, Ref a, Ref b, int signedonly, Fn *fn)
{
	Ref *ia;
	int64_t n;

	if (rtype(b) == RCon) {
		switch (imm(&fn->con[b.val], k, &n)) {
		case Iplo12:
			emit(Oacmn, k, R, a, b);
			fixarg(&curi->arg[0], k, 0, fn);
			return;
		case Inlo12:
			if (signedonly) {
				emit(Oacmp, k, R, a, getcon(n, fn));
				fixarg(&curi->arg[0], k, 0, fn);
				return;
			}
			break;
		default:
			break;
		}
	}
	emit(Oacmn, k, R, a, b);
	ia = curi->arg;
	fixarg(&ia[0], k, 0, fn);
	fixarg(&ia[1], k, 0, fn);
}

/* checked add/sub overflow tests become flags: the sigma front end spells
 * signed add overflow as ((a^r) & (b^r)) < 0 with r = a+b, signed sub as
 * ((a^b) & (a^r)) < 0 with r = a-b, and unsigned add as r < a.  cmn/cmp
 * set V and C for exactly those conditions, so test them directly.
 * returns the jump condition (a flag-based Jjf type) or 0 */
static int
ovfjmp(Blk *b, Ref f, Fn *fn)
{
	Ins *c, *x, *t1, *t2, *r;
	Ref a, bb, ra, rb, iarg[2];
	int k, issub, ck, cc;
	Ref *ia;

	c = bdef(b, f);
	if (!c || !single(fn, f) || (c->cls != Kw))
		return 0;
	if (c->op == Ocultl || c->op == Ocultw) {
		/* r < a for r = add a, bb */
		k = c->op == Ocultl ? Kl : Kw;
		r = bdef(b, c->arg[0]);
		if (!r || r->op != Oadd || r->cls != k)
			return 0;
		if (!req(c->arg[1], r->arg[0]) && !req(c->arg[1], r->arg[1])) {
			/* r = x+C, a = x+c1: the test is a + (C-c1) */
			int64_t q;

			if (!ovflin_diff(c->arg[0], c->arg[1], k, &q))
				return 0;
			ra = c->arg[1];
			rb = getcon(q, fn);
			*c = (Ins){.op = Onop};
			ovfcmp(k, ra, rb, 0, fn);
			return Jjfiuge;
		}
		ra = r->arg[0];
		rb = r->arg[1];
		if (rtype(ra) == RCon) {
			a = ra;
			ra = rb;
			rb = a;
		}
		if (rtype(ra) == RCon)
			return 0;
		*c = (Ins){.op = Onop};
		ovfcmp(k, ra, rb, 0, fn);
		(void)ia;
		return Jjfiuge;
	}
	if (c->op != Ocsltl && c->op != Ocsltw)
		return 0;
	k = c->op == Ocsltl ? Kl : Kw;
	if (!req(c->arg[1], CON_Z) || !single(fn, c->arg[0]))
		return 0;
	x = bdef(b, c->arg[0]);
	if (!x || x->op != Oand || x->cls != k)
		return 0;
	if (!single(fn, x->arg[0]) || !single(fn, x->arg[1]))
		return 0;
	t1 = bdef(b, x->arg[0]);
	t2 = bdef(b, x->arg[1]);
	if (!t1 || !t2 || t1->op != Oxor || t2->op != Oxor || t1->cls != k || t2->cls != k)
		return 0;
	/* t1 = xor, t2 = xor share one operand c; o1, o2 are the others.
	 * add: x = (p^res) & (q^res), res = p+q      -> c == res
	 * sub: x = (a^b) & (a^res),   res = a-b      -> c == a */
	{
		Ref c0 = R, o1 = R, o2 = R;
		int found = 0, u, v;

		for (u=0; u<2 && !found; u++)
		for (v=0; v<2 && !found; v++)
			if (req(t1->arg[u], t2->arg[v])) {
				c0 = t1->arg[u];
				o1 = t1->arg[!u];
				o2 = t2->arg[!v];
				found = 1;
			}
		if (!found)
			return 0;
		issub = -1;
		r = bdef(b, c0);
		if (r && r->cls == k && r->op == Oadd
		&& ((req(o1, r->arg[0]) && req(o2, r->arg[1]))
		 || (req(o1, r->arg[1]) && req(o2, r->arg[0]))))
			issub = 0;
		if (issub < 0) {
			/* sub: res is o1 or o2, the other is b, and c is a */
			r = bdef(b, o2);
			if (r && r->cls == k && r->op == Osub
			&& req(r->arg[0], c0) && req(r->arg[1], o1))
				issub = 1;
			else {
				r = bdef(b, o1);
				if (r && r->cls == k && r->op == Osub
				&& req(r->arg[0], c0) && req(r->arg[1], o2))
					issub = 1;
			}
		}
		if (issub < 0) {
			/* reassociated: res = p+q (add, c0 = res) or
			 * res = a-q (sub, c0 = a) only through linsum */
			if (ovflin_sum(fn, c0, o1, o2, 0, k)) {
				ra = o1; rb = o2; issub = 0;
			} else if (ovflin_sum(fn, c0, o2, o1, 0, k)) {
				ra = o2; rb = o1; issub = 0;
			} else if (ovflin_sum(fn, o2, c0, o1, 1, k)) {
				ra = c0; rb = o1; issub = 1;
			} else if (ovflin_sum(fn, o1, c0, o2, 1, k)) {
				ra = c0; rb = o2; issub = 1;
			} else
				return 0;
			goto fused;
		}
	}
	ra = r->arg[0];
	rb = r->arg[1];
	if (rtype(ra) == RCon) {
		if (issub)
			return 0;
		a = ra;
		ra = rb;
		rb = a;
	}
	if (rtype(ra) == RCon)
		return 0;
fused:
	*c = (Ins){.op = Onop};
	*x = (Ins){.op = Onop};
	*t1 = (Ins){.op = Onop};
	*t2 = (Ins){.op = Onop};
	(void)bb; (void)iarg; (void)ck; (void)cc;
	if (issub) {
		selcmp((Ref[]){ra, rb}, k, fn);
	} else {
		ovfcmp(k, ra, rb, 1, fn);
	}
	return Jjffuo;
}

static void
seljmp(Blk *b, Fn *fn)
{
	Ref r;
	Ins *i, *ir;
	int ck, cc, use;

	if (b->jmp.type == Jswitch) {
		selswitch(b, fn);
		return;
	}
	if (b->jmp.type == Jret0
	|| b->jmp.type == Jjmp
	|| b->jmp.type == Jhlt)
		return;
	assert(b->jmp.type == Jjnz);
	r = b->jmp.arg;
	if (optlevel >= 2 && !skip("ovfjmp")) {
		cc = ovfjmp(b, r, fn);
		if (cc) {
			b->jmp.arg = R;
			b->jmp.type = cc;
			return;
		}
	}
	use = -1;
	b->jmp.arg = R;
	ir = 0;
	i = &b->ins[b->nins];
	while (i > b->ins)
		if (req((--i)->to, r)) {
			use = fn->tmp[r.val].nuse;
			ir = i;
			break;
		}
	if (ir && use == 1
	&& iscmp(ir->op, &ck, &cc)) {
		if (selcmp(ir->arg, ck, fn))
			cc = cmpop(cc);
		b->jmp.type = Jjf + cc;
		*ir = (Ins){.op = Onop};
	}
	else {
		selcmp((Ref[]){r, CON_Z}, Kw, fn);
		b->jmp.type = Jjfine;
	}
}

/* ifconvert's sel0 c; sel1 ...: the condition tested against 0 once,
 * each sel1 a csel / fcsel on ne (spills and copies between them leave
 * NZCV alone). i is the last sel1; returns the sel0 */
static Ins *
selsel(Fn *fn, Blk *b, Ins *i)
{
	Ins *i0, *ic, *si, *grp, *end;
	Ref r;
	int ck, cc;

	for (i0 = i; i0->op == Osel1; i0--)
		;
	assert(i0->op == Osel0);
	/* the condition a compare of this block used only here: compare its
	 * operands again at the select (they are still live) and select on
	 * its condition, as seljmp does for a branch */
	r = i0->arg[0];
	ic = 0;
	cc = Cine;
	if (rtype(r) == RTmp && fn->tmp[r.val].nuse == 1)
		for (si = i0; si > b->ins;)
			if (req((--si)->to, r)) {
				if (iscmp(si->op, &ck, &cc))
					ic = si;
				break;
			}
	if (!ic)
		cc = Cine;
	end = curi;
	for (; i > i0; i--) {
		emit(Oxsel + (ic ? cc : Cine), i->cls, i->to, i->arg[0], i->arg[1]);
		si = curi; /* fixarg emits before it, moving curi */
		si->sigil_ty = i->sigil_ty;
		fixarg(&si->arg[0], i->cls, 0, fn);
		fixarg(&si->arg[1], i->cls, 0, fn);
	}
	grp = curi;
	if (ic) {
		if (selcmp(ic->arg, ck, fn))
			for (si = grp; si < end; si++)
				if (isxsel(si->op))
					si->op = Oxsel + cmpop(cc);
		*ic = (Ins){.op = Onop};
	} else
		selcmp((Ref[]){r, CON_Z}, Kw, fn);
	return i0;
}

/* the address of a 16-byte load or store as [base, #off]: an add of a
 * constant multiple of 16 (chains of them summed) folds into the access,
 * and an add left without uses becomes a nop */
static void
fuseqaddr(Fn *fn)
{
	Blk *b;
	Ins *i, *d;
	Phi *p;
	Ref *ar, base;
	Mem m;
	uint *nuse, n;
	int k, depth;
	int64_t off, c;

	nuse = emalloc(fn->ntmp * sizeof nuse[0]);
	memset(nuse, 0, fn->ntmp * sizeof nuse[0]);
	for (b=fn->start; b; b=b->link) {
		for (p=b->phi; p; p=p->link)
			for (n=0; n<p->narg; n++)
				if (rtype(p->arg[n]) == RTmp)
					nuse[p->arg[n].val]++;
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			for (k=0; k<2; k++)
				if (rtype(i->arg[k]) == RTmp)
					nuse[i->arg[k].val]++;
		if (rtype(b->jmp.arg) == RTmp)
			nuse[b->jmp.arg.val]++;
	}
	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (i->op == Oqld)
				ar = &i->arg[0];
			else if (i->op == Oqst)
				ar = &i->arg[1];
			else
				continue;
			base = *ar;
			off = 0;
			for (depth=0; depth<4 && rtype(base) == RTmp; depth++) {
				d = fn->tmp[base.val].def;
				if (!d || d->op != Oadd || d->cls != Kl
				|| rtype(d->arg[0]) != RTmp
				|| !isconbits(fn, d->arg[1], &c) || (c & 15)
				|| c < 0 || off + c > 1008)
					break;
				off += c;
				base = d->arg[0];
			}
			/* a stack alloc becomes a frame slot below: its accesses
			 * are fusemaddr's */
			d = fn->tmp[base.val].def;
			if (off == 0 || req(base, *ar) || (d && isalloc(d->op)))
				continue;
			/* the uses the chain loses: only the first add's result */
			if (--nuse[ar->val] == 0)
				for (d=b->ins; d<i; d++)
					if (req(d->to, *ar) && d->op == Oadd) {
						/* its own operand loses a use too, but
						 * may still be needed: leave counts high */
						*d = (Ins){.op = Onop};
						break;
					}
			memset(&m, 0, sizeof m);
			m.offset.type = CBits;
			m.offset.bits.i = off;
			m.base = base;
			m.index = R;
			vgrow(&fn->mem, ++fn->nmem);
			fn->mem[fn->nmem-1] = m;
			*ar = MEM(fn->nmem-1);
		}
	free(nuse);
}

/* (a & m) | (~m & b) with both halves used once: move the halves next to
 * the or and mark the three, so emit can print one bsl/bit/bif when
 * register allocation leaves them adjacent (otherwise and/bic/orr) */
static void
fusesel(Fn *fn)
{
	Blk *b;
	Ins *i, *d0, *d1, *ia, *ib, sa, sb;
	Phi *p;
	uint *nuse, n;
	int k;
	Ref m;

	nuse = emalloc(fn->ntmp * sizeof nuse[0]);
	memset(nuse, 0, fn->ntmp * sizeof nuse[0]);
	for (b=fn->start; b; b=b->link) {
		for (p=b->phi; p; p=p->link)
			for (n=0; n<p->narg; n++)
				if (rtype(p->arg[n]) == RTmp)
					nuse[p->arg[n].val]++;
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			for (k=0; k<2; k++)
				if (rtype(i->arg[k]) == RTmp)
					nuse[i->arg[k].val]++;
		if (rtype(b->jmp.arg) == RTmp)
			nuse[b->jmp.arg.val]++;
	}
	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (i->op != Oqor || rtype(i->arg[0]) != RTmp
			|| rtype(i->arg[1]) != RTmp)
				continue;
			ia = ib = 0;
			for (d0=b->ins; d0<i; d0++)
				for (k=0; k<2; k++)
					if (req(d0->to, i->arg[k])) {
						if (d0->op == Oqand && !ia)
							ia = d0;
						else if (d0->op == Oqandn && !ib)
							ib = d0;
					}
			if (!ia || !ib || nuse[ia->to.val] != 1
			|| nuse[ib->to.val] != 1 || req(ia->to, ib->to))
				continue;
			m = ib->arg[0];
			sa = *ia;
			if (req(sa.arg[0], m)) {
				sa.arg[0] = sa.arg[1];
				sa.arg[1] = m;
			} else if (!req(sa.arg[1], m))
				continue;
			/* the halves only read values defined before them, and
			 * nothing between them and the or uses their results */
			sb = *ib;
			sa.op = Oqsela;
			sb.op = Oqselb;
			for (d0=d1=b->ins; d0<i; d0++)
				if (d0 != ia && d0 != ib)
					*d1++ = *d0;
			*d1++ = sa;
			*d1++ = sb;
			assert(d1 == i);
			i->op = Oqsel;
			i->arg[0] = sa.to;
			i->arg[1] = sb.to;
		}
	free(nuse);
}

/* bytes accessed by a scalar load or store */
static int
accsz(Ins *i)
{
	switch (i->op) {
	case Oloadsb: case Oloadub: case Ostoreb: return 1;
	case Oloadsh: case Oloaduh: case Ostoreh: return 2;
	case Oloadsw: case Oloaduw: case Ostorew: case Ostores: return 4;
	case Ostorel: case Ostored: return 8;
	case Oload: return KWIDE(i->cls) ? 8 : 4;
	case Oqld: case Oqst: return 16;
	default: return 0;
	}
}

/* a temp usable as a base or index register: a stack alloc only through
 * its hoisted frame address */
/* a temp with one definition (abi and isel leave some with several:
 * an address built from those may not hold at the access) */
static int
ssa1(Fn *fn, Ref r)
{
	return rtype(r) == RTmp && r.val >= Tmp0 && fn->tmp[r.val].slot == -1
		&& fn->tmp[r.val].ndef == 1 && fn->tmp[r.val].def;
}

/* an index register: one definition, an instruction's or a phi's */
static int noidxphi;

static int
ssa1x(Fn *fn, Ref r)
{
	if (noidxphi)
		return ssa1(fn, r);
	return rtype(r) == RTmp && r.val >= Tmp0 && fn->tmp[r.val].slot == -1
		&& fn->tmp[r.val].ndef == 1;
}

static int
mreg(Fn *fn, Ref *r)
{
	if (rtype(*r) != RTmp || r->val < Tmp0)
		return 0;
	if (fn->tmp[r->val].slot == -1)
		return fn->tmp[r->val].ndef == 1;
	if (hoist && !req(hoist[r->val], R)) {
		*r = hoist[r->val];
		return 1;
	}
	return 0;
}

static int noslotmem;

/* a constant, or a tmp GVN made of one (`%c = copy 8`, hoisted) */
static int
conbits(Fn *fn, Ref r, int64_t *v)
{
	Ins *d;

	if (isconbits(fn, r, v))
		return 1;
	if (rtype(r) != RTmp || r.val < Tmp0 || fn->tmp[r.val].ndef != 1
	|| !(d = fn->tmp[r.val].def) || d->op != Ocopy)
		return 0;
	return isconbits(fn, d->arg[0], v);
}

/* a stack alloc reached through its frame slot (not a hoisted address) */
static int
slotbase(Fn *fn, Ref r)
{
	return rtype(r) == RTmp && r.val >= Tmp0 && fn->tmp[r.val].slot != -1
		&& !(hoist && !req(hoist[r.val], R)) && !noslotmem;
}

/* load/store addresses into the access (-O2):
 *   slot, slot + c             ->  [x29, #o]
 *   add b, (shl x, log2 size)  ->  [b, x, lsl #k]
 *   add b, x                   ->  [b, x]
 *   add b, c (c a multiple of the size, < 4096 * size, or
 *   -256 <= c < 256: ldur/stur)  ->  [b, #c]
 * adds and shifts left without uses become nops */
static void
fusemaddr(Fn *fn)
{
	Blk *b;
	Ins *i, *d, *sh;
	Phi *p;
	Ref *ar, x, y;
	Mem m;
	uint *nuse, n;
	int k, u, sz, lg, chg;
	int64_t c;
	uchar *other;

	noslotmem = skip("slotmem");
	noidxphi = skip("idxphi");
	/* temps used other than as an access's address (phis, jumps, any
	 * other operand): an address add they define stays, so the access
	 * reads it rather than its operands, which would live on past it
	 * (p1 = p + 1 as a loop's next p: [p, #1] kept p and p1 apart) */
	other = emalloc(fn->ntmp);
	if (!skip("maddrlive"))
		for (b=fn->start; b; b=b->link) {
			for (p=b->phi; p; p=p->link)
				for (n=0; n<p->narg; n++)
					if (rtype(p->arg[n]) == RTmp)
						other[p->arg[n].val] = 1;
			if (rtype(b->jmp.arg) == RTmp)
				other[b->jmp.arg.val] = 1;
			for (i=b->ins; i<&b->ins[b->nins]; i++)
				for (k=0; k<2; k++)
					if (rtype(i->arg[k]) == RTmp
					&& !(k == 0 && (isload(i->op) || i->op == Oqld))
					&& !(k == 1 && (isstore(i->op) || i->op == Oqst)))
						other[i->arg[k].val] = 1;
		}
	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (!(sz = accsz(i)))
				continue;
			ar = isstore(i->op) || i->op == Oqst ? &i->arg[1] : &i->arg[0];
			if (sz == 16 && rtype(*ar) == RMem)
				continue; /* fuseqaddr's */
			/* a frame slot, or one plus a constant: [x29, #o]
			 * (emit reaches one out of range through a scratch) */
			if (slotbase(fn, *ar)) {
				memset(&m, 0, sizeof m);
				m.base = SLOT(fn->tmp[ar->val].slot);
				m.index = R;
				m.offset.type = CBits;
				vgrow(&fn->mem, ++fn->nmem);
				fn->mem[fn->nmem-1] = m;
				*ar = MEM(fn->nmem-1);
				continue;
			}
			if (!ssa1(fn, *ar))
				continue;
			d = fn->tmp[ar->val].def;
			/* through copies (byte-offset lowering leaves them) */
			for (u=0; u<4 && d && d->op == Ocopy && ssa1(fn, d->arg[0]); u++)
				d = fn->tmp[d->arg[0].val].def;
			if (!d || d->op != Oadd || d->cls != Kl)
				continue;
			for (u=0; u<2; u++)
				if (slotbase(fn, d->arg[u])
				&& conbits(fn, d->arg[u^1], &c)
				&& c >= 0 && c < (1 << 24))
					break;
			if (u < 2) {
				memset(&m, 0, sizeof m);
				m.base = SLOT(fn->tmp[d->arg[u].val].slot);
				m.index = R;
				m.offset.type = CBits;
				m.offset.bits.i = c;
				vgrow(&fn->mem, ++fn->nmem);
				fn->mem[fn->nmem-1] = m;
				*ar = MEM(fn->nmem-1);
				continue;
			}
			if (other[ar->val])
				continue;
			for (lg=0; (1<<lg) < sz; lg++)
				;
			memset(&m, 0, sizeof m);
			m.index = R;
			/* [b, #c], then [b, x, lsl #k], then [b, x] */
			for (u=0; u<2; u++) {
				x = d->arg[u];
				y = d->arg[u^1];
				/* scaled, or ldur/stur's signed 9 bits */
				if (conbits(fn, y, &c)
				&& ((c >= 0 && c % sz == 0 && c <= 4095LL * sz)
				|| (c >= -256 && c <= 255)) && mreg(fn, &x)) {
					m.base = x;
					m.offset.type = CBits;
					m.offset.bits.i = c;
					break;
				}
			}
			if (u == 2)
				for (u=0; u<2; u++) {
					x = d->arg[u];
					y = d->arg[u^1];
					if (!ssa1(fn, y))
						continue;
					sh = fn->tmp[y.val].def;
					if (!sh || sh->cls != Kl || !ssa1x(fn, sh->arg[0])
					|| !conbits(fn, sh->arg[1], &c))
						continue;
					if (!((sh->op == Oshl && c == lg)
					|| (sh->op == Omul && c == (1LL << lg))))
						continue;
					if (!mreg(fn, &x))
						continue;
					m.base = x;
					m.index = sh->arg[0];
					m.scale = lg;
					break;
				}
			if (u == 2)
				for (u=0; u<2; u++) {
					x = d->arg[u];
					y = d->arg[u^1];
					if (!ssa1x(fn, y) || !mreg(fn, &x))
						continue;
					m.base = x;
					m.index = y;
					m.scale = 0;
					break;
				}
			if (u == 2)
				continue;
			vgrow(&fn->mem, ++fn->nmem);
			fn->mem[fn->nmem-1] = m;
			*ar = MEM(fn->nmem-1);
		}

	/* drop adds and shifts nothing uses any more */
	nuse = emalloc(fn->ntmp * sizeof nuse[0]);
	do {
		chg = 0;
		memset(nuse, 0, fn->ntmp * sizeof nuse[0]);
		for (b=fn->start; b; b=b->link) {
			for (p=b->phi; p; p=p->link)
				for (n=0; n<p->narg; n++)
					if (rtype(p->arg[n]) == RTmp)
						nuse[p->arg[n].val]++;
			for (i=b->ins; i<&b->ins[b->nins]; i++)
				for (k=0; k<2; k++) {
					if (rtype(i->arg[k]) == RTmp)
						nuse[i->arg[k].val]++;
					else if (rtype(i->arg[k]) == RMem) {
						Mem *mm = &fn->mem[i->arg[k].val];
						if (rtype(mm->base) == RTmp)
							nuse[mm->base.val]++;
						if (rtype(mm->index) == RTmp)
							nuse[mm->index.val]++;
					}
				}
			if (rtype(b->jmp.arg) == RTmp)
				nuse[b->jmp.arg.val]++;
		}
		for (b=fn->start; b; b=b->link)
			for (i=b->ins; i<&b->ins[b->nins]; i++)
				if ((i->op == Oadd || i->op == Oshl || i->op == Omul)
				&& i->cls == Kl
				&& rtype(i->to) == RTmp && nuse[i->to.val] == 0
				&& fn->tmp[i->to.val].ndef == 1) {
					*i = (Ins){.op = Onop};
					chg = 1;
				}
	} while (chg);
	for (n=Tmp0; n<(uint)fn->ntmp; n++)
		fn->tmp[n].nuse = nuse[n];
	free(nuse);
	free(other);
}

/* a fast alloc of 64 or more slot words gets a hoisted address temp */
static void
hoistalloc(Fn *fn, Ins *i, int64_t sz)
{
	if (optlevel >= 2 && sz >= 64 && !skip("sahoist")) {
		hoist[i->to.val] = newtmp("sa", Kl, fn);
		nh++;
	}
}

/* a word whose sign bit is known clear: a logical shift right by a
 * constant, a mask that leaves bit 31 off, a narrow unsigned load or
 * extension, a comparison */
static int
wnonneg(Fn *fn, Ref r)
{
	Ins *d;
	Con *c;
	int a;

	if (rtype(r) != RTmp || r.val < Tmp0 || fn->tmp[r.val].ndef != 1
	|| !(d = fn->tmp[r.val].def) || d->cls != Kw || !req(d->to, r))
		return 0;
	switch (d->op) {
	case Oshr:
		if (rtype(d->arg[1]) != RCon)
			return 0;
		c = &fn->con[d->arg[1].val];
		return c->type == CBits && (c->bits.i & 31) != 0;
	case Oand:
		for (a = 0; a < 2; a++)
			if (rtype(d->arg[a]) == RCon) {
				c = &fn->con[d->arg[a].val];
				if (c->type == CBits
				&& ((uint32_t)c->bits.i & 0x80000000u) == 0)
					return 1;
			}
		return 0;
	case Oextub: case Oextuh: case Oloadub: case Oloaduh:
		return 1;
	default:
		return iscmp(d->op, &a, &a);
	}
}

/* extsw of a word with a clear sign bit is extuw, which costs nothing:
 * C's int indexes (sigcc: t = r.val >> 3; tmp[t]) */
static void
nonnegext(Fn *fn)
{
	Blk *b;
	Ins *i;

	for (b = fn->start; b; b = b->link)
		for (i = b->ins; i < &b->ins[b->nins]; i++)
			if (i->op == Oextsw && i->cls == Kl && wnonneg(fn, i->arg[0]))
				i->op = Oextuw;
}

static void
useref(Fn *fn, uint *nuse, Ref r)
{
	if (rtype(r) == RTmp)
		nuse[r.val]++;
	else if (rtype(r) == RMem) {
		useref(fn, nuse, fn->mem[r.val].base);
		useref(fn, nuse, fn->mem[r.val].index);
	}
}

/* the kind of multiply-add op makes with a product: 0 none, 1 scalar,
 * 2 vector */
static int
maddop(int op, int *mul)
{
	switch (op) {
	case Oadd: case Osub: *mul = Omul; return 1;
	case Oqadds: case Oqsubs: *mul = Oqmuls; return 2;
	case Oqaddd: case Oqsubd: *mul = Oqmuld; return 2;
	case Oqaddw: case Oqsubw: *mul = Oqmulw; return 2;
	default: return 0;
	}
}

/* the operand of add / sub i (block b) that is a product to fuse, or -1 */
static int
maddarg(Fn *fn, Blk *b, Ins *i, Ins **def, uint *nuse)
{
	Ins *m, *n;
	int u, kind, mul, flt, best;
	int64_t c;

	if (!(kind = maddop(i->op, &mul)))
		return -1;
	best = -1;
	for (u=0; u<2; u++) {
		if (rtype(i->arg[u]) != RTmp || i->arg[u].val < Tmp0
		|| req(i->arg[0], i->arg[1]))
			continue;
		m = def[i->arg[u].val];
		if (!m || m < b->ins || m >= i || m->op != (uint)mul || m->cls != i->cls)
			continue;
		flt = mul == Oqmulw ? 0 : kind == 2 || KBASE(i->cls) == 1;
		if (flt) {
			if (m->contract != MulContract)
				continue;
		} else {
			/* one product, one use: a second multiply costs more than
			 * the add it saves */
			if (nuse[i->arg[u].val] != 1)
				continue;
			/* a*b - c has no instruction; a constant fits the add */
			if (i->op != Oadd && i->op != Oqaddw && u == 0)
				continue;
			if (rtype(i->arg[u^1]) == RCon)
				continue;
			if (kind == 1 && ((isconbits(fn, m->arg[0], &c) && c > 0 && !(c & (c-1)))
			|| (isconbits(fn, m->arg[1], &c) && c > 0 && !(c & (c-1)))))
				continue; /* a shift */
			/* s = a*b + c; s <u c: adds gives the carry */
			for (n=i+1; n<&b->ins[b->nins] && (n->op == Onop || n->op == Odbgloc); n++)
				;
			if (n < &b->ins[b->nins] && (n->op == Ocultl || n->op == Ocugtl)
			&& (req(n->arg[0], i->to) || req(n->arg[1], i->to)))
				continue;
		}
		/* vectors: only the fused forms that exist */
		if (kind == 2 && flt && i->op != Oqadds && i->op != Oqaddd && u == 0)
			continue;
		if (best < 0 || nuse[i->arg[u].val] < nuse[i->arg[best].val])
			best = u;
	}
	return best;
}

static int
defhere(Blk *b, Ref r)
{
	Phi *p;
	Ins *i;

	if (rtype(r) != RTmp)
		return 0;
	for (p=b->phi; p; p=p->link)
		if (req(p->to, r))
			return 1;
	for (i=b->ins; i<&b->ins[b->nins]; i++)
		if (req(i->to, r))
			return 1;
	return 0;
}

/* *p += x * y with the same p every time round: each load waits for the
 * store before it, and a multiply-add takes longer from its addend (which
 * only another multiply-add could hand on late) than an add does. In a
 * long block the rest takes the time, and the pair is worth having */
static int
memaccum(Fn *fn, Blk *b, Ins *i, Ref ad)
{
	Ins *l, *s;
	Mem *m, *n;
	Ref p, q;

	if (KBASE(i->cls) != 1 || isqop(i->op) || rtype(ad) != RTmp
	|| b->nins > 32)
		return 0;
	for (l=i; l>b->ins;)
		if (req((--l)->to, ad))
			break;
	if (!req(l->to, ad) || !isload(l->op))
		return 0;
	for (s=i+1; s<&b->ins[b->nins]; s++)
		if (isstore(s->op) && req(s->arg[0], i->to))
			break;
	if (s == &b->ins[b->nins])
		return 0;
	p = l->arg[0];
	q = s->arg[1];
	if (rtype(p) != RMem || rtype(q) != RMem)
		return req(p, q) && !defhere(b, p);
	m = &fn->mem[p.val];
	n = &fn->mem[q.val];
	return req(m->base, n->base) && req(m->index, n->index)
		&& m->scale == n->scale && m->offset.type == n->offset.type
		&& m->offset.bits.i == n->offset.bits.i
		&& !defhere(b, m->base) && !defhere(b, m->index);
}

/* multiply-adds: put each product next to the add or sub that uses it, for
 * the emitter to print the two as one (madd in emit.c). Anything the
 * allocator puts between them that gets in the way only undoes the pair.
 * A float product with more uses is multiplied again in each: the original
 * goes when no use is left */
static void
fusemadd(Fn *fn)
{
	Blk *b;
	Ins *i, *m, **def, *out, *o, *o0;
	Phi *p;
	uint *nuse, n;
	int u, k, t0, any;

	t0 = fn->ntmp;
	nuse = emalloc(t0 * sizeof nuse[0]);
	def = emalloc(t0 * sizeof def[0]);
	for (b=fn->start; b; b=b->link) {
		for (p=b->phi; p; p=p->link)
			for (n=0; n<p->narg; n++)
				useref(fn, nuse, p->arg[n]);
		useref(fn, nuse, b->jmp.arg);
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			for (k=0; k<2; k++)
				useref(fn, nuse, i->arg[k]);
	}
	for (b=fn->start; b; b=b->link) {
		any = 0;
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if ((i->op == Omul || i->op == Oqmuls || i->op == Oqmuld || i->op == Oqmulw)
			&& rtype(i->to) == RTmp && i->to.val >= Tmp0
			&& fn->tmp[i->to.val].ndef <= 1) {
				def[i->to.val] = i;
				any = 1;
			}
		if (!any)
			continue;
		out = o = emalloc(2 * b->nins * sizeof out[0]);
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			*o = *i;
			u = maddarg(fn, b, i, def, nuse);
			if (u >= 0 && !memaccum(fn, b, i, i->arg[u^1])) {
				m = def[i->arg[u].val];
				nuse[m->to.val]--;
				o[1] = *i;
				*o = *m;
				o->to = newtmp("ma", m->cls, fn);
				o->contract = MulFuse;
				o[1].arg[u] = o->to;
				/* rega gives the first operand the sum's register,
				 * and the product's operand then takes it over:
				 * right for a value the loop carries (x = x*a + b) */
				if (u == 1 && i->op == Oadd && KBASE(i->cls) == 1) {
					o[1].arg[1] = o[1].arg[0];
					o[1].arg[0] = o->to;
				}
				fn->tmp[o->to.val].ndef = 1;
				fn->tmp[o->to.val].nuse = 1;
				o++;
			}
			o++;
		}
		/* products nothing reads any more */
		o0 = o;
		for (o=out; o<o0; o++)
			if (o->contract != MulFuse && rtype(o->to) == RTmp
			&& o->to.val >= Tmp0 && o->to.val < (uint)t0
			&& def[o->to.val] && nuse[o->to.val] == 0)
				*o = (Ins){.op = Onop};
		idup(b, out, o0 - out);
		free(out);
		/* def[] points into the old array: only this block's */
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (rtype(i->to) == RTmp && i->to.val < (uint)t0)
				def[i->to.val] = 0;
	}
	free(nuse);
	free(def);
}

/* the word tmps whose register may hold more than the word: a copy of a
 * long (a truncation) or of a machine register (the ABI leaves the upper
 * half of a w argument or result undefined) writes nothing when both share
 * the register; and what copies or joins one of those */
static void
upperdirty(Fn *fn)
{
	Blk *b;
	Ins *i;
	Phi *p;
	uint n;
	int chg;

#define DIRTY(r) (rtype(r) == RTmp && ((r).val < Tmp0 \
	|| fn->tmp[(r).val].cls != Kw || dirty[(r).val]))
	ndirty = fn->ntmp;
	dirty = emalloc(ndirty);
	memset(dirty, 0, ndirty);
	do {
		chg = 0;
		for (b=fn->start; b; b=b->link) {
			for (p=b->phi; p; p=p->link)
				for (n=0; n<p->narg; n++)
					if (p->cls == Kw && !dirty[p->to.val] && DIRTY(p->arg[n]))
						chg = dirty[p->to.val] = 1;
			for (i=b->ins; i<&b->ins[b->nins]; i++)
				if (i->op == Ocopy && i->cls == Kw
				&& rtype(i->to) == RTmp && i->to.val >= Tmp0
				&& !dirty[i->to.val] && DIRTY(i->arg[0]))
					chg = dirty[i->to.val] = 1;
		}
	} while (chg);
#undef DIRTY
}

void
arm64_isel(Fn *fn)
{
	Blk *b, **sb;
	Ins *i;
	Phi *p;
	uint n;
	int t0;

	if (optlevel >= 2 && !skip("nonnegext"))
		nonnegext(fn);
	upperdirty(fn);
	fusesel(fn);
	fuseqaddr(fn);
	if (optlevel >= 2 && !skip("ovfjmp") && !skip("ovflin"))
		ovflin_fill(fn);
	t0 = fn->ntmp;
	hoist = emalloc(t0 * sizeof hoist[0]);
	for (n=0; n<(uint)t0; n++)
		hoist[n] = R;
	nh = 0;
	fastalloc_slots(fn, hoistalloc);
	if (optlevel >= 2 && !skip("maddr"))
		fusemaddr(fn);
	if (optlevel >= 2 && !skip("madd"))
		fusemadd(fn);
	/* fp constants in loops: one materialization in the start block */
	nfph = 0;
	fph = 0;
	if (optlevel >= 2 && !skip("fphoist")) {
		Con *c;
		int k, a;
		uint m;

		fillloop(fn);
		for (b=fn->start; b; b=b->link) {
			if (b->loop <= 1)
				continue;
			for (i=b->ins; i<&b->ins[b->nins]; i++)
				for (a=0; a<2; a++) {
					if (rtype(i->arg[a]) != RCon || isqop(i->op))
						continue;
					k = argcls(i, a);
					c = &fn->con[i->arg[a].val];
					if (c->type != CBits || k == Kx)
						continue;
					if (KBASE(k) == 0 && !intcostly(c->bits.i, k))
						continue;
					for (m=0; m<nfph; m++)
						if (fph[m].k == k && fph[m].bits == c->bits.i)
							break;
					if (m < nfph)
						continue;
					fph = realloc(fph, (nfph+1) * sizeof fph[0]);
					fph[nfph++] = (FpHoist){c->bits.i, k,
						newtmp("fpc", k, fn), 0};
				}
		}
	}

	/* the start block last: the integer constants hoisted there are the
	 * ones the other blocks used */
	for (b=fn->start->link ? fn->start->link : fn->start; b;
	b = b == fn->start ? 0 : b->link ? b->link : fn->start) {
		curi = &insb[NIns];
		for (sb=(Blk*[3]){b->s1, b->s2, 0}; *sb; sb++)
			for (p=(*sb)->phi; p; p=p->link) {
				for (n=0; p->blk[n] != b; n++)
					assert(n+1 < p->narg);
				fixarg(&p->arg[n], p->cls, 1, fn);
			}
		curblk = b;
		seljmp(b, fn);
		for (i=&b->ins[b->nins]; i!=b->ins;) {
			--i;
			if (i->op == Osel1) {
				i = selsel(fn, b, i);
				continue;
			}
			assert(i->op != Osel0);
			sel(*i, fn);
		}
		if (b == fn->start && nh)
			for (n=0; n<(uint)t0; n++)
				if (!req(hoist[n], R))
					emit(Oaddr, Kl, hoist[n], SLOT(fn->tmp[n].slot), R);
		if (b == fn->start)
			for (n=0; n<nfph; n++) {
				Ref cr;
				Blk *cb = curblk;

				if (KBASE(fph[n].k) == 0 && !fph[n].used)
					continue;
				cr = newcon(&(Con){.type = CBits,
					.bits.i = fph[n].bits}, fn);
				/* materialize as fixarg would outside a loop */
				curblk = 0;
				emit(Ocopy, fph[n].k, fph[n].t, cr, R);
				fixarg(&curi->arg[0], fph[n].k, 0, fn);
				curblk = cb;
			}
		idup(b, curi, &insb[NIns]-curi);
	}
	free(hoist);
	ovflin_free();
	hoist = 0;
	free(fph);
	fph = 0;
	nfph = 0;

	free(dirty);
	dirty = 0;
	ndirty = 0;
	if (debug['I']) {
		fprintf(stderr, "\n> After instruction selection:\n");
		printfn(fn, stderr);
	}
}
