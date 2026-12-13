#include "all.h"
#include "../sigil.h"

/* AAPCS for integers (soft-float base standard).
 *
 * Arguments are a sequence of 4-byte words; word w < 4 travels in r<w>,
 * the others at [sp + 4*(w-4)] at the call. A scalar is one word, a
 * composite ceil(size/4) words (so it may split between registers and the
 * stack), and one needing 8-byte alignment starts on an even word. The
 * 64-bit values of the IL were already split into word pairs, with dummy
 * padding words, by legal.c, which counts words the same way.
 *
 * A composite result of more than 4 bytes is returned through a hidden
 * pointer passed as word 0; up to 4 bytes it comes back in r0. A 64-bit
 * result is r0 (the call) and r1 (the callhi that follows it).
 *
 * A closure's environment travels in ip. System calls take the number in
 * ip (the emitter moves it to r7) and the arguments in r0-r3, then on the
 * stack (the emitter loads r4-r6).
 *
 * layout of a call's second argument (RCall), all that rega and spill
 * need to know:
 *
 *    14 13 12   9 8    5 4   2  0
 *  |x|x|xxx|xxxx|xxxx|xxx|xx|                  range
 *   | |  |    |    |   |  ` gp regs returned (0..2)
 *   | |  |    |    |   ` unused
 *   | |  |    |    ` gp regs passed (0..4)
 *   | |  |    ` stack words of a system call (0..3)
 *   | |  ` unused
 *   | ` ip used: the system call number (1)
 *   ` ip used: the closure environment (1)
 */

typedef struct Arg Arg;
struct Arg {
	int start; /* first word */
	int nw;    /* words; 0 for an environment pointer */
	int pad;   /* a skipped word before it, for alignment, or -1 */
	Typ *t;    /* composites */
};

static void
fail(char *what)
{
	die("arm32: %s is not supported yet", what);
}

static uint
align(uint x, uint al)
{
	return (x + al-1) & -al;
}

/* word positions of an argument list; returns the words used, counting
 * word 0 as taken when first is 1 (a hidden result pointer) */
static int
argwords(Ins *i0, Ins *i1, Arg *ca, int first, int *env)
{
	Ins *i;
	Arg *c;
	int wn;

	wn = first;
	*env = 0;
	for (i=i0, c=ca; i<i1; i++, c++) {
		c->t = 0;
		c->nw = 0;
		c->pad = -1;
		c->start = wn;
		switch (i->op) {
		case Oargsb: case Oargub: case Oargsh: case Oarguh:
		case Oparsb: case Oparub: case Oparsh: case Oparuh:
		case Opar:
		case Oarg:
			if (KBASE(i->cls) != 0)
				fail("floating point");
			c->nw = 1;
			wn++;
			break;
		case Oparc:
		case Oargc:
			c->t = &typ[i->arg[0].val];
			if (c->t->align > 3)
				err("alignments larger than 8 are not supported");
			if (c->t->align >= 3 && (wn & 1))
				c->pad = wn++;
			c->start = wn;
			c->nw = (c->t->size + 3) / 4;
			wn += c->nw;
			break;
		case Opare:
		case Oarge:
			*env = 1;
			break;
		case Oargv:
			fail("variadic functions");
			break;
		default:
			die("unreachable");
		}
	}
	return wn;
}

static int
ctyof(int wn, int env)
{
	return (wn > 4 ? 4 : wn) << 5 | env << 14;
}

bits
arm32_retregs(Ref r, int p[2])
{
	bits b;
	int ngp;

	assert(rtype(r) == RCall);
	ngp = r.val & 3;
	if (p) {
		p[0] = ngp;
		p[1] = 0;
	}
	b = 0;
	while (ngp--)
		b |= BIT(R0+ngp);
	return b;
}

bits
arm32_argregs(Ref r, int p[2])
{
	bits b;
	int ngp, ip;

	assert(rtype(r) == RCall);
	ngp = (r.val >> 5) & 15;
	ip = (r.val >> 13 | r.val >> 14) & 1;
	if (p) {
		p[0] = ngp + ip;
		p[1] = 0;
	}
	b = 0;
	while (ngp--)
		b |= BIT(R0+ngp);
	return b | (bits)ip << IP;
}

/* word at mem+off <-> register or temporary */
static void
ldw(Ref to, Ref mem, uint off, Fn *fn)
{
	Ref r;

	if (!off) {
		emit(Oload, Kw, to, mem, R);
		return;
	}
	r = newtmp("abi", Kw, fn);
	emit(Oload, Kw, to, r, R);
	emit(Oadd, Kw, r, mem, getcon(off, fn));
}

static void
stw(Ref val, Ref mem, uint off, Fn *fn)
{
	Ref r;

	if (!off) {
		emit(Ostorew, 0, R, val, mem);
		return;
	}
	r = newtmp("abi", Kw, fn);
	emit(Ostorew, 0, R, val, r);
	emit(Oadd, Kw, r, mem, getcon(off, fn));
}

static void
stkblob(Ref r, Typ *t, uint size, Fn *fn, Insl **ilp)
{
	Insl *il;
	int al;

	il = alloc(sizeof *il);
	al = t->align - 2; /* NAlign == 3 */
	if (al < 0)
		al = 0;
	il->i = (Ins){Oalloc+al, Kw, r, {getcon(align(size, 4), fn)}, NULL, {NULL, NULL}};
	il->link = *ilp;
	*ilp = il;
}

static void
selret(Blk *b, Fn *fn)
{
	int j, k, cty;
	Ref r;
	Typ *t;

	j = b->jmp.type;

	if (!isret(j) || j == Jret0)
		return;

	r = b->jmp.arg;
	b->jmp.type = Jret0;

	if (j == Jretc) {
		t = &typ[fn->retty];
		if (t->size > 4) {
			assert(rtype(fn->retr) == RTmp);
			emit(Ocopy, Kw, TMP(R0), fn->retr, R);
			emit(Oblit1, 0, R, INT(t->size), INT(1 << t->align));
			emit(Oblit0, 0, R, r, fn->retr);
		} else
			ldw(TMP(R0), r, 0, fn);
		cty = 1;
	} else {
		k = j - Jretw;
		if (KBASE(k) != 0)
			fail("floating point");
		emit(Ocopy, k, TMP(R0), r, R);
		cty = 1;
		/* a 64-bit result: the high word follows in rethi */
		if (b->nins && b->ins[b->nins-1].op == Orethi) {
			emit(Ocopy, Kw, TMP(R1), b->ins[b->nins-1].arg[0], R);
			cty = 2;
		}
	}

	b->jmp.arg = CALL(cty);
}

/* the high result of the call being lowered, from the callhi
 * after it (met first in the reverse walk), or R */
static Ref hi;

static void
selcall(Fn *fn, Ins *i0, Ins *i1, Insl **ilp)
{
	Ins *i;
	Arg *ca, *c;
	Typ *rt;
	int cty, wn, env, sret, w;
	uint n, stk;
	Ref r, rstk, tmp;

	rt = 0;
	sret = 0;
	if (!req(i1->arg[1], R)) {
		rt = &typ[i1->arg[1].val];
		sret = rt->size > 4;
	}
	ca = alloc((i1-i0) * sizeof ca[0]);
	wn = argwords(i0, i1, ca, sret, &env);
	cty = ctyof(wn, env);

	stk = wn > 4 ? align(4 * (wn - 4), 8) : 0;
	rstk = getcon(stk, fn);
	if (stk)
		emit(Oadd, Kw, TMP(SP), TMP(SP), rstk);

	if (rt) {
		if (sret) {
			/* spill & rega expect calls to be followed by
			 * copies from regs, so emit a dummy */
			stkblob(i1->to, rt, rt->size, fn, ilp);
			cty |= 1;
			emit(Ocopy, Kw, R, TMP(R0), R);
		} else {
			stkblob(i1->to, rt, 4, fn, ilp);
			tmp = newtmp("abi", Kw, fn);
			stw(tmp, i1->to, 0, fn);
			emit(Ocopy, Kw, tmp, TMP(R0), R);
			cty |= 1;
		}
	} else {
		/* spill & rega expect every call to be followed by copies
		 * from regs, so a void call gets a dummy one */
		if (KBASE(i1->cls) != 0)
			fail("floating point");
		/* the count of result registers: r0, or r0 and r1 */
		if (!req(hi, R)) {
			emit(Ocopy, Kw, hi, TMP(R1), R);
			cty |= 2;
		} else
			cty |= 1;
		emit(Ocopy, i1->cls, i1->to, TMP(R0), R);
	}

	emit(Ocall, 0, R, i1->arg[0], CALL(cty));

	if (sret)
		emit(Ocopy, Kw, TMP(R0), i1->to, R);

	/* arguments that travel in registers; a register skipped for
	 * alignment is still counted as passed, so it gets a dummy value */
	for (i=i0, c=ca; i<i1; i++, c++) {
		if (c->pad >= 0 && c->pad < 4)
			emit(Ocopy, Kw, TMP(R0+c->pad), getcon(0, fn), R);
		if (i->op == Oarge) {
			emit(Ocopy, Kw, TMP(IP), i->arg[0], R);
			continue;
		}
		for (n=0; n<(uint)c->nw; n++) {
			w = c->start + n;
			if (w >= 4)
				break;
			if (c->t)
				ldw(TMP(R0+w), i->arg[1], 4*n, fn);
			else
				emit(Ocopy, Kw, TMP(R0+w), i->arg[0], R);
		}
	}

	/* the stack words */
	for (i=i0, c=ca; i<i1; i++, c++)
		for (n=0; n<(uint)c->nw; n++) {
			w = c->start + n;
			if (w < 4)
				continue;
			if (c->t) {
				tmp = newtmp("abi", Kw, fn);
				stw(tmp, TMP(SP), 4*(w-4), fn);
				ldw(tmp, i->arg[1], 4*n, fn);
			} else
				stw(i->arg[0], TMP(SP), 4*(w-4), fn);
		}
	if (stk)
		emit(Osub, Kw, TMP(SP), TMP(SP), rstk);
	hi = R;
	(void)r;
}

static void
selpar(Fn *fn, Ins *i0, Ins *i1)
{
	Arg *ca, *c;
	Insl *il;
	Ins *i;
	int cty, wn, env, sret, w;
	uint n;
	Ref tmp;

	ca = alloc((i1-i0) * sizeof ca[0]);
	curi = &insb[NIns];

	sret = fn->retty >= 0 && typ[fn->retty].size > 4;
	wn = argwords(i0, i1, ca, sret, &env);
	cty = ctyof(wn, env);
	fn->reg = arm32_argregs(CALL(cty), 0);

	il = 0;
	/* composites: the words that arrive in registers are stored into a
	 * blob; the ones on the stack too, unless all of them are there, in
	 * which case the incoming arguments are the aggregate */
	for (i=i0, c=ca; i<i1; i++, c++) {
		if (i->op != Oparc)
			continue;
		if (c->start >= 4) {
			fn->tmp[i->to.val].slot = -(4*(c->start-4)+2);
			continue;
		}
		stkblob(i->to, c->t, 4 * c->nw, fn, &il);
		for (n=0; n<(uint)c->nw; n++) {
			w = c->start + n;
			tmp = newtmp("abi", Kw, fn);
			stw(tmp, i->to, 4*n, fn);
			if (w < 4)
				emit(Ocopy, Kw, tmp, TMP(R0+w), R);
			else
				emit(Oload, Kw, tmp, SLOT(-(4*(w-4)+2)), R);
		}
	}
	for (; il; il=il->link)
		emiti(il->i);

	if (sret) {
		fn->retr = newtmp("abi", Kw, fn);
		emit(Ocopy, Kw, fn->retr, TMP(R0), R);
	}

	for (i=i0, c=ca; i<i1; i++, c++) {
		if (c->pad >= 0 && c->pad < 4)
			emit(Ocopy, Kw, newtmp("abi", Kw, fn), TMP(R0+c->pad), R);
		if (i->op == Opare) {
			emit(Ocopy, Kw, i->to, TMP(IP), R);
		} else if (i->op != Oparc) {
			if (c->start < 4)
				emit(Ocopy, Kw, i->to, TMP(R0+c->start), R);
			else
				emit(Oload, Kw, i->to,
					SLOT(-(4*(c->start-4)+2)), R);
		}
	}
}

/* signed/unsigned division and remainder have no instruction on ARMv4T:
 * libgcc's __aeabi_idiv / __aeabi_uidiv; a remainder is a - (a/b)*b */
static Ref
symcon(char *name, Fn *fn)
{
	Con c = {.type = CAddr, .sym = {.type = SGlo, .id = intern(name)}};

	return newcon(&c, fn);
}

static void
seldiv(Ins *i, Fn *fn)
{
	Ref q, m, a, b;
	int rem, uns;

	a = i->arg[0];
	b = i->arg[1];
	rem = i->op == Orem || i->op == Ourem;
	uns = i->op == Oudiv || i->op == Ourem;
	q = rem ? newtmp("abi", Kw, fn) : i->to;
	if (rem) {
		m = newtmp("abi", Kw, fn);
		emit(Osub, Kw, i->to, a, m);
		emit(Omul, Kw, m, q, b);
	}
	emit(Ocopy, Kw, q, TMP(R0), R);
	emit(Ocall, 0, R, symcon(uns ? "__aeabi_uidiv" : "__aeabi_idiv", fn),
		CALL(1 | 2 << 5));
	emit(Ocopy, Kw, TMP(R1), b, R);
	emit(Ocopy, Kw, TMP(R0), a, R);
}

/* system call group: sysarg number, sysarg args..., syscall */
static void
selsys(Fn *fn, Ins *i0, Ins *i1)
{
	Ref rstk, num;
	int j, nsy, nargs, nreg, nstk, cty;
	uint stk;

	nsy = i1 - i0;
	if (nsy < 1 || nsy > 8)
		die("invalid syscall group");
	nargs = nsy - 1;
	nreg = nargs > 4 ? 4 : nargs;
	nstk = nargs - nreg;
	num = i0[0].arg[0];
	stk = align(4 * nstk, 8);
	rstk = getcon(stk, fn);
	cty = 1 | nreg << 5 | nstk << 9 | 1 << 13;

	if (stk)
		emit(Oadd, Kw, TMP(SP), TMP(SP), rstk);
	emit(Ocopy, i1->cls, i1->to, TMP(R0), R);
	emit(Osyscall, 0, R, R, CALL(cty));
	for (j=0; j<nreg; j++)
		emit(Ocopy, Kw, TMP(R0+j), i0[1+j].arg[0], R);
	emit(Ocopy, Kw, TMP(IP), num, R);
	for (j=0; j<nstk; j++)
		stw(i0[1+4+j].arg[0], TMP(SP), 4*j, fn);
	if (stk)
		emit(Osub, Kw, TMP(SP), TMP(SP), rstk);
}

static int
selins(Fn *fn, Blk *b, Ins *i)
{
	(void)b;
	switch (i->op) {
	case Orethi:
		return 1; /* selret took it */
	case Ocallhi:
		hi = i->to; /* for the call just before it */
		return 1;
	case Odiv:
	case Oudiv:
	case Orem:
	case Ourem:
		seldiv(i, fn);
		return 1;
	case Ovastart:
	case Ovaarg:
		fail("variadic functions");
	}
	return 0;
}

static AbiHooks hooks = {
	.selpar = selpar,
	.selret = selret,
	.selcall = selcall,
	.selsys = selsys,
	.selins = selins,
};

void
arm32_abi(Fn *fn)
{
	hi = R;
	abilower(fn, &hooks);
}
