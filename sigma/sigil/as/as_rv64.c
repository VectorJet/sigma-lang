/*
 * sigil built-in assembler: RISC-V 64 (GAS syntax, as written by rv64/emit.c
 * and the portable helper routines).
 */
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "as.h"

/* relocation types (ELF psABI) */
enum {
	R_RISCV_32 = 1, R_RISCV_64 = 2,
	R_RISCV_BRANCH = 16, R_RISCV_JAL = 17,
	R_RISCV_CALL_PLT = 19, R_RISCV_GOT_HI20 = 20, R_RISCV_TLS_GOT_HI20 = 21,
	R_RISCV_TLS_GD_HI20 = 22,
	R_RISCV_PCREL_HI20 = 23, R_RISCV_PCREL_LO12_I = 24,
	R_RISCV_PCREL_LO12_S = 25, R_RISCV_HI20 = 26, R_RISCV_LO12_I = 27,
	R_RISCV_LO12_S = 28, R_RISCV_TPREL_HI20 = 29,
	R_RISCV_TPREL_LO12_I = 30, R_RISCV_TPREL_LO12_S = 31,
	R_RISCV_TPREL_ADD = 32,
	R_RISCV_ADD8 = 33, R_RISCV_ADD16 = 34, R_RISCV_ADD32 = 35,
	R_RISCV_ADD64 = 36, R_RISCV_SUB8 = 37, R_RISCV_SUB16 = 38,
	R_RISCV_SUB32 = 39, R_RISCV_SUB64 = 40, R_RISCV_RELAX = 51,
};

/* fixup kinds; bit 7 asks for the linker's R_RISCV_RELAX hint */
enum {
	FK_BRANCH = 1, FK_JAL, FK_CALL, FK_HI20, FK_LO12_I, FK_LO12_S,
	FK_PCREL_HI, FK_PCREL_LO_I, FK_PCREL_LO_S, FK_GOT_HI,
	FK_TPREL_HI, FK_TPREL_ADD, FK_TPREL_LO_I, FK_TPREL_LO_S,
	FK_TLS_IE_HI, FK_TLS_GD_HI,
};
#define FK_RELAX 0x80

/* percent relocation functions */
enum {
	PCT_NONE, PCT_HI, PCT_LO, PCT_PCREL_HI, PCT_PCREL_LO,
	PCT_GOT_HI, PCT_TPREL_HI, PCT_TPREL_LO, PCT_TPREL_ADD,
};

enum { OP_REG = 1, OP_IMM, OP_SYM, OP_MEM };

typedef struct Op {
	int kind;
	int reg;
	int flt;
	int pct;
	AsVal v;
	int isconst;
	int64_t imm;
	/* memory operand */
	int base;
	int hasoff;
	char *text;
} Op;

typedef struct Ctx {
	As *a;
	AsBuf *out;
	AsStmt *st;
} Ctx;

typedef struct Rv64 {
	int relax;
	int stack[8];
	int nstack;
	unsigned nlo;
	uint32_t eflags;   /* from .attribute arch */
	int archset;
	/* GAS fragments (as_gas_*): whether the next word ends one (FE_*,
	 * from its fixup), and whether put() is inside a relaxable item
	 * that reports itself as one frag_var */
	int fe, invar;
	/* .option state where the flushed chunks left it (as_flush) */
	int based, brelax, bstack[8], bnstack;
} Rv64;

enum { FE_OPCODE, FE_END, FE_KEEP };

static const struct { const char *n; int r; } iregs[] = {
	{"zero", 0}, {"ra", 1}, {"sp", 2}, {"gp", 3}, {"tp", 4},
	{"t0", 5}, {"t1", 6}, {"t2", 7}, {"s0", 8}, {"fp", 8}, {"s1", 9},
	{"a0", 10}, {"a1", 11}, {"a2", 12}, {"a3", 13}, {"a4", 14},
	{"a5", 15}, {"a6", 16}, {"a7", 17},
	{"s2", 18}, {"s3", 19}, {"s4", 20}, {"s5", 21}, {"s6", 22},
	{"s7", 23}, {"s8", 24}, {"s9", 25}, {"s10", 26}, {"s11", 27},
	{"t3", 28}, {"t4", 29}, {"t5", 30}, {"t6", 31},
};

static const struct { const char *n; int r; } fregs[] = {
	{"ft0", 0}, {"ft1", 1}, {"ft2", 2}, {"ft3", 3}, {"ft4", 4},
	{"ft5", 5}, {"ft6", 6}, {"ft7", 7}, {"fs0", 8}, {"fs1", 9},
	{"fa0", 10}, {"fa1", 11}, {"fa2", 12}, {"fa3", 13}, {"fa4", 14},
	{"fa5", 15}, {"fa6", 16}, {"fa7", 17},
	{"fs2", 18}, {"fs3", 19}, {"fs4", 20}, {"fs5", 21}, {"fs6", 22},
	{"fs7", 23}, {"fs8", 24}, {"fs9", 25}, {"fs10", 26}, {"fs11", 27},
	{"ft8", 28}, {"ft9", 29}, {"ft10", 30}, {"ft11", 31},
};

/* parse a register name; returns 0 and sets *r / *flt on success */
static int
parse_reg(const char *s, int *r, int *flt)
{
	size_t i;
	char *e;
	long n;

	*flt = 0;
	for (i = 0; i < sizeof iregs / sizeof iregs[0]; i++)
		if (!strcmp(s, iregs[i].n)) {
			*r = iregs[i].r;
			return 0;
		}
	for (i = 0; i < sizeof fregs / sizeof fregs[0]; i++)
		if (!strcmp(s, fregs[i].n)) {
			*r = fregs[i].r;
			*flt = 1;
			return 0;
		}
	if ((s[0] == 'x' || s[0] == 'f') && isdigit((unsigned char)s[1])) {
		n = strtol(s + 1, &e, 10);
		if (*e || n < 0 || n > 31)
			return -1;
		*r = (int)n;
		*flt = s[0] == 'f';
		return 0;
	}
	return -1;
}

/* ── operands ───────────────────────────────────────────────────────── */

static int
parse_value(As *a, const char *s, Op *o)
{
	static const struct { const char *p; int pct; } tab[] = {
		{"%pcrel_hi", PCT_PCREL_HI}, {"%pcrel_lo", PCT_PCREL_LO},
		{"%got_pcrel_hi", PCT_GOT_HI}, {"%tprel_hi", PCT_TPREL_HI},
		{"%tprel_lo", PCT_TPREL_LO}, {"%tprel_add", PCT_TPREL_ADD},
		{"%hi", PCT_HI}, {"%lo", PCT_LO},
	};
	char buf[512];
	const char *p = s;
	char *end;
	size_t i;

	s = as_skipws(s);
	o->pct = PCT_NONE;
	if (*s == '%') {
		for (i = 0; i < sizeof tab / sizeof tab[0]; i++) {
			size_t n = strlen(tab[i].p);
			if (!strncmp(s, tab[i].p, n) && s[n] == '(') {
				o->pct = tab[i].pct;
				s += n + 1;
				break;
			}
		}
		if (o->pct == PCT_NONE)
			return as_err(a, "unsupported relocation function");
		end = strrchr(s, ')');
		if (!end)
			return as_err(a, "missing ')' after relocation function");
		if ((size_t)(end - s) >= sizeof buf)
			return as_err(a, "expression too long");
		memcpy(buf, s, (size_t)(end - s));
		buf[end - s] = 0;
		if (as_expr_all(a, buf, &o->v))
			return -1;
		p = as_skipws(end + 1);
		if (*p == '+' || *p == '-') {
			AsVal t;
			int64_t x;
			if (as_expr_all(a, p, &t) || !as_const(a, &t, &x))
				return as_err(a, "bad offset after relocation function");
			o->v.off += x;
		} else if (*p)
			return as_err(a, "junk after relocation function");
		o->kind = OP_SYM;
		o->isconst = 0;
		return 0;
	}
	if (as_expr_all(a, p, &o->v))
		return -1;
	{
		AsVal t = o->v;
		o->isconst = as_const(a, &t, &o->imm);
	}
	o->kind = o->isconst ? OP_IMM : OP_SYM;
	return 0;
}

/* returns 0 for a memory operand, 1 when S is not one, -1 after as_err */
static int
parse_mem(As *a, char *s, Op *o)
{
	size_t n = strlen(s);
	char *close, *open, *p;
	int depth, r, flt;

	if (n == 0 || s[n - 1] != ')')
		return 1;
	close = s + n - 1;
	open = 0;
	depth = 0;
	for (p = close; p >= s; p--) {
		if (*p == ')')
			depth++;
		else if (*p == '(') {
			depth--;
			if (depth == 0) {
				open = p;
				break;
			}
		}
	}
	if (!open)
		return 1;
	*open = 0;
	*close = 0;
	if (parse_reg(as_skipws(open + 1), &r, &flt) || flt) {
		*open = '(';
		*close = ')';
		return 1;
	}
	o->kind = OP_MEM;
	o->base = r;
	o->hasoff = 1;
	p = (char *)as_skipws(s);
	if (!*p) {
		o->pct = PCT_NONE;
		o->isconst = 1;
		o->imm = 0;
		return 0;
	}
	if (parse_value(a, p, o))
		return -1;
	o->kind = OP_MEM;
	return 0;
}

static int
parse_op(As *a, char *s, Op *o)
{
	int r;

	memset(o, 0, sizeof *o);
	s = (char *)as_skipws(s);
	o->text = s;
	if (!parse_reg(s, &r, &o->flt)) {
		o->kind = OP_REG;
		o->reg = r;
		return 0;
	}
	r = parse_mem(a, s, o);
	if (r <= 0)
		return r;
	memset(o, 0, sizeof *o);
	o->text = s;
	return parse_value(a, s, o);
}

/* ── encoding helpers ───────────────────────────────────────────────── */

static Rv64 *
state(As *a)
{
	Rv64 *s = a->archstate;

	if (!s) {
		s = calloc(1, sizeof *s);
		if (!s) {
			fprintf(stderr, "sigil-as: out of memory\n");
			exit(1);
		}
		a->archstate = s;
	}
	return s;
}

/* GAS starts a new fragment after an instruction whose relocation the
 * linker may rewrite (branches, jumps, calls, HI20/PCREL_HI20/TPREL_HI20,
 * TPREL_ADD), so .eh_frame advances across it stay symbolic. */
static void
rv64_fix(As *a, AsBuf *out, int kind, AsVal *v)
{
	switch (kind & ~FK_RELAX) {
	case FK_BRANCH: case FK_JAL: case FK_CALL: case FK_HI20:
	case FK_PCREL_HI: case FK_TPREL_HI: case FK_TPREL_ADD:
		if (a->curst)
			a->curst->varfrag = 1;
		state(a)->fe = FE_END;
		break;
	case FK_GOT_HI:
	case FK_TLS_IE_HI:
	case FK_TLS_GD_HI:
		/* GOT/TLS auipc: GAS keeps the fragment going */
		if (a->curst)
			a->curst->varfrag = 2;
		state(a)->fe = FE_KEEP;
		break;
	default:
		state(a)->fe = FE_KEEP;
		break;
	}
	as_fix(a, out, kind, v);
}
#define as_fix rv64_fix

static void
put(Ctx *c, uint32_t w)
{
	Rv64 *s = state(c->a);
	uint64_t at = as_pc(c->a) + c->out->n;
	int hi = (w & 0x7f) == 0x37 || (w & 0x7f) == 0x17, fe = s->fe;

	/* lui/auipc carry a HI20-class relocation type in GAS even with a
	 * constant operand, and end the fragment */
	if (hi && !c->st->varfrag)
		c->st->varfrag = 1;
	s->fe = FE_OPCODE;
	if (!s->invar)
		as_gas_more(c->a, 4, at);
	as_b32(c->out, w);
	if (!s->invar && (fe == FE_END || (fe == FE_OPCODE && hi)))
		as_gas_new(c->a, at + 4);
}

/* a relaxable item (branch, jal, call/tail): GAS emits it as one
 * frag_var of 8 bytes whatever its final size */
static uint64_t
var_begin(Ctx *c)
{
	state(c->a)->invar = 1;
	return as_pc(c->a) + c->out->n;
}

static void
var_end(Ctx *c, uint64_t at)
{
	state(c->a)->invar = 0;
	as_gas_var(c->a, 8, at, as_pc(c->a) + c->out->n);
}

/* record a fixup, remembering whether the linker may relax it */
static void
afix(Ctx *c, int kind, AsVal *v)
{
	as_fix(c->a, c->out, kind | (state(c->a)->relax ? FK_RELAX : 0), v);
}

static int
bad(Ctx *c)
{
	return as_err(c->a, "bad operands");
}

static int
gpr(Ctx *c, Op *o, int *r)
{
	if (o->kind != OP_REG || o->flt)
		return bad(c);
	*r = o->reg;
	return 0;
}

static int
fpr(Ctx *c, Op *o, int *r)
{
	if (o->kind != OP_REG || !o->flt)
		return bad(c);
	*r = o->reg;
	return 0;
}

static uint32_t
rtyp(int f7, int rs2, int rs1, int f3, int rd, int opc)
{
	return (uint32_t)f7 << 25 | (uint32_t)rs2 << 20 | (uint32_t)rs1 << 15
		| (uint32_t)f3 << 12 | (uint32_t)rd << 7 | (uint32_t)opc;
}

static uint32_t
ityp(int imm, int rs1, int f3, int rd, int opc)
{
	return (uint32_t)(imm & 0xfff) << 20 | (uint32_t)rs1 << 15
		| (uint32_t)f3 << 12 | (uint32_t)rd << 7 | (uint32_t)opc;
}

/* stores keep the immediate in two pieces around rs2 */
static uint32_t
styp(int imm, int rs2, int rs1, int f3, int opc)
{
	return (uint32_t)((imm >> 5) & 0x7f) << 25 | (uint32_t)rs2 << 20
		| (uint32_t)rs1 << 15 | (uint32_t)f3 << 12
		| (uint32_t)(imm & 0x1f) << 7 | (uint32_t)opc;
}

static uint32_t
btyp(int f3, int rs1, int rs2, int64_t d)
{
	return (uint32_t)((d >> 12) & 1) << 31 | (uint32_t)((d >> 5) & 0x3f) << 25
		| (uint32_t)rs2 << 20 | (uint32_t)rs1 << 15 | (uint32_t)f3 << 12
		| (uint32_t)((d >> 1) & 0xf) << 8 | (uint32_t)((d >> 11) & 1) << 7
		| 0x63;
}

static uint32_t
jtyp(int rd, int64_t d)
{
	return (uint32_t)((d >> 20) & 1) << 31 | (uint32_t)((d >> 1) & 0x3ff) << 21
		| (uint32_t)((d >> 11) & 1) << 20 | (uint32_t)((d >> 12) & 0xff) << 12
		| (uint32_t)rd << 7 | 0x6f;
}

static int
is_sext32(int64_t x)
{
	return x >= -2147483648LL && x <= 2147483647LL;
}

/* GAS's load_const: build a 64-bit constant from LUI/ADDIW and SLLI/ADDI. */
static void
emit_const(Ctx *c, int reg, int64_t imm)
{
	int shift = 12;
	int64_t lower, upper;

	lower = ((imm & 0xfff) ^ 0x800) - 0x800;
	upper = imm - lower;
	if (!is_sext32(imm)) {
		while ((((uint64_t)upper >> shift) & 1) == 0)
			shift++;
		upper = (int64_t)upper >> shift;
		emit_const(c, reg, upper);
		put(c, ityp(shift, reg, 1, reg, 0x13)); /* slli */
		if (lower)
			put(c, ityp((int)lower, reg, 0, reg, 0x13)); /* addi */
	} else {
		int hi = 0;

		if (upper != 0) {
			uint32_t u = ((uint32_t)upper >> shift) & 0xfffff;
			put(c, u << 12 | (uint32_t)reg << 7 | 0x37); /* lui */
			hi = reg;
		}
		if (lower != 0 || hi == 0)
			put(c, ityp((int)lower, hi, 0, reg, 0x1b)); /* addiw */
	}
}

/* ── instruction encoders ───────────────────────────────────────────── */

/* Every encoder takes the mnemonic's table argument and returns 0 when
 * it emitted the instruction, -1 on an error it reported, or NOMATCH when
 * the operands do not fit its forms: enc() then reports the mnemonic as
 * unsupported. */
enum { NOMATCH = 1 };

typedef int EncFn(Ctx *c, const char *mn, uint32_t arg, Op *o, int n);

/* constant I-type / R-type words with the registers left zero */
#define IW(imm, f3, opc) \
	((uint32_t)((imm) & 0xfff) << 20 | (uint32_t)(f3) << 12 | (uint32_t)(opc))
#define RW(f7, f3, opc) \
	((uint32_t)(f7) << 25 | (uint32_t)(f3) << 12 | (uint32_t)(opc))

/* ── loads and stores ───────────────────────────────────────────────── */

/* load/store arg: funct3, major opcode, float register */
#define LS(f3, opc, flt)  ((f3) | (opc) << 3 | (flt) << 10)

static int
ldst_kind(Op *m, int store)
{
	if (m->pct == PCT_LO)
		return store ? FK_LO12_S : FK_LO12_I;
	if (m->pct == PCT_TPREL_LO)
		return store ? FK_TPREL_LO_S : FK_TPREL_LO_I;
	return -1;
}

static int
enc_ldst(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int f3 = arg & 7, opc = arg >> 3 & 0x7f, isf = arg >> 10 & 1;
	int load, r, base, kind, t = 0;
	int64_t off;
	Op *m;

	(void)mn;
	if (n < 2 || !(o[1].kind == OP_MEM || (n == 3 && o[2].kind == OP_REG)
	|| (o[1].kind == OP_SYM && o[0].kind == OP_REG)))
		return NOMATCH;
	load = opc == 0x03 || opc == 0x07;
	if (n == 3) {
		/* Rt, sym, temp: AUIPC temp + op Rt, lo(temp) */
		if (o[1].kind != OP_SYM)
			return NOMATCH;
		if (o[0].kind != OP_REG || o[0].flt != isf)
			return bad(c);
		if (gpr(c, &o[2], &t))
			return -1;
		afix(c, FK_PCREL_HI, &o[1].v);
		put(c, (uint32_t)t << 7 | 0x17);
		afix(c, load ? FK_PCREL_LO_I : FK_PCREL_LO_S, &o[1].v);
		put(c, load ? ityp(0, t, f3, o[0].reg, opc)
			: styp(0, o[0].reg, t, f3, opc));
		return 0;
	}
	if (n == 2 && o[1].kind == OP_SYM && load) {
		/* Rt, sym: AUIPC Rt + op Rt, lo(Rt) */
		if (o[0].kind != OP_REG || o[0].flt != isf)
			return bad(c);
		r = o[0].reg;
		afix(c, FK_PCREL_HI, &o[1].v);
		put(c, (uint32_t)r << 7 | 0x17);
		afix(c, FK_PCREL_LO_I, &o[1].v);
		put(c, ityp(0, r, f3, r, opc));
		return 0;
	}
	if (n != 2 || o[1].kind != OP_MEM)
		return NOMATCH;
	m = &o[1];
	if (o[0].kind != OP_REG || o[0].flt != isf)
		return bad(c);
	r = o[0].reg;
	base = m->base;
	if (!m->isconst) {
		kind = ldst_kind(m, !load);
		if (kind < 0)
			return as_err(c->a, "unsupported symbolic offset");
		afix(c, kind, &m->v);
		put(c, load ? ityp(0, base, f3, r, opc)
			: styp(0, r, base, f3, opc));
		return 0;
	}
	off = m->imm;
	if (off < -2048 || off > 2047)
		return as_err(c->a, "load/store offset %lld out of range",
			(long long)off);
	put(c, load ? ityp((int)off, base, f3, r, opc)
		: styp((int)off, r, base, f3, opc));
	return 0;
}

/* ── branches ───────────────────────────────────────────────────────── */

/*
 * Pick the short (B-type) or long (inverted branch over a JAL) form the
 * way GAS's relaxed_branch_length does, so the layout matches GNU as
 * byte for byte, even where both forms would be self-consistent:
 *
 *  - The decision is remade every pass and may shrink as well as grow.
 *  - A target placed earlier in this pass is at its current address.
 *  - A target further down is at its address from the previous pass,
 *    without adding the growth so far (riscv_relax_frag ignores the
 *    stretch), except in GAS's first size estimate, where the target's
 *    fragment has no address yet: it counts as its offset inside that
 *    fragment. Pass 1 plays that estimate (pass 0 only places labels).
 *
 * Targets that are not local labels of this section (externals, other
 * sections, symbol differences, %-operators) always take the long form:
 * relax 2 keeps that across passes.
 */
static int
branch_expand(Ctx *c, Op *t)
{
	As *a = c->a;
	AsSym *s = t->v.add;
	int64_t addr, d;

	if (a->final || c->st->relax == 2)
		return c->st->relax;
	if (t->pct != PCT_NONE || t->v.sub || !s) {
		c->st->relax = 2;
		return 1;
	}
	c->st->fixed = 0;   /* looked at again every pass */
	if (s->sec == AS_SEC_UNDEF && s->name[0] == '.' && s->name[1] == 'L') {
		/* not placed yet (pass 0): start short */
		c->st->relax = 0;
		return 0;
	}
	if (s->sec != a->cursec) {
		c->st->relax = 2;
		return 1;
	}
	if (s->lastpass == a->pass || s->flushed)
		addr = (int64_t)s->off;
	else if (a->pass == 1) {
		addr = (int64_t)s->fragoff;
		a->changed = 1;   /* an estimate: GAS relaxes at least once more */
	} else
		addr = (int64_t)s->off;
	d = addr + t->v.off - (int64_t)as_pc(a);
	c->st->relax = d < -4096 || d > 4095;
	return c->st->relax;
}

static int
br(Ctx *c, int f3, int inv, int rs1, int rs2, Op *t)
{
	uint64_t at;

	if (t->kind != OP_SYM && t->kind != OP_IMM)
		return bad(c);
	if (t->pct != PCT_NONE)
		return bad(c);
	c->st->varfrag = 1; /* GAS: a branch always ends a fragment */
	at = var_begin(c);
	if (branch_expand(c, t)) {
		put(c, btyp(inv, rs1, rs2, 8));
		as_fix(c->a, c->out, FK_JAL, &t->v);
		put(c, jtyp(0, 0));
	} else {
		as_fix(c->a, c->out, FK_BRANCH, &t->v);
		put(c, btyp(f3, rs1, rs2, 0));
	}
	var_end(c, at);
	return 0;
}

/* lr.w/lr.d/sc.w/sc.d with an optional .aq/.rl/.aqrl suffix */
static int
atomic(Ctx *c, const char *mn, Op *o, int n)
{
	const char *p = mn + 2;
	int d = 0, s = 0, f3, f7;

	if (*p++ != '.')
		return 0;
	if (*p == 'w')
		f3 = 2;
	else if (*p == 'd')
		f3 = 3;
	else
		return 0;
	p++;
	f7 = mn[0] == 'l' ? 0x08 : 0x0c;   /* LR / SC funct5, width in f3 */
	if (*p == '.') {
		p++;
		if (!strcmp(p, "aq"))
			f7 |= 2;
		else if (!strcmp(p, "rl"))
			f7 |= 1;
		else if (!strcmp(p, "aqrl") || !strcmp(p, "rlaq"))
			f7 |= 3;
		else
			return 0;
	} else if (*p)
		return 0;
	if (mn[0] == 'l') {
		if (n != 2 || gpr(c, &o[0], &d) || o[1].kind != OP_MEM
		|| !o[1].isconst || o[1].imm)
			return bad(c);
		put(c, rtyp(f7, 0, o[1].base, f3, d, 0x2f));
		return 1;
	}
	if (n != 3 || gpr(c, &o[0], &d) || gpr(c, &o[1], &s)
	|| o[2].kind != OP_MEM || !o[2].isconst || o[2].imm)
		return bad(c);
	put(c, rtyp(f7, s, o[2].base, f3, d, 0x2f));
	return 1;
}

/* AMO R-type operations: rd, rs2, (rs1), with optional .aq/.rl suffixes. */
static int
amo(Ctx *c, const char *mn, Op *o, int n)
{
	static const struct { const char *name; int funct5; } ops[] = {
		{"amoswap", 0x01}, {"amoadd", 0x00}, {"amoxor", 0x04},
		{"amoand", 0x0c}, {"amoor", 0x08}, {"amomin", 0x10},
		{"amomax", 0x14}, {"amominu", 0x18}, {"amomaxu", 0x1c},
	};
	size_t i;
	const char *p;
	int funct5, f3, aqrl = 0, rd = 0, rs2 = 0;

	if (strncmp(mn, "amo", 3))
		return 0;
	for (i = 0; i < sizeof ops / sizeof ops[0]; i++) {
		size_t len = strlen(ops[i].name);
		if (!strncmp(mn, ops[i].name, len) && mn[len] == '.')
			break;
	}
	if (i == sizeof ops / sizeof ops[0])
		return 0;
	funct5 = ops[i].funct5;
	p = mn + strlen(ops[i].name) + 1;
	if (*p == 'w')
		f3 = 2;
	else if (*p == 'd')
		f3 = 3;
	else
		return 0;
	p++;
	if (*p == '.') {
		p++;
		if (!strcmp(p, "aq"))
			aqrl = 2;
		else if (!strcmp(p, "rl"))
			aqrl = 1;
		else if (!strcmp(p, "aqrl") || !strcmp(p, "rlaq"))
			aqrl = 3;
		else
			return 0;
	} else if (*p)
		return 0;
	if (n != 3 || gpr(c, &o[0], &rd) || gpr(c, &o[1], &rs2)
	|| o[2].kind != OP_MEM || !o[2].isconst || o[2].imm != 0)
		return bad(c);
	put(c, rtyp((funct5 << 2) | aqrl, rs2, o[2].base, f3, rd, 0x2f));
	return 1;
}

static int
jump(Ctx *c, int rd, Op *t)
{
	uint64_t at;

	if (t->kind != OP_SYM && t->kind != OP_IMM)
		return bad(c);
	c->st->varfrag = 1;
	at = var_begin(c);
	as_fix(c->a, c->out, FK_JAL, &t->v);
	put(c, jtyp(rd, 0));
	var_end(c, at);
	return 0;
}

/* ── floating point ─────────────────────────────────────────────────── */

/* fence precedence/successor bits: i, o, r, w */
static int
fencebits(const char *s)
{
	int b = 0;

	if (!strcmp(s, ""))
		return 0;
	for (; *s; s++) {
		switch (*s) {
		case 'i': b |= 8; break;
		case 'o': b |= 4; break;
		case 'r': b |= 2; break;
		case 'w': b |= 1; break;
		default: return -1;
		}
	}
	return b;
}

static int
rmode(const char *s)
{
	if (!strcmp(s, "rne")) return 0;
	if (!strcmp(s, "rtz")) return 1;
	if (!strcmp(s, "rdn")) return 2;
	if (!strcmp(s, "rup")) return 3;
	if (!strcmp(s, "rmm")) return 4;
	if (!strcmp(s, "dyn")) return 7;
	return -1;
}

/* fneg/fabs/fmv.{s,d} fd, fs: sign injection with fs twice */
static int
enc_fsgn(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int d = 0, s = 0;

	(void)mn;
	if (n != 2)
		return NOMATCH;
	if (fpr(c, &o[0], &d) || fpr(c, &o[1], &s))
		return -1;
	put(c, arg | (uint32_t)s << 20 | (uint32_t)s << 15 | (uint32_t)d << 7);
	return 0;
}

/* fgt/fge rd, fs, ft are flt/fle with the operands swapped */
static int
enc_fcmpr(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int d = 0, s = 0, t = 0;

	(void)mn;
	if (n != 3)
		return NOMATCH;
	if (gpr(c, &o[0], &d) || fpr(c, &o[1], &s) || fpr(c, &o[2], &t))
		return -1;
	put(c, arg | (uint32_t)s << 20 | (uint32_t)t << 15 | (uint32_t)d << 7);
	return 0;
}

/* two-register FP forms: rd GPR/rs FPR, rd FPR/rs GPR, both FPR */
static int
enc_f_x(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int d = 0, s = 0;

	(void)mn;
	if (n != 2)
		return NOMATCH;
	if (gpr(c, &o[0], &d) || fpr(c, &o[1], &s))
		return -1;
	put(c, arg | (uint32_t)s << 15 | (uint32_t)d << 7);
	return 0;
}

static int
enc_x_f(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int d = 0, s = 0;

	(void)mn;
	if (n != 2)
		return NOMATCH;
	if (fpr(c, &o[0], &d) || gpr(c, &o[1], &s))
		return -1;
	put(c, arg | (uint32_t)s << 15 | (uint32_t)d << 7);
	return 0;
}

static int
enc_f_f(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int d = 0, s = 0;

	(void)mn;
	if (n != 2)
		return NOMATCH;
	if (fpr(c, &o[0], &d) || fpr(c, &o[1], &s))
		return -1;
	put(c, arg | (uint32_t)s << 15 | (uint32_t)d << 7);
	return 0;
}

/* fcvt between integer and float registers, with an optional rounding
 * mode operand; arg carries the default rounding mode in bits 12-14 and
 * CVT_TOF for int->float (rd an FPR, rs a GPR) */
#define CVT_TOF 0x100u   /* in the rd field, cleared before emitting */

static int
enc_fcvt(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int d = 0, s = 0, rm, tof = (arg & CVT_TOF) != 0;

	(void)mn;
	arg &= ~CVT_TOF;
	if (n == 3) {
		if ((rm = rmode(o[2].text)) < 0)
			return bad(c);
		arg = (arg & ~0x7000u) | (uint32_t)rm << 12;
	} else if (n != 2)
		return NOMATCH;
	if (tof ? fpr(c, &o[0], &d) || gpr(c, &o[1], &s)
		: gpr(c, &o[0], &d) || fpr(c, &o[1], &s))
		return -1;
	put(c, arg | (uint32_t)s << 15 | (uint32_t)d << 7);
	return 0;
}

/* three-register FP operations; compares (top nibble 0xa) write a GPR.
 * GAS encodes the rounding-mode-taking operations as "dyn" (rm=7) when
 * the source names no rounding mode: the table words carry it. */
static int
enc_fop3(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int d = 0, s = 0, t = 0;

	(void)mn;
	if (n != 3)
		return NOMATCH;
	if ((arg >= 0xa0000000u ? gpr(c, &o[0], &d) : fpr(c, &o[0], &d))
	|| fpr(c, &o[1], &s) || fpr(c, &o[2], &t))
		return -1;
	put(c, arg | (uint32_t)t << 20 | (uint32_t)s << 15 | (uint32_t)d << 7);
	return 0;
}

/* ── integer instructions ───────────────────────────────────────────── */

static int
enc_put0(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	(void)mn;
	(void)o;
	if (n != 0)
		return NOMATCH;
	put(c, arg);
	return 0;
}

static int
enc_li(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int d = 0;
	int64_t x;

	(void)mn;
	(void)arg;
	if (n != 2 || gpr(c, &o[0], &d))
		return bad(c);
	if (o[1].kind != OP_IMM)
		return as_err(c->a, "li needs a constant");
	x = o[1].imm;
	if (x >= -2048 && x <= 2047)
		put(c, ityp((int)x, 0, 0, d, 0x13)); /* addi rd, x0, imm */
	else
		emit_const(c, d, x);
	return 0;
}

/* rd, rs aliases: arg is the instruction word with rs in rs1 (enc_rs1)
 * or in rs2 (enc_rs2) */
static int
enc_rs1(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int d = 0, s = 0;

	(void)mn;
	if (n != 2)
		return NOMATCH;
	if (gpr(c, &o[0], &d) || gpr(c, &o[1], &s))
		return -1;
	put(c, arg | (uint32_t)s << 15 | (uint32_t)d << 7);
	return 0;
}

static int
enc_rs2(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int d = 0, s = 0;

	(void)mn;
	if (n != 2)
		return NOMATCH;
	if (gpr(c, &o[0], &d) || gpr(c, &o[1], &s))
		return -1;
	put(c, arg | (uint32_t)s << 20 | (uint32_t)d << 7);
	return 0;
}

/* sext.b/sext.h/zext.h/zext.w: slli then srai/srli by arg; zext.b
 * (arg 0) is andi 255 */
static int
enc_ext(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int d = 0, s = 0, k = (int)arg;

	if (n != 2)
		return NOMATCH;
	if (gpr(c, &o[0], &d) || gpr(c, &o[1], &s))
		return -1;
	if (!k) {
		put(c, ityp(255, s, 7, d, 0x13));
		return 0;
	}
	put(c, ityp(k, s, 1, d, 0x13)); /* slli */
	put(c, ityp((mn[0] == 's' ? 0x400 : 0) | k, d, 5, d, 0x13));
	return 0;
}

static int
enc_fence_i(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	(void)mn;
	(void)arg;
	(void)o;
	if (n != 0)
		return bad(c);
	put(c, 0x0000100fu);
	return 0;
}

static int
enc_fence(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int pred = 0xf, succ = 0xf;

	(void)mn;
	(void)arg;
	if (n == 2) {
		if ((pred = fencebits(o[0].text)) < 0
		|| (succ = fencebits(o[1].text)) < 0)
			return bad(c);
	} else if (n != 0)
		return bad(c);
	put(c, (uint32_t)(pred << 4 | succ) << 20 | 0x0fu);
	return 0;
}

static int
enc_j(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	(void)mn;
	(void)arg;
	if (n != 1)
		return NOMATCH;
	return jump(c, 0, &o[0]);
}

static int
enc_jal(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int d = 0;

	(void)mn;
	(void)arg;
	if (n == 1)
		return jump(c, 1, &o[0]);
	if (n != 2)
		return NOMATCH;
	if (gpr(c, &o[0], &d))
		return -1;
	return jump(c, d, &o[1]);
}

/* call/tail sym: auipc + jalr through arg (ra or t1); call links in ra,
 * tail does not (jalr zero, t1) */
static int
enc_call(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	uint64_t at;

	(void)mn;
	if (n != 1)
		return NOMATCH;
	if (o[0].kind != OP_SYM)
		return bad(c);
	/* GAS: frag_grow (8), auipc, jalr, then a new fragment; as one
	 * frag_var of 8 that comes to the same */
	at = var_begin(c);
	afix(c, FK_CALL, &o[0].v);
	put(c, arg << 7 | 0x17);            /* auipc */
	put(c, arg << 15 | (arg == 1 ? arg : 0) << 7 | 0x67);
	var_end(c, at);
	return 0;
}

static int
enc_jr(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int s = 0;

	(void)mn;
	(void)arg;
	if (n != 1)
		return NOMATCH;
	if (gpr(c, &o[0], &s))
		return -1;
	put(c, ityp(0, s, 0, 0, 0x67));
	return 0;
}

static int
enc_jalr(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int64_t off = 0;
	int d = 0, s = 0;

	(void)mn;
	(void)arg;
	if (n < 1 || n > 3)
		return NOMATCH;
	if (n == 1) {
		if (gpr(c, &o[0], &s))
			return -1;
		put(c, ityp(0, s, 0, 1, 0x67));
		return 0;
	}
	if (gpr(c, &o[0], &d) || gpr(c, &o[1], &s))
		return -1;
	if (n == 3) {
		if (o[2].kind != OP_IMM)
			return as_err(c->a, "jalr needs an immediate offset");
		off = o[2].imm;
		if (off < -2048 || off > 2047)
			return as_err(c->a, "jalr offset out of range");
	}
	put(c, ityp((int)off, s, 0, d, 0x67));
	return 0;
}

/* lla/la, lga, la.tls.ie, la.tls.gd rd, sym: auipc rd with arg's
 * relocation, then addi (address) or ld (GOT slot) rd, lo(rd) */
#define LA_LD 0x10000u

static int
enc_la(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int d = 0;

	(void)mn;
	if (n != 2)
		return NOMATCH;
	if (gpr(c, &o[0], &d) || o[1].kind != OP_SYM)
		return bad(c);
	afix(c, (int)(arg & ~LA_LD), &o[1].v);
	put(c, (uint32_t)d << 7 | 0x17);
	afix(c, FK_PCREL_LO_I, &o[1].v);
	put(c, arg & LA_LD ? ityp(0, d, 3, d, 0x03) : ityp(0, d, 0, d, 0x13));
	return 0;
}

/* lui/auipc: arg is the opcode */
static int
enc_lui(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int d = 0;

	(void)mn;
	if (n != 2 || gpr(c, &o[0], &d))
		return bad(c);
	if (o[1].kind == OP_SYM && o[1].pct != PCT_NONE) {
		int kind;

		switch (o[1].pct) {
		case PCT_TPREL_HI: kind = FK_TPREL_HI; break;
		case PCT_PCREL_HI: kind = FK_PCREL_HI; break;
		case PCT_GOT_HI: kind = FK_GOT_HI; break;
		case PCT_HI: kind = FK_HI20; break;
		default:
			return as_err(c->a, "bad relocation function");
		}
		afix(c, kind, &o[1].v);
		put(c, (uint32_t)d << 7 | arg);
		return 0;
	}
	if (o[1].kind != OP_IMM)
		return as_err(c->a, "bad immediate");
	put(c, ((uint32_t)o[1].imm & 0xfffff) << 12 | (uint32_t)d << 7 | arg);
	return 0;
}

/* branch arg: funct3, the inverted funct3 for the long form, and
 * whether the two registers are swapped */
#define BR(f3, inv, swap)  ((f3) | (inv) << 3 | (swap) << 6)

/* beqz ... bgtz rs, label: compare against x0 */
static int
enc_bz(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int s = 0;

	(void)mn;
	if (n != 2)
		return NOMATCH;
	if (gpr(c, &o[0], &s))
		return -1;
	return arg >> 6 & 1 ? br(c, arg & 7, arg >> 3 & 7, 0, s, &o[1])
		: br(c, arg & 7, arg >> 3 & 7, s, 0, &o[1]);
}

static int
enc_b(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int s = 0, t = 0;

	(void)mn;
	if (n != 3)
		return NOMATCH;
	if (gpr(c, &o[0], &s) || gpr(c, &o[1], &t))
		return -1;
	return arg >> 6 & 1 ? br(c, arg & 7, arg >> 3 & 7, t, s, &o[2])
		: br(c, arg & 7, arg >> 3 & 7, s, t, &o[2]);
}

/* register-register ALU arg: funct3, funct7, the word (32-bit) form,
 * and which immediate operand forms it takes */
enum { ALU_W = 1 << 10, ALU_IMM = 1 << 11, ALU_SH = 1 << 12, ALU_TP = 1 << 13 };
#define ALU(f3, f7, fl)  ((f3) | (f7) << 3 | (fl))

static int
enc_alu(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int f3 = arg & 7, f7 = arg >> 3 & 0x7f, w = (arg & ALU_W) != 0;
	int d = 0, s = 0, t = 0;
	int64_t x;

	(void)mn;
	if (n == 4 && (arg & ALU_TP) && o[3].pct == PCT_TPREL_ADD) {
		if (gpr(c, &o[0], &d) || gpr(c, &o[1], &s) || gpr(c, &o[2], &t))
			return -1;
		afix(c, FK_TPREL_ADD, &o[3].v);
		put(c, rtyp(0, t, s, 0, d, 0x33));
		return 0;
	}
	if (n != 3)
		return NOMATCH;
	if (gpr(c, &o[0], &d) || gpr(c, &o[1], &s))
		return -1;
	if (o[2].kind == OP_IMM && (arg & ALU_SH)) {
		/* sll/srl/sra[w] rd, rs, imm are the i-forms */
		x = o[2].imm;
		if (x < 0 || x > (w ? 31 : 63))
			return as_err(c->a, "bad shift amount");
		put(c, ityp((int)x | f7 << 5, s, f3, d, w ? 0x1b : 0x13));
		return 0;
	}
	if (o[2].kind == OP_IMM && (arg & ALU_IMM)) {
		/* add[w]/slt/sltu/and/or/xor rd, rs, imm are the
		 * corresponding immediate instructions */
		x = o[2].imm;
		if (x < -2048 || x > 2047)
			return as_err(c->a, "immediate out of range");
		put(c, ityp((int)x, s, f3, d, w ? 0x1b : 0x13));
		return 0;
	}
	if (o[2].kind == OP_IMM)
		return bad(c);
	if (gpr(c, &o[2], &t))
		return -1;
	put(c, rtyp(f7, t, s, f3, d, w ? 0x3b : 0x33));
	return 0;
}

/* slli ... sraiw: arg is the instruction word without shamt/registers */
static int
enc_shi(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int d = 0, s = 0;

	(void)mn;
	if (n != 3)
		return NOMATCH;
	if (gpr(c, &o[0], &d) || gpr(c, &o[1], &s))
		return -1;
	if (o[2].kind != OP_IMM || o[2].imm < 0 || o[2].imm > 63)
		return as_err(c->a, "bad shift amount");
	put(c, arg | (uint32_t)o[2].imm << 20 | (uint32_t)s << 15
		| (uint32_t)d << 7);
	return 0;
}

/* addi ... addiw: arg is the instruction word without imm/registers */
static int
enc_alui(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int d = 0, s = 0, kind = -1;

	(void)mn;
	if (n != 3)
		return NOMATCH;
	if (gpr(c, &o[0], &d) || gpr(c, &o[1], &s))
		return -1;
	arg |= (uint32_t)s << 15 | (uint32_t)d << 7;
	if (o[2].kind == OP_SYM) {
		if (o[2].pct == PCT_LO)
			kind = FK_LO12_I;
		else if (o[2].pct == PCT_TPREL_LO)
			kind = FK_TPREL_LO_I;
		else if (o[2].pct != PCT_NONE)
			return as_err(c->a, "bad relocation function");
		if (kind < 0)
			return as_err(c->a, "symbolic add needs %%lo");
		afix(c, kind, &o[2].v);
		put(c, arg);
		return 0;
	}
	if (o[2].kind != OP_IMM)
		return as_err(c->a, "bad immediate");
	if (o[2].imm < -2048 || o[2].imm > 2047)
		return as_err(c->a, "immediate out of range");
	put(c, arg | (uint32_t)(o[2].imm & 0xfff) << 20);
	return 0;
}

/* ── instruction dispatch ───────────────────────────────────────────── */

typedef struct Enc {
	const char *mn;
	EncFn *fn;
	uint32_t arg;
	int sym;  /* last operand is a symbol even when spelled like a register */
} Enc;

#define E(m, f, a)  {m, f, a, 0}
#define S(m, f, a)  {m, f, a, 1}

/* sorted by mnemonic (strcmp order): lookup() searches it with bsearch */
static const Enc enctab[] = {
	E("add",       enc_alu, ALU(0, 0x00, ALU_IMM | ALU_TP)),
	E("addi",      enc_alui, IW(0, 0, 0x13)),
	E("addiw",     enc_alui, IW(0, 0, 0x1b)),
	E("addw",      enc_alu, ALU(0, 0x00, ALU_W | ALU_IMM)),
	E("and",       enc_alu, ALU(7, 0x00, ALU_IMM)),
	E("andi",      enc_alui, IW(0, 7, 0x13)),
	E("auipc",     enc_lui, 0x17),
	E("beq",       enc_b, BR(0, 1, 0)),
	E("beqz",      enc_bz, BR(0, 1, 0)),
	E("bge",       enc_b, BR(5, 4, 0)),
	E("bgeu",      enc_b, BR(7, 6, 0)),
	E("bgez",      enc_bz, BR(5, 4, 0)),
	E("bgt",       enc_b, BR(4, 5, 1)),
	E("bgtu",      enc_b, BR(6, 7, 1)),
	E("bgtz",      enc_bz, BR(4, 5, 1)),
	E("ble",       enc_b, BR(5, 4, 1)),
	E("bleu",      enc_b, BR(7, 6, 1)),
	E("blez",      enc_bz, BR(5, 4, 1)),
	E("blt",       enc_b, BR(4, 5, 0)),
	E("bltu",      enc_b, BR(6, 7, 0)),
	E("bltz",      enc_bz, BR(4, 5, 0)),
	E("bne",       enc_b, BR(1, 0, 0)),
	E("bnez",      enc_bz, BR(1, 0, 0)),
	S("call",      enc_call, 1),
	E("div",       enc_alu, ALU(4, 0x01, 0)),
	E("divu",      enc_alu, ALU(5, 0x01, 0)),
	E("divuw",     enc_alu, ALU(5, 0x01, ALU_W)),
	E("divw",      enc_alu, ALU(4, 0x01, ALU_W)),
	E("ebreak",    enc_put0, 0x00100073),
	E("ecall",     enc_put0, 0x00000073),
	E("fabs.d",    enc_fsgn, 0x22002053),
	E("fabs.s",    enc_fsgn, 0x20002053),
	E("fadd.d",    enc_fop3, 0x02007053),
	E("fadd.s",    enc_fop3, 0x00007053),
	E("fclass.d",  enc_f_x, 0xe2001053),
	E("fclass.s",  enc_f_x, 0xe0001053),
	E("fcvt.d.l",  enc_fcvt, 0xd2207053 | CVT_TOF),
	E("fcvt.d.lu", enc_fcvt, 0xd2307053 | CVT_TOF),
	E("fcvt.d.s",  enc_f_f, 0x42000053),
	/* GAS rounds the exact double<-word conversions to nearest-even */
	E("fcvt.d.w",  enc_fcvt, 0xd2000053 | CVT_TOF),
	E("fcvt.d.wu", enc_fcvt, 0xd2100053 | CVT_TOF),
	E("fcvt.l.d",  enc_fcvt, 0xc2207053),
	E("fcvt.l.s",  enc_fcvt, 0xc0207053),
	E("fcvt.lu.d", enc_fcvt, 0xc2307053),
	E("fcvt.lu.s", enc_fcvt, 0xc0307053),
	E("fcvt.s.d",  enc_f_f, 0x40107053),
	E("fcvt.s.l",  enc_fcvt, 0xd0207053 | CVT_TOF),
	E("fcvt.s.lu", enc_fcvt, 0xd0307053 | CVT_TOF),
	E("fcvt.s.w",  enc_fcvt, 0xd0007053 | CVT_TOF),
	E("fcvt.s.wu", enc_fcvt, 0xd0107053 | CVT_TOF),
	E("fcvt.w.d",  enc_fcvt, 0xc2007053),
	E("fcvt.w.s",  enc_fcvt, 0xc0007053),
	E("fcvt.wu.d", enc_fcvt, 0xc2107053),
	E("fcvt.wu.s", enc_fcvt, 0xc0107053),
	E("fdiv.d",    enc_fop3, 0x1a007053),
	E("fdiv.s",    enc_fop3, 0x18007053),
	E("fence",     enc_fence, 0),
	E("fence.i",   enc_fence_i, 0),
	E("feq.d",     enc_fop3, 0xa2002053),
	E("feq.s",     enc_fop3, 0xa0002053),
	E("fge.d",     enc_fcmpr, 0xa2000053),
	E("fge.s",     enc_fcmpr, 0xa0000053),
	E("fgt.d",     enc_fcmpr, 0xa2001053),
	E("fgt.s",     enc_fcmpr, 0xa0001053),
	E("fld",       enc_ldst, LS(3, 0x07, 1)),
	E("fle.d",     enc_fop3, 0xa2000053),
	E("fle.s",     enc_fop3, 0xa0000053),
	E("flt.d",     enc_fop3, 0xa2001053),
	E("flt.s",     enc_fop3, 0xa0001053),
	E("flw",       enc_ldst, LS(2, 0x07, 1)),
	E("fmax.d",    enc_fop3, 0x2a001053),
	E("fmax.s",    enc_fop3, 0x28001053),
	E("fmin.d",    enc_fop3, 0x2a000053),
	E("fmin.s",    enc_fop3, 0x28000053),
	E("fmul.d",    enc_fop3, 0x12007053),
	E("fmul.s",    enc_fop3, 0x10007053),
	E("fmv.d",     enc_fsgn, 0x22000053),
	E("fmv.d.x",   enc_x_f, 0xf2000053),
	E("fmv.s",     enc_fsgn, 0x20000053),
	E("fmv.w.x",   enc_x_f, 0xf0000053),
	E("fmv.x.d",   enc_f_x, 0xe2000053),
	E("fmv.x.w",   enc_f_x, 0xe0000053),
	E("fneg.d",    enc_fsgn, 0x22001053),
	E("fneg.s",    enc_fsgn, 0x20001053),
	E("fsd",       enc_ldst, LS(3, 0x27, 1)),
	E("fsgnj.d",   enc_fop3, 0x22000053),
	E("fsgnj.s",   enc_fop3, 0x20000053),
	E("fsgnjn.d",  enc_fop3, 0x22001053),
	E("fsgnjn.s",  enc_fop3, 0x20001053),
	E("fsgnjx.d",  enc_fop3, 0x22002053),
	E("fsgnjx.s",  enc_fop3, 0x20002053),
	E("fsqrt.d",   enc_f_f, 0x5a007053),
	E("fsqrt.s",   enc_f_f, 0x58007053),
	E("fsub.d",    enc_fop3, 0x0a007053),
	E("fsub.s",    enc_fop3, 0x08007053),
	E("fsw",       enc_ldst, LS(2, 0x27, 1)),
	S("j",         enc_j, 0),
	S("jal",       enc_jal, 0),
	E("jalr",      enc_jalr, 0),
	E("jr",        enc_jr, 0),
	S("la",        enc_la, FK_PCREL_HI),
	S("la.tls.gd", enc_la, FK_TLS_GD_HI),
	S("la.tls.ie", enc_la, FK_TLS_IE_HI | LA_LD),
	E("lb",        enc_ldst, LS(0, 0x03, 0)),
	E("lbu",       enc_ldst, LS(4, 0x03, 0)),
	E("ld",        enc_ldst, LS(3, 0x03, 0)),
	S("lga",       enc_la, FK_GOT_HI | LA_LD),
	E("lh",        enc_ldst, LS(1, 0x03, 0)),
	E("lhu",       enc_ldst, LS(5, 0x03, 0)),
	E("li",        enc_li, 0),
	S("lla",       enc_la, FK_PCREL_HI),
	E("lui",       enc_lui, 0x37),
	E("lw",        enc_ldst, LS(2, 0x03, 0)),
	E("lwu",       enc_ldst, LS(6, 0x03, 0)),
	E("mul",       enc_alu, ALU(0, 0x01, 0)),
	E("mulh",      enc_alu, ALU(1, 0x01, 0)),
	E("mulhsu",    enc_alu, ALU(2, 0x01, 0)),
	E("mulhu",     enc_alu, ALU(3, 0x01, 0)),
	E("mulw",      enc_alu, ALU(0, 0x01, ALU_W)),
	E("mv",        enc_rs1, IW(0, 0, 0x13)),
	E("neg",       enc_rs2, RW(0x20, 0, 0x33)),
	E("negw",      enc_rs2, RW(0x20, 0, 0x3b)),
	E("nop",       enc_put0, 0x00000013),
	E("not",       enc_rs1, IW(-1, 4, 0x13)),
	E("or",        enc_alu, ALU(6, 0x00, ALU_IMM)),
	E("ori",       enc_alui, IW(0, 6, 0x13)),
	E("rem",       enc_alu, ALU(6, 0x01, 0)),
	E("remu",      enc_alu, ALU(7, 0x01, 0)),
	E("remuw",     enc_alu, ALU(7, 0x01, ALU_W)),
	E("remw",      enc_alu, ALU(6, 0x01, ALU_W)),
	E("ret",       enc_put0, 0x00008067),
	E("sb",        enc_ldst, LS(0, 0x23, 0)),
	E("sd",        enc_ldst, LS(3, 0x23, 0)),
	E("seqz",      enc_rs1, IW(1, 3, 0x13)),      /* sltiu rd, rs, 1 */
	E("sext.b",    enc_ext, 56),
	E("sext.h",    enc_ext, 48),
	E("sext.w",    enc_rs1, IW(0, 0, 0x1b)),      /* addiw rd, rs, 0 */
	E("sgtz",      enc_rs2, RW(0, 2, 0x33)),      /* slt rd, zero, rs */
	E("sh",        enc_ldst, LS(1, 0x23, 0)),
	E("sll",       enc_alu, ALU(1, 0x00, ALU_SH)),
	E("slli",      enc_shi, IW(0, 1, 0x13)),
	E("slliw",     enc_shi, IW(0, 1, 0x1b)),
	E("sllw",      enc_alu, ALU(1, 0x00, ALU_W | ALU_SH)),
	E("slt",       enc_alu, ALU(2, 0x00, ALU_IMM)),
	E("slti",      enc_alui, IW(0, 2, 0x13)),
	E("sltiu",     enc_alui, IW(0, 3, 0x13)),
	E("sltu",      enc_alu, ALU(3, 0x00, ALU_IMM)),
	E("sltz",      enc_rs1, RW(0, 2, 0x33)),      /* slt rd, rs, zero */
	E("snez",      enc_rs2, RW(0, 3, 0x33)),      /* sltu rd, zero, rs */
	E("sra",       enc_alu, ALU(5, 0x20, ALU_SH)),
	E("srai",      enc_shi, IW(0x400, 5, 0x13)),
	E("sraiw",     enc_shi, IW(0x400, 5, 0x1b)),
	E("sraw",      enc_alu, ALU(5, 0x20, ALU_W | ALU_SH)),
	E("srl",       enc_alu, ALU(5, 0x00, ALU_SH)),
	E("srli",      enc_shi, IW(0, 5, 0x13)),
	E("srliw",     enc_shi, IW(0, 5, 0x1b)),
	E("srlw",      enc_alu, ALU(5, 0x00, ALU_W | ALU_SH)),
	E("sub",       enc_alu, ALU(0, 0x20, 0)),
	E("subw",      enc_alu, ALU(0, 0x20, ALU_W)),
	E("sw",        enc_ldst, LS(2, 0x23, 0)),
	S("tail",      enc_call, 6),
	E("xor",       enc_alu, ALU(4, 0x00, ALU_IMM)),
	E("xori",      enc_alui, IW(0, 4, 0x13)),
	E("zext.b",    enc_ext, 0),
	E("zext.h",    enc_ext, 48),
	E("zext.w",    enc_ext, 32),
};

#undef E
#undef S

static int
enc_cmp_mn(const void *k, const void *e)
{
	return strcmp(k, ((const Enc *)e)->mn);
}

static const Enc *
lookup(const char *mn)
{
#ifndef NDEBUG
	static int checked;
	size_t i;

	if (!checked++)
		for (i = 1; i < sizeof enctab / sizeof enctab[0]; i++)
			if (strcmp(enctab[i - 1].mn, enctab[i].mn) >= 0) {
				fprintf(stderr, "as_rv64: enctab not sorted at %s\n",
					enctab[i].mn);
				abort();
			}
#endif
	return bsearch(mn, enctab, sizeof enctab / sizeof enctab[0],
		sizeof enctab[0], enc_cmp_mn);
}

static int
enc(Ctx *c, const Enc *e, const char *mn, Op *o, int n)
{
	int r;

	if (e && (r = e->fn(c, mn, e->arg, o, n)) != NOMATCH)
		return r;
	/* amo<op>.{w,d}[.aq|.rl|.aqrl] and lr/sc.{w,d}[...] */
	if (!strncmp(mn, "amo", 3) && (r = amo(c, mn, o, n)))
		return r < 0 ? -1 : 0;
	if ((!strncmp(mn, "lr.", 3) || !strncmp(mn, "sc.", 3))
	&& (r = atomic(c, mn, o, n)))
		return r < 0 ? -1 : 0;
	return as_err(c->a, "unsupported instruction '%s'", mn);
}

static int
rv64_insn(As *a, AsStmt *st, AsBuf *out, int final)
{
	char *args, *f[6];
	Op o[6];
	int n, i, r;
	Ctx c;
	const Enc *e;
	char mn[32];

	(void)final;
	c.a = a;
	c.out = out;
	c.st = st;
	snprintf(mn, sizeof mn, "%s", st->op);
	for (i = 0; mn[i]; i++)
		mn[i] = (char)tolower((unsigned char)mn[i]);
	args = as_dupn(st->args, strlen(st->args));
	n = as_split(args, f, 6);
	if (n > 6) {
		free(args);
		return as_err(a, "too many operands");
	}
	memset(o, 0, sizeof o);
	for (i = 0; i < n; i++)
		if (parse_op(a, f[i], &o[i])) {
			free(args);
			return -1;
		}
	e = lookup(mn);
	/* these operands are symbols even when spelled like a register (a
	 * function called t1) */
	if (n >= 1 && e && e->sym && o[n - 1].kind == OP_REG) {
		Op *t = &o[n - 1];
		memset(t, 0, sizeof *t);
		if (parse_value(a, f[n - 1], t)) {
			free(args);
			return -1;
		}
		t->kind = OP_SYM;
	}
	r = enc(&c, e, mn, o, n);
	free(args);
	return r;
}

/* ── build attributes ───────────────────────────────────────────────── */

/* What GNU as 2.44 (Debian: -march=rv64imafd, ISA spec 2.2) records when
 * the source has no .attribute arch. */
#define RV64_DEFAULT_ARCH \
	"rv64i2p0_m2p0_a2p0_f2p0_d2p0_zmmul1p0_zaamo1p0_zalrsc1p0"

enum {
	TAG_RISCV_stack_align = 4,
	TAG_RISCV_arch = 5,
	EF_RISCV_RVC = 1,
	EF_RISCV_FLOAT_ABI_SINGLE = 2,
	EF_RISCV_FLOAT_ABI_DOUBLE = 4,
};

static int
rv64_attrstr(unsigned tag)
{
	return tag & 1;
}

typedef struct RvExt {
	char name[24];
	int major, minor;
} RvExt;

/* canonical rank: single letters, then z* by their second letter */
static int
rvext_rank(const RvExt *e)
{
	static const char order[] = "imafdqlcbkjtpvnh";
	const char *c;
	int letter = e->name[1] ? e->name[1] : e->name[0];

	c = strchr(order, letter);
	return (e->name[1] ? 100 : 0) + (c ? (int)(c - order) : 50);
}

static int
rvext_cmp(const void *x, const void *y)
{
	const RvExt *a = x, *b = y;
	int r = rvext_rank(a) - rvext_rank(b);
	return r ? r : strcmp(a->name, b->name);
}

static int
rvext_add(RvExt *e, int *n, const char *name, size_t len, int major, int minor)
{
	int i;
	if (len >= sizeof e->name)
		return -1;
	for (i = 0; i < *n; i++)
		if (strlen(e[i].name) == len && !strncmp(e[i].name, name, len))
			return 0;
	if (*n == 32)
		return -1;
	memcpy(e[*n].name, name, len);
	e[*n].name[len] = 0;
	e[*n].major = major;
	e[*n].minor = minor;
	(*n)++;
	return 0;
}

static int
rvext_has(RvExt *e, int n, const char *name)
{
	int i;
	for (i = 0; i < n; i++)
		if (!strcmp(e[i].name, name))
			return 1;
	return 0;
}

static const char *
rv_version(const char *p, int *major, int *minor)
{
	if (!isdigit((unsigned char)*p))
		return p;
	*major = (int)strtol(p, (char **)&p, 10);
	*minor = 0;
	if (*p == 'p' && isdigit((unsigned char)p[1]))
		*minor = (int)strtol(p + 1, (char **)&p, 10);
	return p;
}

/* Canonicalise an ISA string as GAS does: expand g, add implied
 * extensions, default the versions, sort. ISA spec 2.2 folds zicsr and
 * zifencei into the base. Only the extensions listed here are known. */
static int
rv64_canon_arch(As *a, const char *in, char *out, size_t cap, uint32_t *eflags)
{
	static const char *known_z[] = {
		"zmmul", "zaamo", "zalrsc", "zba", "zbb", "zbc", "zbs", "zca",
		"zcb", "zcd", "zcf", "zicond", "zihintpause", "zfh", "zfhmin",
		"zkt", "zbkb", "zbkc", "zbkx", 0
	};
	RvExt e[32];
	int n = 0, i, major, minor;
	const char *p = in;
	size_t o = 0;

	if (strncmp(p, "rv64", 4))
		return as_err(a, "arch '%s' is not rv64", in);
	p += 4;
	if (*p == 'g') {
		static const char g[] = "imafd";
		for (i = 0; g[i]; i++)
			rvext_add(e, &n, g + i, 1, 2, 0);
		p++;
	} else if (*p == 'i' || *p == 'e') {
		const char *base = p;
		major = *p == 'e' ? 1 : 2;
		minor = *p == 'e' ? 9 : 0;
		p = rv_version(p + 1, &major, &minor);
		rvext_add(e, &n, base, 1, major, minor);
	} else
		return as_err(a, "arch '%s' needs a base i, e or g", in);
	while (*p) {
		const char *q;
		if (*p == '_') {
			p++;
			continue;
		}
		if (*p == 'z' || *p == 's' || *p == 'x') {
			for (q = p; *q && *q != '_'; q++)
				;
			{
				const char *v = p + 1;
				size_t len;
				while (*v && *v != '_' && !isdigit((unsigned char)*v))
					v++;
				len = (size_t)(v - p);
				major = 1;
				minor = 0;
				v = rv_version(v, &major, &minor);
				if (v != q)
					return as_err(a, "bad extension in arch '%s'", in);
				if (len == 5 && (!strncmp(p, "zicsr", 5)))
					; /* part of the 2.2 base */
				else if (len == 8 && !strncmp(p, "zifencei", 8))
					;
				else {
					for (i = 0; known_z[i]; i++)
						if (strlen(known_z[i]) == len
						&& !strncmp(known_z[i], p, len))
							break;
					if (!known_z[i])
						return as_err(a, "unsupported extension '%.*s'",
							(int)len, p);
					rvext_add(e, &n, p, len, major, minor);
				}
			}
			p = q;
			continue;
		}
		if (!strchr("mafdc", *p))
			return as_err(a, "unsupported extension '%c' in arch '%s'", *p, in);
		q = p++;
		major = 2;
		minor = 0;
		p = rv_version(p, &major, &minor);
		rvext_add(e, &n, q, 1, major, minor);
	}
	/* implied extensions */
	if (rvext_has(e, n, "d"))
		rvext_add(e, &n, "f", 1, 2, 0);
	if (rvext_has(e, n, "m"))
		rvext_add(e, &n, "zmmul", 5, 1, 0);
	if (rvext_has(e, n, "a")) {
		rvext_add(e, &n, "zaamo", 5, 1, 0);
		rvext_add(e, &n, "zalrsc", 6, 1, 0);
	}
	qsort(e, n, sizeof e[0], rvext_cmp);
	o = (size_t)snprintf(out, cap, "rv64");
	for (i = 0; i < n && o < cap; i++)
		o += (size_t)snprintf(out + o, cap - o, "%s%s%dp%d",
			i > 0 ? "_" : "",
			e[i].name, e[i].major, e[i].minor);
	if (o >= cap)
		return as_err(a, "arch string too long");
	*eflags = 0;
	if (rvext_has(e, n, "c") || rvext_has(e, n, "zca"))
		*eflags |= EF_RISCV_RVC;
	if (rvext_has(e, n, "d"))
		*eflags |= EF_RISCV_FLOAT_ABI_DOUBLE;
	else if (rvext_has(e, n, "f"))
		*eflags |= EF_RISCV_FLOAT_ABI_SINGLE;
	if (rvext_has(e, n, "e"))
		*eflags |= 8; /* EF_RISCV_RVE */
	return 0;
}

static int
rv64_attribute(As *a, AsStmt *st)
{
	static const struct { const char *n; unsigned tag; } names[] = {
		{"stack_align", 4}, {"arch", 5}, {"unaligned_access", 6},
		{"priv_spec", 8}, {"priv_spec_minor", 10},
		{"priv_spec_revision", 12}, {"atomic_abi", 14},
		{"x3_reg_usage", 16},
	};
	char *args = as_dupn(st->args, strlen(st->args));
	char *f[2], *end;
	int n = as_split(args, f, 2), i;
	unsigned tag;

	if (n != 2) {
		free(args);
		return as_err(a, "bad .attribute");
	}
	tag = (unsigned)strtoul(f[0], &end, 0);
	if (end == f[0] || *end) {
		for (i = 0; i < (int)(sizeof names / sizeof names[0]); i++)
			if (!strcmp(f[0], names[i].n))
				break;
		if (i == (int)(sizeof names / sizeof names[0])) {
			free(args);
			return as_err(a, "unknown attribute '%s'", f[0]);
		}
		tag = names[i].tag;
	}
	if (tag >= 8 && tag <= 12) {
		/* GAS checks these against its privileged-spec table */
		free(args);
		return as_err(a, "privileged-spec attributes are not supported");
	}
	if (rv64_attrstr(tag)) {
		char *v = as_string_arg(a, f[1]);
		char canon[512];
		uint32_t fl = 0;
		if (!v) {
			free(args);
			return -1;
		}
		if (tag == TAG_RISCV_arch) {
			if (rv64_canon_arch(a, v, canon, sizeof canon, &fl)) {
				free(v);
				free(args);
				return -1;
			}
			as_attr_str(a, tag, canon);
			state(a)->eflags = fl;
			state(a)->archset = 1;
		} else
			as_attr_str(a, tag, v);
		free(v);
	} else {
		AsVal val;
		int64_t x;
		if (as_expr_all(a, f[1], &val) || !as_const(a, &val, &x) || x < 0) {
			free(args);
			return a->errors ? -1 : as_err(a, "attribute %u needs a number", tag);
		}
		as_attr_int(a, tag, (uint64_t)x);
	}
	free(args);
	return 0;
}

static void
rv64_attributes(As *a)
{
	Rv64 *s = state(a);
	if (!as_attr_get(a, TAG_RISCV_arch))
		as_attr_str(a, TAG_RISCV_arch, RV64_DEFAULT_ARCH);
	if (s->archset)
		objelf_set_flags(a->obj, s->eflags);
}

static int
rv64_dwarfreg(const char *n)
{
	static const char *abi[] = {
		"zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2", "s0", "s1",
		"a0", "a1", "a2", "a3", "a4", "a5", "a6", "a7", "s2", "s3", "s4",
		"s5", "s6", "s7", "s8", "s9", "s10", "s11", "t3", "t4", "t5", "t6",
	};
	char *end;
	long k;
	int i;

	if (!strcmp(n, "fp"))
		return 8;
	for (i = 0; i < 32; i++)
		if (!strcmp(n, abi[i]))
			return i;
	if ((n[0] == 'x' || n[0] == 'f') && isdigit((unsigned char)n[1])) {
		k = strtol(n + 1, &end, 10);
		if (!*end && k < 32)
			return (int)k + (n[0] == 'f' ? 32 : 0);
	}
	return -1;
}

/* ── directives ─────────────────────────────────────────────────────── */

static int
rv64_directive(As *a, AsStmt *st, AsBuf *out, int final)
{
	Rv64 *s;

	(void)out;
	(void)final;
	if (!strcmp(st->op, ".attribute"))
		return rv64_attribute(a, st) ? -1 : 1;
	if (strcmp(st->op, ".option"))
		return 0;
	s = state(a);
	if (!strcmp(st->args, "push")) {
		if (s->nstack < 8)
			s->stack[s->nstack++] = s->relax;
	} else if (!strcmp(st->args, "pop")) {
		if (s->nstack > 0)
			s->relax = s->stack[--s->nstack];
	} else if (!strcmp(st->args, "norelax"))
		s->relax = 0;
	else if (!strcmp(st->args, "relax"))
		s->relax = 1;
	else if (!strcmp(st->args, "rvc") || !strcmp(st->args, "norvc")
	|| !strcmp(st->args, "pic") || !strcmp(st->args, "nopic"))
		; /* the emitter never generates compressed or PIC code */
	else
		return as_err(a, "unsupported .option '%s'", st->args);
	return 1;
}

/* ── fixups ─────────────────────────────────────────────────────────── */

/* A real local symbol at the AUIPC instruction that a LO12 relocation
 * pairs with. The RISC-V linker uses this symbol to find the matching
 * PCREL_HI20 relocation; a section-symbol-plus-addend is not equivalent
 * for linkers that validate relocation pairs. */
static AsSym *
lo12_label(As *a, int secidx, uint64_t off)
{
	Rv64 *s = state(a);
	AsSym *lab;
	char name[64];
	snprintf(name, sizeof name, ".L__rv64_pcrel_%u", s->nlo++);
	lab = as_sym(a, name);
	lab->defined = 1;
	lab->sec = secidx;
	lab->off = off - 4;
	lab->bind = OBJELF_STB_LOCAL;
	lab->elfid = OBJELF_INVALID;
	/* as_reloc normally folds local symbols into section symbols. Preserve
	 * this one as a named local symbol for the psABI HI20/LO12 pair. */
	lab->used = 2;
	return lab;
}

/* GAS resolves a pc-relative reference to a local .L label of the same
 * section into the instruction and emits no relocation for it; any other
 * target keeps its relocation (into the section symbol for a plain local
 * label). */
static int
folded(AsFix *f, AsVal *v)
{
	return v->add && v->add->sec == f->sec && v->add->name[0] == '.'
		&& v->add->name[1] == 'L';
}

static int
rv64_fixup(As *a, AsSec *sec, AsFix *f)
{
	int kind = f->kind & 0x7f;
	int relax = f->kind & FK_RELAX;
	uint8_t *p = sec->data.p + f->off;
	uint32_t w = as_rd32(p);
	AsVal v = f->v;
	AsSym *lab;
	int64_t d;
	int r;

	if (kind == FK_TPREL_HI || kind == FK_TPREL_ADD || kind == FK_TPREL_LO_I
	|| kind == FK_TPREL_LO_S)
		tls_sym(v.add);
	if (kind != FK_PCREL_LO_I && kind != FK_PCREL_LO_S
	&& (v.sub || !v.add))
		return as_err(a, "unsupported relocation expression");
	switch (kind) {
	case FK_BRANCH:
		if (as_pcrel_local(a, &v, f->sec, f->off, &d)
		&& d >= -4096 && d <= 4094 && !(d & 1)) {
			as_wr32(p, btyp((w >> 12) & 7, (w >> 15) & 31,
				(w >> 20) & 31, d));
			if (folded(f, &v))
				return 0;
		}
		return as_reloc(a, sec, f->off, R_RISCV_BRANCH, v.add, v.off, 0);
	case FK_JAL:
		if (as_pcrel_local(a, &v, f->sec, f->off, &d)
		&& d >= -(1 << 20) && d < (1 << 20) && !(d & 1)) {
			as_wr32(p, jtyp((w >> 7) & 31, d));
			if (folded(f, &v))
				return 0;
		}
		return as_reloc(a, sec, f->off, R_RISCV_JAL, v.add, v.off, 0);
	case FK_CALL:
		r = as_reloc(a, sec, f->off, R_RISCV_CALL_PLT, v.add, v.off, 0);
		break;
	case FK_PCREL_HI:
		if (folded(f, &v) && as_pcrel_local(a, &v, f->sec, f->off, &d)) {
			int64_t hi = (d + 0x800) >> 12;

			as_wr32(p, (w & 0xfff) | ((uint32_t)hi & 0xfffff) << 12);
			return 0;
		}
		r = as_reloc(a, sec, f->off, R_RISCV_PCREL_HI20, v.add, v.off, 0);
		break;
	case FK_GOT_HI:
		/* a GOT relocation names the symbol itself: as_reloc would turn a
		 * local one into its section plus an addend, which a GOT slot
		 * cannot express (GNU ld: "the addend isn't allowed") */
		if (v.add)
			v.add->used = 2;
		r = as_reloc(a, sec, f->off, R_RISCV_GOT_HI20, v.add, v.off, 0);
		break;
	case FK_TLS_GD_HI:
		tls_sym(v.add);
		r = as_reloc(a, sec, f->off, R_RISCV_TLS_GD_HI20, v.add, v.off, 0);
		break;
	case FK_TLS_IE_HI:
		tls_sym(v.add);
		r = as_reloc(a, sec, f->off, R_RISCV_TLS_GOT_HI20, v.add, v.off, 0);
		break;
	case FK_HI20:
		r = as_reloc(a, sec, f->off, R_RISCV_HI20, v.add, v.off, 0);
		break;
	case FK_LO12_I:
		r = as_reloc(a, sec, f->off, R_RISCV_LO12_I, v.add, v.off, 0);
		break;
	case FK_LO12_S:
		r = as_reloc(a, sec, f->off, R_RISCV_LO12_S, v.add, v.off, 0);
		break;
	case FK_TPREL_HI:
		/* GAS folds a local symbol's value into the addend of a
		 * TPREL_HI20 that also has a constant part (and keeps the
		 * symbol, so the linker adds it a second time) */
		if (v.off && v.add && v.add->defined && as_sym_local(v.add))
			v.off += (int64_t)v.add->off;
		r = as_reloc(a, sec, f->off, R_RISCV_TPREL_HI20, v.add, v.off, 0);
		break;
	case FK_TPREL_ADD:
		r = as_reloc(a, sec, f->off, R_RISCV_TPREL_ADD, v.add, v.off, 0);
		break;
	case FK_TPREL_LO_I:
		r = as_reloc(a, sec, f->off, R_RISCV_TPREL_LO12_I, v.add,
			v.off, 0);
		break;
	case FK_TPREL_LO_S:
		r = as_reloc(a, sec, f->off, R_RISCV_TPREL_LO12_S, v.add,
			v.off, 0);
		break;
	case FK_PCREL_LO_I:
		/* the pair's %hi is the instruction just before this one */
		if (folded(f, &v) && f->off >= 4
		&& as_pcrel_local(a, &v, f->sec, f->off - 4, &d)) {
			int64_t lo = d - (((d + 0x800) >> 12) << 12);

			as_wr32(p, (w & 0x000fffff)
				| ((uint32_t)lo & 0xfff) << 20);
			return 0;
		}
		lab = lo12_label(a, f->sec, f->off);
		r = as_reloc(a, sec, f->off, R_RISCV_PCREL_LO12_I, lab, 0, 0);
		break;
	case FK_PCREL_LO_S:
		if (folded(f, &v) && f->off >= 4
		&& as_pcrel_local(a, &v, f->sec, f->off - 4, &d)) {
			int64_t lo = d - (((d + 0x800) >> 12) << 12);

			as_wr32(p, (w & 0x01fff07f)
				| ((uint32_t)lo & 0xfe0) << 20
				| ((uint32_t)lo & 0x1f) << 7);
			return 0;
		}
		lab = lo12_label(a, f->sec, f->off);
		r = as_reloc(a, sec, f->off, R_RISCV_PCREL_LO12_S, lab, 0, 0);
		break;
	default:
		return as_err(a, "bad fixup kind %d", kind);
	}
	if (r)
		return r;
	if (relax && as_reloc(a, sec, f->off, R_RISCV_RELAX, 0, 0, 0))
		return -1;
	return 0;
}

static int
rv64_datareloc(int size, int pcrel)
{
	if (pcrel)
		return -1; /* differences go through diffreloc */
	return size == 8 ? R_RISCV_64 : size == 4 ? R_RISCV_32 : -1;
}

/* GAS keeps symbol differences as ADD/SUB relocation pairs, even when both
 * symbols live in the same section. */
static int
rv64_diffreloc(As *a, AsSec *sec, uint64_t off, int size, AsVal *v)
{
	int add, sub, i;

	switch (size) {
	case 1: add = R_RISCV_ADD8; sub = R_RISCV_SUB8; break;
	case 2: add = R_RISCV_ADD16; sub = R_RISCV_SUB16; break;
	case 4: add = R_RISCV_ADD32; sub = R_RISCV_SUB32; break;
	case 8: add = R_RISCV_ADD64; sub = R_RISCV_SUB64; break;
	default:
		return as_err(a, "no %d-byte difference relocation", size);
	}
	if (as_reloc(a, sec, off, (uint32_t)add, v->add, v->off, 0))
		return -1;
	/* R_RISCV_SUB relocations subtract S, not S+A, in GNU ld. Keep a
	 * local minuend as a real ELF symbol rather than folding its value into
	 * a section-symbol addend; otherwise the table's base offset is lost. */
	if (v->sub && v->sub->defined && v->sub->sec >= 0
	&& as_sym_local(v->sub))
		v->sub->used = 2;
	if (as_reloc(a, sec, off, (uint32_t)sub, v->sub, 0, 0))
		return -1;
	for (i = 0; i < size; i++)
		sec->data.p[off + i] = 0;
	return 0;
}

static void
rv64_begin(As *a, int final)
{
	Rv64 *s = state(a);
	int i;

	(void)final;
	if (s->based) {
		s->relax = s->brelax;
		s->nstack = s->bnstack;
		memcpy(s->stack, s->bstack, sizeof s->stack);
	} else {
		s->relax = 1;
		s->nstack = 0;
	}
	/* GAS gives the plain .text section 4-byte alignment */
	for (i = 0; i < a->nsec; i++)
		if (!strcmp(a->secs[i].name, ".text") && a->secs[i].align < 4)
			a->secs[i].align = 4;
}

/* a chunk was flushed: later passes start from its .option state */
static void
rv64_flushed(As *a)
{
	Rv64 *s = state(a);

	s->based = 1;
	s->brelax = s->relax;
	s->bnstack = s->nstack;
	memcpy(s->bstack, s->stack, sizeof s->stack);
}

static void
rv64_finish(As *a)
{
	free(a->archstate);
	a->archstate = 0;
}

static void
rv64_codepad(As *a, AsBuf *out, uint64_t off, uint64_t n)
{
	(void)a;
	(void)off;
	/* GAS fills from the smallest unit up: a zero byte to reach an even
	 * offset, a 2-byte c.nop to reach a multiple of four, then nops */
	while (n) {
		if (n & 1) {
			as_b8(out, 0);
			n--;
		} else if (n & 2) {
			as_b16(out, 0x0001); /* c.nop */
			n -= 2;
		} else {
			as_b32(out, 0x00000013u); /* nop */
			n -= 4;
		}
	}
}

const AsArch as_rv64 = {
	.name = "rv64",
	.target = objelf_target_rv64,
	.wordsize = 4,
	.alignpow2 = 1,
	.elfclass64 = 1,
	.chunked = 1,
	.insn = rv64_insn,
	.directive = rv64_directive,
	.fixup = rv64_fixup,
	.datareloc = rv64_datareloc,
	.diffreloc = rv64_diffreloc,
	.codepad = rv64_codepad,
	.coderound = 1,
	.begin = rv64_begin,
	.flushed = rv64_flushed,
	.finish = rv64_finish,
	.attrsec = ".riscv.attributes",
	.attrvendor = "riscv",
	.attributes = rv64_attributes,
	.attrstr = rv64_attrstr,
	.dwarfreg = rv64_dwarfreg,
	.cfi_code_align = 1,
	.cfi_data_align = -4,
	.cfi_ra = 1,
	.cfi_sp = 2,
	.cfi_version = 3,
	.line_min_insn = 1,
	.dwarf_linkrelax = 1,
	.gasfrags = 1,
};
