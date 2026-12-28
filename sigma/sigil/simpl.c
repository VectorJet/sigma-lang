#include "all.h"
#include "sigil.h"

static void
blit(Ref sd[2], int sz, int align, Fn *fn)
{
	struct { int st, ld, cls, size; } *p, tbl[] = {
		{ Ostorel, Oload,   Kl, 8 },
		{ Ostorew, Oload,   Kw, 4 },
		{ Ostoreh, Oloaduh, Kw, 2 },
		{ Ostoreb, Oloadub, Kw, 1 }
	};
	Ref r, r1, ro;
	int off, fwd, n;

	fwd = sz >= 0;
	sz = abs(sz);
	off = fwd ? sz : 0;
	/* no 8-byte chunk when a pointer is 4 bytes wide; align > 0 is the
	 * known operand alignment in bytes, chunks never exceed it (ARMv4T
	 * rotates unaligned word loads instead of faulting or fixing up) */
	for (p=tbl+(SIGIL_PTRSZ == 4); sz; p++)
		for (n=p->size; sz>=n; sz-=n) {
			if (align > 0 && n > align)
				break;
			off -= fwd ? n : 0;
			r = newtmp("blt", p->cls, fn);
			r1 = newtmp("blt", PCLS, fn);
			ro = getcon(off, fn);
			emit(p->st, 0, R, r, r1);
			emit(Oadd, PCLS, r1, sd[1], ro);
			r1 = newtmp("blt", PCLS, fn);
			emit(p->ld, p->cls, r, r1, R);
			emit(Oadd, PCLS, r1, sd[0], ro);
			off += fwd ? 0 : n;
		}
}

static int
ulog2_tab64[64] = {
	63,  0,  1, 41, 37,  2, 16, 42,
	38, 29, 32,  3, 12, 17, 43, 55,
	39, 35, 30, 53, 33, 21,  4, 23,
	13,  9, 18,  6, 25, 44, 48, 56,
	62, 40, 36, 15, 28, 31, 11, 54,
	34, 52, 20, 22,  8,  5, 24, 47,
	61, 14, 27, 10, 51, 19,  7, 46,
	60, 26, 50, 45, 59, 49, 58, 57,
};

static int
ulog2(uint64_t pow2)
{
	return ulog2_tab64[(pow2 * 0x5b31ab928877a7e) >> 58];
}

static int
ispow2(uint64_t v)
{
	return v && (v & (v - 1)) == 0;
}

static void
ins(Ins **pi, int *new, Blk *b, Fn *fn)
{
	ulong ni;
	Con *c;
	Ins *i;
	Ref r;
	int n;

	i = *pi;
	/* simplify more instructions here;
	 * copy 0 into xor, bit rotations,
	 * etc. */
	switch (i->op) {
	case Oblit1:
		assert(i > b->ins);
		assert((i-1)->op == Oblit0);
		if (!*new) {
			curi = &insb[NIns];
			ni = &b->ins[b->nins] - (i+1);
			curi -= ni;
			icpy(curi, i+1, ni);
			*new = 1;
		}
		blit((i-1)->arg, rsval(i->arg[0]),
		     rtype(i->arg[1]) == RInt ? rsval(i->arg[1]) : 0, fn);
		*pi = i-1;
		return;
	case Odiv:
	case Orem:
		/* signed division by 2^k: add the sign bias, then shift/mask */
		r = i->arg[1];
		if (KBASE(i->cls) != 0 || rtype(r) != RCon
		|| rtype(i->arg[0]) != RTmp)
			break;
		c = &fn->con[r.val];
		if (c->type != CBits || c->bits.i < 2 || !ispow2(c->bits.i)
		|| (i->cls == Kw && c->bits.i > 0x40000000))
			break;
		{
			Ref x, t1, t2, t3, t4;
			int bits;

			n = ulog2(c->bits.i);
			bits = i->cls == Kw ? 32 : 64;
			x = i->arg[0];
			if (!*new) {
				curi = &insb[NIns];
				ni = &b->ins[b->nins] - (i+1);
				curi -= ni;
				icpy(curi, i+1, ni);
				*new = 1;
			}
			t1 = newtmp("sdv", i->cls, fn);
			t2 = newtmp("sdv", i->cls, fn);
			t3 = newtmp("sdv", i->cls, fn);
			if (i->op == Odiv)
				emit(Osar, i->cls, i->to, t3, getcon(n, fn));
			else {
				t4 = newtmp("sdv", i->cls, fn);
				emit(Osub, i->cls, i->to, x, t4);
				emit(Oand, i->cls, t4, t3, getcon(-(int64_t)c->bits.i, fn));
			}
			emit(Oadd, i->cls, t3, x, t2);
			emit(Oshr, i->cls, t2, t1, getcon(bits - n, fn));
			emit(Osar, i->cls, t1, x, getcon(bits - 1, fn));
		}
		return;
	case Ostoreb: case Ostoreh: case Ostorew: case Ostorel:
	case Ostores: case Ostored:
		/* storing an undefined value (a field never set, which C
		 * then returns or copies whole): no store at all */
		if (req(i->arg[0], UNDEF) && !skip("undefstore"))
			*i = (Ins){.op = Onop};
		break;
	case Oudiv:
	case Ourem:
		r = i->arg[1];
		if (KBASE(i->cls) == 0)
		if (rtype(r) == RCon) {
			c = &fn->con[r.val];
			if (c->type == CBits)
			if (ispow2(c->bits.i)) {
				n = ulog2(c->bits.i);
				if (i->op == Ourem) {
					i->op = Oand;
					i->arg[1] = getcon((1ull<<n) - 1, fn);
				} else {
					i->op = Oshr;
					i->arg[1] = getcon(n, fn);
				}
			}
		}
		break;
	}
	if (*new)
		emiti(*i);
}

/* ---- algebraic combine (-O2) ------------------------------------------
 *
 * combine(fn, 0) runs after ranges() and before the e-graph and gvn: it
 * only resolves copies now. The overflow tests (add/sub/neg and, since
 * the mulo rules, multiply by a constant), inverse pairs, shift chains
 * and ==/!= through x+c are e-graph rules (egrules.c), with SMT proofs.
 * combine(fn, 1) runs after linrec (which matches `mul`) and before
 * legalize64, so 64-bit operations on 32-bit targets are also reduced:
 *   - mul by 2^k becomes a shift, udiv/urem by 2^k a shift/mask, signed
 *     div/rem by 2^k the bias-and-shift sequence.
 *
 * Every rule is a local rewrite of one instruction (plus at most three
 * fresh ones inserted before it) that only reads definitions that dominate
 * it, taken from a table of the instructions seen so far.
 */

static Fn *cfn;
static Ins *cdef;  /* definitions seen so far, by tmp */
static char *chas;
static uint cnt;
static Ins *cout;
static uint cnout, ccout;

static void
cpush(Ins i)
{
	Ins *n;

	if (cnout == ccout) {
		ccout = ccout ? 2*ccout : 64;
		n = emalloc(ccout * sizeof n[0]);
		if (cnout)
			memcpy(n, cout, cnout * sizeof n[0]);
		free(cout);
		cout = n;
	}
	cout[cnout++] = i;
}

static Ins *
cd(Ref r)
{
	if (rtype(r) != RTmp || r.val >= cnt || !chas[r.val])
		return 0;
	return &cdef[r.val];
}

/* Chasing through an Ocopy is an identity only at the machine level.
 * Do not erase a source-level pointer/aggregate reinterpretation. */
static int
copy_types_preserved(Fn *fn, Ref dst, Ref src)
{
	SigilType *dt, *st;

	dt = rtype(dst) == RTmp ? fn->tmp[dst.val].sigil_ty : NULL;
	st = rtype(src) == RTmp ? fn->tmp[src.val].sigil_ty : NULL;
	if (!sigil_type_is_address(dt) && !sigil_type_is_address(st))
		return 1;
	return dt && st && sigil_type_is_address(dt) && sigil_type_is_address(st);
}

/* look through copies: a copy of a constant or of a same-class temp */
static Ref
cres(Ref r)
{
	Ins *d;

	while ((d = cd(r)) && d->op == Ocopy) {
		if (rtype(d->arg[0]) == RTmp) {
			if (d->arg[0].val >= cnt
			|| cfn->tmp[d->arg[0].val].cls != d->cls)
				break;
		} else if (rtype(d->arg[0]) != RCon)
			break;
		if (!copy_types_preserved(cfn, r, d->arg[0]))
			break;
		r = d->arg[0];
	}
	return r;
}

/* signed value of a constant of class k */
static int
cval(Ref r, int k, int64_t *v)
{
	int64_t x;

	if (!isconbits(cfn, r, &x))
		return 0;
	*v = k == Kl ? x : (int32_t)x;
	return 1;
}

static Ref
ccon(uint64_t v, int k)
{
	return getcon(k == Kl ? (int64_t)v : (int64_t)(uint32_t)v, cfn);
}

static int
isunk(int k)
{
	return k == Kw || k == Kl;
}

/* x / 2^n and x % 2^n, signed: bias negative dividends by 2^n - 1 */
static void
sdivpow2(Ins *i, int n)
{
	Ref x, t1, t2, t3, t4;
	int k, bits;

	k = i->cls;
	bits = k == Kw ? 32 : 64;
	x = i->arg[0];
	t1 = newtmp("sdv", k, cfn);
	t2 = newtmp("sdv", k, cfn);
	t3 = newtmp("sdv", k, cfn);
	cpush((Ins){.op = Osar, .cls = k, .to = t1,
		.arg = {x, getcon(bits - 1, cfn)}});
	cpush((Ins){.op = Oshr, .cls = k, .to = t2,
		.arg = {t1, getcon(bits - n, cfn)}});
	cpush((Ins){.op = Oadd, .cls = k, .to = t3, .arg = {x, t2}});
	if (i->op == Odiv) {
		i->op = Osar;
		i->arg[0] = t3;
		i->arg[1] = getcon(n, cfn);
	} else {
		t4 = newtmp("sdv", k, cfn);
		cpush((Ins){.op = Oand, .cls = k, .to = t4,
			.arg = {t3, ccon(-(1ull << n), k)}});
		i->op = Osub;
		i->arg[0] = x;
		i->arg[1] = t4;
	}
}

/* the least s with ceil(2^(w+s) / d) = m below 2^w that divides every
 * n-bit number exactly: m*d - 2^(w+s) <= 2^(w+s-n). 0 when there is none */
static int
magic(uint64_t d, int w, int n, uint64_t *m, int *s)
{
	unsigned __int128 p, q;
	int k;

	for (k=0; k<w && (k == 0 || d >> (k-1)); k++) {
		p = (unsigned __int128)1 << (w+k);
		q = (p + d - 1) / d;
		if (q >> w)
			return 0;
		if (q*d - p <= (unsigned __int128)1 << (w+k-n)) {
			*m = q;
			*s = k;
			return 1;
		}
	}
	return 0;
}

static Ref
cbin(int op, int k, Ref a, Ref b)
{
	Ref r;

	r = newtmp("dvc", k, cfn);
	cpush((Ins){.op = op, .cls = k, .to = r, .arg = {a, b}});
	return r;
}

/* x / d and x % d by a constant that is no power of two: a multiply by its
 * reciprocal and a shift (Granlund and Montgomery, "Division by invariant
 * integers using multiplication"), 5 cycles for a division's 7 to 20 */
static void
divcon(Ins *i, uint64_t d)
{
	Ref x, q, t;
	uint64_t m;
	int k, sg, s, pre;

	k = i->cls;
	x = i->arg[0];
	sg = i->op == Odiv || i->op == Orem;
	if (T.ptrsz == 4 || rtype(x) != RTmp || skip("divcon"))
		return;
	pre = 0;
	if (k == Kw) {
		/* in 64 bits, where the product fits */
		if (!magic(d, 32, sg ? 31 : 32, &m, &s)) {
			if (sg)
				return;
			m = UINT64_MAX / d + 1;
			q = cbin(Oumulh, Kl, cbin(Oextuw, Kl, x, R), getcon(m, cfn));
		} else {
			q = cbin(Omul, Kl, cbin(sg ? Oextsw : Oextuw, Kl, x, R), getcon(m, cfn));
			q = cbin(sg ? Osar : Oshr, Kl, q, getcon(32+s, cfn));
		}
		q = cbin(Ocopy, Kw, q, R);
		if (sg)
			q = cbin(Osub, Kw, q, cbin(Osar, Kw, x, getcon(31, cfn)));
	} else if (sg) {
		if (!magic(d, 64, 63, &m, &s))
			return;
		q = cbin(Osmulh, Kl, x, getcon(m, cfn));
		if (m >> 63)
			q = cbin(Oadd, Kl, q, x);
		if (s)
			q = cbin(Osar, Kl, q, getcon(s, cfn));
		q = cbin(Osub, Kl, q, cbin(Osar, Kl, x, getcon(63, cfn)));
	} else {
		if (!magic(d, 64, 64, &m, &s)) {
			pre = __builtin_ctzll(d);
			if (pre && magic(d >> pre, 64, 64-pre, &m, &s)) {
				q = cbin(Oshr, Kl, x, getcon(pre, cfn));
				q = cbin(Oumulh, Kl, q, getcon(m, cfn));
			} else {
				/* a 65-bit multiplier: 2^64 + m */
				s = 64 - __builtin_clzll(d);
				if (s == 64)
					return;
				m = (((unsigned __int128)1 << (64+s)) + d - 1) / d;
				t = cbin(Oumulh, Kl, x, getcon(m, cfn));
				q = cbin(Oshr, Kl, cbin(Osub, Kl, x, t), getcon(1, cfn));
				q = cbin(Oadd, Kl, q, t);
				s--;
			}
		} else
			q = cbin(Oumulh, Kl, x, getcon(m, cfn));
		if (s)
			q = cbin(Oshr, Kl, q, getcon(s, cfn));
	}
	if (i->op == Orem || i->op == Ourem) {
		t = cbin(Omul, k, q, getcon(d, cfn));
		i->op = Osub;
		i->arg[1] = t;
	} else {
		i->op = Ocopy;
		i->arg[0] = q;
		i->arg[1] = R;
	}
	i->sigil_arg_ty[0] = i->sigil_arg_ty[1] = NULL;
}

/* x * ((2^j + 1) << s), j <= 4: (x + (x << j)) << s, which arm64 selects
 * as one add with a shifted operand (and an lsl, which a following add
 * takes in too); mul needed the constant in a register as well */
static void
mulshadd(Ins *i, uint64_t u)
{
	Ref x, t1, t2;
	int k, s, j;

	k = i->cls;
	s = __builtin_ctzll(u);
	u >>= s;
	if (u < 3 || !ispow2(u - 1) || (j = ulog2(u - 1)) > 4)
		return;
	x = i->arg[0];
	t1 = newtmp("msa", k, cfn);
	cpush((Ins){.op = Oshl, .cls = k, .to = t1, .arg = {x, getcon(j, cfn)}});
	if (s == 0) {
		i->op = Oadd;
		i->arg[1] = t1;
		return;
	}
	t2 = newtmp("msa", k, cfn);
	cpush((Ins){.op = Oadd, .cls = k, .to = t2, .arg = {x, t1}});
	i->op = Oshl;
	i->arg[0] = t2;
	i->arg[1] = getcon(s, cfn);
}

/* x * 2.0 is x + x, exactly, and an addition is the shorter operation. Not
 * when the product may join the sum it goes into (contract) */
static void
dbl(Ins *i)
{
	Tmp *t;
	Con *c;
	Use *u;
	int n;

	for (n=0; n<2; n++) {
		if (rtype(i->arg[n]) != RCon || rtype(i->arg[!n]) != RTmp)
			continue;
		c = &cfn->con[i->arg[n].val];
		if (c->type != CBits
		|| (i->cls == Kd ? (uint64_t)c->bits.i != 0x4000000000000000ull
		    : (uint32_t)c->bits.i != 0x40000000u))
			continue;
		if (i->contract && rtype(i->to) == RTmp) {
			t = &cfn->tmp[i->to.val];
			for (u=t->use; u<&t->use[t->nuse]; u++)
				if (u->type == UIns && (u->u.ins->op == Oadd
				|| u->u.ins->op == Osub))
					return;
		}
		i->op = Oadd;
		i->arg[n] = i->arg[!n];
		i->sigil_arg_ty[n] = i->sigil_arg_ty[!n];
		i->contract = 0;
		return;
	}
}

static void
lateins(Ins *i)
{
	int64_t c;
	uint64_t u;
	int k;

	k = i->cls;
	if (i->op == Osub && isunk(k) && rtype(i->arg[1]) == RTmp
	&& cval(i->arg[0], k, &c) && c == 0) {
		/* no register for the zero */
		i->op = Oneg;
		i->arg[0] = i->arg[1];
		i->sigil_arg_ty[0] = i->sigil_arg_ty[1];
		i->arg[1] = R;
		i->sigil_arg_ty[1] = NULL;
		return;
	}
	if (i->op == Omul && KBASE(k) == 1 && !skip("mul2")) {
		dbl(i);
		return;
	}
	if (!isunk(k) || rtype(i->arg[1]) != RCon)
		return;
	if (!cval(i->arg[1], k, &c))
		return;
	u = k == Kl ? (uint64_t)c : (uint32_t)c;
	switch (i->op) {
	case Omul:
		if (ispow2(u) && u > 1) {
			i->op = Oshl;
			i->arg[1] = getcon(ulog2(u), cfn);
		} else if (ispow2(k == Kl ? -u : (uint32_t)-u)
		&& u != (k == Kl ? ~(uint64_t)0 : 0xffffffffu)
		&& rtype(i->arg[0]) == RTmp && !skip("mulneg")) {
			/* x * -8, an index counting down: -(x << 3) */
			Ref t = newtmp("mn", k, cfn);
			u = k == Kl ? -u : (uint32_t)-u;
			cpush((Ins){.op = Oshl, .cls = k, .to = t,
				.arg = {i->arg[0], getcon(ulog2(u), cfn)}});
			i->op = Oneg;
			i->arg[0] = t;
			i->arg[1] = R;
			i->sigil_arg_ty[0] = i->sigil_arg_ty[1] = NULL;
		} else if (u > 2 && strncmp(T.name, "arm64", 5) == 0
		&& rtype(i->arg[0]) == RTmp && !skip("mulshadd"))
			mulshadd(i, u);
		break;
	case Oudiv:
		if (ispow2(u) && u > 1) {
			i->op = Oshr;
			i->arg[1] = getcon(ulog2(u), cfn);
		} else if (u > 2)
			divcon(i, u);
		break;
	case Ourem:
		if (ispow2(u) && u > 1) {
			i->op = Oand;
			i->arg[1] = ccon(u - 1, k);
		} else if (u > 2)
			divcon(i, u);
		break;
	case Odiv:
	case Orem:
		/* the divisor is c as a signed number: 2^31 in a Kw
		 * constant is INT32_MIN, not a power of two to divide by */
		if (c >= 2 && ispow2(c) && rtype(i->arg[0]) == RTmp)
			sdivpow2(i, ulog2(c));
		else if (c > 2)
			divcon(i, c);
		break;
	}
}

/* a byte or half store writes the low bits of its value alone: what an
 * extension or a mask did to the others is not needed */
static void
narrowstore(Ins *i)
{
	Ins *d;
	Ref r;
	int64_t c, m;
	int n;

	m = i->op == Ostoreb ? 0xff : 0xffff;
	for (n=0; n<8 && rtype(i->arg[0]) == RTmp; n++) {
		r = i->arg[0];
		if (r.val >= cnt || !chas[r.val])
			return;
		d = &cdef[r.val];
		if (d->cls != Kw && d->cls != Kl)
			return;
		switch (d->op) {
		case Oextsb: case Oextub:
			if (i->op != Ostoreb)
				return;
			break;
		case Oextsh: case Oextuh: case Ocopy:
			break;
		case Oand:
			if (!cval(d->arg[1], d->cls, &c) || (c & m) != m)
				return;
			break;
		default:
			return;
		}
		/* where pointers are 32 bits an l is two registers */
		if (rtype(d->arg[0]) != RTmp || KBASE(cfn->tmp[d->arg[0].val].cls) != 0
		|| (T.ptrsz == 4 && cfn->tmp[d->arg[0].val].cls != Kw)
		|| sigil_type_is_address(cfn->tmp[d->arg[0].val].sigil_ty))
			return;
		i->arg[0] = d->arg[0];
	}
}

/* argument n is read as a w: what a mask or an extension did to the bits
 * above, for this reader alone, is not needed. (With another reader the
 * value before it would have to live next to the one after it.) */
static void
readw(Ins *i, int n)
{
	Ins *d;
	Ref r;
	int64_t c;
	int k;

	if (T.ptrsz == 4)
		return;
	for (k=0; k<8 && (d = cd(i->arg[n])); k++) {
		if (cfn->tmp[i->arg[n].val].nuse != 1)
			return;
		switch (d->op) {
		case Oextsw: case Oextuw:
			break;
		case Ocopy:
			if (!isunk(d->cls))
				return;
			break;
		case Oand:
			if (!isunk(d->cls) || !cval(d->arg[1], d->cls, &c)
			|| (c & 0xffffffff) != 0xffffffff)
				return;
			break;
		default:
			return;
		}
		r = d->arg[0];
		if (rtype(r) != RTmp || KBASE(cfn->tmp[r.val].cls) != 0
		|| sigil_type_is_address(cfn->tmp[r.val].sigil_ty))
			return;
		i->arg[n] = r;
	}
}

/* a shift reads the low 5 or 6 bits of its count alone: what an extension
 * or a mask did to the others is not needed */
static void
shiftby(Ins *i)
{
	Ins *d;
	Ref r;
	int64_t c, m;
	int n;

	if (!isunk(i->cls) || T.ptrsz == 4)
		return;
	m = i->cls == Kl ? 63 : 31;
	for (n=0; n<8 && (d = cd(i->arg[1])); n++) {
		if (!isunk(d->cls))
			return;
		switch (d->op) {
		case Oextsb: case Oextub: case Oextsh: case Oextuh:
		case Oextsw: case Oextuw: case Ocopy:
			break;
		case Oand:
			if (!cval(d->arg[1], d->cls, &c) || (c & m) != m)
				return;
			break;
		default:
			return;
		}
		r = d->arg[0];
		if (rtype(r) != RTmp || KBASE(cfn->tmp[r.val].cls) != 0
		|| sigil_type_is_address(cfn->tmp[r.val].sigil_ty))
			return;
		i->arg[1] = r;
	}
}

/* x < 0 | x > c, c >= 0: one unsigned x > c, what every checked conversion
 * to an unsigned type comes down to. Either order; also x >= c */
static void
outside(Ins *i)
{
	Ins *lo, *hi, *t;
	int64_t z, c;
	int lk, hk, lc, hc;

	if (i->cls != Kw || !(lo = cd(i->arg[0])) || !(hi = cd(i->arg[1]))
	|| !iscmp(lo->op, &lk, &lc) || !iscmp(hi->op, &hk, &hc)
	|| lk != hk || !isunk(lk))
		return;
	if (lc != Cislt) {
		t = lo, lo = hi, hi = t;
		lc = hc;
		iscmp(hi->op, &hk, &hc);
	}
	if (lc != Cislt || (hc != Cisgt && hc != Cisge)
	|| rtype(lo->arg[0]) != RTmp || !req(lo->arg[0], hi->arg[0])
	|| !cval(lo->arg[1], lk, &z) || z != 0
	|| !cval(hi->arg[1], lk, &c) || c < 0)
		return;
	i->op = (lk == Kw ? Ocmpw : Ocmpl) + (hc == Cisgt ? Ciugt : Ciuge);
	i->arg[0] = hi->arg[0];
	i->arg[1] = hi->arg[1];
	i->sigil_arg_ty[0] = hi->sigil_arg_ty[0];
	i->sigil_arg_ty[1] = hi->sigil_arg_ty[1];
}

void
combine(Fn *fn, int late)
{
	Blk *b;
	Ins *i, n;
	uint k, t;
	int ck, cc, rdw;

	rdw = late && !skip("readw");
	if (rdw)
		filluse(fn);
	cfn = fn;
	cnt = fn->ntmp;
	cdef = emalloc(cnt * sizeof cdef[0]);
	chas = emalloc(cnt);
	memset(chas, 0, cnt);
	cout = 0;
	cnout = ccout = 0;
	k = 0;
	for (b = late ? fn->start : fn->rpo[0]; b;) {
		cnout = 0;
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			n = *i;
			if ((Oadd <= n.op && n.op <= Oshl) || iscmp(n.op, &ck, &cc)) {
				n.arg[0] = cres(n.arg[0]);
				n.arg[1] = cres(n.arg[1]);
			}
			if (late) {
				lateins(&n);
				/* late, when the checks that read the value as well
				 * are gone */
				if (n.op == Ostorew && rdw)
					readw(&n, 0);
				else if (iscmp(n.op, &ck, &cc) && ck == Kw && rdw) {
					readw(&n, 0);
					readw(&n, 1);
				}
			}
			else if ((n.op == Ostoreb || n.op == Ostoreh) && !skip("narrowst"))
				narrowstore(&n);
			else if (n.op == Oor && !skip("outside"))
				outside(&n);
			else if ((n.op == Oshl || n.op == Oshr || n.op == Osar)
			&& !skip("shiftby"))
				shiftby(&n);
			cpush(n);
			t = n.to.val;
			if (rtype(n.to) == RTmp && t < cnt) {
				cdef[t] = n;
				chas[t] = 1;
			}
		}
		idup(b, cout, cnout);
		if (late)
			b = b->link;
		else
			b = ++k < fn->nblk ? fn->rpo[k] : 0;
	}
	free(cdef);
	free(chas);
	free(cout);
	cout = 0;
	ccout = 0;
	/* operands were rewritten in place: later passes read the uses */
	filluse(fn);
}


/* temps that are a single copy of an integer constant, after folding and
 * code motion left `%t =l copy 1` apart from its uses: isel sees the
 * constant again (immediates, address offsets). Its own scan: abi1 and
 * blitloop rewrote the blocks since tmp[].def was filled. */
static void
propcon(Fn *fn)
{
	Blk *b;
	Ins *i;
	Phi *p;
	Ref *con, c0, c1;
	uchar *ndef;
	uint t;

	if (skip("propcon"))
		return;
	con = emalloc(fn->ntmp * sizeof con[0]);
	ndef = emalloc(fn->ntmp);
	for (b = fn->start; b; b = b->link) {
		for (p = b->phi; p; p = p->link)
			if (rtype(p->to) == RTmp && ndef[p->to.val] < 2)
				ndef[p->to.val] = 2;
		for (i = b->ins; i < &b->ins[b->nins]; i++) {
			if (rtype(i->to) != RTmp)
				continue;
			t = i->to.val;
			if (ndef[t] < 2)
				ndef[t]++;
			if (i->op == Ocopy && rtype(i->arg[0]) == RCon
			&& fn->con[i->arg[0].val].type == CBits && i->cls == fn->tmp[t].cls)
				con[t] = i->arg[0];
			else
				con[t] = R;
		}
	}
	for (t = 0; t < fn->ntmp; t++)
		if (ndef[t] != 1)
			con[t] = R;
	for (b = fn->start; b; b = b->link)
		for (i = b->ins; i < &b->ins[b->nins]; i++) {
			if (i->op < Oadd || i->op > Ocuod || KBASE(i->cls) != 0)
				continue;
			/* a w temp in an l operand is zero-extended: only
			 * the class the copy had */
			c0 = c1 = R;
			if (rtype(i->arg[0]) == RTmp && fn->tmp[i->arg[0].val].cls == argcls(i, 0))
				c0 = con[i->arg[0].val];
			if (rtype(i->arg[1]) == RTmp && fn->tmp[i->arg[1].val].cls == argcls(i, 1))
				c1 = con[i->arg[1].val];
			/* one constant operand at most: no op on two constants */
			if (!req(c1, R) && rtype(i->arg[0]) != RCon)
				i->arg[1] = c1;
			else if (!req(c0, R) && rtype(i->arg[1]) != RCon
			&& i->op <= Oshl) { /* a compare keeps its constant right */
				i->arg[0] = c0;
				/* and so does a commutative op: isel's immediates
				 * are right operands */
				if (i->op == Oadd || i->op == Omul || i->op == Oand
				|| i->op == Oor || i->op == Oxor) {
					i->arg[0] = i->arg[1];
					i->arg[1] = c0;
				}
			}
		}
	free(con);
	free(ndef);
}

void
simpl(Fn *fn)
{
	Blk *b;
	Ins *i;
	int new;

	blitloop(fn);
	if (optlevel >= 1)
		propcon(fn);

	for (b=fn->start; b; b=b->link) {
		new = 0;
		for (i=&b->ins[b->nins]; i!=b->ins;) {
			--i;
			ins(&i, &new, b, fn);
		}
		if (new)
			idup(b, curi, &insb[NIns]-curi);
	}
}

