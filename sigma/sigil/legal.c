/* 64-bit legalization for 32-bit targets (arm32 phase 2).
 *
 * A 32-bit target has no 64-bit registers, so every class-l temporary is
 * split into two class-w temporaries holding its low and high halves.
 * The pass runs on SSA form just before abi1: each l temp has one
 * definition, so its two halves each have one too, and phis split into
 * two phis. Nothing is left in class l afterwards, so the backend only
 * ever sees w, s and d.
 *
 * Everything that has no carry flag in the IL is expressed in plain w
 * operations (carry = unsigned compare of the sum with an addend), so
 * the lowered code runs on any target, which is how it is tested
 * (-L forces the pass on a 64-bit host). A backend may fuse the
 * sequences into adds/adc and umull later.
 *
 * Not yet legalized (reported by die): an l value crossing a call
 * boundary (parameters, arguments, results, returns), 64-bit division
 * and remainder, umulh/smulh, conversions to and from floating point,
 * l switch operands. Those need the ABI (register pairs) or runtime
 * helpers and belong to the backend work. */

#include "all.h"

int legal64; /* -L: legalize on any target (testing) */

static Fn *fn;
static int *himap; /* tmp -> tmp of its high half, 0 when not split */
static int nhimap;
static Ins *buf;
static uint nbuf, cbuf;
static int wn;   /* AAPCS word index of the next parameter / argument */
static int mode; /* 1 in the parameters, 2 in an argument list, else 0 */

static int
isplit(Ref r)
{
	return rtype(r) == RTmp && r.val >= Tmp0 && (int)r.val < nhimap
		&& himap[r.val];
}

static Ref
lo(Ref r)
{
	int64_t v;

	if (rtype(r) == RCon) {
		Con *c = &fn->con[r.val];
		/* an address is a 32-bit pointer here: it is its low half */
		if (c->type == CAddr)
			return r;
		v = c->type == CBits ? c->bits.i : 0;
		return getcon((int32_t)v, fn);
	}
	return r;
}

static Ref
hi(Ref r)
{
	int64_t v;

	if (rtype(r) == RCon) {
		Con *c = &fn->con[r.val];
		if (c->type == CAddr)
			die("legal: 64-bit address constant");
		v = c->type == CBits ? c->bits.i : 0;
		return getcon((int32_t)(v >> 32), fn);
	}
	if (!isplit(r))
		die("legal: class-l operand %s is not a 64-bit temporary",
			rtype(r) == RTmp ? fn->tmp[r.val].name : "?");
	return TMP(himap[r.val]);
}

/* a w-class use of r: a split temp stands for its low half */
static Ref
asw(Ref r)
{
	return rtype(r) == RCon ? lo(r) : r;
}

static void
push(int op, int k, Ref to, Ref a0, Ref a1)
{
	if (nbuf == cbuf) {
		cbuf = cbuf ? 2 * cbuf : 256;
		buf = realloc(buf, cbuf * sizeof *buf);
		if (!buf)
			die("out of memory");
	}
	buf[nbuf++] = (Ins){.op = op, .cls = k, .to = to, .arg = {a0, a1}};
}

static Ref
w(int op, Ref a0, Ref a1)
{
	Ref t = newtmp(0, Kw, fn);

	push(op, Kw, t, a0, a1);
	return t;
}

static Ref
K(int64_t v)
{
	return getcon(v, fn);
}

/* high 32 bits of the 32x32 unsigned product, in w operations */
static Ref
mulhu(Ref a, Ref b)
{
	Ref a0 = w(Oand, a, K(0xffff)), a1 = w(Oshr, a, K(16));
	Ref b0 = w(Oand, b, K(0xffff)), b1 = w(Oshr, b, K(16));
	Ref p00 = w(Omul, a0, b0), p01 = w(Omul, a0, b1);
	Ref p10 = w(Omul, a1, b0), p11 = w(Omul, a1, b1);
	Ref mid = w(Oadd, w(Oshr, p00, K(16)),
		w(Oadd, w(Oand, p01, K(0xffff)), w(Oand, p10, K(0xffff))));
	Ref h = w(Oadd, p11, w(Oadd, w(Oshr, p01, K(16)), w(Oshr, p10, K(16))));

	return w(Oadd, h, w(Oshr, mid, K(16)));
}

/* high 64 bits of the 64x64 unsigned product, from 32-bit limbs:
 * a = a1:a0, b = b1:b0; the product is p00 + (p01 + p10) << 32 + p11 << 64 */
static void
umulh64(Ref a0, Ref a1, Ref b0, Ref b1, Ref *rl, Ref *rh)
{
	Ref p00h = mulhu(a0, b0);
	Ref p01l = w(Omul, a0, b1), p01h = mulhu(a0, b1);
	Ref p10l = w(Omul, a1, b0), p10h = mulhu(a1, b0);
	Ref p11l = w(Omul, a1, b1), p11h = mulhu(a1, b1);
	/* carries out of the middle column: p00h + p01l + p10l */
	Ref s1 = w(Oadd, p00h, p01l), c1 = w(Ocultw, s1, p00h);
	Ref s2 = w(Oadd, s1, p10l), c2 = w(Ocultw, s2, s1);
	Ref mc = w(Oadd, c1, c2);
	/* low limb of the result: p11l + p01h + p10h + mc, carrying into the high */
	Ref t1 = w(Oadd, p11l, p01h), d1 = w(Ocultw, t1, p11l);
	Ref t2 = w(Oadd, t1, p10h), d2 = w(Ocultw, t2, t1);
	Ref t3 = w(Oadd, t2, mc), d3 = w(Ocultw, t3, t2);

	*rl = t3;
	*rh = w(Oadd, p11h, w(Oadd, d1, w(Oadd, d2, d3)));
}

/* dst = (x & nm) | (y & m) */
static Ref
sel(Ref x, Ref nm, Ref y, Ref m)
{
	return w(Oor, w(Oand, x, nm), w(Oand, y, m));
}

static void
shift(int op, Ins *i)
{
	Ref a = i->arg[0], n = i->arg[1];
	Ref al = lo(a), ah = hi(a);
	Ref rl, rh;
	int64_t c;

	if (isconbits(fn, n, &c)) {
		c &= 63;
		if (c == 0) {
			rl = al;
			rh = ah;
		} else if (op == Oshl) {
			if (c < 32) {
				rh = w(Oor, w(Oshl, ah, K(c)), w(Oshr, al, K(32 - c)));
				rl = w(Oshl, al, K(c));
			} else {
				rh = c == 32 ? al : w(Oshl, al, K(c - 32));
				rl = K(0);
			}
		} else {
			int sgn = op == Osar;
			if (c < 32) {
				rl = w(Oor, w(Oshr, al, K(c)), w(Oshl, ah, K(32 - c)));
				rh = w(op, ah, K(c));
			} else {
				rl = c == 32 ? ah : w(op, ah, K(c - 32));
				rh = sgn ? w(Osar, ah, K(31)) : K(0);
			}
		}
	} else {
		Ref s = w(Oand, n, K(31));
		Ref m = w(Osub, K(0), w(Oand, w(Oshr, n, K(5)), K(1)));
		Ref nm = w(Oxor, m, K(-1));
		Ref r31 = w(Oxor, s, K(31));

		if (op == Oshl) {
			Ref l1 = w(Oshl, al, s);
			Ref h1 = w(Oor, w(Oshl, ah, s),
				w(Oshr, w(Oshr, al, K(1)), r31));
			rl = w(Oand, l1, nm);
			rh = sel(h1, nm, l1, m);
		} else {
			Ref l1 = w(Oor, w(Oshr, al, s),
				w(Oshl, w(Oshl, ah, K(1)), r31));
			Ref h1 = w(op, ah, s);
			rl = sel(l1, nm, h1, m);
			rh = op == Osar
				? sel(h1, nm, w(Osar, ah, K(31)), m)
				: w(Oand, h1, nm);
		}
	}
	push(Ocopy, Kw, i->to, rl, R);
	push(Ocopy, Kw, TMP(himap[i->to.val]), rh, R);
}

/* c = a < b (strict, or non-strict) over 64 bits; sg: signed */
static Ref
cmp64(Ref a, Ref b, int sg, int strict)
{
	Ref hlt = w(sg ? Ocsltw : Ocultw, hi(a), hi(b));
	Ref heq = w(Oceqw, hi(a), hi(b));
	Ref l = w(strict ? Ocultw : Oculew, lo(a), lo(b));

	return w(Oor, hlt, w(Oand, heq, l));
}

static void
compare(Ins *i)
{
	Ref a = i->arg[0], b = i->arg[1], r;

	switch (i->op) {
	case Oceql:
	case Ocnel:
		r = w(Oor, w(Oxor, lo(a), lo(b)), w(Oxor, hi(a), hi(b)));
		push(i->op == Oceql ? Oceqw : Ocnew, Kw, i->to, r, K(0));
		return;
	case Ocsltl: r = cmp64(a, b, 1, 1); break;
	case Ocslel: r = cmp64(a, b, 1, 0); break;
	case Ocsgtl: r = cmp64(b, a, 1, 1); break;
	case Ocsgel: r = cmp64(b, a, 1, 0); break;
	case Ocultl: r = cmp64(a, b, 0, 1); break;
	case Oculel: r = cmp64(a, b, 0, 0); break;
	case Ocugtl: r = cmp64(b, a, 0, 1); break;
	case Ocugel: r = cmp64(b, a, 0, 0); break;
	default:
		die("legal: compare");
		return;
	}
	push(Ocopy, Kw, i->to, r, R);
}


/* AAPCS (32-bit): a 64-bit value takes an even-aligned pair of words, so
 * an odd word index is padded with a dummy parameter/argument. The words
 * are counted over registers and stack alike (r0-r3, then the stack, both
 * in 4-byte units), which is what the rule needs. */
static void
pad2(int par)
{
	if (wn & 1) {
		if (par)
			push(Opar, Kw, newtmp(0, Kw, fn), R, R);
		else
			push(Oarg, Kw, R, K(0), R);
		wn++;
	}
}

static Ref
symcon(char *name)
{
	Con c = {.type = CAddr, .sym = {.type = SGlo, .id = intern(name)}};

	return newcon(&c, fn);
}

/* a 64-bit result of a call: low word in the call's own result, the high
 * word in a callhi right after it */
static void
callres(Ins *i)
{
	if (i->cls == Kl) {
		if (!isplit(i->to))
			die("legal: l call result %%%s is not split",
				fn->tmp[i->to.val].name);
		push(Ocall, Kw, i->to, i->arg[0], i->arg[1]);
		push(Ocallhi, Kw, TMP(himap[i->to.val]), R, R);
	} else
		push(i->op, i->cls, i->to, i->arg[0], i->arg[1]);
	fn->leaf = 0;
}

static void
divcall(Ins *i)
{
	char *name;
	Ref a = i->arg[0], b = i->arg[1];

	switch (i->op) {
	case Odiv:  name = "__divdi3"; break;
	case Oudiv: name = "__udivdi3"; break;
	case Orem:  name = "__moddi3"; break;
	default:    name = "__umoddi3"; break;
	}
	push(Oarg, Kw, R, lo(a), R);
	push(Oarg, Kw, R, hi(a), R);
	push(Oarg, Kw, R, lo(b), R);
	push(Oarg, Kw, R, hi(b), R);
	push(Ocall, Kw, i->to, symcon(name), R);
	push(Ocallhi, Kw, TMP(himap[i->to.val]), R, R);
	fn->leaf = 0;
}

/* parameters, arguments, calls and system calls */
static void
boundary(Ins *i)
{
	Ref to = i->to;

	if (ispar(i->op)) {
		if (mode != 1) {
			wn = 0;
			mode = 1;
		}
		if (i->op == Opare) {
			push(i->op, i->cls, to, R, R);
		} else if (i->op == Oparc) {
			Typ *ty = &typ[i->arg[0].val];
			if (ty->align >= 3) /* log2 */
				pad2(1);
			wn += (ty->size + 3) / 4;
			push(i->op, i->cls, to, i->arg[0], R);
		} else if (i->cls == Kl) {
			pad2(1);
			push(Opar, Kw, to, R, R);
			push(Opar, Kw, TMP(himap[to.val]), R, R);
			wn += 2;
		} else if (i->cls == Kd) {
			pad2(1);
			push(i->op, i->cls, to, R, R);
			wn += 2;
		} else {
			push(i->op, i->cls, to, R, R);
			wn++;
		}
		return;
	}
	if (isarg(i->op)) {
		if (mode != 2) {
			wn = 0;
			mode = 2;
		}
		if (i->op == Oarge || i->op == Oargv) {
			push(i->op, i->cls, R, i->arg[0], i->arg[1]);
		} else if (i->op == Oargc) {
			Typ *ty = &typ[i->arg[0].val];
			if (ty->align >= 3) /* log2 */
				pad2(0);
			wn += (ty->size + 3) / 4;
			push(i->op, i->cls, R, i->arg[0], i->arg[1]);
		} else if (i->cls == Kl) {
			pad2(0);
			push(Oarg, Kw, R, lo(i->arg[0]), R);
			push(Oarg, Kw, R, hi(i->arg[0]), R);
			wn += 2;
		} else if (i->cls == Kd) {
			pad2(0);
			push(i->op, i->cls, R, i->arg[0], R);
			wn += 2;
		} else {
			push(i->op, i->cls, R, i->arg[0], R);
			wn++;
		}
		return;
	}
	switch (i->op) {
	case Ocall:
		callres(i);
		mode = 0;
		return;
	case Osysarg:
		/* kernel arguments are 32-bit words here */
		push(Osysarg, Kw, R, lo(i->arg[0]), R);
		return;
	case Osyscall:
		if (i->cls == Kl) {
			/* the kernel's 32-bit result, sign-extended */
			push(Osyscall, Kw, to, R, R);
			push(Osar, Kw, TMP(himap[to.val]), to, K(31));
		} else
			push(i->op, i->cls, to, R, R);
		mode = 0;
		return;
	}
}

/* does operand n of i have class l? Pointers are class l only in the op
 * table, and no longer a 64-bit value on a 32-bit target. */
static int
wideuse(Ins *i, int n)
{
	if (isaddrarg(i, n))
		return 0;
	return argcls(i, n) == Kl;
}

static void
insn(Ins *i)
{
	Ref to, a, b, l, h, c, t;
	int wide = i->cls == Kl;

	if (ispar(i->op) || isarg(i->op) || i->op == Ocall
	|| i->op == Osyscall || i->op == Osysarg) {
		boundary(i);
		return;
	}
	if (!wide && !wideuse(i, 0) && !wideuse(i, 1)) {
		/* a split temp used as w is its low half: it is a w temp now */
		push(i->op, i->cls, i->to, i->arg[0], i->arg[1]);
		return;
	}
	if (wide && !isplit(i->to))
		die("legal: l result %%%s is not split", fn->tmp[i->to.val].name);
	a = i->arg[0];
	b = i->arg[1];
	to = i->to;
	switch (i->op) {
	case Ocopy:
		if (wide) {
			push(Ocopy, Kw, to, lo(a), R);
			push(Ocopy, Kw, TMP(himap[to.val]), hi(a), R);
			return;
		}
		break;
	case Oadd:
	case Osub:
		if (!wide)
			break;
		l = w(i->op, lo(a), lo(b));
		c = i->op == Oadd ? w(Ocultw, l, lo(a)) : w(Ocultw, lo(a), lo(b));
		t = w(i->op, hi(a), hi(b));
		push(Ocopy, Kw, to, l, R);
		push(i->op, Kw, TMP(himap[to.val]), t, c);
		return;
	case Oneg:
		if (!wide)
			break;
		l = w(Osub, K(0), lo(a));
		c = w(Ocnew, lo(a), K(0));
		t = w(Osub, K(0), hi(a));
		push(Ocopy, Kw, to, l, R);
		push(Osub, Kw, TMP(himap[to.val]), t, c);
		return;
	case Oand:
	case Oor:
	case Oxor:
		if (!wide)
			break;
		push(i->op, Kw, to, lo(a), lo(b));
		push(i->op, Kw, TMP(himap[to.val]), hi(a), hi(b));
		return;
	case Omul:
		if (!wide)
			break;
		h = mulhu(lo(a), lo(b));
		h = w(Oadd, h, w(Omul, lo(a), hi(b)));
		h = w(Oadd, h, w(Omul, hi(a), lo(b)));
		push(Omul, Kw, to, lo(a), lo(b));
		push(Ocopy, Kw, TMP(himap[to.val]), h, R);
		return;
	case Oumulh:
	case Osmulh:
		if (!wide)
			break;
		umulh64(lo(a), hi(a), lo(b), hi(b), &l, &h);
		if (i->op == Osmulh) {
			/* smulh = umulh - (a < 0 ? b : 0) - (b < 0 ? a : 0) */
			Ref ma = w(Osar, hi(a), K(31)), mb = w(Osar, hi(b), K(31));
			Ref x0 = w(Oand, lo(b), ma), x1 = w(Oand, hi(b), ma);
			Ref y0 = w(Oand, lo(a), mb), y1 = w(Oand, hi(a), mb);
			Ref bw = w(Ocultw, l, x0);
			Ref l2 = w(Osub, l, x0);
			Ref h2 = w(Osub, w(Osub, h, x1), bw);
			Ref bw2 = w(Ocultw, l2, y0);
			l = w(Osub, l2, y0);
			h = w(Osub, w(Osub, h2, y1), bw2);
		}
		push(Ocopy, Kw, to, l, R);
		push(Ocopy, Kw, TMP(himap[to.val]), h, R);
		return;
	case Oshl:
	case Oshr:
	case Osar:
		if (!wide)
			break;
		shift(i->op, i);
		return;
	case Oceql: case Ocnel:
	case Ocsgel: case Ocsgtl: case Ocslel: case Ocsltl:
	case Ocugel: case Ocugtl: case Oculel: case Ocultl:
		compare(i);
		return;
	case Oload:
	case Oloadsw:
	case Oloaduw:
	case Oloadsb:
	case Oloadub:
	case Oloadsh:
	case Oloaduh:
		if (!wide)
			break;
		if (i->op == Oload) {
			t = w(Oadd, a, K(4));
			push(Oload, Kw, to, a, R);
			push(Oload, Kw, TMP(himap[to.val]), t, R);
			return;
		}
		push(i->op == Oloaduw ? Oload : i->op, Kw, to, a, R);
		if (i->op == Oloadsw || i->op == Oloadsb || i->op == Oloadsh)
			push(Osar, Kw, TMP(himap[to.val]), to, K(31));
		else
			push(Ocopy, Kw, TMP(himap[to.val]), K(0), R);
		return;
	case Oextsb: case Oextub: case Oextsh: case Oextuh:
		if (!wide)
			break;
		push(i->op, Kw, to, a, R);
		if (i->op == Oextsb || i->op == Oextsh)
			push(Osar, Kw, TMP(himap[to.val]), to, K(31));
		else
			push(Ocopy, Kw, TMP(himap[to.val]), K(0), R);
		return;
	case Oextsw:
	case Oextuw:
		if (!wide)
			break;
		push(Ocopy, Kw, to, asw(a), R);
		if (i->op == Oextsw)
			push(Osar, Kw, TMP(himap[to.val]), asw(a), K(31));
		else
			push(Ocopy, Kw, TMP(himap[to.val]), K(0), R);
		return;
	case Odiv: case Oudiv: case Orem: case Ourem:
		if (!wide)
			break;
		divcall(i);
		return;
	case Ostorel:
		t = w(Oadd, b, K(4));
		push(Ostorew, Kw, R, lo(a), b);
		push(Ostorew, Kw, R, hi(a), t);
		return;
	default:
		break;
	}
	die("legal: 64-bit %s is not legalized yet", optab[i->op].name);
}

static void
phis(Blk *b)
{
	Phi *p, *q, *next;
	uint n;

	for (p = b->phi; p; p = next) {
		next = p->link;
		if (!isplit(p->to))
			continue;
		q = vnew(1, sizeof *q, PFn);
		*q = *p;
		q->to = TMP(himap[p->to.val]);
		q->cls = Kw;
		q->arg = vnew(p->narg, sizeof(Ref), PFn);
		q->blk = vnew(p->narg, sizeof(Blk *), PFn);
		for (n = 0; n < p->narg; n++) {
			q->arg[n] = hi(p->arg[n]);
			q->blk[n] = p->blk[n];
			p->arg[n] = lo(p->arg[n]);
		}
		p->cls = Kw;
		q->link = p->link;
		p->link = q;
		next = q->link;
	}
}

void
legalize64(Fn *f)
{
	Blk *b;
	Ins *i;
	int t, n0;
	Ref r;

	fn = f;
	n0 = nhimap = fn->ntmp;
	himap = calloc(n0, sizeof *himap);
	if (!himap)
		die("out of memory");
	for (t = Tmp0; t < n0; t++)
		if (fn->tmp[t].cls == Kl) {
			r = newtmp(0, Kw, fn);
			himap[t] = r.val;
			fn->tmp[t].cls = Kw;
		}
	/* instructions are classified by their original classes, so the
	 * temps' own class changes above must not leak into argcls: it
	 * reads only the instruction's cls and the op table */
	for (b = fn->start; b; b = b->link) {
		phis(b);
		nbuf = 0;
		mode = 0;
		wn = 0;
		for (i = b->ins; i < &b->ins[b->nins]; i++)
			insn(i);
		if (b->jmp.type == Jretl) {
			push(Orethi, Kw, R, hi(b->jmp.arg), R);
			b->jmp.type = Jretw;
		}
		if (b->jmp.type == Jswitch && isplit(b->jmp.arg)) {
			/* the index is the low word, or all ones (past every
			 * case, so the default) when the high word is not 0 */
			Ref nz = w(Ocnew, hi(b->jmp.arg), K(0));
			Ref m = w(Osub, K(0), nz);

			b->jmp.arg = w(Oor, lo(b->jmp.arg), m);
		}
		idup(b, buf, nbuf);
		if (b->jmp.type == Jjnz && rtype(b->jmp.arg) == RCon)
			b->jmp.arg = lo(b->jmp.arg);
	}
	free(himap);
	himap = 0;
}
