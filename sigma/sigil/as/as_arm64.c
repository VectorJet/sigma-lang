/*
 * sigil built-in assembler: AArch64 (GAS syntax, as written by arm64/emit.c
 * and the portable helper routines).
 */
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include "as.h"

enum {
	R_AARCH64_ABS64 = 257, R_AARCH64_ABS32 = 258, R_AARCH64_ABS16 = 259,
	R_AARCH64_PREL64 = 260, R_AARCH64_PREL32 = 261, R_AARCH64_PREL16 = 262,
	R_AARCH64_ADR_PREL_LO21 = 274, R_AARCH64_ADR_PREL_PG_HI21 = 275,
	R_AARCH64_ADD_ABS_LO12_NC = 277, R_AARCH64_LDST8_ABS_LO12_NC = 278,
	R_AARCH64_CONDBR19 = 280, R_AARCH64_JUMP26 = 282, R_AARCH64_CALL26 = 283,
	R_AARCH64_LDST16_ABS_LO12_NC = 284, R_AARCH64_LDST32_ABS_LO12_NC = 285,
	R_AARCH64_LDST64_ABS_LO12_NC = 286, R_AARCH64_LDST128_ABS_LO12_NC = 299,
	R_AARCH64_ADR_GOT_PAGE = 311, R_AARCH64_LD64_GOT_LO12_NC = 312,
	R_AARCH64_TLSGD_ADR_PAGE21 = 513, R_AARCH64_TLSGD_ADD_LO12_NC = 514,
	R_AARCH64_TLSIE_ADR_GOTTPREL_PAGE21 = 541,
	R_AARCH64_TLSIE_LD64_GOTTPREL_LO12_NC = 542,
	R_AARCH64_TLSLE_ADD_TPREL_HI12 = 549, R_AARCH64_TLSLE_ADD_TPREL_LO12_NC = 551,
};

/* fixup kinds */
enum {
	FK_B26 = 1, FK_BL26, FK_BCOND19, FK_CB19, FK_ADR21, FK_ADRP,
	FK_ADD_LO12, FK_LDST_LO12,  /* size shift in bits 8.. */
	FK_GOT_PAGE, FK_GOT_LO12, FK_TPREL_HI12, FK_TPREL_LO12_NC, FK_LDR19,
	FK_GOTTPREL_PAGE, FK_GOTTPREL_LO12, FK_TLSGD_PAGE, FK_TLSGD_LO12,
};

/* register classes */
enum { K_X = 1, K_W, K_B, K_H, K_S, K_D, K_Q, K_V, K_VE };

typedef struct Reg {
	int k;      /* class */
	int n;      /* number; 31 = sp/zr per context */
	int sp;     /* written as sp/wsp (vs xzr/wzr) */
	int arr;    /* vector arrangement: lane bits << 4 | lanes */
	int esz;    /* element size (bytes) for V / VE */
	int lanes;
	int idx;    /* element index for VE */
} Reg;

static int
parse_reg(const char *s, Reg *r)
{
	char *e;
	long n;

	memset(r, 0, sizeof *r);
	/* the named registers have no digit second, x0..v31 always do */
	if (!isdigit((unsigned char)s[0 + (s[0] != 0)]))
		goto named;
	goto numbered;
named:
	if (!strcasecmp(s, "sp")) { r->k = K_X; r->n = 31; r->sp = 1; return 0; }
	if (!strcasecmp(s, "wsp")) { r->k = K_W; r->n = 31; r->sp = 1; return 0; }
	if (!strcasecmp(s, "xzr")) { r->k = K_X; r->n = 31; return 0; }
	if (!strcasecmp(s, "wzr")) { r->k = K_W; r->n = 31; return 0; }
	if (!strcasecmp(s, "fp")) { r->k = K_X; r->n = 29; return 0; }
	if (!strcasecmp(s, "lr")) { r->k = K_X; r->n = 30; return 0; }
numbered:
	switch (tolower((unsigned char)s[0])) {
	case 'x': r->k = K_X; break;
	case 'w': r->k = K_W; break;
	case 'b': r->k = K_B; break;
	case 'h': r->k = K_H; break;
	case 's': r->k = K_S; break;
	case 'd': r->k = K_D; break;
	case 'q': r->k = K_Q; break;
	case 'v': r->k = K_V; break;
	default: return -1;
	}
	if (!isdigit((unsigned char)s[1]))
		return -1;
	n = strtol(s + 1, &e, 10);
	if (n < 0 || n > 31 || (n == 31 && (r->k == K_X || r->k == K_W)))
		return -1;
	r->n = (int)n;
	if (r->k != K_V)
		return *e ? -1 : 0;
	if (*e != '.')
		return -1;
	e++;
	/* v0.16b / v0.b[3] */
	{
		long lanes = 0;
		char t;
		if (isdigit((unsigned char)*e))
			lanes = strtol(e, &e, 10);
		t = (char)tolower((unsigned char)*e++);
		switch (t) {
		case 'b': r->esz = 1; break;
		case 'h': r->esz = 2; break;
		case 's': r->esz = 4; break;
		case 'd': r->esz = 8; break;
		default: return -1;
		}
		if (*e == '[') {
			r->k = K_VE;
			r->idx = (int)strtol(e + 1, &e, 10);
			if (*e != ']' || e[1])
				return -1;
			return 0;
		}
		if (*e || !lanes)
			return -1;
		r->lanes = (int)lanes;
		if (r->lanes * r->esz != 16 && r->lanes * r->esz != 8)
			return -1;
	}
	return 0;
}

static int
is_gp(Reg *r) { return r->k == K_X || r->k == K_W; }

static int
is_fp(Reg *r) { return r->k >= K_B && r->k <= K_Q; }

/* ── operands ───────────────────────────────────────────────────────── */

enum { OP_REG = 1, OP_IMM, OP_MEM, OP_SYM, OP_SHIFT, OP_COND, OP_SYSREG };
enum { RM_NONE, RM_LO12, RM_TPREL_HI12, RM_TPREL_LO12_NC, RM_GOT, RM_GOT_LO12,
	RM_GOTTPREL, RM_GOTTPREL_LO12, RM_TLSGD, RM_TLSGD_LO12 };

typedef struct Op {
	int kind;
	Reg r;
	AsVal v;        /* immediate or symbol */
	int rmod;       /* :lo12: etc */
	int isconst;
	int64_t imm;
	/* memory */
	Reg base, index;
	int hasindex, shift, mode; /* mode: 0 offset, 1 pre-index, 2 post-index */
	int hasoff;
	/* shift operand */
	int sh_type, sh_amt;  /* 0 lsl 1 lsr 2 asr 3 ror; 4.. extends */
	int cond;
	int isfp;       /* #<float>: fimm holds it (fmov) */
	double fimm;
} Op;

/* the 8-bit fmov immediate of v (+-(16..31)/16 * 2^(-3..4)), or -1 */
int
a64_fpimm8(double v)
{
	uint64_t b;
	unsigned bb, e;

	memcpy(&b, &v, 8);
	if (b & 0xffffffffffffull)
		return -1;
	bb = (b >> 54) & 0xff;
	if (bb != 0 && bb != 0xff)
		return -1;
	e = (b >> 62) & 1;
	if (e == (bb & 1))
		return -1;
	return (int)((b >> 63) << 7 | (bb & 1) << 6 | ((b >> 48) & 0x3f));
}

/* arm64_insn's parse of one statement, kept in AsStmt.aux */
typedef struct Parsed {
	char mn[32];
	int n;
	Op o[6];
	/* the encoding, when no operand names a symbol and it added no
	 * fixup: then it does not depend on the layout (a branch to a local
	 * label is resolved against the pc without one) */
	int nosym;
	int nbytes;  /* -1: not known yet */
	/* built by the backend: symbol operands by name, looked up when the
	 * first layout pass reaches the statement, as parsing its text
	 * would (the symbol table's order follows that) */
	const char *sym[6];
	int unresolved;
	uint8_t bytes[32];
} Parsed;


static const char *conds[] = {"eq","ne","cs","cc","mi","pl","vs","vc","hi",
	"ls","ge","lt","gt","le","al","nv"};

static int
parse_cond(const char *s)
{
	int i;
	if (!strcasecmp(s, "hs")) return 2;
	if (!strcasecmp(s, "lo")) return 3;
	for (i = 0; i < 16; i++)
		if (!strcasecmp(s, conds[i]))
			return i;
	return -1;
}

static int
parse_value(As *a, const char *s, Op *o)
{
	static const struct { const char *p; int m; } mods[] = {
		{":lo12:", RM_LO12}, {":tprel_hi12:", RM_TPREL_HI12},
		{":tprel_lo12_nc:", RM_TPREL_LO12_NC},
		{":gottprel_lo12:", RM_GOTTPREL_LO12}, {":gottprel:", RM_GOTTPREL},
		{":tlsgd_lo12:", RM_TLSGD_LO12}, {":tlsgd:", RM_TLSGD},
		{":got:", RM_GOT},
		{":got_lo12:", RM_GOT_LO12},
	};
	size_t i;

	s = as_skipws(s);
	if (*s == '#')
		s++;
	o->rmod = RM_NONE;
	for (i = 0; i < sizeof mods / sizeof mods[0]; i++)
		if (!strncasecmp(s, mods[i].p, strlen(mods[i].p))) {
			o->rmod = mods[i].m;
			s += strlen(mods[i].p);
			break;
		}
	if (*s == ':')
		return as_err(a, "unsupported relocation operator");
	if (as_expr_all(a, s, &o->v))
		return -1;
	{
		AsVal t = o->v;
		o->isconst = o->rmod == RM_NONE && as_const(a, &t, &o->imm);
	}
	return 0;
}

static int
parse_mem(As *a, char *s, Op *o)
{
	char *f[3], *close;
	int n;

	o->kind = OP_MEM;
	close = strrchr(s, ']');
	if (!close)
		return as_err(a, "bad memory operand");
	if (close[1] == '!') {
		o->mode = 1;
		close[1] = 0;
	}
	*close = 0;
	n = as_split(s + 1, f, 3);
	if (n < 1 || n > 3 || parse_reg(f[0], &o->base) || o->base.k != K_X)
		return as_err(a, "bad base register");
	if (n >= 2) {
		Reg r;
		const char *p = as_skipws(f[1]);
		if (*p != '#' && *p != ':' && !isdigit((unsigned char)*p) && *p != '-'
		&& !parse_reg(p, &r)) {
			o->hasindex = 1;
			o->index = r;
			if (n == 3) {
				char *q = (char *)as_skipws(f[2]);
				if (!strncasecmp(q, "lsl", 3))
					o->shift = 0;
				else if (!strncasecmp(q, "sxtw", 4))
					o->shift = 6;
				else if (!strncasecmp(q, "uxtw", 4))
					o->shift = 2;
				else
					return as_err(a, "bad index extend");
				q = (char *)as_skipws(q + (q[0] == 'l' || q[0] == 'L' ? 3 : 4));
				if (*q == '#')
					q++;
				o->sh_amt = *q ? (int)strtol(q, 0, 0) : 0;
				o->sh_type = 1;
			} else if (r.k == K_W)
				return as_err(a, "W index needs an extend");
		} else {
			Op t;
			memset(&t, 0, sizeof t);
			if (parse_value(a, f[1], &t))
				return -1;
			o->v = t.v;
			o->rmod = t.rmod;
			o->isconst = t.isconst;
			o->imm = t.imm;
			o->hasoff = 1;
		}
	}
	return 0;
}

static int
parse_op(As *a, char *s, Op *o)
{
	memset(o, 0, sizeof *o);
	s = (char *)as_skipws(s);
	if (*s == '[')
		return parse_mem(a, s, o);
	/* #<float> (fmov): a number with a point or an exponent */
	if (*s == '#') {
		const char *q = s + 1;
		char *end;
		if (*q == '-' || *q == '+')
			q++;
		if (isdigit((unsigned char)*q) && q[strspn(q, "0123456789")] == '.') {
			o->fimm = strtod(s + 1, &end);
			if (!*as_skipws(end)) {
				o->kind = OP_IMM;
				o->isfp = 1;
				o->isconst = 1;
				return 0;
			}
		}
	}
	/* an immediate, a number or `.`: none of the names below */
	if (*s == '#' || *s == '-' || *s == '.' || isdigit((unsigned char)*s))
		goto value;
	if (!parse_reg(s, &o->r)) {
		o->kind = OP_REG;
		return 0;
	}
	{
		static const char *sh[] = {"lsl","lsr","asr","ror","uxtb","uxth","uxtw",
			"uxtx","sxtb","sxth","sxtw","sxtx"};
		int i;
		for (i = 0; i < 12; i++) {
			size_t l = strlen(sh[i]);
			if (!strncasecmp(s, sh[i], l) && (!s[l] || s[l] == ' ' || s[l] == '\t' || s[l] == '#')) {
				const char *p = as_skipws(s + l);
				o->kind = OP_SHIFT;
				o->sh_type = i;
				if (*p == '#')
					p++;
				o->sh_amt = *p ? (int)strtol(p, 0, 0) : 0;
				return 0;
			}
		}
	}
	if (s[0] && s[1] && !s[2] && parse_cond(s) >= 0) {
		o->kind = OP_COND;
		o->cond = parse_cond(s);
		return 0;
	}
	if (!strcasecmp(s, "tpidr_el0")) {
		o->kind = OP_SYSREG;
		o->imm = 0xde82; /* op0=3 op1=3 CRn=13 CRm=0 op2=2 */
		return 0;
	}
	if (!strcasecmp(s, "id_aa64isar0_el1")) {
		o->kind = OP_SYSREG;
		o->imm = 0xc030; /* op0=3 op1=0 CRn=0 CRm=6 op2=0 */
		return 0;
	}
	if (!strcasecmp(s, "ctr_el0")) {
		o->kind = OP_SYSREG;
		o->imm = 0xd801; /* op0=3 op1=3 CRn=0 CRm=0 op2=1 */
		return 0;
	}
	if (!strcasecmp(s, "cvau")) {
		o->kind = OP_SYSREG;
		o->imm = 0xd50b7b20u;
		return 0;
	}
	if (!strcasecmp(s, "ivau")) {
		o->kind = OP_SYSREG;
		o->imm = 0xd50b7520u;
		return 0;
	}
	if (!strcasecmp(s, "oshld")) {
		o->kind = OP_IMM;
		o->isconst = 1;
		o->imm = 1;
		return 0;
	}
	if (!strcasecmp(s, "oshst")) {
		o->kind = OP_IMM;
		o->isconst = 1;
		o->imm = 2;
		return 0;
	}
	if (!strcasecmp(s, "osh")) {
		o->kind = OP_IMM;
		o->isconst = 1;
		o->imm = 3;
		return 0;
	}
	if (!strcasecmp(s, "nshld")) {
		o->kind = OP_IMM;
		o->isconst = 1;
		o->imm = 5;
		return 0;
	}
	if (!strcasecmp(s, "nshst")) {
		o->kind = OP_IMM;
		o->isconst = 1;
		o->imm = 6;
		return 0;
	}
	if (!strcasecmp(s, "nsh")) {
		o->kind = OP_IMM;
		o->isconst = 1;
		o->imm = 7;
		return 0;
	}
	if (!strcasecmp(s, "ishld")) {
		o->kind = OP_IMM;
		o->isconst = 1;
		o->imm = 9;
		return 0;
	}
	if (!strcasecmp(s, "ishst")) {
		o->kind = OP_IMM;
		o->isconst = 1;
		o->imm = 10;
		return 0;
	}
	if (!strcasecmp(s, "pldl1keep")) { /* prfm: read soon, keep in every cache */
		o->kind = OP_IMM;
		o->isconst = 1;
		o->imm = 0;
		return 0;
	}
	if (!strcasecmp(s, "ish")) {
		o->kind = OP_IMM;
		o->isconst = 1;
		o->imm = 11;
		return 0;
	}
	if (!strcasecmp(s, "ld")) {
		o->kind = OP_IMM;
		o->isconst = 1;
		o->imm = 13;
		return 0;
	}
	if (!strcasecmp(s, "st")) {
		o->kind = OP_IMM;
		o->isconst = 1;
		o->imm = 14;
		return 0;
	}
	if (!strcasecmp(s, "sy")) {
		o->kind = OP_IMM;
		o->isconst = 1;
		o->imm = 15;
		return 0;
	}
value:
	if (parse_value(a, s, o))
		return -1;
	o->kind = (o->isconst && (*s == '#' || isdigit((unsigned char)*s) || *s == '-'))
		? OP_IMM : OP_SYM;
	if (o->rmod != RM_NONE)
		o->kind = OP_SYM;
	return 0;
}

/* ── encoding helpers ───────────────────────────────────────────────── */

/* AArch64 logical (bitmask) immediate; returns N:immr:imms or -1 */
static int
bitmask(uint64_t imm, int is64)
{
	int size = 64, i;
	uint64_t mask, e;

	if (!is64) {
		imm &= 0xffffffffu;
		imm |= imm << 32;
	}
	if (imm == 0 || imm == ~(uint64_t)0)
		return -1;
	while (size > 2) {
		int h = size / 2;
		uint64_t m = ((uint64_t)1 << h) - 1;
		if ((imm & m) != ((imm >> h) & m))
			break;
		size = h;
	}
	mask = size == 64 ? ~(uint64_t)0 : (((uint64_t)1 << size) - 1);
	e = imm & mask;
	for (i = 0; i < size; i++) {
		uint64_t rot = i ? ((e >> i) | (e << (size - i))) & mask : e;
		if ((rot & (rot + 1)) == 0) {
			int ones = __builtin_popcountll(rot);
			int immr = (size - i) % size;
			int imms = (~(2 * size - 1) & 0x3f) | (ones - 1);
			return (size == 64) << 12 | immr << 6 | imms;
		}
	}
	return -1;
}

static int
sf(Reg *r)
{
	return r->k == K_X;
}

static int
rnum(Reg *r)
{
	return r->n & 31;
}

typedef struct Ctx {
	As *a;
	AsBuf *out;
	AsStmt *st;
} Ctx;

static void
put(Ctx *c, uint32_t w)
{
	as_b32(c->out, w);
}

static int
bad(Ctx *c)
{
	return as_err(c->a, "bad operands");
}

static int
want_regs(Op *o, int n, int want)
{
	int i;
	if (n != want)
		return 0;
	for (i = 0; i < n; i++)
		if (o[i].kind != OP_REG)
			return 0;
	return 1;
}

static int
same_width(Op *o, int n)
{
	int i;
	for (i = 1; i < n; i++)
		if (o[i].r.k != o[0].r.k)
			return 0;
	return 1;
}

/* MOVZ/MOVN/ORR selection for `mov Rd, #imm` (GAS order) */
static int
mov_imm(Ctx *c, Reg *d, uint64_t v)
{
	int is64 = sf(d), hw, bm;
	uint64_t x = is64 ? v : (v & 0xffffffffu);

	for (hw = 0; hw < (is64 ? 4 : 2); hw++)
		if ((x & ~((uint64_t)0xffff << (16 * hw))) == 0) {
			put(c, (uint32_t)is64 << 31 | 0x52800000u | (uint32_t)hw << 21
				| (uint32_t)((x >> (16 * hw)) & 0xffff) << 5 | (uint32_t)rnum(d));
			return 0;
		}
	{
		uint64_t nx = is64 ? ~x : (~x & 0xffffffffu);
		for (hw = 0; hw < (is64 ? 4 : 2); hw++)
			if ((nx & ~((uint64_t)0xffff << (16 * hw))) == 0) {
				put(c, (uint32_t)is64 << 31 | 0x12800000u | (uint32_t)hw << 21
					| (uint32_t)((nx >> (16 * hw)) & 0xffff) << 5 | (uint32_t)rnum(d));
				return 0;
			}
	}
	bm = bitmask(x, is64);
	if (bm >= 0) {
		/* orr Rd, zr, #imm */
		put(c, (uint32_t)is64 << 31 | 0x32000000u | (uint32_t)bm << 10
			| 31u << 5 | (uint32_t)rnum(d));
		return 0;
	}
	return as_err(c->a, "immediate %#llx cannot be moved in one instruction",
		(unsigned long long)v);
}

/* ── load/store ─────────────────────────────────────────────────────── */

/* size/opc/V for a register class & op */
static int
ldst(Ctx *c, const char *mn, Op *o, int n)
{
	As *a = c->a;
	Reg *rt;
	int size, opc, V = 0, load, scale;
	Op *m;
	uint32_t w;

	if (n != 2 && n != 3)
		return bad(c);
	if (o[0].kind != OP_REG || o[1].kind != OP_MEM)
		return bad(c);
	rt = &o[0].r;
	m = &o[1];
	if (n == 3) { /* post-index: [Xn], #imm */
		if (o[2].kind != OP_IMM || m->hasoff || m->hasindex)
			return bad(c);
		m->mode = 2;
		m->imm = o[2].imm;
		m->isconst = 1;
		m->hasoff = 1;
	}
	load = mn[0] == 'l';
	if (!strcmp(mn, "prfm")) {
		/* encoded as a load whose register number is the kind */
		size = 3;
		opc = 2;
	} else if (!strcmp(mn, "ldr") || !strcmp(mn, "str")) {
		switch (rt->k) {
		case K_X: size = 3; opc = load; break;
		case K_W: size = 2; opc = load; break;
		case K_B: size = 0; opc = load; V = 1; break;
		case K_H: size = 1; opc = load; V = 1; break;
		case K_S: size = 2; opc = load; V = 1; break;
		case K_D: size = 3; opc = load; V = 1; break;
		case K_Q: size = 0; opc = load ? 3 : 2; V = 1; break;
		default: return bad(c);
		}
	} else if (!strcmp(mn, "ldrb") || !strcmp(mn, "strb")) {
		if (rt->k != K_W) return bad(c);
		size = 0; opc = load;
	} else if (!strcmp(mn, "ldrh") || !strcmp(mn, "strh")) {
		if (rt->k != K_W) return bad(c);
		size = 1; opc = load;
	} else if (!strcmp(mn, "ldrsb")) {
		size = 0; opc = rt->k == K_W ? 3 : 2;
	} else if (!strcmp(mn, "ldrsh")) {
		size = 1; opc = rt->k == K_W ? 3 : 2;
	} else if (!strcmp(mn, "ldrsw")) {
		if (rt->k != K_X) return bad(c);
		size = 2; opc = 2;
	} else
		return bad(c);
	scale = V && rt->k == K_Q ? 4 : size;
	w = (uint32_t)size << 30 | 7u << 27 | (uint32_t)V << 26 | (uint32_t)opc << 22
		| (uint32_t)rnum(&m->base) << 5 | (uint32_t)rnum(rt);
	if (m->hasindex) {
		int opt;
		int S;
		if (m->index.k == K_X)
			opt = 3; /* lsl / uxtx */
		else
			opt = m->shift == 6 ? 6 : 2;
		if (m->sh_type && m->sh_amt != 0 && m->sh_amt != scale)
			return as_err(a, "bad index shift");
		S = m->sh_type && (m->sh_amt == scale) && (m->sh_amt != 0 || 0);
		if (m->sh_type && m->sh_amt == 0 && scale == 0 && m->index.k == K_X)
			S = 1; /* explicit lsl #0 on a byte access */
		put(c, w | 1u << 21 | (uint32_t)rnum(&m->index) << 16 | (uint32_t)opt << 13
			| (uint32_t)S << 12 | 2u << 10);
		return 0;
	}
	if (m->hasoff && !m->isconst) {
		/* [Xn, #:lo12:sym] / [Xn, :got_lo12:sym] */
		int kind;
		if (m->mode)
			return bad(c);
		if (m->rmod == RM_LO12)
			kind = FK_LDST_LO12 | scale << 8;
		else if (m->rmod == RM_GOT_LO12 || m->rmod == RM_GOTTPREL_LO12) {
			if (rt->k != K_X || !load)
				return bad(c);
			kind = m->rmod == RM_GOT_LO12 ? FK_GOT_LO12 : FK_GOTTPREL_LO12;
		} else
			return as_err(a, "symbolic offset needs :lo12:");
		as_fix(a, c->out, kind, &m->v);
		put(c, w | 1u << 24);
		return 0;
	}
	{
		int64_t off = m->hasoff ? m->imm : 0;
		if (m->mode) {
			if (off < -256 || off > 255)
				return as_err(a, "writeback offset out of range");
			put(c, w | ((uint32_t)off & 0x1ff) << 12 | (m->mode == 1 ? 3u : 1u) << 10);
			return 0;
		}
		if (off >= 0 && (off & ((1 << scale) - 1)) == 0 && (off >> scale) < 4096) {
			put(c, w | 1u << 24 | (uint32_t)(off >> scale) << 10);
			return 0;
		}
		if (off >= -256 && off <= 255) { /* LDUR/STUR */
			put(c, w | ((uint32_t)off & 0x1ff) << 12);
			return 0;
		}
		return as_err(a, "load/store offset %lld out of range", (long long)off);
	}
}

static int
ldstp(Ctx *c, const char *mn, Op *o, int n)
{
	Reg *r1, *r2;
	Op *m;
	int opc, V = 0, scale, load = mn[0] == 'l';
	int64_t off;
	uint32_t w;

	if (n != 3 && n != 4)
		return bad(c);
	if (o[0].kind != OP_REG || o[1].kind != OP_REG || o[2].kind != OP_MEM)
		return bad(c);
	r1 = &o[0].r;
	r2 = &o[1].r;
	m = &o[2];
	if (n == 4) {
		if (o[3].kind != OP_IMM)
			return bad(c);
		m->mode = 2;
		m->imm = o[3].imm;
		m->hasoff = 1;
		m->isconst = 1;
	}
	switch (r1->k) {
	case K_W: opc = 0; scale = 2; break;
	case K_X: opc = 2; scale = 3; break;
	case K_S: opc = 0; scale = 2; V = 1; break;
	case K_D: opc = 1; scale = 3; V = 1; break;
	case K_Q: opc = 2; scale = 4; V = 1; break;
	default: return bad(c);
	}
	off = m->hasoff ? m->imm : 0;
	if (!m->isconst && m->hasoff)
		return bad(c);
	if (off & ((1 << scale) - 1) || (off >> scale) < -64 || (off >> scale) > 63)
		return as_err(c->a, "pair offset out of range");
	w = (uint32_t)opc << 30 | 5u << 27 | (uint32_t)V << 26 | (uint32_t)load << 22
		| ((uint32_t)(off >> scale) & 0x7f) << 15 | (uint32_t)rnum(r2) << 10
		| (uint32_t)rnum(&m->base) << 5 | (uint32_t)rnum(r1);
	w |= (m->mode == 1 ? 3u : m->mode == 2 ? 1u : 2u) << 23;
	put(c, w);
	return 0;
}

/* ── branches ───────────────────────────────────────────────────────── */

static int
branch(Ctx *c, int kind, uint32_t w, Op *t)
{
	if (t->kind != OP_SYM && t->kind != OP_IMM)
		return bad(c);
	if (t->rmod != RM_NONE)
		return bad(c);
	as_fix(c->a, c->out, kind, &t->v);
	put(c, w);
	return 0;
}

/* ── data processing ────────────────────────────────────────────────── */

/* add/sub family: op 0 add, 1 sub; S sets flags */
static int
addsub(Ctx *c, int op, int S, Reg *d, Reg *nreg, Op *src, Op *sh)
{
	As *a = c->a;
	int is64 = sf(d);
	uint32_t base = (uint32_t)is64 << 31 | (uint32_t)op << 30 | (uint32_t)S << 29;

	if (src->kind == OP_IMM || src->kind == OP_SYM) {
		int64_t v;
		int shift = 0;
		if (src->kind == OP_SYM) {
			int kind;
			if (src->rmod == RM_LO12)
				kind = FK_ADD_LO12;
			else if (src->rmod == RM_TPREL_HI12) {
				if (!sh || sh->sh_type != 0 || sh->sh_amt != 12)
					return as_err(a, ":tprel_hi12: needs lsl #12");
				kind = FK_TPREL_HI12;
				shift = 1;
			} else if (src->rmod == RM_TPREL_LO12_NC)
				kind = FK_TPREL_LO12_NC;
			else if (src->rmod == RM_TLSGD_LO12)
				kind = FK_TLSGD_LO12;
			else
				return as_err(a, "symbolic add needs a relocation operator");
			as_fix(a, c->out, kind, &src->v);
			put(c, base | 0x11000000u | (uint32_t)shift << 22
				| (uint32_t)rnum(nreg) << 5 | (uint32_t)rnum(d));
			return 0;
		}
		v = src->imm;
		if (sh) {
			if (sh->sh_type != 0 || (sh->sh_amt != 0 && sh->sh_amt != 12))
				return bad(c);
			shift = sh->sh_amt == 12;
		}
		if (v < 0 && !sh) { /* add #-x == sub #x */
			v = -v;
			op ^= 1;
			base ^= 1u << 30;
		}
		if (!shift && v > 4095 && (v & 0xfff) == 0 && (v >> 12) < 4096) {
			shift = 1;
			v >>= 12;
		}
		if (v < 0 || v > 4095)
			return as_err(a, "add/sub immediate %lld out of range", (long long)v);
		put(c, base | 0x11000000u | (uint32_t)shift << 22 | (uint32_t)v << 10
			| (uint32_t)rnum(nreg) << 5 | (uint32_t)rnum(d));
		return 0;
	}
	if (src->kind != OP_REG || !is_gp(&src->r))
		return bad(c);
	/* extended register form when sp is involved */
	if ((d->sp && !S) || nreg->sp) {
		int opt = is64 ? 3 : 2, amt = 0;
		if (sh) {
			if (sh->sh_type == 0)
				amt = sh->sh_amt;
			else if (sh->sh_type >= 4) {
				opt = sh->sh_type - 4;
				amt = sh->sh_amt;
			} else
				return bad(c);
		}
		put(c, base | 0x0b200000u | (uint32_t)rnum(&src->r) << 16
			| (uint32_t)opt << 13 | (uint32_t)amt << 10
			| (uint32_t)rnum(nreg) << 5 | (uint32_t)rnum(d));
		return 0;
	}
	{
		int type = 0, amt = 0;
		if (sh) {
			if (sh->sh_type > 2)
				return bad(c);
			type = sh->sh_type;
			amt = sh->sh_amt;
		}
		put(c, base | 0x0b000000u | (uint32_t)type << 22 | (uint32_t)rnum(&src->r) << 16
			| (uint32_t)amt << 10 | (uint32_t)rnum(nreg) << 5 | (uint32_t)rnum(d));
		return 0;
	}
}

/* logical: opc 0 and, 1 orr, 2 eor, 3 ands; N inverts (bic/orn/eon) */
static int
logical(Ctx *c, int opc, int N, Reg *d, Reg *nreg, Op *src, Op *sh)
{
	int is64 = sf(d);
	uint32_t base = (uint32_t)is64 << 31 | (uint32_t)opc << 29;

	if (src->kind == OP_IMM) {
		uint64_t v = (uint64_t)src->imm;
		int bm;
		if (N)
			v = ~v;
		bm = bitmask(v, is64);
		if (bm < 0)
			return as_err(c->a, "immediate %#llx is not a bitmask",
				(unsigned long long)src->imm);
		put(c, base | 0x12000000u | (uint32_t)bm << 10 | (uint32_t)rnum(nreg) << 5
			| (uint32_t)rnum(d));
		return 0;
	}
	if (src->kind != OP_REG || !is_gp(&src->r))
		return bad(c);
	{
		int type = 0, amt = 0;
		if (sh) {
			if (sh->sh_type > 3)
				return bad(c);
			type = sh->sh_type;
			amt = sh->sh_amt;
		}
		put(c, base | 0x0a000000u | (uint32_t)type << 22 | (uint32_t)N << 21
			| (uint32_t)rnum(&src->r) << 16 | (uint32_t)amt << 10
			| (uint32_t)rnum(nreg) << 5 | (uint32_t)rnum(d));
		return 0;
	}
}

static void
bfm(Ctx *c, int opc, Reg *d, Reg *nreg, int immr, int imms)
{
	int is64 = sf(d);
	put(c, (uint32_t)is64 << 31 | (uint32_t)opc << 29 | 0x13000000u
		| (uint32_t)is64 << 22 | (uint32_t)immr << 16 | (uint32_t)imms << 10
		| (uint32_t)rnum(nreg) << 5 | (uint32_t)rnum(d));
}

static void
dp2(Ctx *c, Reg *d, Reg *nreg, Reg *m, int opcode)
{
	put(c, (uint32_t)sf(d) << 31 | 0x1ac00000u | (uint32_t)rnum(m) << 16
		| (uint32_t)opcode << 10 | (uint32_t)rnum(nreg) << 5 | (uint32_t)rnum(d));
}

static void
dp3(Ctx *c, Reg *d, Reg *nreg, Reg *m, Reg *ra, int op31, int o0)
{
	put(c, (uint32_t)sf(d) << 31 | 0x1b000000u | (uint32_t)op31 << 21
		| (uint32_t)rnum(m) << 16 | (uint32_t)o0 << 15 | (uint32_t)(ra ? rnum(ra) : 31) << 10
		| (uint32_t)rnum(nreg) << 5 | (uint32_t)rnum(d));
}

/* ── floating point & SIMD ──────────────────────────────────────────── */

static int
ftype(Reg *r)
{
	return r->k == K_S ? 0 : r->k == K_D ? 1 : r->k == K_H ? 3 : -1;
}

static int
fp(Ctx *c, const char *mn, Op *o, int n)
{
	static const struct { const char *n; int op; } f2[] = {
		{"fmul", 0}, {"fdiv", 1}, {"fadd", 2}, {"fsub", 3}, {"fmax", 4},
		{"fmin", 5}, {"fmaxnm", 6}, {"fminnm", 7}, {"fnmul", 8},
	};
	static const struct { const char *n; int op; } f1[] = {
		{"fmov", 0}, {"fabs", 1}, {"fneg", 2}, {"fsqrt", 3},
		{"frintp", 9}, {"frintm", 10}, {"frintz", 11},
	};
	size_t i;
	int t;

	for (i = 0; i < sizeof f2 / sizeof f2[0]; i++)
		if (!strcmp(mn, f2[i].n) && want_regs(o, n, 3) && is_fp(&o[0].r)
		&& same_width(o, 3)) {
			t = ftype(&o[0].r);
			if (t < 0)
				return bad(c);
			put(c, 0x1e200800u | (uint32_t)t << 22 | (uint32_t)rnum(&o[2].r) << 16
				| (uint32_t)f2[i].op << 12 | (uint32_t)rnum(&o[1].r) << 5
				| (uint32_t)rnum(&o[0].r));
			return 1;
		}
	for (i = 0; i < sizeof f1 / sizeof f1[0]; i++)
		if (!strcmp(mn, f1[i].n) && want_regs(o, n, 2) && is_fp(&o[0].r)
		&& is_fp(&o[1].r) && same_width(o, 2)) {
			t = ftype(&o[0].r);
			if (t < 0)
				return bad(c);
			put(c, 0x1e204000u | (uint32_t)t << 22 | (uint32_t)f1[i].op << 15
				| (uint32_t)rnum(&o[1].r) << 5 | (uint32_t)rnum(&o[0].r));
			return 1;
		}
	/* Rd, Rn, Rm, Ra: o1 (bit 21) negates the result, o0 (bit 15) the
	 * product's sign against it */
	if (n == 4 && want_regs(o, n, 4) && is_fp(&o[0].r) && same_width(o, 4)) {
		static const struct { const char *n; uint32_t o; } f3[] = {
			{"fmadd", 0}, {"fmsub", 1u << 15},
			{"fnmadd", 1u << 21}, {"fnmsub", 1u << 21 | 1u << 15},
		};
		t = ftype(&o[0].r);
		for (i = 0; i < sizeof f3 / sizeof f3[0]; i++)
			if (!strcmp(mn, f3[i].n)) {
				if (t < 0)
					return bad(c);
				put(c, 0x1f000000u | (uint32_t)t << 22 | f3[i].o
					| (uint32_t)rnum(&o[2].r) << 16 | (uint32_t)rnum(&o[3].r) << 10
					| (uint32_t)rnum(&o[1].r) << 5 | (uint32_t)rnum(&o[0].r));
				return 1;
			}
	}
	if (!strcmp(mn, "fcsel") && n == 4 && o[3].kind == OP_COND
	&& want_regs(o, 3, 3) && is_fp(&o[0].r) && same_width(o, 3)) {
		t = ftype(&o[0].r);
		if (t < 0)
			return bad(c);
		put(c, 0x1e200c00u | (uint32_t)t << 22 | (uint32_t)rnum(&o[2].r) << 16
			| (uint32_t)o[3].cond << 12 | (uint32_t)rnum(&o[1].r) << 5
			| (uint32_t)rnum(&o[0].r));
		return 1;
	}
	if (!strcmp(mn, "fmov") && n == 2 && o[0].kind == OP_REG && is_fp(&o[0].r)
	&& o[1].kind == OP_IMM && o[1].isfp) {
		int i8 = a64_fpimm8(o[1].fimm);
		t = ftype(&o[0].r);
		if (t < 0 || i8 < 0)
			return as_err(c->a, "fmov: immediate not encodable");
		put(c, 0x1e201000u | (uint32_t)t << 22 | (uint32_t)i8 << 13
			| (uint32_t)rnum(&o[0].r));
		return 1;
	}
	if (!strcmp(mn, "fmov") && want_regs(o, n, 2)) {
		Reg *d = &o[0].r, *s = &o[1].r;
		/* gpr <-> fpr */
		if (is_gp(d) && is_fp(s)) {
			int sfb = d->k == K_X;
			t = ftype(s);
			if (t < 0 || (sfb != (s->k == K_D)))
				return bad(c);
			put(c, (uint32_t)sfb << 31 | 0x1e260000u | (uint32_t)t << 22
				| (uint32_t)rnum(s) << 5 | (uint32_t)rnum(d));
			return 1;
		}
		if (is_fp(d) && is_gp(s)) {
			int sfb = s->k == K_X;
			t = ftype(d);
			if (t < 0 || (sfb != (d->k == K_D)))
				return bad(c);
			put(c, (uint32_t)sfb << 31 | 0x1e270000u | (uint32_t)t << 22
				| (uint32_t)rnum(s) << 5 | (uint32_t)rnum(d));
			return 1;
		}
		return bad(c);
	}
	if (!strcmp(mn, "fcvt") && want_regs(o, n, 2)) {
		int st = ftype(&o[1].r), dt = ftype(&o[0].r);
		if (st < 0 || dt < 0 || st == dt)
			return bad(c);
		put(c, 0x1e224000u | (uint32_t)st << 22 | (uint32_t)dt << 15
			| (uint32_t)rnum(&o[1].r) << 5 | (uint32_t)rnum(&o[0].r));
		return 1;
	}
	if ((!strcmp(mn, "fcmp") || !strcmp(mn, "fcmpe")) && n == 2 && o[0].kind == OP_REG) {
		int e = mn[4] == 'e';
		t = ftype(&o[0].r);
		if (t < 0)
			return bad(c);
		if (o[1].kind == OP_IMM && o[1].imm == 0) {
			put(c, 0x1e202008u | (uint32_t)t << 22 | (uint32_t)rnum(&o[0].r) << 5
				| (uint32_t)e << 4);
			return 1;
		}
		if (o[1].kind != OP_REG || o[1].r.k != o[0].r.k)
			return bad(c);
		put(c, 0x1e202000u | (uint32_t)t << 22 | (uint32_t)rnum(&o[1].r) << 16
			| (uint32_t)rnum(&o[0].r) << 5 | (uint32_t)e << 4);
		return 1;
	}
	{
		static const struct { const char *n; int rmode, opcode, tofp; } cv[] = {
			{"fcvtzs", 3, 0, 0}, {"fcvtzu", 3, 1, 0},
			{"scvtf", 0, 2, 1}, {"ucvtf", 0, 3, 1},
			{"fcvtns", 0, 0, 0}, {"fcvtms", 2, 0, 0},
		};
		for (i = 0; i < sizeof cv / sizeof cv[0]; i++)
			if (!strcmp(mn, cv[i].n) && want_regs(o, n, 2)) {
				Reg *g = cv[i].tofp ? &o[1].r : &o[0].r;
				Reg *f = cv[i].tofp ? &o[0].r : &o[1].r;
				if (!is_gp(g) || !is_fp(f) || (t = ftype(f)) < 0)
					return bad(c);
				put(c, (uint32_t)(g->k == K_X) << 31 | 0x1e200000u | (uint32_t)t << 22
					| (uint32_t)cv[i].rmode << 19 | (uint32_t)cv[i].opcode << 16
					| (uint32_t)rnum(&o[1].r) << 5 | (uint32_t)rnum(&o[0].r));
				return 1;
			}
	}
	return 0;
}

static int
vsize(Reg *r)
{
	return r->esz == 1 ? 0 : r->esz == 2 ? 1 : r->esz == 4 ? 2 : 3;
}

static int
vq(Reg *r)
{
	return r->lanes * r->esz == 16;
}

static int
simd(Ctx *c, const char *mn, Op *o, int n)
{
	/* three-same: U, size-field use, opcode */
	static const struct { const char *n; int U, opc, fsz; int fixsz; } t3[] = {
		{"add", 0, 0x10, 0, -1}, {"sub", 1, 0x10, 0, -1},
		{"mul", 0, 0x13, 0, -1}, {"cmeq", 1, 0x11, 0, -1},
		{"cmgt", 0, 0x06, 0, -1}, {"cmge", 0, 0x07, 0, -1},
		{"cmhi", 1, 0x06, 0, -1}, {"cmhs", 1, 0x07, 0, -1},
		{"sshl", 0, 0x08, 0, -1}, {"ushl", 1, 0x08, 0, -1},
		{"smax", 0, 0x0c, 0, -1}, {"smin", 0, 0x0d, 0, -1},
		{"umax", 1, 0x0c, 0, -1}, {"umin", 1, 0x0d, 0, -1},
		{"and", 0, 0x03, 0, 0}, {"bic", 0, 0x03, 0, 1},
		{"orr", 0, 0x03, 0, 2}, {"orn", 0, 0x03, 0, 3},
		{"eor", 1, 0x03, 0, 0}, {"bsl", 1, 0x03, 0, 1},
		{"bit", 1, 0x03, 0, 2}, {"bif", 1, 0x03, 0, 3},
		/* float: size<1> encodes the opcode high bit, size<0> sz */
		{"fadd", 0, 0x1a, 1, 0}, {"fsub", 0, 0x1a, 1, 2},
		{"fmul", 1, 0x1b, 1, 0}, {"fdiv", 1, 0x1f, 1, 0},
		{"fcmeq", 0, 0x1c, 1, 0}, {"fcmge", 1, 0x1c, 1, 0},
		{"fcmgt", 1, 0x1c, 1, 2}, {"fmax", 0, 0x1e, 1, 0},
		{"fmin", 0, 0x1e, 1, 2}, {"fmla", 0, 0x19, 1, 0},
		{"fmls", 0, 0x19, 1, 2}, {"mla", 0, 0x12, 0, -1},
		{"mls", 1, 0x12, 0, -1},
	};
	static const struct { const char *n; int opc; } perm[] = {
		{"uzp1", 1}, {"trn1", 2}, {"zip1", 3}, {"uzp2", 5}, {"trn2", 6}, {"zip2", 7},
	};
	size_t i;

	if (n >= 2 && o[0].kind == OP_REG && (o[0].r.k == K_V || o[0].r.k == K_VE
	|| (o[1].kind == OP_REG && (o[1].r.k == K_V || o[1].r.k == K_VE)))) {
		Reg *d = &o[0].r;
		if (n == 3 && !strcmp(mn, "fmul") && want_regs(o, 3, 3)
		&& d->k == K_V && d->esz == 8 && o[1].r.k == K_V
		&& o[2].r.k == K_VE && o[2].r.esz == 8 && o[2].r.idx == 0) {
			put(c, (uint32_t)vq(d) << 30 | 0x0fc09000u
				| (uint32_t)rnum(&o[2].r) << 16
				| (uint32_t)rnum(&o[1].r) << 5 | (uint32_t)rnum(d));
			return 1;
		}
		if (n == 3 && want_regs(o, 3, 3) && d->k == K_V && o[1].r.k == K_V
		&& o[2].r.k == K_V) {
			for (i = 0; i < sizeof t3 / sizeof t3[0]; i++)
				if (!strcmp(mn, t3[i].n)) {
					uint32_t size;
					if (t3[i].fsz)
						size = (uint32_t)t3[i].fixsz | (d->esz == 8);
					else if (t3[i].fixsz >= 0)
						size = (uint32_t)t3[i].fixsz;
					else
						size = (uint32_t)vsize(d);
					put(c, (uint32_t)vq(d) << 30 | (uint32_t)t3[i].U << 29
						| 0x0e200400u | size << 22 | (uint32_t)rnum(&o[2].r) << 16
						| (uint32_t)t3[i].opc << 11 | (uint32_t)rnum(&o[1].r) << 5
						| (uint32_t)rnum(d));
					return 1;
				}
			for (i = 0; i < sizeof perm / sizeof perm[0]; i++)
				if (!strcmp(mn, perm[i].n)) {
					put(c, (uint32_t)vq(d) << 30 | 0x0e000800u | (uint32_t)vsize(d) << 22
						| (uint32_t)rnum(&o[2].r) << 16 | (uint32_t)perm[i].opc << 12
						| (uint32_t)rnum(&o[1].r) << 5 | (uint32_t)rnum(d));
					return 1;
				}
			return 0;
		}
		if (n == 2 && want_regs(o, 2, 2)) {
			Reg *s = &o[1].r;
			if ((!strcmp(mn, "mov") || !strcmp(mn, "orr")) && d->k == K_V && s->k == K_V) {
				put(c, (uint32_t)vq(d) << 30 | 0x0ea01c00u | (uint32_t)rnum(s) << 16
					| (uint32_t)rnum(s) << 5 | (uint32_t)rnum(d));
				return 1;
			}
			if ((!strcmp(mn, "mvn") || !strcmp(mn, "not")) && d->k == K_V && s->k == K_V) {
				put(c, (uint32_t)vq(d) << 30 | 0x2e205800u | (uint32_t)rnum(s) << 5
					| (uint32_t)rnum(d));
				return 1;
			}
			if (!strcmp(mn, "faddp") && d->k == K_D && s->k == K_V && s->esz == 8) {
				put(c, 0x7e70d800u | (uint32_t)rnum(s) << 5 | (uint32_t)rnum(d));
				return 1;
			}
			if (!strcmp(mn, "cnt") && d->k == K_V && s->k == K_V) {
				put(c, (uint32_t)vq(d) << 30 | 0x0e205800u
					| (uint32_t)rnum(s) << 5 | (uint32_t)rnum(d));
				return 1;
			}
			if (!strcmp(mn, "neg") && d->k == K_V && s->k == K_V) {
				put(c, (uint32_t)vq(d) << 30 | 0x2e20b800u | (uint32_t)vsize(d) << 22
					| (uint32_t)rnum(s) << 5 | (uint32_t)rnum(d));
				return 1;
			}
			if ((!strcmp(mn, "umaxv") || !strcmp(mn, "uminv") || !strcmp(mn, "smaxv")
			|| !strcmp(mn, "sminv") || !strcmp(mn, "addv")) && s->k == K_V && is_fp(d)) {
				int U = mn[0] == 'u', opc = mn[1] == 'd' ? 0x1b : mn[2] == 'a' ? 0x0a : 0x1a;
				put(c, (uint32_t)vq(s) << 30 | (uint32_t)U << 29 | 0x0e300800u
					| (uint32_t)vsize(s) << 22 | (uint32_t)opc << 12
					| (uint32_t)rnum(s) << 5 | (uint32_t)rnum(d));
				return 1;
			}
			/* dup Vd.T, Vn.T[i] / dup Vd.T, Rn / dup scalar, Vn.T[i] */
			if (!strcmp(mn, "dup") || ((!strcmp(mn, "mov")) && is_fp(d) && s->k == K_VE)) {
				int imm5;
				if (s->k == K_VE) {
					imm5 = (1 << vsize(s)) | (s->idx << (vsize(s) + 1));
					if (d->k == K_V)
						put(c, (uint32_t)vq(d) << 30 | 0x0e000400u | (uint32_t)imm5 << 16
							| (uint32_t)rnum(s) << 5 | (uint32_t)rnum(d));
					else
						put(c, 0x5e000400u | (uint32_t)imm5 << 16
							| (uint32_t)rnum(s) << 5 | (uint32_t)rnum(d));
					return 1;
				}
				if (d->k == K_V && is_gp(s)) {
					imm5 = 1 << vsize(d);
					put(c, (uint32_t)vq(d) << 30 | 0x0e000c00u | (uint32_t)imm5 << 16
						| (uint32_t)rnum(s) << 5 | (uint32_t)rnum(d));
					return 1;
				}
				return bad(c);
			}
			if ((!strcmp(mn, "umov") || !strcmp(mn, "smov")
			|| (!strcmp(mn, "mov") && is_gp(d))) && s->k == K_VE) {
				int imm5 = (1 << vsize(s)) | (s->idx << (vsize(s) + 1));
				int Q = d->k == K_X;
				put(c, (uint32_t)Q << 30 | 0x0e003c00u | (mn[0] == 's' ? 0x800u : 0)
					| (uint32_t)imm5 << 16 | (uint32_t)rnum(s) << 5 | (uint32_t)rnum(d));
				return 1;
			}
			if ((!strcmp(mn, "mov") || !strcmp(mn, "ins")) && d->k == K_VE) {
				int imm5 = (1 << vsize(d)) | (d->idx << (vsize(d) + 1));
				if (is_gp(s)) {
					put(c, 0x4e001c00u | (uint32_t)imm5 << 16
						| (uint32_t)rnum(s) << 5 | (uint32_t)rnum(d));
					return 1;
				}
				if (s->k == K_VE) {
					int imm4 = s->idx << vsize(s);
					put(c, 0x6e000400u | (uint32_t)imm5 << 16 | (uint32_t)imm4 << 11
						| (uint32_t)rnum(s) << 5 | (uint32_t)rnum(d));
					return 1;
				}
			}
			return 0;
		}
	}
	return 0;
}

/* ── instruction dispatch ───────────────────────────────────────────── */

static int
cond_branch_name(const char *mn)
{
	/* b.eq, beq, b.hs, bhs ... */
	if (mn[0] != 'b')
		return -1;
	if (mn[1] == '.')
		return parse_cond(mn + 2);
	if (strlen(mn) == 3)
		return parse_cond(mn + 1);
	return -1;
}

/*
 * Mnemonic dispatch.  Each encoder gets the entry's arg (the bits that
 * tell its variants apart) and returns 0 when it emitted the instruction,
 * -1 on an error it reported, or NOMATCH when the operands do not fit its
 * forms: then the SIMD and FP encoders, and after them the integer forms,
 * get their turn.  Early entries run before SIMD/FP; GP entries run after
 * them and only with a general-purpose first operand, so the vector forms
 * of mov/and/orr ... win.
 */
enum { NOMATCH = 1 };

typedef int EncFn(Ctx *, const char *, uint32_t, Op *, int);

static int
enc_put0(Ctx *c, const char *mn, uint32_t w, Op *o, int n)
{
	(void)mn; (void)o;
	if (n != 0)
		return NOMATCH;
	put(c, w);
	return 0;
}

static int
enc_ret(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	(void)mn; (void)arg;
	if (n == 0) {
		put(c, 0xd65f03c0u);
		return 0;
	}
	if (n != 1 || o[0].kind != OP_REG)
		return NOMATCH;
	put(c, 0xd65f0000u | (uint32_t)rnum(&o[0].r) << 5);
	return 0;
}

/* b / bl: arg is the opcode; the fixup kind follows from it */
static int
enc_b(Ctx *c, const char *mn, uint32_t w, Op *o, int n)
{
	(void)mn;
	if (n != 1)
		return NOMATCH;
	return branch(c, w == 0x94000000u ? FK_BL26 : FK_B26, w, &o[0]);
}

/* cbz / cbnz: arg is the nonzero bit */
static int
enc_cb(Ctx *c, const char *mn, uint32_t nz, Op *o, int n)
{
	(void)mn;
	if (n != 2 || o[0].kind != OP_REG)
		return NOMATCH;
	if (!is_gp(&o[0].r))
		return bad(c);
	return branch(c, FK_CB19, (uint32_t)sf(&o[0].r) << 31 | 0x34000000u
		| nz << 24 | (uint32_t)rnum(&o[0].r), &o[1]);
}

/* br / blr Xn */
static int
enc_br(Ctx *c, const char *mn, uint32_t w, Op *o, int n)
{
	(void)mn;
	if (n != 1 || o[0].kind != OP_REG)
		return NOMATCH;
	put(c, w | (uint32_t)rnum(&o[0].r) << 5);
	return 0;
}

/* svc / brk #imm16 */
static int
enc_imm16(Ctx *c, const char *mn, uint32_t w, Op *o, int n)
{
	(void)mn;
	if (n != 1 || o[0].kind != OP_IMM)
		return NOMATCH;
	put(c, w | (uint32_t)(o[0].imm & 0xffff) << 5);
	return 0;
}

static int
enc_hint(Ctx *c, const char *mn, uint32_t w, Op *o, int n)
{
	(void)mn;
	if (n != 1 || o[0].kind != OP_IMM)
		return NOMATCH;
	put(c, w | (uint32_t)(o[0].imm & 0x7f) << 5);
	return 0;
}

/* dmb / dsb #option */
static int
enc_barrier(Ctx *c, const char *mn, uint32_t w, Op *o, int n)
{
	(void)mn;
	if (n != 1 || o[0].kind != OP_IMM)
		return NOMATCH;
	put(c, w | (uint32_t)(o[0].imm & 15) << 8);
	return 0;
}

/* dc / ic <op>, Xt: arg is the one operation each accepts */
static int
enc_cache(Ctx *c, const char *mn, uint32_t op, Op *o, int n)
{
	(void)mn;
	if (n != 2 || o[0].kind != OP_SYSREG || o[1].kind != OP_REG
	|| o[1].r.k != K_X || o[1].r.sp)
		return NOMATCH;
	if ((uint32_t)o[0].imm != op)
		return bad(c);
	put(c, op | (uint32_t)rnum(&o[1].r));
	return 0;
}

/* acquire/release single-register ldar / stlr: arg is the W form */
static int
enc_ldar(Ctx *c, const char *mn, uint32_t w, Op *o, int n)
{
	(void)mn;
	if (n != 2 || o[0].kind != OP_REG
	|| o[1].kind != OP_MEM || o[1].hasoff || o[1].hasindex)
		return NOMATCH;
	if (o[0].r.k == K_X)
		w |= 1u << 30;
	else if (o[0].r.k != K_W)
		return bad(c);
	put(c, w | (uint32_t)rnum(&o[1].base) << 5 | (uint32_t)rnum(&o[0].r));
	return 0;
}

/* clz / rbit: arg is the opcode bit telling them apart */
static int
enc_clz(Ctx *c, const char *mn, uint32_t op, Op *o, int n)
{
	(void)mn;
	if (n != 2 || o[0].kind != OP_REG || o[1].kind != OP_REG
	|| o[0].r.k != o[1].r.k || (o[0].r.k != K_W && o[0].r.k != K_X))
		return NOMATCH;
	put(c, (o[0].r.k == K_X ? 0xdac00000u : 0x5ac00000u) | op
		| (uint32_t)rnum(&o[1].r) << 5 | (uint32_t)rnum(&o[0].r));
	return 0;
}

static int
enc_mrs(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	(void)mn; (void)arg;
	if (n != 2 || o[0].kind != OP_REG || o[1].kind != OP_SYSREG)
		return NOMATCH;
	put(c, 0xd5300000u | (uint32_t)(o[1].imm & 0xffff) << 5 | (uint32_t)rnum(&o[0].r));
	return 0;
}

static int
enc_msr(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	(void)mn; (void)arg;
	if (n != 2 || o[0].kind != OP_SYSREG
	|| o[1].kind != OP_REG || o[1].r.k != K_X || o[1].r.sp)
		return NOMATCH;
	put(c, 0xd5100000u | (uint32_t)(o[0].imm & 0xffff) << 5 | (uint32_t)rnum(&o[1].r));
	return 0;
}

static int
enc_adrp(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	(void)mn; (void)arg;
	if (n != 2 || o[0].kind != OP_REG || o[1].kind != OP_SYM)
		return NOMATCH;
	as_fix(c->a, c->out, o[1].rmod == RM_GOT ? FK_GOT_PAGE
		: o[1].rmod == RM_GOTTPREL ? FK_GOTTPREL_PAGE
		: o[1].rmod == RM_TLSGD ? FK_TLSGD_PAGE : FK_ADRP, &o[1].v);
	if (o[1].rmod != RM_NONE && o[1].rmod != RM_GOT
	&& o[1].rmod != RM_GOTTPREL && o[1].rmod != RM_TLSGD)
		return bad(c);
	put(c, 0x90000000u | (uint32_t)rnum(&o[0].r));
	return 0;
}

static int
enc_adr(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	(void)mn; (void)arg;
	if (n != 2 || o[0].kind != OP_REG || o[1].kind != OP_SYM)
		return NOMATCH;
	as_fix(c->a, c->out, FK_ADR21, &o[1].v);
	put(c, 0x10000000u | (uint32_t)rnum(&o[0].r));
	return 0;
}

/* LSE (ARMv8.1): cas[a][l] Rs, Rt, [Xn]; swp / ldadd / ldclr / ldeor /
 * ldset [a][l] Rs, Rt, [Xn]; w or x registers.  arg: the base opcode
 * with the acquire/release bits already in place */
#define LSE_A   (1u << 23)
#define LSE_L   (1u << 22)
#define CAS_A   (1u << 22)
#define CAS_L   (1u << 15)
static int
enc_lse(Ctx *c, const char *mn, uint32_t w, Op *o, int n)
{
	(void)mn;
	if (n != 3 || o[0].kind != OP_REG || o[1].kind != OP_REG
	|| o[2].kind != OP_MEM || o[2].hasoff || o[2].hasindex
	|| o[0].r.k != o[1].r.k
	|| (o[0].r.k != K_W && o[0].r.k != K_X))
		return bad(c);
	if (o[0].r.k == K_X)
		w |= 1u << 30;
	put(c, w | (uint32_t)rnum(&o[0].r) << 16
		| (uint32_t)rnum(&o[2].base) << 5 | (uint32_t)rnum(&o[1].r));
	return 0;
}

/* ldxr / ldaxr: arg is the acquire bit */
static int
enc_ldxr(Ctx *c, const char *mn, uint32_t acq, Op *o, int n)
{
	(void)mn;
	if (n != 2 || o[0].kind != OP_REG
	|| o[1].kind != OP_MEM || o[1].hasoff || o[1].hasindex)
		return NOMATCH;
	put(c, (uint32_t)(o[0].r.k == K_X ? 3 : 2) << 30 | 0x085f7c00u | acq
		| (uint32_t)rnum(&o[1].base) << 5 | (uint32_t)rnum(&o[0].r));
	return 0;
}

/* stxr / stlxr: arg is the release bit */
static int
enc_stxr(Ctx *c, const char *mn, uint32_t rel, Op *o, int n)
{
	(void)mn;
	if (n != 3 || o[0].kind != OP_REG
	|| o[1].kind != OP_REG || o[2].kind != OP_MEM || o[2].hasoff)
		return NOMATCH;
	put(c, (uint32_t)(o[1].r.k == K_X ? 3 : 2) << 30 | 0x08007c00u | rel
		| (uint32_t)rnum(&o[0].r) << 16 | (uint32_t)rnum(&o[2].base) << 5
		| (uint32_t)rnum(&o[1].r));
	return 0;
}

/* ldr / str and the sized forms; `ldr Rt, label` is the literal load */
static int
enc_ldst(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	(void)arg;
	if (n == 2 && o[1].kind == OP_SYM && !strcmp(mn, "ldr")) {
		int opc = o[0].r.k == K_W ? 0 : o[0].r.k == K_X ? 1
			: o[0].r.k == K_S ? 0 : o[0].r.k == K_D ? 1 : o[0].r.k == K_Q ? 2 : -1;
		if (opc < 0)
			return bad(c);
		as_fix(c->a, c->out, FK_LDR19, &o[1].v);
		put(c, (uint32_t)opc << 30 | 0x18000000u | (is_fp(&o[0].r) ? 1u << 26 : 0)
			| (uint32_t)rnum(&o[0].r));
		return 0;
	}
	return ldst(c, mn, o, n);
}

/* prfm pldl1keep, [mem]; the compiler's own emitter leaves the kind out */
static int
enc_prfm(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	Op p[2];

	(void)arg;
	if (n < 1 || n > 2 || o[n - 1].kind != OP_MEM || o[n - 1].mode
	|| (n == 2 && (o[0].kind != OP_IMM || o[0].imm != 0)))
		return bad(c);
	memset(p, 0, sizeof p);
	p[0].kind = OP_REG;
	p[0].r.k = K_X;
	p[1] = o[n - 1];
	return ldst(c, mn, p, 2);
}

static int
enc_ldstp(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	(void)arg;
	return ldstp(c, mn, o, n);
}

/* The GP encoders below run with o[0] a general-purpose register. */

static int
enc_mov(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	Reg *d = &o[0].r;

	(void)mn; (void)arg;
	if (n != 2)
		return NOMATCH;
	if (o[1].kind == OP_IMM)
		return mov_imm(c, d, (uint64_t)o[1].imm);
	if (o[1].kind != OP_REG || !is_gp(&o[1].r) || o[1].r.k != d->k)
		return bad(c);
	if (d->sp || o[1].r.sp) { /* add Rd, Rn, #0 */
		put(c, (uint32_t)sf(d) << 31 | 0x11000000u
			| (uint32_t)rnum(&o[1].r) << 5 | (uint32_t)rnum(d));
		return 0;
	}
	put(c, (uint32_t)sf(d) << 31 | 0x2a0003e0u | (uint32_t)rnum(&o[1].r) << 16
		| (uint32_t)rnum(d));
	return 0;
}

/* movn / movz / movk: arg is opc */
static int
enc_movw(Ctx *c, const char *mn, uint32_t opc, Op *o, int n)
{
	Reg *d = &o[0].r;
	int hw = 0;

	(void)mn;
	if ((n != 2 && n != 3) || o[1].kind != OP_IMM)
		return NOMATCH;
	if (n == 3) {
		if (o[2].kind != OP_SHIFT || o[2].sh_type != 0 || o[2].sh_amt % 16)
			return bad(c);
		hw = o[2].sh_amt / 16;
	}
	put(c, (uint32_t)sf(d) << 31 | opc << 29 | 0x12800000u | (uint32_t)hw << 21
		| (uint32_t)(o[1].imm & 0xffff) << 5 | (uint32_t)rnum(d));
	return 0;
}

/* ubfx / sbfx: arg is the UBFM/SBFM opc */
static int
enc_bfx(Ctx *c, const char *mn, uint32_t opc, Op *o, int n)
{
	Reg *d = &o[0].r;
	int width, lsb, bits;

	(void)mn;
	if (n != 4 || o[1].kind != OP_REG || o[2].kind != OP_IMM || o[3].kind != OP_IMM)
		return NOMATCH;
	width = sf(d) ? 64 : 32;
	lsb = (int)o[2].imm;
	bits = (int)o[3].imm;
	if (o[1].r.k != d->k || lsb < 0 || bits <= 0
	|| lsb >= width || bits > width - lsb)
		return bad(c);
	/* UBFM/SBFM aliases: immr=lsb, imms=lsb+width-1. */
	bfm(c, (int)opc, d, &o[1].r, lsb, lsb + bits - 1);
	return 0;
}

/* add / sub / adds / subs: arg bit 0 = sub, bit 1 = set flags */
static int
enc_addsub(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	(void)mn;
	if ((n != 3 && n != 4) || o[1].kind != OP_REG)
		return NOMATCH;
	if (n == 4 && o[3].kind != OP_SHIFT)
		return bad(c);
	return addsub(c, arg & 1, arg >> 1 & 1, &o[0].r, &o[1].r, &o[2],
		n == 4 ? &o[3] : 0);
}

/* cmp / cmn: arg = sub */
static int
enc_cmp(Ctx *c, const char *mn, uint32_t sub, Op *o, int n)
{
	Reg zr = o[0].r;

	(void)mn;
	if (n != 2 && n != 3)
		return NOMATCH;
	zr.n = 31;
	zr.sp = 0;
	return addsub(c, (int)sub, 1, &zr, &o[0].r, &o[1],
		n == 3 && o[2].kind == OP_SHIFT ? &o[2] : 0);
}

static int
enc_neg(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	Reg zr = o[0].r;

	(void)mn; (void)arg;
	if ((n != 2 && n != 3) || o[1].kind != OP_REG)
		return NOMATCH;
	zr.n = 31;
	zr.sp = 0;
	return addsub(c, 1, 0, &o[0].r, &zr, &o[1], n == 3 ? &o[2] : 0);
}

/* and / orr / eor / ands and the inverted bic / orn / eon / bics:
 * arg bits 0-1 = opc, bit 2 = N */
static int
enc_logical(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	(void)mn;
	if ((n != 3 && n != 4) || o[1].kind != OP_REG)
		return NOMATCH;
	return logical(c, arg & 3, arg >> 2, &o[0].r, &o[1].r, &o[2],
		n == 4 && o[3].kind == OP_SHIFT ? &o[3] : 0);
}

static int
enc_tst(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	Reg zr = o[0].r;

	(void)mn; (void)arg;
	if (n != 2)
		return NOMATCH;
	zr.n = 31;
	return logical(c, 3, 0, &zr, &o[0].r, &o[1], 0);
}

static int
enc_mvn(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	Reg zr = o[0].r;

	(void)mn; (void)arg;
	if (n != 2 && n != 3)
		return NOMATCH;
	zr.n = 31;
	return logical(c, 1, 1, &o[0].r, &zr, &o[1], n == 3 ? &o[2] : 0);
}

/* lsl / lsr / asr / ror: arg is the DP2 shift opcode (8..11) */
static int
enc_shift(Ctx *c, const char *mn, uint32_t op2, Op *o, int n)
{
	Reg *d = &o[0].r;
	int w, k;

	(void)mn;
	if (n != 3 || o[1].kind != OP_REG)
		return NOMATCH;
	if (o[2].kind == OP_REG) {
		dp2(c, d, &o[1].r, &o[2].r, (int)op2);
		return 0;
	}
	w = sf(d) ? 64 : 32;
	if (o[2].kind != OP_IMM || o[2].imm < 0 || o[2].imm >= w)
		return bad(c);
	k = (int)o[2].imm;
	switch (op2) {
	case 8: /* lsl */
		bfm(c, 2, d, &o[1].r, (w - k) % w, w - 1 - k);
		break;
	case 9: /* lsr */
		bfm(c, 2, d, &o[1].r, k, w - 1);
		break;
	case 10: /* asr */
		bfm(c, 0, d, &o[1].r, k, w - 1);
		break;
	default: /* ror = extr */
		put(c, (uint32_t)sf(d) << 31 | 0x13800000u | (uint32_t)sf(d) << 22
			| (uint32_t)rnum(&o[1].r) << 16 | (uint32_t)k << 10
			| (uint32_t)rnum(&o[1].r) << 5 | (uint32_t)rnum(d));
	}
	return 0;
}

/* sxt* / uxt*: arg bits 0-1 = bfm opc, the rest = imms */
static int
enc_ext(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	int opc = arg & 3;

	(void)mn;
	if (n != 2 || o[1].kind != OP_REG)
		return NOMATCH;
	if (opc == 2 && o[0].r.k != K_W)
		return bad(c);
	bfm(c, opc, &o[0].r, &o[1].r, 0, (int)(arg >> 2));
	return 0;
}

/* mul / mneg / smulh / umulh / smull: arg = op31 << 1 | o0 */
static int
enc_mul(Ctx *c, const char *mn, uint32_t arg, Op *o, int n)
{
	(void)mn;
	if (!want_regs(o, n, 3))
		return NOMATCH;
	dp3(c, &o[0].r, &o[1].r, &o[2].r, 0, (int)(arg >> 1), (int)(arg & 1));
	return 0;
}

/* madd / msub: arg = o0 */
static int
enc_madd(Ctx *c, const char *mn, uint32_t o0, Op *o, int n)
{
	(void)mn;
	if (!want_regs(o, n, 4))
		return NOMATCH;
	dp3(c, &o[0].r, &o[1].r, &o[2].r, &o[3].r, 0, (int)o0);
	return 0;
}

/* sdiv / udiv: arg is the DP2 opcode */
static int
enc_div(Ctx *c, const char *mn, uint32_t op2, Op *o, int n)
{
	(void)mn;
	if (!want_regs(o, n, 3))
		return NOMATCH;
	dp2(c, &o[0].r, &o[1].r, &o[2].r, (int)op2);
	return 0;
}

/* cset / csetm Rd, cond = csinc / csinv Rd, zr, zr, invert(cond) */
static int
enc_cset(Ctx *c, const char *mn, uint32_t w, Op *o, int n)
{
	(void)mn;
	if (n != 2 || o[1].kind != OP_COND)
		return NOMATCH;
	put(c, (uint32_t)sf(&o[0].r) << 31 | w
		| (uint32_t)(o[1].cond ^ 1) << 12 | (uint32_t)rnum(&o[0].r));
	return 0;
}

/* csel / csinc / csinv / csneg */
static int
enc_csel(Ctx *c, const char *mn, uint32_t w, Op *o, int n)
{
	(void)mn;
	if (n != 4 || o[3].kind != OP_COND)
		return NOMATCH;
	put(c, (uint32_t)sf(&o[0].r) << 31 | w | (uint32_t)rnum(&o[2].r) << 16
		| (uint32_t)o[3].cond << 12 | (uint32_t)rnum(&o[1].r) << 5
		| (uint32_t)rnum(&o[0].r));
	return 0;
}

typedef struct Enc {
	const char *mn;
	EncFn *fn;
	uint32_t arg;
	int gp;  /* after SIMD/FP, with a general-purpose first operand */
} Enc;

#define E(m, f, a)  {m, f, a, 0}
#define G(m, f, a)  {m, f, a, 1}
#define LSE(m, w) \
	E(m, enc_lse, w), E(m "a", enc_lse, (w) | LSE_A), \
	E(m "al", enc_lse, (w) | LSE_A | LSE_L), E(m "l", enc_lse, (w) | LSE_L)

/* sorted by mnemonic (strcmp order): enc() searches it with bsearch */
static const Enc enctab[] = {
	G("add",   enc_addsub, 0),
	G("adds",  enc_addsub, 2),
	E("adr",   enc_adr, 0),
	E("adrp",  enc_adrp, 0),
	G("and",   enc_logical, 0),
	G("ands",  enc_logical, 3),
	G("asr",   enc_shift, 10),
	E("b",     enc_b, 0x14000000u),
	G("bic",   enc_logical, 4 | 0),
	G("bics",  enc_logical, 4 | 3),
	E("bl",    enc_b, 0x94000000u),
	E("blr",   enc_br, 0xd63f0000u),
	E("br",    enc_br, 0xd61f0000u),
	E("brk",   enc_imm16, 0xd4200000u),
	E("cas",   enc_lse, 0x88a07c00u),
	E("casa",  enc_lse, 0x88a07c00u | CAS_A),
	E("casal", enc_lse, 0x88a07c00u | CAS_A | CAS_L),
	E("casl",  enc_lse, 0x88a07c00u | CAS_L),
	E("cbnz",  enc_cb, 1),
	E("cbz",   enc_cb, 0),
	E("clrex", enc_put0, 0xd5033f5fu),
	E("clz",   enc_clz, 1u << 12),
	G("cmn",   enc_cmp, 0),
	G("cmp",   enc_cmp, 1),
	G("csel",  enc_csel, 0x1a800000u),
	G("cset",  enc_cset, 0x1a9f07e0u),
	G("csetm", enc_cset, 0x5a9f03e0u),
	G("csinc", enc_csel, 0x1a800400u),
	G("csinv", enc_csel, 0x5a800000u),
	G("csneg", enc_csel, 0x5a800400u),
	E("dc",    enc_cache, 0xd50b7b20u),
	E("dmb",   enc_barrier, 0xd50330bfu),
	E("dsb",   enc_barrier, 0xd503309fu),
	G("eon",   enc_logical, 4 | 2),
	G("eor",   enc_logical, 2),
	E("hint",  enc_hint, 0xd503201fu),
	E("ic",    enc_cache, 0xd50b7520u),
	E("isb",   enc_put0, 0xd5033fdfu),
	LSE("ldadd", 0xb8200000u),
	E("ldar",  enc_ldar, 0x88dffc00u),
	E("ldaxr", enc_ldxr, 1u << 15),
	LSE("ldclr", 0xb8201000u),
	LSE("ldeor", 0xb8202000u),
	E("ldp",   enc_ldstp, 0),
	E("ldr",   enc_ldst, 0),
	E("ldrb",  enc_ldst, 0),
	E("ldrh",  enc_ldst, 0),
	E("ldrsb", enc_ldst, 0),
	E("ldrsh", enc_ldst, 0),
	E("ldrsw", enc_ldst, 0),
	LSE("ldset", 0xb8203000u),
	E("ldxr",  enc_ldxr, 0),
	G("lsl",   enc_shift, 8),
	G("lsr",   enc_shift, 9),
	G("madd",  enc_madd, 0),
	G("mneg",  enc_mul, 0 << 1 | 1),
	G("mov",   enc_mov, 0),
	G("movk",  enc_movw, 3),
	G("movn",  enc_movw, 0),
	G("movz",  enc_movw, 2),
	E("mrs",   enc_mrs, 0),
	E("msr",   enc_msr, 0),
	G("msub",  enc_madd, 1),
	G("mul",   enc_mul, 0 << 1 | 0),
	G("mvn",   enc_mvn, 0),
	G("neg",   enc_neg, 0),
	E("nop",   enc_put0, 0xd503201fu),
	G("orn",   enc_logical, 4 | 1),
	G("orr",   enc_logical, 1),
	E("prfm",  enc_prfm, 0),
	E("rbit",  enc_clz, 0),
	E("ret",   enc_ret, 0),
	G("ror",   enc_shift, 11),
	G("sbfx",  enc_bfx, 0),
	G("sdiv",  enc_div, 3),
	E("sev",   enc_put0, 0xd503209fu),
	E("sevl",  enc_put0, 0xd50320bfu),
	G("smulh", enc_mul, 2 << 1 | 0),
	G("smull", enc_mul, 1 << 1 | 0),
	E("stlr",  enc_ldar, 0x889ffc00u),
	E("stlxr", enc_stxr, 1u << 15),
	E("stp",   enc_ldstp, 0),
	E("str",   enc_ldst, 0),
	E("strb",  enc_ldst, 0),
	E("strh",  enc_ldst, 0),
	E("stxr",  enc_stxr, 0),
	G("sub",   enc_addsub, 1),
	G("subs",  enc_addsub, 3),
	E("svc",   enc_imm16, 0xd4000001u),
	LSE("swp", 0xb8208000u),
	G("sxtb",  enc_ext, 7 << 2 | 0),
	G("sxth",  enc_ext, 15 << 2 | 0),
	G("sxtw",  enc_ext, 31 << 2 | 0),
	G("tst",   enc_tst, 0),
	G("ubfx",  enc_bfx, 2),
	G("udiv",  enc_div, 2),
	G("umulh", enc_mul, 6 << 1 | 0),
	G("uxtb",  enc_ext, 7 << 2 | 2),
	G("uxth",  enc_ext, 15 << 2 | 2),
	E("wfe",   enc_put0, 0xd503205fu),
	E("wfi",   enc_put0, 0xd503207fu),
	E("yield", enc_put0, 0xd503203fu),
};

#undef E
#undef G
#undef LSE

static int
enc_cmp_mn(const void *k, const void *e)
{
	return strcmp(k, ((const Enc *)e)->mn);
}

static int
enc(Ctx *c, const char *mn, Op *o, int n)
{
	const Enc *e;
	int k;

#ifndef NDEBUG
	{
		static int checked;
		size_t i;
		if (!checked++)
			for (i = 1; i < sizeof enctab / sizeof enctab[0]; i++)
				if (strcmp(enctab[i - 1].mn, enctab[i].mn) >= 0) {
					fprintf(stderr, "as_arm64: enctab not sorted at %s\n", enctab[i].mn);
					abort();
				}
	}
#endif
	e = bsearch(mn, enctab, sizeof enctab / sizeof enctab[0], sizeof enctab[0], enc_cmp_mn);
	if (e && !e->gp && (k = e->fn(c, mn, e->arg, o, n)) != NOMATCH)
		return k;
	/* b.eq, beq, b.hs, bhs ... */
	if ((k = cond_branch_name(mn)) >= 0 && n == 1)
		return branch(c, FK_BCOND19, 0x54000000u | (uint32_t)k, &o[0]);
	/* SIMD before scalar aliases (mov/and/orr ... on vectors) */
	if ((k = simd(c, mn, o, n)))
		return k < 0 ? -1 : 0;
	if ((k = fp(c, mn, o, n)))
		return k < 0 ? -1 : 0;
	if (e && e->gp && n >= 1 && o[0].kind == OP_REG && is_gp(&o[0].r)
	&& (k = e->fn(c, mn, e->arg, o, n)) != NOMATCH)
		return k;
	return as_err(c->a, "unsupported instruction '%s'", mn);
}

static int
enc_keep(Ctx *c, Parsed *pc, const char *mn, Op *o, int n)
{
	As *a = c->a;
	size_t nfix0 = a->secs[a->cursec].nfix, n0 = c->out->n;
	int r = enc(c, mn, o, n);

	if (r == 0 && pc && pc->nosym && a->secs[a->cursec].nfix == nfix0
	&& c->out->n - n0 <= sizeof pc->bytes) {
		pc->nbytes = (int)(c->out->n - n0);
		memcpy(pc->bytes, c->out->p + n0, pc->nbytes);
	}
	return r;
}

static int eager_replay(As *a, void *rec, AsBuf *out);

static int
arm64_insn(As *a, AsStmt *st, AsBuf *out, int final)
{
	char *args, *f[6];
	Op o[6];
	int n, i;
	Ctx c;
	char mn[32];
	Parsed *pc;

	(void)final;
	c.a = a;
	c.out = out;
	c.st = st;
	if (st->eager)
		return eager_replay(a, st->aux, out);
	if (!st->aux)
		st->aux = as_memo_get(a, st->op, st->args);
	if (st->aux) {
		/* parsed in an earlier pass (nothing in it depends on the layout) */
		pc = st->aux;
		if (pc->unresolved) {
			for (i = 0; i < pc->n; i++)
				if (pc->sym[i])
					pc->o[i].v.add = as_symn(a, pc->sym[i], strlen(pc->sym[i]));
			pc->unresolved = 0;
		}
		if (pc->nbytes >= 0) {
			as_bytes(out, pc->bytes, pc->nbytes);
			return 0;
		}
		memcpy(o, pc->o, pc->n * sizeof o[0]);
		return enc_keep(&c, pc, pc->mn, o, pc->n);
	}
	snprintf(mn, sizeof mn, "%s", st->op);
	for (i = 0; mn[i]; i++)
		mn[i] = (char)tolower((unsigned char)mn[i]);
	args = as_dupn(st->args, strlen(st->args));
	n = as_split(args, f, 6);
	if (n > 6) {
		free(args);
		return as_err(a, "too many operands");
	}
	for (i = 0; i < n; i++)
		if (parse_op(a, f[i], &o[i])) {
			free(args);
			return -1;
		}
	/* a branch or address target is a symbol even when it is spelled
	 * like a register, condition or barrier option (functions named pl,
	 * data named w16 or ld) */
	if (n >= 1 && (!strcmp(mn, "b") || !strcmp(mn, "bl") || cond_branch_name(mn) >= 0
	|| !strcmp(mn, "cbz") || !strcmp(mn, "cbnz") || !strcmp(mn, "adr")
	|| !strcmp(mn, "adrp")) && (o[n-1].kind == OP_REG || o[n-1].kind == OP_COND
	|| (o[n-1].kind == OP_IMM && (isalpha((unsigned char)f[n-1][0]) || f[n-1][0] == '_')))
	&& (n == 2 || (n == 1 && mn[0] == 'b'))) {
		Op *t = &o[n-1];
		memset(t, 0, sizeof *t);
		if (parse_value(a, f[n-1], t)) {
			free(args);
			return -1;
		}
		t->kind = OP_SYM;
	}
	/* every pass encodes every statement again: keep the parse when it
	 * does not depend on the layout */
	/* (a symbol plus an offset parses the same in every pass; a
	 * difference folds once both ends are placed, and `.` is the pc) */
	for (i = 0; i < n; i++)
		if (o[i].v.sub || (o[i].v.add && !strcmp(o[i].v.add->name, ".")))
			break;
	if (i == n) {
		pc = calloc(1, sizeof *pc);
		if (pc) {
			memcpy(pc->mn, mn, sizeof mn);
			memcpy(pc->o, o, n * sizeof o[0]);
			pc->n = n;
			pc->nbytes = -1;
			pc->nosym = 1;
			for (i = 0; i < n; i++)
				if (o[i].v.add)
					pc->nosym = 0;
			st->aux = pc;
			as_memo_put(a, st->op, st->args, pc);
		}
	} else
		pc = 0;
	i = enc_keep(&c, pc, mn, o, n);
	free(args);
	return i;
}

/* ── statements built by the backend (arm64/emit.c, emit_as) ───────────
 * The emitter's templates become the Parsed form arm64_insn would make of
 * their text; as_insn hands it over without printing or parsing. Each
 * operand is exactly what parse_op makes of its text (SIGIL_AS_CHECK=1
 * has the emitter compare the two). */
/* a template is built in scratch slots (at most 4 statements), then each
 * statement is interned: identical instructions share one Parsed, and so
 * its encoding (enc_keep), as identical text shares the parse memo */
static Parsed scratch[4];
static int nscratch;

void *
a64_begin(const char *mn)
{
	Parsed *pc = &scratch[nscratch++ & 3];

	memset(pc, 0, sizeof *pc);
	snprintf(pc->mn, sizeof pc->mn, "%s", mn);
	pc->nbytes = -1;
	pc->nosym = 1;
	return pc;
}

/* a template that is printed after all */
void
a64_drop(void)
{
	nscratch = 0;
}

static Parsed **itab;
static size_t icap, ni;
static char *islab;
static size_t islabn;
/* the slab's blocks: freed, with the intern table, when as_flush has
 * laid out every statement that points into them (a64_flushed) */
static char **slabs;
static size_t nslabs, cslabs;

static void
slab_block(void)
{
	islab = malloc(1 << 16);
	if (!islab) {
		fprintf(stderr, "sigil-as: out of memory\n");
		exit(1);
	}
	islabn = 1 << 16;
	if (nslabs == cslabs) {
		cslabs = cslabs ? 2 * cslabs : 64;
		slabs = realloc(slabs, cslabs * sizeof *slabs);
		if (!slabs) {
			fprintf(stderr, "sigil-as: out of memory\n");
			exit(1);
		}
	}
	slabs[nslabs++] = islab;
}

/* by words: a Parsed is zeroed before it is filled, padding included */
static uint64_t
ihash(Parsed *pc)
{
	uint64_t w, h = 0x9e3779b97f4a7c15ull ^ (uint64_t)pc->n;
	const char *b = pc->mn;
	size_t i;

	for (i = 0; i < sizeof pc->mn; i += 8) {
		memcpy(&w, b + i, 8);
		h = (h ^ w) * 0xff51afd7ed558ccdull;
		h ^= h >> 32;
	}
	b = (const char *)pc->o;
	for (i = 0; i + 8 <= pc->n * sizeof pc->o[0]; i += 8) {
		memcpy(&w, b + i, 8);
		h = (h ^ w) * 0xff51afd7ed558ccdull;
		h ^= h >> 32;
	}
	return h;
}

static int
isame(Parsed *a, Parsed *b)
{
	return a->n == b->n && !memcmp(a->mn, b->mn, sizeof a->mn)
		&& !memcmp(a->o, b->o, a->n * sizeof a->o[0]);
}

static Parsed *
intern(Parsed *pc)
{
	size_t i, j;
	Parsed **ot, *q;

	if (2 * (ni + 1) > icap) {
		ot = itab;
		j = icap;
		icap = icap ? 2 * icap : 4096;
		itab = calloc(icap, sizeof *itab);
		if (!itab) {
			fprintf(stderr, "sigil-as: out of memory\n");
			exit(1);
		}
		while (j--)
			if (ot[j]) {
				for (i = ihash(ot[j]) & (icap - 1); itab[i]; i = (i + 1) & (icap - 1))
					;
				itab[i] = ot[j];
			}
		free(ot);
	}
	for (i = ihash(pc) & (icap - 1); itab[i]; i = (i + 1) & (icap - 1))
		if (isame(itab[i], pc))
			return itab[i];
	if (islabn < sizeof *q)
		slab_block();
	q = (Parsed *)islab;
	islab += sizeof *q;
	islabn -= sizeof *q;
	*q = *pc;
	itab[i] = q;
	ni++;
	return q;
}

static Op *
a64_op(Parsed *pc)
{
	if (pc->n == 6) {
		fprintf(stderr, "sigil-as: too many operands\n");
		exit(1);
	}
	return &pc->o[pc->n++];
}

static int
a64_kind(int k)
{
	switch (k) {
	case 'x': return K_X;
	case 'w': return K_W;
	case 's': return K_S;
	case 'd': return K_D;
	}
	fprintf(stderr, "sigil-as: bad register class\n");
	exit(1);
}

/* xN wN sN dN (n 0..31), or sp (k 'x', n 31, sp 1) */
void
a64_reg(void *p, int k, int n, int sp)
{
	Op *o = a64_op(p);

	o->kind = OP_REG;
	o->r.k = a64_kind(k);
	o->r.n = n;
	o->r.sp = sp;
}

/* #v */
void
a64_imm(void *p, int64_t v)
{
	Op *o = a64_op(p);

	o->kind = OP_IMM;
	o->v.off = v;
	o->isconst = 1;
	o->imm = v;
}

/* lsl #amt (and the other shift names, by their index) */
void
a64_shift(void *p, int type, int amt)
{
	Op *o = a64_op(p);

	o->kind = OP_SHIFT;
	o->sh_type = type;
	o->sh_amt = amt;
}

/* a condition, by name (eq, ne, cs, ...) */
int
a64_cond(void *p, const char *name)
{
	int c = parse_cond(name);
	Op *o;

	if (c < 0 || !name[0] || !name[1] || name[2])
		return -1;
	o = a64_op(p);
	/* parse_op tries a register first, and a failed parse_reg leaves its
	 * class guess behind (hi -> h, vs -> v): keep the operand identical */
	(void)parse_reg(name, &o->r);
	o->kind = OP_COND;
	o->cond = c;
	return 0;
}

/* a symbol operand (a call or branch target): what parse_op, and
 * arm64_insn's branch-target re-parse, make of its name */
void
a64_sym(void *p, void *as, const char *name, int64_t off)
{
	Op *o = a64_op(p);
	Reg r;

	if (!(*name == '#' || *name == '-' || *name == '.'
	|| isdigit((unsigned char)*name))) {
		/* parse_op tries a register first; a name spelled like a
		 * register or a condition is re-parsed from zero */
		if (!parse_reg(name, &r)
		|| (name[0] && name[1] && !name[2] && parse_cond(name) >= 0))
			memset(&o->r, 0, sizeof o->r);
		else
			o->r = r;
	}
	(void)as;
	o->kind = OP_SYM;
	o->v.off = off;
	((Parsed *)p)->sym[o - ((Parsed *)p)->o] = name;
	((Parsed *)p)->unresolved = 1;
	((Parsed *)p)->nosym = 0;
}

/* #:lo12:name+off (the add of an adrp pair): what parse_value makes of it */
void
a64_symlo12(void *p, const char *name, int64_t off)
{
	Op *o = a64_op(p);

	o->kind = OP_SYM;
	o->rmod = RM_LO12;
	o->v.off = off;
	((Parsed *)p)->sym[o - ((Parsed *)p)->o] = name;
	((Parsed *)p)->unresolved = 1;
	((Parsed *)p)->nosym = 0;
}

/* [xbase] or [xbase, off] (base 31: sp) */
void
a64_mem(void *p, int base, int hasoff, int64_t off)
{
	Op *o = a64_op(p);

	o->kind = OP_MEM;
	o->base.k = K_X;
	o->base.n = base;
	o->base.sp = base == 31;
	if (hasoff) {
		o->hasoff = 1;
		o->v.off = off;
		o->isconst = 1;
		o->imm = off;
	}
}

/* #<float> for fmov */
void
a64_fimm(void *p, double v)
{
	Op *o = a64_op(p);

	o->kind = OP_IMM;
	o->isconst = 1;
	o->isfp = 1;
	o->fimm = v;
}

/* [xbase, xindex] or [xbase, xindex, lsl #sh] */
void
a64_memx(void *p, int base, int index, int sh)
{
	Op *o = a64_op(p);

	o->kind = OP_MEM;
	o->base.k = K_X;
	o->base.n = base;
	o->base.sp = base == 31;
	o->hasindex = 1;
	o->index.k = K_X;
	o->index.n = index;
	o->shift = 0;
	if (sh) {
		o->sh_type = 1;
		o->sh_amt = sh;
	}
}

static void *
slab_alloc(size_t n)
{
	void *q;

	n = (n + 15) & ~(size_t)15;
	if (islabn < n)
		slab_block();
	q = islab;
	islab += n;
	islabn -= n;
	return q;
}

/* ── eager encoding ─────────────────────────────────────────────────
 * A statement naming symbols cannot be interned (its names are its own),
 * so it used to keep a whole Parsed copy (~380 B) to the end of the file.
 * Its encoding never depends on the layout: every symbol operand becomes
 * a fixup (as_fix), applied after layout. So it is encoded when it is
 * built, with a stand-in symbol per operand, and keeps only its bytes,
 * its fixups (offsets within it) and its names. The names are still
 * looked up when the first layout pass reaches the statement, as before,
 * so the symbol table's order does not change. Anything unusual (an
 * error, a symbol difference, more than 4 fixups) takes the old path.
 * SIGIL_AS_EAGER=0 turns it off. */
typedef struct EFix {
	int kind;
	uint8_t rel;   /* offset of the fixup in the statement's bytes */
	uint8_t slot;  /* index into sym, or 0xff: no symbol */
	int64_t off;
} EFix;

typedef struct Eager {
	uint8_t nbytes, nfix, nsym, resolved;
	void *sym[];   /* names until resolved, then AsSym *; then EFix[nfix],
	                * then the bytes */
} Eager;

static int
eager_on(void)
{
	static int on = -1;
	if (on < 0) {
		const char *e = getenv("SIGIL_AS_EAGER");
		on = !(e && e[0] == '0' && !e[1]);
	}
	return on;
}

static void *slab_alloc(size_t n);

/* the statement's mnemonic, one copy per spelling (st->op names it in
 * messages; the backend's Parsed is scratch) */
static const char *
mn_intern(const char *mn)
{
	static char **tab;
	static size_t cap, n;
	size_t i, h = 5381;
	const char *p;

	if (2 * (n + 1) > cap) {
		char **ot = tab;
		size_t j = cap;
		cap = cap ? 2 * cap : 512;
		tab = calloc(cap, sizeof *tab);
		if (!tab) {
			fprintf(stderr, "sigil-as: out of memory\n");
			exit(1);
		}
		while (j--)
			if (ot[j]) {
				size_t g = 5381;
				for (p = ot[j]; *p; p++)
					g = g * 33 + (unsigned char)*p;
				for (i = g & (cap - 1); tab[i]; i = (i + 1) & (cap - 1))
					;
				tab[i] = ot[j];
			}
		free(ot);
	}
	for (p = mn; *p; p++)
		h = h * 33 + (unsigned char)*p;
	for (i = h & (cap - 1); tab[i]; i = (i + 1) & (cap - 1))
		if (!strcmp(tab[i], mn))
			return tab[i];
	tab[i] = malloc(strlen(mn) + 1);  /* outlives the slab */
	if (!tab[i]) {
		fprintf(stderr, "sigil-as: out of memory\n");
		exit(1);
	}
	strcpy(tab[i], mn);
	n++;
	return tab[i];
}

static Eager *
eager_encode(As *a, Parsed *pc)
{
	static AsSym stand[6];
	AsBuf out = {0};
	AsCap cap;
	Ctx c;
	Op o[6];
	Eager *e;
	EFix *fx;
	uint8_t slot[6];
	size_t size;
	int i, k, nsym = 0, r;

	memcpy(o, pc->o, pc->n * sizeof o[0]);
	for (i = 0; i < pc->n; i++)
		if (pc->sym[i]) {
			o[i].v.add = &stand[i];
			slot[i] = (uint8_t)nsym++;
		}
	memset(&cap, 0, sizeof cap);
	c.a = a;
	c.out = &out;
	c.st = 0;
	a->cap = &cap;
	a->quiet = 1;
	a->quieterr = 0;
	r = enc(&c, pc->mn, o, pc->n);
	a->cap = 0;
	a->quiet = 0;
	if (r != 0 || a->quieterr || cap.over || out.n > 32) {
		free(out.p);
		return 0;
	}
	for (k = 0; k < cap.n; k++) {
		AsVal *v = &cap.f[k].v;
		if (v->sub || (v->add && (v->add < stand || v->add >= stand + 6
		|| !pc->sym[v->add - stand])) || cap.f[k].off > out.n
		|| (k && cap.f[k].off < cap.f[k - 1].off)) {
			free(out.p);
			return 0;
		}
	}
	size = sizeof *e + nsym * sizeof(void *) + cap.n * sizeof(EFix) + out.n;
	e = slab_alloc(size);
	e->nbytes = (uint8_t)out.n;
	e->nfix = (uint8_t)cap.n;
	e->nsym = (uint8_t)nsym;
	e->resolved = 0;
	for (i = 0; i < pc->n; i++)
		if (pc->sym[i]) {
			size_t n = strlen(pc->sym[i]) + 1;
			char *nm = slab_alloc(n);
			memcpy(nm, pc->sym[i], n);
			e->sym[slot[i]] = nm;
		}
	fx = (EFix *)(e->sym + nsym);
	for (k = 0; k < cap.n; k++) {
		AsVal *v = &cap.f[k].v;
		fx[k].kind = cap.f[k].kind;
		fx[k].rel = (uint8_t)cap.f[k].off;
		fx[k].slot = v->add ? slot[v->add - stand] : 0xff;
		fx[k].off = v->off;
	}
	memcpy(fx + cap.n, out.p, out.n);
	free(out.p);
	return e;
}

static int
eager_replay(As *a, void *rec, AsBuf *out)
{
	Eager *e = rec;
	EFix *fx = (EFix *)(e->sym + e->nsym);
	uint8_t *b = (uint8_t *)(fx + e->nfix);
	size_t w = 0;
	int i;

	if (!e->resolved) {
		/* as the first layout pass resolved a Parsed's names */
		for (i = 0; i < e->nsym; i++)
			e->sym[i] = as_symn(a, e->sym[i], strlen(e->sym[i]));
		e->resolved = 1;
	}
	for (i = 0; i < e->nfix; i++) {
		AsVal v;
		as_bytes(out, b + w, fx[i].rel - w);
		w = fx[i].rel;
		v.add = fx[i].slot == 0xff ? 0 : e->sym[fx[i].slot];
		v.sub = 0;
		v.off = fx[i].off;
		as_fix(a, out, fx[i].kind, &v);
	}
	as_bytes(out, b + w, e->nbytes - w);
	return 0;
}

/* as_flush laid out every statement so far: nothing points into the
 * slab or the intern table any more */
static void
arm64_flushed(As *a)
{
	size_t i;

	(void)a;
	for (i = 0; i < nslabs; i++)
		free(slabs[i]);
	nslabs = 0;
	islab = 0;
	islabn = 0;
	if (itab)
		memset(itab, 0, icap * sizeof *itab);
	ni = 0;
}

void
a64_insn(void *as, void *p)
{
	Parsed *pc = p, *q;
	int i;

	/* a chunk ends here: flushed before this statement's record is made */
	as_flush_point(as);

	if (pc->unresolved && eager_on()) {
		Eager *e = eager_encode(as, pc);
		if (e) {
			As *a = as;
			as_insn(as, mn_intern(pc->mn), e);
			a->st[a->nst - 1].eager = 1;
			nscratch = 0;
			return;
		}
	}
	if (pc->unresolved) {
		/* its own copy, names included: resolved where it stands */
		q = slab_alloc(sizeof *q);
		*q = *pc;
		for (i = 0; i < q->n; i++)
			if (q->sym[i]) {
				size_t n = strlen(q->sym[i]) + 1;
				char *c = slab_alloc(n);
				memcpy(c, q->sym[i], n);
				q->sym[i] = c;
			}
	} else
		q = intern(p);
	as_insn(as, q->mn, q);
	nscratch = 0;
}

/* SIGIL_AS_CHECK: does the built statement p match what the text line
 * (one instruction, as the emitter would print it) parses to? */
int
a64_check(void *as, void *p, const char *line)
{
	As *a = as;
	Parsed *pc = p;
	char op[32], *args, *f[6];
	const char *e;
	Op o[6];
	int n, i;

	Parsed rc;

	if (pc->unresolved) {
		rc = *pc;
		for (i = 0; i < rc.n; i++)
			if (rc.sym[i])
				rc.o[i].v.add = as_symn(a, rc.sym[i], strlen(rc.sym[i]));
		pc = &rc;
	}
	line = as_skipws(line);
	for (e = line; *e && *e != ' ' && *e != '\t'; e++)
		;
	snprintf(op, sizeof op, "%.*s", (int)(e - line), line);
	for (i = 0; op[i]; i++)
		op[i] = (char)tolower((unsigned char)op[i]);
	args = as_dupn(as_skipws(e), strlen(as_skipws(e)));
	n = as_split(args, f, 6);
	if (strcmp(op, pc->mn) || n != pc->n) {
		free(args);
		return -1;
	}
	for (i = 0; i < n; i++)
		if (parse_op(a, f[i], &o[i]) || memcmp(&o[i], &pc->o[i], sizeof o[i])) {
			free(args);
			return -1;
		}
	free(args);
	return 0;
}

/* ── fixups ─────────────────────────────────────────────────────────── */

static int
arm64_fixup(As *a, AsSec *sec, AsFix *f)
{
	int kind = f->kind & 0xff, scale = f->kind >> 8;
	uint8_t *p = sec->data.p + f->off;
	uint32_t w = as_rd32(p);
	AsVal v = f->v;
	int64_t d;
	uint32_t type;

	if (v.sub || !v.add)
		return as_err(a, "unsupported relocation expression");
	switch (kind) {
	case FK_B26: case FK_BL26: case FK_BCOND19: case FK_CB19: case FK_ADR21:
	case FK_LDR19:
		if (as_pcrel_local(a, &v, f->sec, f->off, &d) && as_sym_local(v.add)) {
			switch (kind) {
			case FK_B26: case FK_BL26:
				if (d & 3 || d < -(1 << 27) || d >= (1 << 27))
					return as_err(a, "branch out of range");
				w |= (uint32_t)(d >> 2) & 0x3ffffff;
				break;
			case FK_BCOND19: case FK_CB19: case FK_LDR19:
				if (d & 3 || d < -(1 << 20) || d >= (1 << 20))
					return as_err(a, "branch out of range");
				w |= ((uint32_t)(d >> 2) & 0x7ffff) << 5;
				break;
			case FK_ADR21:
				if (d < -(1 << 20) || d >= (1 << 20))
					return as_err(a, "adr out of range");
				w |= ((uint32_t)d & 3) << 29 | (((uint32_t)d >> 2) & 0x7ffff) << 5;
				break;
			}
			as_wr32(p, w);
			return 0;
		}
		type = kind == FK_B26 ? R_AARCH64_JUMP26 : kind == FK_BL26 ? R_AARCH64_CALL26
			: kind == FK_ADR21 ? R_AARCH64_ADR_PREL_LO21
			: kind == FK_LDR19 ? 273 /* LD_PREL_LO19 */ : R_AARCH64_CONDBR19;
		return as_reloc(a, sec, f->off, type, v.add, v.off, 0);
	case FK_ADRP:
		return as_reloc(a, sec, f->off, R_AARCH64_ADR_PREL_PG_HI21, v.add, v.off, 0);
	case FK_ADD_LO12:
		return as_reloc(a, sec, f->off, R_AARCH64_ADD_ABS_LO12_NC, v.add, v.off, 0);
	case FK_LDST_LO12:
		type = scale == 0 ? R_AARCH64_LDST8_ABS_LO12_NC
			: scale == 1 ? R_AARCH64_LDST16_ABS_LO12_NC
			: scale == 2 ? R_AARCH64_LDST32_ABS_LO12_NC
			: scale == 3 ? R_AARCH64_LDST64_ABS_LO12_NC : R_AARCH64_LDST128_ABS_LO12_NC;
		return as_reloc(a, sec, f->off, type, v.add, v.off, 0);
	case FK_GOT_PAGE:
		v.add->used = 2;
		return as_reloc(a, sec, f->off, R_AARCH64_ADR_GOT_PAGE, v.add, v.off, 0);
	case FK_GOT_LO12:
		v.add->used = 2;
		return as_reloc(a, sec, f->off, R_AARCH64_LD64_GOT_LO12_NC, v.add, v.off, 0);
	case FK_TLSGD_PAGE:
		tls_sym(v.add);
		v.add->used = 2;
		return as_reloc(a, sec, f->off, R_AARCH64_TLSGD_ADR_PAGE21,
			v.add, v.off, 0);
	case FK_TLSGD_LO12:
		tls_sym(v.add);
		v.add->used = 2;
		return as_reloc(a, sec, f->off, R_AARCH64_TLSGD_ADD_LO12_NC,
			v.add, v.off, 0);
	case FK_GOTTPREL_PAGE:
		tls_sym(v.add);
		v.add->used = 2;
		return as_reloc(a, sec, f->off, R_AARCH64_TLSIE_ADR_GOTTPREL_PAGE21,
			v.add, v.off, 0);
	case FK_GOTTPREL_LO12:
		tls_sym(v.add);
		v.add->used = 2;
		return as_reloc(a, sec, f->off, R_AARCH64_TLSIE_LD64_GOTTPREL_LO12_NC,
			v.add, v.off, 0);
	case FK_TPREL_HI12:
		tls_sym(v.add);
		v.add->used = 2;
		return as_reloc(a, sec, f->off, R_AARCH64_TLSLE_ADD_TPREL_HI12, v.add, v.off, 0);
	case FK_TPREL_LO12_NC:
		tls_sym(v.add);
		v.add->used = 2;
		return as_reloc(a, sec, f->off, R_AARCH64_TLSLE_ADD_TPREL_LO12_NC, v.add, v.off, 0);
	}
	return as_err(a, "bad fixup kind %d", kind);
}

static int
arm64_datareloc(int size, int pcrel)
{
	if (pcrel)
		return size == 8 ? R_AARCH64_PREL64 : size == 4 ? R_AARCH64_PREL32
			: size == 2 ? R_AARCH64_PREL16 : -1;
	return size == 8 ? R_AARCH64_ABS64 : size == 4 ? R_AARCH64_ABS32
		: size == 2 ? R_AARCH64_ABS16 : -1;
}

static void
arm64_codepad(As *a, AsBuf *out, uint64_t off, uint64_t n)
{
	(void)a;
	/* GAS: zero bytes up to a 4-byte boundary, then NOPs */
	while (n && (off & 3)) {
		as_b8(out, 0);
		off++;
		n--;
	}
	while (n >= 4) {
		as_b32(out, 0xd503201fu);
		n -= 4;
	}
	while (n--)
		as_b8(out, 0);
}

static int
arm64_dwarfreg(const char *n)
{
	char *end;
	long k;

	if (!strcmp(n, "sp"))
		return 31;
	if (!strcmp(n, "fp"))
		return 29;
	if (!strcmp(n, "lr"))
		return 30;
	if ((n[0] == 'x' || n[0] == 'w' || n[0] == 'v' || n[0] == 'd'
	|| n[0] == 'q' || n[0] == 's') && n[1] >= '0' && n[1] <= '9') {
		k = strtol(n + 1, &end, 10);
		if (*end || k > 31 || (n[0] == 'x' || n[0] == 'w' ? k > 30 : 0))
			return -1;
		return (int)k + (n[0] == 'x' || n[0] == 'w' ? 0 : 64);
	}
	return -1;
}

const AsArch as_arm64 = {
	.name = "arm64",
	.target = objelf_target_arm64,
	.wordsize = 4,
	.alignpow2 = 1,
	.elfclass64 = 1,
	.chunked = 1,
	.flushed = arm64_flushed,
	.insn = arm64_insn,
	.fixup = arm64_fixup,
	.datareloc = arm64_datareloc,
	.codepad = arm64_codepad,
	.dwarfreg = arm64_dwarfreg,
	.cfi_code_align = 4,
	.cfi_data_align = -8,
	.cfi_ra = 30,
	.cfi_sp = 31,
	.cfi_version = 1,
	.line_min_insn = 4,
	.insnalign = 4,
};
