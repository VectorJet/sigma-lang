#include "all.h"
#include "../sigil.h"
#include "../dwarf.h"

typedef struct E E;

struct E {
	FILE *f;
	Fn *fn;
	int fp;
	uint64_t fsz;
	int nclob;
	int leaf;   /* no call, or only tail calls: no frame record */
	Blk *save;  /* shrink-wrapped: the block that sets the frame up */
	int bare;   /* the block being emitted runs with no frame */
};

#define CMP(X) \
	X(Ciule,      "be", "a") \
	X(Ciult,      "b", "ae") \
	X(Cisle,      "le", "g") \
	X(Cislt,      "l", "ge") \
	X(Cisgt,      "g", "le") \
	X(Cisge,      "ge", "l") \
	X(Ciugt,      "a", "be") \
	X(Ciuge,      "ae", "b") \
	X(Cieq,       "z", "nz") \
	X(Cine,       "nz", "z") \
	X(NCmpI+Cfle, "?" , "?") \
	X(NCmpI+Cflt, "?",  "?") \
	X(NCmpI+Cfgt, "a", "be") \
	X(NCmpI+Cfge, "ae", "b") \
	X(NCmpI+Cfo,  "np", "p") \
	X(NCmpI+Cfuo, "p", "np")

enum {
	SLong = 0,
	SWord = 1,
	SShort = 2,
	SByte = 3,
};

/* Instruction format strings:
 *
 * if the format string starts with -, the instruction
 * is assumed to be 3-address and is put in 2-address
 * mode using an extra mov if necessary
 *
 * if the format string starts with +, the same as the
 * above applies, but commutativity is also assumed
 *
 * %k  is used to set the class of the instruction,
 *     it'll expand to "l", "q", "ss", "sd", depending
 *     on the instruction class
 * %0  designates the first argument
 * %1  designates the second argument
 * %=  designates the result
 *
 * if %k is not used, a prefix to 0, 1, or = must be
 * added, it can be:
 *   M - memory reference
 *   L - long  (64 bits)
 *   W - word  (32 bits)
 *   H - short (16 bits)
 *   B - byte  (8 bits)
 *   S - single precision float
 *   D - double precision float
 */
static Omap omap[] = {
	{ Oadd,     Ka, "+add%k %1, %=" },
	{ Osub,     Ka, "-sub%k %1, %=" },
	{ Oand,     Ki, "+and%k %1, %=" },
	{ Oor,      Ki, "+or%k %1, %=" },
	{ Oxor,     Ki, "+xor%k %1, %=" },
	{ Osar,     Ki, "-sar%k %B1, %=" },
	{ Oshr,     Ki, "-shr%k %B1, %=" },
	{ Oshl,     Ki, "-shl%k %B1, %=" },
	{ Oror,     Ki, "-ror%k %B1, %=" },
	{ Omul,     Ki, "+imul%k %1, %=" },
	{ Omul,     Ks, "+mulss %1, %=" },
	{ Omul,     Kd, "+mulsd %1, %=" },
	{ Odiv,     Ka, "-div%k %1, %=" },
	{ Ostorel,  Ka, "movq %L0, %M1" },
	{ Ostorew,  Ka, "movl %W0, %M1" },
	{ Ostoreh,  Ka, "movw %H0, %M1" },
	{ Ostoreb,  Ka, "movb %B0, %M1" },
	{ Ostores,  Ka, "movss %S0, %M1" },
	{ Ostored,  Ka, "movsd %D0, %M1" },
	{ Oload,    Ka, "mov%k %M0, %=" },
	{ Oloadsw,  Kl, "movslq %M0, %L=" },
	{ Oloadsw,  Kw, "movl %M0, %W=" },
	{ Oloaduw,  Ki, "movl %M0, %W=" },
	{ Oloadsh,  Ki, "movsw%k %M0, %=" },
	{ Oloaduh,  Ki, "movzw%k %M0, %=" },
	{ Oloadsb,  Ki, "movsb%k %M0, %=" },
	{ Oprefetch, Kw, "prefetcht0 %M0" },
	{ Oloadub,  Ki, "movzb%k %M0, %=" },
	{ Oextsw,   Kl, "movslq %W0, %L=" },
	{ Oextuw,   Kl, "movl %W0, %W=" },
	{ Oextsh,   Ki, "movsw%k %H0, %=" },
	{ Oextuh,   Ki, "movzw%k %H0, %=" },
	{ Oextsb,   Ki, "movsb%k %B0, %=" },
	{ Oextub,   Ki, "movzb%k %B0, %=" },

	{ Oexts,    Kd, "cvtss2sd %0, %=" },
	{ Osqrt,    Ka, "sqrt%k %0, %=" },
	{ Otruncd,  Ks, "cvtsd2ss %0, %=" },
	{ Ostosi,   Ki, "cvttss2si%k %0, %=" },
	{ Odtosi,   Ki, "cvttsd2si%k %0, %=" },
	{ Oswtof,   Ka, "cvtsi2%k %W0, %=" },
	{ Osltof,   Ka, "cvtsi2%k %L0, %=" },
	{ Ocast,    Ki, "movq %D0, %L=" },
	{ Ocast,    Ka, "movq %L0, %D=" },

	{ Oaddr,    Ki, "lea%k %M0, %=" },
	{ Oswap,    Ki, "xchg%k %0, %1" },
	{ Osign,    Kl, "cqto" },
	{ Osign,    Kw, "cltd" },
	{ Oxdiv,    Ki, "div%k %0" },
	{ Oxidiv,   Ki, "idiv%k %0" },
	{ Oxmul,    Kl, "mulq %0" },
	{ Oximul,   Kl, "imulq %0" },
	{ Oxcmp,    Ks, "ucomiss %S0, %S1" },
	{ Oxcmp,    Kd, "ucomisd %D0, %D1" },
	{ Oxcmp,    Ki, "cmp%k %0, %1" },
	{ Oxtest,   Ki, "test%k %0, %1" },
#define X(c, s, _) \
	{ Oflag+c,  Ki, "set" s " %B=\n\tmovzb%k %B=, %=" },
	CMP(X)
#undef X
	{ Oflagfeq, Ki, "setz %B=\n\tmovzb%k %B=, %=" },
	{ Oflagfne, Ki, "setnz %B=\n\tmovzb%k %B=, %=" },
	{ NOp, 0, 0 }
};

static char cmov[][2][16] = {
#define X(c, s0, s1) \
	[c] = { \
		"cmov" s0 " %0, %=", \
		"cmov" s1 " %1, %=", \
	},
	CMP(X)
#undef X
};

static char *rname[][4] = {
	[RAX] = {"rax", "eax", "ax", "al"},
	[RBX] = {"rbx", "ebx", "bx", "bl"},
	[RCX] = {"rcx", "ecx", "cx", "cl"},
	[RDX] = {"rdx", "edx", "dx", "dl"},
	[RSI] = {"rsi", "esi", "si", "sil"},
	[RDI] = {"rdi", "edi", "di", "dil"},
	[RBP] = {"rbp", "ebp", "bp", "bpl"},
	[RSP] = {"rsp", "esp", "sp", "spl"},
	[R8 ] = {"r8" , "r8d", "r8w", "r8b"},
	[R9 ] = {"r9" , "r9d", "r9w", "r9b"},
	[R10] = {"r10", "r10d", "r10w", "r10b"},
	[R11] = {"r11", "r11d", "r11w", "r11b"},
	[R12] = {"r12", "r12d", "r12w", "r12b"},
	[R13] = {"r13", "r13d", "r13w", "r13b"},
	[R14] = {"r14", "r14d", "r14w", "r14b"},
	[R15] = {"r15", "r15d", "r15w", "r15b"},
};


static int
slot(Ref r, E *e)
{
	int s;

	s = rsval(r);
	assert(s <= e->fn->slot);
	/* specific to NAlign == 3 */
	if (s < 0) {
		if (e->fp == RSP)
			return 4*-s - 8 + e->fsz + e->nclob*8;
		else
			return 4*-s;
	}
	else if (e->fp == RSP)
		return 4*s + e->nclob*8;
	else if (e->fn->vararg) {
		if (T.windows)
			return -4 * (e->fn->slot - s);
		else
			return -176 + -4 * (e->fn->slot - s);
	} else
		return -4 * (e->fn->slot - s);
}

static void
emitcon(Con *con, E *e)
{
	char *p, *l;

	switch (con->type) {
	case CAddr:
		l = str(con->sym.id);
		p = l[0] == '"' ? "" : T.assym;
		if (con->sym.type == SThr) {
			assert(!T.apple);
			fprintf(e->f, "%%fs:%s%s@tpoff", p, l);
		} else {
			assert((con->sym.type & ~SExt) == SGlo);
			fprintf(e->f, "%s%s", p, l);
		}
		if (con->bits.i)
			fprintf(e->f, "%+"PRId64, con->bits.i);
		break;
	case CBits:
		fprintf(e->f, "%"PRId64, con->bits.i);
		break;
	default:
		die("unreachable");
	}
}

static char *
regtoa(int reg, int sz)
{
	static char buf[6];

	assert(reg <= XMM15);
	if (reg >= XMM0) {
		sprintf(buf, "xmm%d", reg-XMM0);
		return buf;
	} else
		return rname[reg][sz];
}

static Ref
getarg(char c, Ins *i)
{
	switch (c) {
	case '0':
		return i->arg[0];
	case '1':
		return i->arg[1];
	case '=':
		return i->to;
	default:
		die("invalid arg letter %c", c);
	}
}

static void emitins(Ins, E *);
static void emitswitch(Ins, E *);
static Blk *emit_blk; /* the block being emitted */
static int id0; /* block label base of the current function */

/* the rest of the block being emitted: the mov $0 -> xor peephole must
 * not clobber flags a later cmov / setcc / conditional jump still reads */
static Ins *emit_next, *emit_end;
static int emit_jmp;

/* sigil_wide's per-limb add/sub computes carry/borrow with a second
 * compare.  x86 add/sub already leave the required CF result, so skip
 * that compare when the following flag result is the branch-free `ult`
 * value.  Copies are allowed between compare and setcc; they preserve CF. */
static int
widecarry(Ins *i, Ins *end, Ins **cmp, Ins **flag)
{
	Ins *p, *q;

	if ((i->op != Oadd && i->op != Osub) || i->cls != Kl)
		return 0;
	/* The sub emitter's negation fallback changes CF; leave that shape alone. */
	if (i->op == Osub && req(i->to, i->arg[1]))
		return 0;
	for (p=i+1; p<end && (p->op == Onop || p->op == Odbgloc); p++)
		;
	if (p == end || p->op != Oxcmp || p->cls != Kl)
		return 0;
	/* operands are registers by now: a compare naming the register the
	 * add/sub just wrote reads the result, not the operand that was in
	 * it (b - c into b's register, then b <u c, is s < c, not a borrow) */
	if (i->op == Oadd) {
		if (!req(p->arg[1], i->to)
		|| (!req(p->arg[0], i->arg[0])
		 && !req(p->arg[0], i->arg[1]))
		|| req(p->arg[0], i->to))
			return 0;
	} else if (!req(p->arg[0], i->arg[1])
	        || !req(p->arg[1], i->arg[0])
	        || req(i->to, i->arg[0]) || req(i->to, i->arg[1]))
		return 0;
	for (q=p+1; q<end
	&& (q->op == Onop || q->op == Odbgloc || q->op == Ocopy); q++)
		;
	if (q == end || q->op != Oflag+Ciult || q->cls != Kw)
		return 0;
	*cmp = p;
	*flag = q;
	return 1;
}

static int
flagslive(void)
{
	Ins *i;

	for (i=emit_next; i && i<emit_end; i++) {
		if (isxsel(i->op) || INRANGE(i->op, Oflag, Oflag1))
			return 1;
		if (i->op == Oxcmp || i->op == Oxtest)
			return 0;
	}
	return emit_jmp >= Jjf && emit_jmp <= Jjf1;
}

static void
emitcopy(Ref r1, Ref r2, int k, E *e)
{
	Ins icp;

	icp.op = Ocopy;
	icp.arg[0] = r2;
	icp.to = r1;
	icp.cls = k;
	emitins(icp, e);
}

static void
emitf(char *s, Ins *i, E *e)
{
	static char clstoa[][3] = {"l", "q", "ss", "sd"};
	char c;
	int sz;
	Ref ref;
	Mem *m;
	Con off;

	switch (*s) {
	case '+':
		if (req(i->arg[1], i->to)) {
			ref = i->arg[0];
			i->arg[0] = i->arg[1];
			i->arg[1] = ref;
		}
		/* fall through */
	case '-':
		assert((!req(i->arg[1], i->to) || req(i->arg[0], i->to)) &&
			"cannot convert to 2-address");
		emitcopy(i->to, i->arg[0], i->cls, e);
		s++;
		break;
	}

	fputc('\t', e->f);
Next:
	while ((c = *s++) != '%')
		if (!c) {
			fputc('\n', e->f);
			return;
		} else
			fputc(c, e->f);
	switch ((c = *s++)) {
	case '%':
		fputc('%', e->f);
		break;
	case 'k':
		fputs(clstoa[i->cls], e->f);
		break;
	case '0':
	case '1':
	case '=':
		sz = KWIDE(i->cls) ? SLong : SWord;
		s--;
		goto Ref;
	case 'D':
	case 'S':
		sz = SLong; /* does not matter for floats */
	Ref:
		c = *s++;
		ref = getarg(c, i);
		switch (rtype(ref)) {
		case RTmp:
			assert(isreg(ref));
			fprintf(e->f, "%%%s", regtoa(ref.val, sz));
			break;
		case RSlot:
			fprintf(e->f, "%d(%%%s)",
				slot(ref, e),
				regtoa(e->fp, SLong)
			);
			break;
		case RMem:
		Mem:
			m = &e->fn->mem[ref.val];
			if (rtype(m->base) == RSlot) {
				off.type = CBits;
				off.bits.i = slot(m->base, e);
				addcon(&m->offset, &off, 1);
				m->base = TMP(e->fp);
			}
			if (m->offset.type != CUndef)
				emitcon(&m->offset, e);
			fputc('(', e->f);
			if (!req(m->base, R))
				fprintf(e->f, "%%%s",
					regtoa(m->base.val, SLong)
				);
			else if (m->offset.type == CAddr)
				fprintf(e->f, "%%rip");
			if (!req(m->index, R))
				fprintf(e->f, ", %%%s, %d",
					regtoa(m->index.val, SLong),
					m->scale
				);
			fputc(')', e->f);
			break;
		case RCon:
			fputc('$', e->f);
			emitcon(&e->fn->con[ref.val], e);
			break;
		default:
			die("unreachable");
		}
		break;
	case 'L':
		sz = SLong;
		goto Ref;
	case 'W':
		sz = SWord;
		goto Ref;
	case 'H':
		sz = SShort;
		goto Ref;
	case 'B':
		sz = SByte;
		goto Ref;
	case 'M':
		c = *s++;
		ref = getarg(c, i);
		switch (rtype(ref)) {
		case RMem:
			goto Mem;
		case RSlot:
			fprintf(e->f, "%d(%%%s)",
				slot(ref, e),
				regtoa(e->fp, SLong)
			);
			break;
		case RCon:
			off = e->fn->con[ref.val];
			emitcon(&off, e);
			if (off.type == CAddr)
			if (off.sym.type != SThr)
				fprintf(e->f, "(%%rip)");
			break;
		case RTmp:
			assert(isreg(ref));
			fprintf(e->f, "(%%%s)", regtoa(ref.val, SLong));
			break;
		default:
			die("unreachable");
		}
		break;
	default:
		die("invalid format specifier %%%c", c);
	}
	goto Next;
}

static bits negmask[4] = {
	[Ks] = 0x80000000,
	[Kd] = 0x8000000000000000,
};

/* the jump table dispatch (see selswitch). The index register is
 * clobbered; a second register is borrowed across a push/pop. Table
 * entries are offsets from the table, so the code stays position
 * independent; the table sits right behind the indirect jump. */
static void
emitswitch(Ins i, E *e)
{
	Blk *b = emit_blk;
	char *x, *s;
	uint id;

	x = rname[i.arg[0].val][0];
	s = i.arg[0].val == RAX ? "rcx" : "rax";
	id = id0 + b->id;
	fprintf(e->f,
		"\tcmpq $%u, %%%s\n"
		"\tjae %sbb%d\n"
		"\tpushq %%%s\n"
		"\tleaq %ssw%u(%%rip), %%%s\n"
		"\tmovslq (%%%s,%%%s,4), %%%s\n"
		"\taddq %%%s, %%%s\n"
		"\tpopq %%%s\n"
		"\tjmp *%%%s\n",
		b->nsw, x, T.asloc, id0 + b->s1->id, s,
		T.asloc, id, s, s, x, x, s, x, s, x);
	swtable(b, id0, ".long", "bb", e->f);
}

/* 128-bit SIMD (ops.h qld..qdivd, SSE2) */
static char *qmnem[] = {
	[Oqaddb-Oqaddb] = "paddb", [Oqaddh-Oqaddb] = "paddw",
	[Oqaddw-Oqaddb] = "paddd", [Oqaddl-Oqaddb] = "paddq",
	[Oqsubb-Oqaddb] = "psubb", [Oqsubh-Oqaddb] = "psubw",
	[Oqsubw-Oqaddb] = "psubd", [Oqsubl-Oqaddb] = "psubq",
	[Oqmulh-Oqaddb] = "pmullw",
	[Oqand-Oqaddb] = "pand", [Oqor-Oqaddb] = "por", [Oqxor-Oqaddb] = "pxor",
	[Oqadds-Oqaddb] = "addps", [Oqaddd-Oqaddb] = "addpd",
	[Oqsubs-Oqaddb] = "subps", [Oqsubd-Oqaddb] = "subpd",
	[Oqmuls-Oqaddb] = "mulps", [Oqmuld-Oqaddb] = "mulpd",
	[Oqdivs-Oqaddb] = "divps", [Oqdivd-Oqaddb] = "divpd",
	/* SSE4 forms, emitted only with --avx2 */
	[Oqcmpeql-Oqaddb] = "pcmpeqq", [Oqcmpgtl-Oqaddb] = "pcmpgtq",
	[Oqmulw-Oqaddb] = "pmulld",
	[Oqshlv32-Oqaddb] = "psllvd", [Oqshlv64-Oqaddb] = "psllvq",
	[Oqshrv32-Oqaddb] = "psrlvd", [Oqshrv64-Oqaddb] = "psrlvq",
	[Oqsarv32-Oqaddb] = "psravd",
	[Oqnar16-Oqaddb] = "packsswb",
	[Oqnar32-Oqaddb] = "packssdw",
	[Oqzlo8-Oqaddb] = "punpcklbw",
	[Oqzlo16-Oqaddb] = "punpcklwd",
	[Oqzlo32-Oqaddb] = "punpckldq",
	[Oqzhi8-Oqaddb] = "punpckhbw",
	[Oqzhi16-Oqaddb] = "punpckhwd",
	[Oqzhi32-Oqaddb] = "punpckhdq",
	[Oqcmpeqb-Oqaddb] = "pcmpeqb",
	[Oqcmpeqh-Oqaddb] = "pcmpeqw",
	[Oqcmpeqw-Oqaddb] = "pcmpeqd",
	[Oqcmpgtb-Oqaddb] = "pcmpgtb",
	[Oqcmpgth-Oqaddb] = "pcmpgtw",
	[Oqcmpgtw-Oqaddb] = "pcmpgtd",
	[Oqceqs-Oqaddb] = "cmpeqps",
	[Oqclts-Oqaddb] = "cmpltps",
	[Oqcles-Oqaddb] = "cmpleps",
	[Oqcnes-Oqaddb] = "cmpneqps",
	[Oqceqd-Oqaddb] = "cmpeqpd",
	[Oqcltd-Oqaddb] = "cmpltpd",
	[Oqcled-Oqaddb] = "cmplepd",
	[Oqcned-Oqaddb] = "cmpneqpd",
	[Oqandn-Oqaddb] = "pandn",
	[Oqunpcklq-Oqaddb] = "punpcklqdq",
	[Oqshlh-Oqaddb] = "psllw",
	[Oqshlw-Oqaddb] = "pslld",
	[Oqshll-Oqaddb] = "psllq",
	[Oqshrh-Oqaddb] = "psrlw",
	[Oqshrw-Oqaddb] = "psrld",
	[Oqshrl-Oqaddb] = "psrlq",
	[Oqsarh-Oqaddb] = "psraw",
	[Oqsarw-Oqaddb] = "psrad",
};

/* dst = src, 128 bits; one side is a register */
static void
qmove(Ref dst, Ref src, E *e)
{
	Ins m = { .op = Ocopy, .cls = Kd, .to = dst, .arg = {src, R} };

	if (req(dst, src))
		return;
	if (isreg(dst) && isreg(src))
		emitf("movaps %D0, %D=", &m, e);
	else if (isreg(dst))
		emitf("movdqu %M0, %D=", &m, e);
	else {
		m.arg[1] = dst;
		emitf("movdqu %D0, %M1", &m, e);
	}
}


/* 256-bit AVX2 (--avx2): a q-op whose type is 32 bytes works on ymm
 * registers with VEX three-operand forms; the y* ops change between
 * ymm and xmm halves. q-op operands are registers (spill.c reloads). */
static int
xn(Ref r)
{
	assert(isreg(r) && r.val >= XMM0 && r.val <= XMM0+15);
	return r.val - XMM0;
}

static int
isy(SigilType *t)
{
	t = sigil_unalias(t);
	return t && (t->kind == STY_VEC || t->kind == STY_MASK) && t->size == 32;
}

/* dst = src, 256 bits; registers or 32-byte slots */
static void
ymove(Ref dst, Ref src, E *e)
{
	char fmt[48];
	Ins m = { .op = Ocopy, .cls = Kd, .to = dst, .arg = {src, dst} };

	if (req(dst, src))
		return;
	if (isreg(dst) && isreg(src))
		fprintf(e->f, "\tvmovaps %%ymm%d, %%ymm%d\n", xn(src), xn(dst));
	else if (isreg(dst)) {
		snprintf(fmt, sizeof fmt, "vmovdqu %%M0, %%%%ymm%d", xn(dst));
		emitf(fmt, &m, e);
	} else if (isreg(src)) {
		snprintf(fmt, sizeof fmt, "vmovdqu %%%%ymm%d, %%M1", xn(src));
		emitf(fmt, &m, e);
	} else {
		ymove(TMP(XMM0+15), src, e);
		ymove(dst, TMP(XMM0+15), e);
	}
}

/* is i a 256-bit q-op? */
static int
qwide(Ins *i)
{
	if (INRANGE(i->op, Oylo, Oynar64))
		return 1;
	if (isqext(i->op) || i->op == Oqmovmsk)
		return isy(i->sigil_arg_ty[0]);
	return isy(i->sigil_ty);
}

static void emitq(Ins, E *);

static void
emity(Ins i, E *e)
{
	static char *bc[] = { "vpbroadcastb", "vpbroadcastw", "vpbroadcastd",
		"vpbroadcastq", "vbroadcastss", "vbroadcastsd" };
	static char *sx[] = { "vpmovsxbw", "vpmovsxbd", "vpmovsxbq",
		"vpmovsxwd", "vpmovsxwq", "vpmovsxdq" };
	static int esz[] = { 1, 2, 4, 8, 4, 8 };
	char fmt[64];
	int d, a, b, k, h;
	Ins m;

	switch (i.op) {
	case Oqld:
		snprintf(fmt, sizeof fmt, "vmovdqu %%M0, %%%%ymm%d", xn(i.to));
		emitf(fmt, &i, e);
		return;
	case Oqst:
		snprintf(fmt, sizeof fmt, "vmovdqu %%%%ymm%d, %%M1", xn(i.arg[0]));
		emitf(fmt, &i, e);
		return;
	case Oqnot:
		fprintf(e->f, "\tvpcmpeqd %%ymm15, %%ymm15, %%ymm15\n"
			"\tvpxor %%ymm15, %%ymm%d, %%ymm%d\n", xn(i.arg[0]), xn(i.to));
		return;
	case Oqmovmsk:
		m = (Ins){ .op = Ocopy, .cls = Kw, .to = i.to };
		snprintf(fmt, sizeof fmt, "vpmovmskb %%%%ymm%d, %%W=", xn(i.arg[0]));
		emitf(fmt, &m, e);
		return;
	case Oylo:
		if (xn(i.to) != xn(i.arg[0]))
			fprintf(e->f, "\tvmovaps %%xmm%d, %%xmm%d\n", xn(i.arg[0]),
				xn(i.to));
		return;
	case Oyhi:
		fprintf(e->f, "\tvextracti128 $1, %%ymm%d, %%xmm%d\n",
			xn(i.arg[0]), xn(i.to));
		return;
	case Oycat:
		fprintf(e->f, "\tvinserti128 $1, %%xmm%d, %%ymm%d, %%ymm%d\n",
			xn(i.arg[1]), xn(i.arg[0]), xn(i.to));
		return;
	case Oqsrl:
		fprintf(e->f, "\tvpsrldq $%d, %%xmm%d, %%xmm%d\n",
			(int)e->fn->con[i.arg[1].val].bits.i, xn(i.arg[0]), xn(i.to));
		return;
	case Oynar16:
	case Oynar32:
	case Oynar64:
		fprintf(e->f, "\tvextracti128 $1, %%ymm%d, %%xmm15\n", xn(i.arg[0]));
		if (i.op == Oynar64)
			fprintf(e->f, "\tvshufps $136, %%xmm15, %%xmm%d, %%xmm%d\n",
				xn(i.arg[0]), xn(i.to));
		else
			fprintf(e->f, "\t%s %%xmm15, %%xmm%d, %%xmm%d\n",
				i.op == Oynar16 ? "vpacksswb" : "vpackssdw",
				xn(i.arg[0]), xn(i.to));
		return;
	}
	if (INRANGE(i.op, Oysx12, Oysx48)) {
		fprintf(e->f, "\t%s %%xmm%d, %%ymm%d\n", sx[i.op - Oysx12],
			xn(i.arg[0]), xn(i.to));
		return;
	}
	if (isqsplat(i.op)) {
		k = i.op - Oqsplatb;
		m = (Ins){ .op = Ocopy, .cls = Kw, .arg = {i.arg[0], R} };
		if (k < 4) {
			emitf(k == 3 ? "vmovq %L0, %%xmm15" : "vmovd %W0, %%xmm15",
				&m, e);
			fprintf(e->f, "\t%s %%xmm15, %%ymm%d\n", bc[k], xn(i.to));
		} else if (isreg(i.arg[0]))
			fprintf(e->f, "\t%s %%xmm%d, %%ymm%d\n", bc[k],
				xn(i.arg[0]), xn(i.to));
		else {
			snprintf(fmt, sizeof fmt, "%s %%M0, %%%%ymm%d", bc[k], xn(i.to));
			emitf(fmt, &m, e);
		}
		return;
	}
	if (isqext(i.op)) {
		/* the lane's 128-bit half, then the 16-byte extraction */
		k = i.op - Oqextb;
		h = 16 / esz[k];
		a = (int)e->fn->con[i.arg[1].val].bits.i;
		m = i;
		m.sigil_arg_ty[0] = NULL;
		if (a >= h) {
			fprintf(e->f, "\tvextracti128 $1, %%ymm%d, %%xmm15\n",
				xn(i.arg[0]));
			m.arg[0] = TMP(XMM0+15);
			a -= h;
		}
		m.arg[1] = getcon(a, e->fn);
		emitq(m, e);
		return;
	}
	if (INRANGE(i.op, Oqins0, Oqins15)) {
		/* the word's half through xmm15, then back in */
		k = i.op - Oqins0;
		h = k / 8;
		if (h)
			fprintf(e->f, "\tvextracti128 $1, %%ymm%d, %%xmm15\n",
				xn(i.arg[0]));
		else
			fprintf(e->f, "\tvmovaps %%xmm%d, %%xmm15\n", xn(i.arg[0]));
		m = (Ins){ .op = Ocopy, .cls = Kw, .arg = {i.arg[1], R} };
		snprintf(fmt, sizeof fmt, "vpinsrw $%d, %%W0, %%%%xmm15, %%%%xmm15",
			k % 8);
		emitf(fmt, &m, e);
		if (xn(i.to) != xn(i.arg[0]))
			fprintf(e->f, "\tvmovaps %%ymm%d, %%ymm%d\n", xn(i.arg[0]),
				xn(i.to));
		fprintf(e->f, "\tvinserti128 $%d, %%xmm15, %%ymm%d, %%ymm%d\n", h,
			xn(i.to), xn(i.to));
		return;
	}
	if (isqarith(i.op) && qmnem[i.op - Oqaddb]) {
		d = xn(i.to);
		a = xn(i.arg[0]);
		b = xn(i.arg[1]);
		/* shifts take their count in an xmm register */
		fprintf(e->f, "\tv%s %%%s%d, %%ymm%d, %%ymm%d\n",
			qmnem[i.op - Oqaddb],
			INRANGE(i.op, Oqshlh, Oqsarw) ? "xmm" : "ymm", b, a, d);
		return;
	}
	die("amd64: no AVX2 form for %s", optab[i.op].name);
}

static void
emitq(Ins i, E *e)
{
	Ref x15 = TMP(XMM0+15), a, b;
	Ins m;

	if (qwide(&i)) {
		emity(i, e);
		return;
	}
	if (INRANGE(i.op, Oqshlv8, Oqsarv64)) {
		/* AVX2 per-lane shifts have only VEX forms: the 128-bit one */
		assert(qmnem[i.op - Oqaddb]);
		fprintf(e->f, "\tv%s %%xmm%d, %%xmm%d, %%xmm%d\n",
			qmnem[i.op - Oqaddb], xn(i.arg[1]), xn(i.arg[0]), xn(i.to));
		return;
	}
	if (isqsplat(i.op)) {
		m = (Ins){ .op = Ocopy, .cls = Kd, .to = i.to, .arg = {i.arg[0], R} };
		switch (i.op) {
		case Oqsplats:
		case Oqsplatd:
			if (isreg(i.arg[0]))
				qmove(i.to, i.arg[0], e);
			else
				emitf(i.op == Oqsplats ? "movss %M0, %D="
					: "movsd %M0, %D=", &m, e);
			emitf(i.op == Oqsplats ? "shufps $0, %D=, %D="
				: "unpcklpd %D=, %D=", &m, e);
			return;
		case Oqsplatl:
			emitf("movq %L0, %D=", &m, e);
			emitf("punpcklqdq %D=, %D=", &m, e);
			return;
		default:
			emitf("movd %W0, %D=", &m, e);
			if (i.op == Oqsplatb)
				emitf("punpcklbw %D=, %D=", &m, e);
			if (i.op <= Oqsplath)
				emitf("punpcklwd %D=, %D=", &m, e);
			emitf("pshufd $0, %D=, %D=", &m, e);
			return;
		}
	}
	if (isqext(i.op)) {
		int lane, sel;
		char fmt[48];

		assert(rtype(i.arg[1]) == RCon);
		lane = (int)e->fn->con[i.arg[1].val].bits.i;
		/* a 16-byte register: a lane past it would wrap silently */
		{
			static const int nl[] = { 16, 8, 4, 2, 4, 2 };
			assert(lane >= 0 && lane < nl[i.op - Oqextb]);
		}
		a = i.arg[0];
		if (!isreg(a)) {
			qmove(x15, a, e);
			a = x15;
		}
		m = (Ins){ .op = Ocopy, .cls = i.cls, .to = i.to, .arg = {a, R} };
		switch (i.op) {
		case Oqextb:
		case Oqexth:
			snprintf(fmt, sizeof fmt, "pextrw $%d, %%D0, %%W=",
				i.op == Oqextb ? lane / 2 : lane);
			emitf(fmt, &m, e);
			if (i.op == Oqextb && lane % 2)
				emitf("shrl $8, %W=", &m, e);
			else if (i.op == Oqextb)
				emitf("movzbl %B=, %W=", &m, e);
			return;
		case Oqextw:
		case Oqextl:
			if (lane) {
				sel = i.op == Oqextw ? lane : 0xee;
				m.to = x15;
				snprintf(fmt, sizeof fmt, "pshufd $%d, %%D0, %%D=", sel);
				emitf(fmt, &m, e);
				m.arg[0] = x15;
				m.to = i.to;
			}
			emitf(i.op == Oqextw ? "movd %D0, %W=" : "movq %D0, %L=",
				&m, e);
			return;
		default: /* s, d: the lane moves to the low lane */
			if (!lane) {
				qmove(i.to, a, e);
				return;
			}
			sel = i.op == Oqexts ? lane : 0xee;
			snprintf(fmt, sizeof fmt, "pshufd $%d, %%D0, %%D=", sel);
			emitf(fmt, &m, e);
			return;
		}
	}
	if (i.op == Oqnar64) {
		/* the even 32-bit words of a, then of b: shufps $0x88 */
		a = i.arg[0];
		b = i.arg[1];
		if (req(i.to, b) && !req(i.to, a)) {
			qmove(x15, b, e);
			b = x15;
		}
		qmove(i.to, a, e);
		m = (Ins){ .op = Ocopy, .cls = Kd, .to = i.to, .arg = {b, R} };
		emitf("shufps $136, %D0, %D=", &m, e);
		return;
	}
	if (i.op == Oqnot) {
		/* ~a = a ^ all-ones (xmm15) */
		m = (Ins){ .op = Ocopy, .cls = Kd, .to = x15, .arg = {x15, R} };
		emitf("pcmpeqd %D0, %D=", &m, e);
		qmove(i.to, i.arg[0], e);
		m = (Ins){ .op = Ocopy, .cls = Kd, .to = i.to, .arg = {x15, R} };
		emitf("pxor %D0, %D=", &m, e);
		return;
	}
	if (i.op == Oqmovmsk) {
		a = i.arg[0];
		if (!isreg(a)) {
			qmove(x15, a, e);
			a = x15;
		}
		m = (Ins){ .op = Ocopy, .cls = Kw, .to = i.to, .arg = {a, R} };
		emitf("pmovmskb %D0, %W=", &m, e);
		return;
	}
	assert(!INRANGE(i.op, Oqins8, Oqins15)); /* 32-byte only (emity) */
	if (INRANGE(i.op, Oqins0, Oqins7)) {
		char fmt[40];
		assert(isreg(i.to) && !req(i.to, i.arg[1]));
		qmove(i.to, i.arg[0], e);
		m = (Ins){ .op = Ocopy, .cls = Kw, .to = i.to, .arg = {i.arg[1], R} };
		snprintf(fmt, sizeof fmt, "pinsrw $%d, %%W0, %%D=", i.op - Oqins0);
		emitf(fmt, &m, e);
		return;
	}
	if (i.op == Oqshuf) {
		char fmt[40];
		a = i.arg[0];
		if (!isreg(a)) {
			qmove(x15, a, e);
			a = x15;
		}
		m = (Ins){ .op = Ocopy, .cls = Kd, .to = i.to, .arg = {a, R} };
		snprintf(fmt, sizeof fmt, "pshufd $%d, %%D0, %%D=",
			(int)e->fn->con[i.arg[1].val].bits.i);
		emitf(fmt, &m, e);
		return;
	}
	switch (i.op) {
	case Oqld:
		qmove(i.to, i.arg[0], e);
		return;
	case Oqst:
		a = i.arg[0];
		if (!isreg(a)) {
			qmove(x15, a, e);
			a = x15;
		}
		m = (Ins){ .op = Ocopy, .cls = Kd, .arg = {a, i.arg[1]} };
		emitf("movdqu %D0, %M1", &m, e);
		return;
	}
	a = i.arg[0];
	b = i.arg[1];
	assert(isreg(i.to));
	if (!isreg(b)) {
		qmove(x15, b, e);
		b = x15;
	}
	if (req(i.to, b) && !req(i.to, a)) {
		if (optab[i.op].commutes) {
			b = a;
			a = i.to;
		} else {
			qmove(x15, b, e);
			b = x15;
		}
	}
	qmove(i.to, a, e);
	m = (Ins){ .op = i.op, .cls = Kd, .to = i.to, .arg = {b, R} };
	{
		char fmt[32];
		snprintf(fmt, sizeof fmt, "%s %%D0, %%D=", qmnem[i.op - Oqaddb]);
		emitf(fmt, &m, e);
	}
}

static void emitfv(char *, Ins *, void *);
static int selins(Ins *, void *);

static EmitHooks hooks = {
	.omap = omap,
	.syscall = "syscall",
	.emitf = emitfv,
	.selins = selins,
};

/* The special cases below return 1 when the instruction still has to
 * come from omap[] (see selins), 0 when they emitted it. */

static int
emitshl(Ins *i, E *e)
{
	/* peephole (book 29.12): shl %reg, 1 -> add %reg, %reg */
	if (optlevel >= 2
	&& rtype(i->arg[1]) == RCon
	&& e->fn->con[i->arg[1].val].type == CBits
	&& e->fn->con[i->arg[1].val].bits.i == 1
	&& isreg(i->to)) {
		emitf("-add%k %=, %=", i, e);
		return 0;
	}
	return 1;
}

static int
emitmul(Ins *i, E *e)
{
	Ref r;

	/* here, we try to use the 3-addresss form
	 * of multiplication when possible */
	if (rtype(i->arg[1]) == RCon) {
		r = i->arg[0];
		i->arg[0] = i->arg[1];
		i->arg[1] = r;
	}
	if (KBASE(i->cls) == 0 /* only available for ints */
	&& rtype(i->arg[0]) == RCon
	&& rtype(i->arg[1]) == RTmp) {
		emitf("imul%k %0, %1, %=", i, e);
		return 0;
	}
	return 1;
}

static int
emitsub(Ins *i, E *e)
{
	Ins ineg;

	/* we have to use the negation trick to handle
	 * some 3-address subtractions */
	if (req(i->to, i->arg[1]) && !req(i->arg[0], i->to)) {
		ineg = (Ins){Oneg, i->cls, i->to, {i->to}, NULL, {NULL, NULL}};
		emitins(ineg, e);
		emitf("add%k %0, %=", i, e);
		return 0;
	}
	return 1;
}

static void
emitneg(Ins *i, E *e)
{
	if (!req(i->to, i->arg[0]))
		emitf("mov%k %0, %=", i, e);
	if (KBASE(i->cls) == 0)
		emitf("neg%k %=", i, e);
	else
		fprintf(e->f,
			"\txorp%c %sfp%d(%%rip), %%%s\n",
			"xxsd"[i->cls],
			T.asloc,
			stashbits(negmask[i->cls], 16),
			regtoa(i->to.val, SLong)
		);
}

static void
emitdiv(Ins *i, E *e)
{
	/* use xmm15 to adjust the instruction when the
	 * conversion to 2-address in emitf() would fail */
	if (req(i->to, i->arg[1])) {
		i->arg[1] = TMP(XMM0+15);
		emitf("mov%k %=, %1", i, e);
		emitf("mov%k %0, %=", i, e);
		i->arg[0] = i->to;
	}
}

/* a copy of an integer constant; 1: not one of the special forms */
static int
emitcopycon(Ins *i, E *e)
{
	int64_t val;

	val = e->fn->con[i->arg[0].val].bits.i;
	if (val == 0 && optlevel >= 2 && isreg(i->to)
	&& !flagslive()) {
		/* peephole (book 29.12): mov $0 -> xor */
		emitf("xorl %W=, %W=", i, e);
		return 0;
	}
	if (isreg(i->to))
	if (val >= 0 && val <= UINT32_MAX) {
		emitf("movl %W0, %W=", i, e);
		return 0;
	}
	/* a w copy writes 4 bytes: the high half of its
	 * constant is not stored (it would clobber the next
	 * slot) */
	if (rtype(i->to) == RSlot && i->cls == Kw) {
		emitf("movl %0, %=", i, e);
		return 0;
	}
	if (rtype(i->to) == RSlot)
	if (val < INT32_MIN || val > INT32_MAX) {
		emitf("movl %0, %=", i, e);
		emitf("movl %0>>32, 4+%=", i, e);
		return 0;
	}
	return 1;
}

/* copies are used for many things; see my note
 * to understand how to load big constants:
 * https://c9x.me/notes/2015-09-19.html */
static void
emitcopyins(Ins *i, E *e)
{
	int t0;

	assert(rtype(i->to) != RMem);
	if (req(i->to, R) || req(i->arg[0], R))
		return;
	if (req(i->to, i->arg[0]))
		return;
	if (KBASE(i->cls) == 1) {
		if (isvslot(e->fn, i->to) == 2 || isvslot(e->fn, i->arg[0]) == 2
		|| (e->fn->ymm && isreg(i->to) && isreg(i->arg[0]))) {
			/* a 32-byte slot, or any FP register in a function
			 * that holds ymm values: the whole register */
			ymove(i->to, i->arg[0], e);
			return;
		}
		if (isvslot(e->fn, i->to) || isvslot(e->fn, i->arg[0])) {
			/* a 128-bit SIMD spill slot */
			if (!isreg(i->to) && !isreg(i->arg[0])) {
				qmove(TMP(XMM0+15), i->arg[0], e);
				qmove(i->to, TMP(XMM0+15), e);
			} else
				qmove(i->to, i->arg[0], e);
			return;
		}
		if (isreg(i->to) && isreg(i->arg[0])) {
			/* whole-register copy: keeps SIMD values intact and
			 * has no false dependency on the old destination */
			emitf("movaps %D0, %D=", i, e);
			return;
		}
	}
	t0 = rtype(i->arg[0]);
	if (KBASE(i->cls) == 0
	&& t0 == RCon
	&& e->fn->con[i->arg[0].val].type == CBits
	&& !emitcopycon(i, e))
		return;
	if (isreg(i->to)
	&& t0 == RCon
	&& e->fn->con[i->arg[0].val].type == CAddr) {
		emitf("lea%k %M0, %=", i, e);
		return;
	}
	if (rtype(i->to) == RSlot
	&& (t0 == RSlot || t0 == RMem)) {
		i->cls = KWIDE(i->cls) ? Kd : Ks;
		i->arg[1] = TMP(XMM0+15);
		emitf("mov%k %0, %1", i, e);
		emitf("mov%k %1, %=", i, e);
		return;
	}
	/* conveniently, the assembler knows if it
	 * should use movabsq when reading movq */
	emitf("mov%k %0, %=", i, e);
}

static int
emitaddr(Ins *i, E *e)
{
	Con *con;
	char *sym, *p;

	if (rtype(i->arg[0]) != RCon)
		return 1;
	con = &e->fn->con[i->arg[0].val];
	assert(isreg(i->to) && con->type == CAddr);
	sym = str(con->sym.id);
	p = sym[0] == '"' ? "" : T.assym;
	if (T.apple && (con->sym.type & SThr)) {
		fprintf(e->f,
			"\tmovq %s%s@tlvp(%%rip), %%%s\n",
			p, sym, regtoa(i->to.val, SLong));
		return 0;
	}
	if (T.windows && con->sym.type != SGlo)
		die("extern/thread unsupported on amd64_win");
	switch (con->sym.type) {
	case SThr:
		/* derive the symbol address from the TCB
		 * address at offset 0 of %fs */
		emitf("movq %%fs:0, %L=", i, e);
		fprintf(e->f, "\tleaq %s%s@tpoff", p, sym);
		if (con->bits.i)
			fprintf(e->f, "%+"PRId64,
				con->bits.i);
		fprintf(e->f, "(%%%s), %%%s\n",
			regtoa(i->to.val, SLong),
			regtoa(i->to.val, SLong));
		return 0;
	case SExtThr:
		/* initial-exec TLS: load offset from
		 * GOT, add to thread-base register */
		assert(!con->bits.i);
		emitf("movq %%fs:0, %L=", i, e);
		fprintf(e->f,
			"\taddq %s%s@gottpoff(%%rip), %%%s\n",
			p, sym, regtoa(i->to.val, SLong));
		return 0;
	case SExt:
		/* load address from the GOT */
		assert(!con->bits.i);
		fprintf(e->f,
			"\tmovq %s%s@gotpcrel(%%rip), %%%s\n",
			p, sym, regtoa(i->to.val, SLong));
		return 0;
	default:
		return 1;
	}
}

static void
emitcall(Ins *i, E *e)
{
	Con *con;

	/* no dirty upper ymm state across a call (SSE code) */
	if (e->fn->ymm)
		fputs("\tvzeroupper\n", e->f);
	/* calls simply have a weird syntax in AT&T
	 * assembly... */
	switch (rtype(i->arg[0])) {
	case RCon:
		con = &e->fn->con[i->arg[0].val];
		fprintf(e->f, "\tcallq ");
		emitcon(con, e);
		if (con->type == CAddr
		&& (con->sym.type & SExt)
		&& !T.apple)
			fprintf(e->f, "@plt");
		fprintf(e->f, "\n");
		break;
	case RTmp:
		emitf("callq *%L0", i, e);
		break;
	default:
		die("invalid call argument");
	}
}

static void
emitsalloc(Ins *i, E *e)
{
	/* there is no good reason why this is here
	 * maybe we should split Osalloc in 2 different
	 * instructions depending on the result
	 */
	assert(e->fp == RBP);
	emitf("subq %L0, %%rsp", i, e);
	if (!req(i->to, R))
		emitcopy(i->to, TMP(RSP), Kl, e);
}

static int
emitswap(Ins *i, E *e)
{
	if (KBASE(i->cls) == 0)
		return 1;
	if (e->fn->ymm) {
		fprintf(e->f, "\tvmovaps %%ymm%d, %%ymm15\n"
			"\tvmovaps %%ymm%d, %%ymm%d\n"
			"\tvmovaps %%ymm15, %%ymm%d\n", xn(i->arg[0]),
			xn(i->arg[1]), xn(i->arg[0]), xn(i->arg[1]));
		return 0;
	}
	/* for floats, there is no swap instruction
	 * so we use xmm15 as a temporary
	 */
	emitcopy(TMP(XMM0+15), i->arg[0], i->cls, e);
	emitcopy(i->arg[0], i->arg[1], i->cls, e);
	emitcopy(i->arg[1], TMP(XMM0+15), i->cls, e);
	return 0;
}

static void
emitxsel(Ins *i, E *e)
{
	if (req(i->to, i->arg[1]))
		emitf(cmov[i->op-Oxsel][0], i, e);
	else {
		if (!req(i->to, i->arg[0]))
			emitf("mov %0, %=", i, e);
		emitf(cmov[i->op-Oxsel][1], i, e);
	}
}

static void
emitins(Ins i, E *e)
{
	emitinsn(&i, &hooks, e, e->f);
}

static void
emitfv(char *s, Ins *i, void *e)
{
	emitf(s, i, e);
}

/* 1 when i was emitted, 0 when it still comes from omap[] */
static int
selins(Ins *i, void *v)
{
	E *e = v;

	if (isqop(i->op)) {
		emitq(*i, e);
		return 1;
	}
	if (isxsel(i->op)) {
		emitxsel(i, e);
		return 1;
	}
	switch (i->op) {
	default:       return 0;
	case Oswitch:  emitswitch(*i, e); return 1;
	case Oshl:     return !emitshl(i, e);
	case Omul:     return !emitmul(i, e);
	case Osub:     return !emitsub(i, e);
	case Oneg:     emitneg(i, e); return 1;
	case Odiv:     emitdiv(i, e); return 0;
	case Ocopy:    emitcopyins(i, e); return 1;
	case Oaddr:    return !emitaddr(i, e);
	case Ocall:    emitcall(i, e); return 1;
	case Osalloc:  emitsalloc(i, e); return 1;
	case Oswap:    return !emitswap(i, e);
	}
}

static void
sysv_framesz(E *e)
{
	uint64_t i, o, f;

	/* specific to NAlign == 3 */
	o = 0;
	if (!e->leaf) {
		for (i=0, o=0; i<NCLR_SYSV; i++)
			o ^= e->fn->reg >> amd64_sysv_rclob[i];
		o &= 1;
	}
	f = e->fn->slot;
	f = (f + 3) & -4;
	if (f > 0
	&& e->fp == RSP
	&& e->fn->salign == 4)
		f += 2;
	e->fsz = 4*f + 8*o + 176*e->fn->vararg;
	/* C082 — frame size exceeds the x86-64 limit (book 29.14) */
	if (e->fsz > 0x7fffffffull)
		codeerr(CFrameTooBig,
			"frame size %"PRIu64" exceeds the x86-64 limit (2 GiB)", e->fsz);
}

/* no-libc program entry (book 29.5.4, 30.2): Linux x86-64 _start.
 * At entry rsp points to argc; rsp+8 is argv. Calls the given entry
 * symbol (main by convention) with argc/argv, then exits with main's
 * return value via SYS_exit (60). AT&T syntax, matching the rest of
 * the amd64 emitter. */
void
amd64_sysv_emitstart(FILE *f, const char *sym)
{
	fputs(".text\n", f);
	fputs(".balign 16\n", f);
	fputs(".globl _start\n", f);
	fputs("_start:\n", f);
	/* thread-local storage: the runtime's __sigma_tls_init maps the main
	 * thread's block (layout 1); 0 when the program has none */
	if (start_tls) {
		fputs("\tmovq %rsp, %rdi\n", f);
		fputs("\tmovl $1, %esi\n", f);
		fprintf(f, "\tcallq %s__sigma_tls_init\n", T.assym);
		fputs("\ttestq %rax, %rax\n", f);
		fputs("\tjz 1f\n", f);
		fputs("\tmovq %rax, %rsi\n", f);
		fputs("\tmovl $4098, %edi\n", f);	/* ARCH_SET_FS */
		fputs("\tmovl $158, %eax\n", f);	/* arch_prctl */
		fputs("\tsyscall\n", f);
		fputs("1:\n", f);
	}
	fprintf(f, "\tmovq (%%rsp), %%rdi\n");		/* argc */
	fprintf(f, "\tleaq 8(%%rsp), %%rsi\n");	/* argv */
	fprintf(f, "\tcallq %s%s\n", T.assym, sym);
	fprintf(f, "\tmovq %%rax, %%rdi\n");		/* exit code */
	fprintf(f, "\tmovl $60, %%eax\n");		/* SYS_exit */
	fputs("\tsyscall\n", f);
	fputs(".type _start, @function\n", f);
	fputs(".size _start, .-_start\n", f);
}

/* the epilogue before a ret (or a tail call's jmp) */
static void
epilog(E *e)
{
	Fn *fn = e->fn;
	FILE *f = e->f;
	Ins itmp;
	int *r;

		if (e->bare)
			return;
		if (gflag && fn->dbg)
			emitdbgloc(fn->dbg->lastline, DBG_COL1(fn->dbg, lastfile), f);
		if (gflag)
			fputs("\t.cfi_remember_state\n", f);
		if (fn->dynalloc)
			fprintf(f,
				"\tmovq %%rbp, %%rsp\n"
				"\tsubq $%"PRIu64", %%rsp\n",
				e->fsz + e->nclob * 8);
		for (r=&amd64_sysv_rclob[NCLR_SYSV]; r>amd64_sysv_rclob;)
			if (fn->reg & BIT(*--r)) {
				itmp.arg[0] = TMP(*r);
				emitf("popq %L0", &itmp, e);
			}
		if (gflag && e->fp == RSP)
			fprintf(f, "\t.cfi_def_cfa_offset %"PRIu64"\n",
				e->fsz + 8);
		if (e->fp == RBP) {
			fputs("\tleave\n", f);
			if (gflag) {
				fputs("\t.cfi_def_cfa rsp, 8\n", f);
				fputs("\t.cfi_restore %rbp\n", f);
			}
		} else if (e->fsz) {
			fprintf(f,
				"\taddq $%"PRIu64", %%rsp\n",
				e->fsz);
			if (gflag)
				fputs("\t.cfi_def_cfa_offset 8\n", f);
		}
		if (fn->ymm)
			fputs("\tvzeroupper\n", f);
}

/* a tail call (-O2): the block ends in a direct call whose result is
 * returned as it is (also through simpljmp's shared ret0 block), no slot
 * address was taken and nothing went on the stack, so the frame can go
 * before the call: the epilogue, then jmp; rsp is as it was at entry */
static Ins *
tailcall(Blk *b, E *e)
{
	Blk *bb;
	Ins *i, *last;
	int t;

	if (gflag || optlevel < 2 || e->fn->vararg || e->fn->dynalloc)
		return 0;
	/* A stack-passed aggregate parameter aliases the caller's stack. In
	 * particular, dark types can deliberately inspect the return-address
	 * slot; replacing a recursive call with a jmp changes that slot even
	 * when this function never takes the address of one of its own slots. */
	for (t=Tmp0; t<e->fn->ntmp; t++)
		if (e->fn->tmp[t].slot < -1)
			return 0;
	if (b->jmp.type != Jret0 && !(b->jmp.type == Jjmp && b->s1
	&& b->s1->nins == 0 && b->s1->jmp.type == Jret0))
		return 0;
	last = 0;
	for (i=&b->ins[b->nins]; i>b->ins;)
		if ((--i)->op != Onop && i->op != Odbgloc) {
			last = i;
			break;
		}
	if (!last || last->op != Ocall || rtype(last->arg[0]) != RCon)
		return 0;
	for (bb=e->fn->start; bb; bb=bb->link)
		for (i=bb->ins; i<&bb->ins[bb->nins]; i++)
			if ((i->op == Oaddr && rtype(i->arg[0]) != RCon)
			|| i->op == Osalloc)
				return 0;
	return last;
}

/* every call a tail call (or none): no frame record needed */
static int
onlytail(E *e)
{
	Blk *b;
	Ins *i, *call;
	int n;

	for (b=e->fn->start; b; b=b->link) {
		n = 0;
		call = 0;
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (i->op == Ocall) {
				n++;
				call = i;
			}
		if (n && (n > 1 || tailcall(b, e) != call))
			return 0;
	}
	return 1;
}

/* the frame: rbp, the slots, the callee-saved registers */
static void
prolog(E *e)
{
	Fn *fn = e->fn;
	FILE *f = e->f;
	Ins itmp;
	int *r, o, n;

	if (e->fp == RBP) {
		fputs("\tpushq %rbp\n", f);
		if (gflag) {
			fputs("\t.cfi_def_cfa_offset 16\n", f);
			fputs("\t.cfi_offset %rbp, -16\n", f);
		}
		fputs("\tmovq %rsp, %rbp\n", f);
		if (gflag)
			fputs("\t.cfi_def_cfa_register %rbp\n", f);
	}
	if (e->fsz) {
		fprintf(f, "\tsubq $%"PRIu64", %%rsp\n", e->fsz);
		if (gflag && e->fp == RSP)
			fprintf(f, "\t.cfi_def_cfa_offset %"PRIu64"\n",
				e->fsz + 8);
	}
	if (fn->vararg) {
		o = -176;
		for (r=amd64_sysv_rsave; r<&amd64_sysv_rsave[6]; r++, o+=8)
			fprintf(f, "\tmovq %%%s, %d(%%rbp)\n", rname[*r][0], o);
		for (n=0; n<8; ++n, o+=16)
			fprintf(f, "\tmovaps %%xmm%d, %d(%%rbp)\n", n, o);
	}
	for (r=amd64_sysv_rclob; r<&amd64_sysv_rclob[NCLR_SYSV]; r++)
		if (fn->reg & BIT(*r)) {
			itmp.arg[0] = TMP(*r);
			emitf("pushq %L0", &itmp, e);
			e->nclob++;
		}
	/* leaf (fp==RSP): the callee-save pushes lower rsp below the
	 * frame, so the CFA offset must include them for the whole body. */
	if (gflag && e->fp == RSP && e->nclob)
		fprintf(f, "\t.cfi_def_cfa_offset %"PRIu64"\n",
			e->fsz + 8 + 8*e->nclob);

}

void
amd64_sysv_emitfn(Fn *fn, FILE *f)
{
	static char *ctoa[][2] = {
	#define X(c, s, n) [c] = {s, n},
		CMP(X)
	#undef X
	};
	Blk *b, *s;
	Ins *i, *skipcmp, *carryflag, *tc;
	int c, n, lbl;
	uint p;
	E *e;

	e = &(E){.f = f, .fn = fn};
	e->leaf = fn->leaf || onlytail(e);
	emitfnlnk(fn->name, &fn->lnk, f);
	if (gflag && fn->dbg)
		emitdbgloc(fn->dbg->line, DBG_COL1(fn->dbg, file), f);
	/* -g (book 26.2): .cfi directives make the assembler build
	 * .eh_frame, so glibc's backtrace() can unwind the stack when a
	 * chk panic fires. Only the CFA and the frame-pointer slot are
	 * described (return address is implicit at CFA-8 on x86-64). */
	if (gflag) {
		fputs("\t.cfi_startproc\n", f);
		fputs("\t.cfi_def_cfa_offset 8\n", f);
	}
	/* no endbr64: sigil marks no object IBT (.note.gnu.property) */
	e->fp = !e->leaf || fn->vararg || fn->dynalloc ? RBP : RSP;
	sysv_framesz(e);
	e->save = shrinkwrap(fn, amd64_sysv_rclob, 0, 0);
	e->bare = 0;
	if (!e->save)
		prolog(e);

	for (lbl=0, b=fn->start; b; b=b->link) {
		/* -g: label every block so DW_OP_regN loclist ranges (D3)
		 * have stable anchors (.Lbb<id0+id>). */
		if (gflag || lbl || b->npred > 1) {
			for (p=0; p<b->npred; p++)
				if (b->pred[p]->id >= b->id)
					break;
			if (p != b->npred)
				fprintf(f, ".p2align 4\n");
			fprintf(f, "%sbb%d:\n", T.asloc, id0+b->id);
		}
		emit_blk = b;
		if (e->save) {
			e->bare = !dom(e->save, b);
			if (b == e->save)
				prolog(e);
		}
		emit_end = &b->ins[b->nins];
		emit_jmp = b->jmp.type;
		skipcmp = carryflag = 0;
		tc = tailcall(b, e);
		for (i=b->ins; i!=&b->ins[b->nins]; i++) {
			emit_next = i + 1;
			if (i == skipcmp)
				continue;
			if (i == tc) {
				Con *con = &e->fn->con[i->arg[0].val];

				epilog(e);
				fprintf(f, "\tjmp ");
				emitcon(con, e);
				if (con->type == CAddr && (con->sym.type & SExt)
				&& !T.apple)
					fprintf(f, "@plt");
				fprintf(f, "\n");
				continue;
			}
			if (i == carryflag) {
				skipcmp = carryflag = 0;
				emitins(*i, e);
				continue;
			}
			if (widecarry(i, emit_end, &skipcmp, &carryflag)) {
				emitins(*i, e);
				continue;
			}
			emitins(*i, e);
		}
		emit_next = 0;
		lbl = 1;
		switch (b->jmp.type) {
		case Jhlt:
			fprintf(f, "\tud2\n");
			break;
		case Jswitch:
			/* the dispatch is the Oswitch instruction */
			break;
		case Jret0:
			if (tc)
				break; /* the tail call left already */
			epilog(e);
			fputs("\tret\n", f);
			/* blocks after the epilogue (e.g. a chk panic block that
			 * falls through the ret at -O0) still have the frame up:
			 * revert the unwind state so they unwind correctly. */
			if (gflag)
				fputs("\t.cfi_restore_state\n", f);
			break;
		case Jjmp:
			if (tc)
				break; /* the tail call left already */
		Jmp:
			if (b->s1 != b->link)
				fprintf(f, "\tjmp %sbb%d\n",
					T.asloc, id0+b->s1->id);
			else
				lbl = 0;
			break;
		default:
			c = b->jmp.type - Jjf;
			if (0 <= c && c <= NCmp) {
				if (b->link == b->s2) {
					s = b->s1;
					b->s1 = b->s2;
					b->s2 = s;
					n = 0;
				} else
					n = 1;
				fprintf(f, "\tj%s %sbb%d\n", ctoa[c][n],
					T.asloc, id0+b->s2->id);
				goto Jmp;
			}
			die("unhandled jump %d", b->jmp.type);
		}
	}
	if (gflag && fn->dbg)
		fn->dbg->lblbase = id0; /* base of this fn's .Lbb labels */
	id0 += fn->nblk;
	T.emitdwarf(fn, f);
	if (!T.apple)
		elf_emitfnfin(fn->name, f);
}

/* internal reg -> DWARF reg number (DWARF4 x86-64 ABI numbering) */
static int
amd64_regdw(int r)
{
	switch (r) {
	case RAX: return 0;
	case RCX: return 1;
	case RDX: return 2;
	case RBX: return 3;
	case RSP: return 4;
	case RBP: return 5;
	case RSI: return 6;
	case RDI: return 7;
	case R8:  return 8;
	case R9:  return 9;
	case R10: return 10;
	case R11: return 11;
	case R12: return 12;
	case R13: return 13;
	case R14: return 14;
	case R15: return 15;
	default:
		if (r >= XMM0 && r <= XMM15)
			return 17 + (r - XMM0); /* XMM0..XMM15 = 17..32 */
		return -1;
	}
}

void
amd64_sysv_emitdwarf(Fn *fn, FILE *f)
{
	DwarfFn *dbg = fn->dbg;
	int fp, nclob, i, *r;

	if (!gflag || !dbg)
		return;
	dbg->regdw = amd64_regdw;
	dbg->lblpfx = ".Lbb";
	fp = (!fn->leaf || fn->vararg || fn->dynalloc) ? RBP : RSP;
	dbg->fbreg = fp == RBP ? 6 : 7;
	nclob = 0;
	for (r = amd64_sysv_rclob; r < &amd64_sysv_rclob[NCLR_SYSV]; r++)
		if (fn->reg & BIT(*r))
			nclob++;
	for (i = 0; i < dbg->nvars; i++) {
		DwarfVar *v = &dbg->vars[i];
		if (v->slot < 0)
			continue;
		if (fp == RBP)
			v->off = -4 * (int64_t)(fn->slot - v->slot);
		else
			v->off = 4 * (int64_t)v->slot + 8 * nclob;
	}
	dwarf_subprogram(dbg, fn, f);
}

static void
winabi_framesz(E *e)
{
	uint64_t i, o, f;

	/* specific to NAlign == 3 */
	o = 0;
	if (!e->fn->leaf) {
		for (i=0, o=0; i<NCLR_WIN; i++)
			o ^= e->fn->reg >> amd64_winabi_rclob[i];
		o &= 1;
	}
	f = e->fn->slot;
	f = (f + 3) & -4;
	if (f > 0
	&& e->fp == RSP
	&& e->fn->salign == 4)
		f += 2;
	e->fsz = 4*f + 8*o;
	/* C082 — frame size exceeds the x86-64 limit (book 29.14) */
	if (e->fsz > 0x7fffffffull)
		codeerr(CFrameTooBig,
			"frame size %"PRIu64" exceeds the x86-64 limit (2 GiB)", e->fsz);
}

void
amd64_winabi_emitfn(Fn *fn, FILE *f)
{
	static char *ctoa[][2] = {
	#define X(c, s, n) [c] = {s, n},
		CMP(X)
	#undef X
	};
	Blk *b, *s;
	Ins *i, itmp;
	int *r, c, n, lbl;
	E *e;

	e = &(E){.f = f, .fn = fn};
	emitfnlnk(fn->name, &fn->lnk, f);
	/* no endbr64: sigil marks no object IBT (.note.gnu.property) */
	if (fn->vararg) {
		fprintf(f, "\tmovq %%rcx, 0x8(%%rsp)\n");
		fprintf(f, "\tmovq %%rdx, 0x10(%%rsp)\n");
		fprintf(f, "\tmovq %%r8, 0x18(%%rsp)\n");
		fprintf(f, "\tmovq %%r9, 0x20(%%rsp)\n");
	}
	if (!fn->leaf || fn->vararg || fn->dynalloc) {
		e->fp = RBP;
		fputs("\tpushq %rbp\n\tmovq %rsp, %rbp\n", f);
	} else
		e->fp = RSP;
	winabi_framesz(e);
	if (e->fsz)
		fprintf(f, "\tsubq $%"PRIu64", %%rsp\n", e->fsz);
	for (r=amd64_winabi_rclob; r<&amd64_winabi_rclob[NCLR_WIN]; r++)
		if (fn->reg & BIT(*r)) {
			itmp.arg[0] = TMP(*r);
			emitf("pushq %L0", &itmp, e);
			e->nclob++;
		}

	for (lbl=0, b=fn->start; b; b=b->link) {
		if (lbl || b->npred > 1)
			fprintf(f, "%sbb%d:\n", T.asloc, id0+b->id);
		emit_blk = b;
		emit_end = &b->ins[b->nins];
		emit_jmp = b->jmp.type;
		for (i=b->ins; i!=&b->ins[b->nins]; i++) {
			emit_next = i + 1;
			emitins(*i, e);
		}
		emit_next = 0;
		lbl = 1;
		switch (b->jmp.type) {
		case Jhlt:
			fprintf(f, "\tud2\n");
			break;
		case Jswitch:
			/* the dispatch is the Oswitch instruction */
			break;
		case Jret0:
			if (fn->dynalloc)
				fprintf(f,
					"\tmovq %%rbp, %%rsp\n"
					"\tsubq $%"PRIu64", %%rsp\n",
					e->fsz + e->nclob * 8);
			for (r=&amd64_winabi_rclob[NCLR_WIN]; r>amd64_winabi_rclob;)
				if (fn->reg & BIT(*--r)) {
					itmp.arg[0] = TMP(*r);
					emitf("popq %L0", &itmp, e);
				}
			if (e->fp == RBP)
				fputs("\tleave\n", f);
			else if (e->fsz)
				fprintf(f,
					"\taddq $%"PRIu64", %%rsp\n",
					e->fsz);
			fputs("\tret\n", f);
			break;
		case Jjmp:
		Jmp:
			if (b->s1 != b->link)
				fprintf(f, "\tjmp %sbb%d\n",
					T.asloc, id0+b->s1->id);
			else
				lbl = 0;
			break;
		default:
			c = b->jmp.type - Jjf;
			if (0 <= c && c <= NCmp) {
				if (b->link == b->s2 || c >= NCmpI) {
					s = b->s1;
					b->s1 = b->s2;
					b->s2 = s;
					n = 0;
				} else
					n = 1;
				fprintf(f, "\tj%s %sbb%d\n", ctoa[c][n],
					T.asloc, id0+b->s2->id);
				goto Jmp;
			}
			die("unhandled jump %d", b->jmp.type);
		}
	}
	id0 += fn->nblk;
}
