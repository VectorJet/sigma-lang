/*
 * sigil built-in assembler: x86-64 (AT&T syntax, as written by amd64/emit.c).
 */
#include <stdio.h>
#include <ctype.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include "as.h"

enum {
	R_X86_64_64 = 1, R_X86_64_PC32 = 2, R_X86_64_PLT32 = 4,
	R_X86_64_GOTPCREL = 9, R_X86_64_32 = 10, R_X86_64_32S = 11,
	R_X86_64_16 = 12, R_X86_64_PC16 = 13, R_X86_64_8 = 14, R_X86_64_PC8 = 15,
	R_X86_64_TLSGD = 19, R_X86_64_GOTTPOFF = 22, R_X86_64_TPOFF32 = 23, R_X86_64_PC64 = 24,
	R_X86_64_GOTPCRELX = 41, R_X86_64_REX_GOTPCRELX = 42,
};

/* fixup kinds (low byte); bits 8..15 hold the bytes between the end of
 * the field and the end of the instruction (for PC-relative addends) */
enum {
	FK_REL8 = 1,   /* short branch, must resolve locally */
	FK_BR32,       /* jmp/jcc rel32 */
	FK_CALL32,     /* call rel32 */
	FK_PC32,       /* rip-relative disp32 */
	FK_ABS32S,
	FK_ABS32,
	FK_ABS64,
	FK_TPOFF32,
	FK_GOTTPOFF,
	FK_GOTPCREL,
	FK_REXGOTPCREL,
	FK_ABS8,
	FK_ABS16,
	FK_TLSGD,      /* x@tlsgd(%rip): the GOT pair of a general-dynamic TLS */
};

/* operand */
enum { O_NONE, O_REG, O_IMM, O_MEM, O_IND_REG, O_IND_MEM, O_LABEL };
enum { RC_GP8 = 1, RC_GP16, RC_GP32, RC_GP64, RC_XMM, RC_YMM, RC_RIP, RC_SEG };
enum { MOD_NONE, MOD_TPOFF, MOD_GOTTPOFF, MOD_GOTPCREL, MOD_PLT, MOD_TLSGD };

typedef struct Op {
	int kind;
	int reg, rc;      /* register */
	int rexbyte;      /* spl/bpl/sil/dil need a REX prefix */
	/* memory */
	int base, index, scale, rip, seg;
	AsVal disp;
	int dmod;
	int hasdisp;
	/* immediate */
	AsVal imm;
	int imod;
} Op;

typedef struct Ins {
	As *a;
	AsBuf *out;
	int final;
	int pfx66, pfxrep;  /* 0x66, 0xf2/0xf3 */
	int rexw;
	int forcerex;
} Ins;

static const char *gp64[] = {"rax","rcx","rdx","rbx","rsp","rbp","rsi","rdi",
	"r8","r9","r10","r11","r12","r13","r14","r15"};
static const char *gp32[] = {"eax","ecx","edx","ebx","esp","ebp","esi","edi",
	"r8d","r9d","r10d","r11d","r12d","r13d","r14d","r15d"};
static const char *gp16[] = {"ax","cx","dx","bx","sp","bp","si","di",
	"r8w","r9w","r10w","r11w","r12w","r13w","r14w","r15w"};
static const char *gp8[] = {"al","cl","dl","bl","spl","bpl","sil","dil",
	"r8b","r9b","r10b","r11b","r12b","r13b","r14b","r15b"};

static int
parse_reg(const char *s, int *rc, int *rexbyte)
{
	int i;
	*rexbyte = 0;
	for (i = 0; i < 16; i++) {
		if (!strcmp(s, gp64[i])) { *rc = RC_GP64; return i; }
		if (!strcmp(s, gp32[i])) { *rc = RC_GP32; return i; }
		if (!strcmp(s, gp16[i])) { *rc = RC_GP16; return i; }
		if (!strcmp(s, gp8[i])) {
			*rc = RC_GP8;
			*rexbyte = i >= 4 && i < 8;
			return i;
		}
	}
	if (!strncmp(s, "xmm", 3) || !strncmp(s, "ymm", 3)) {
		char *e;
		long n = strtol(s + 3, &e, 10);
		if (*e || n < 0 || n > 15 || e == s + 3)
			return -1;
		*rc = s[0] == 'x' ? RC_XMM : RC_YMM;
		return (int)n;
	}
	if (!strcmp(s, "rip")) { *rc = RC_RIP; return 0; }
	if (!strcmp(s, "fs")) { *rc = RC_SEG; return 4; }
	if (!strcmp(s, "gs")) { *rc = RC_SEG; return 5; }
	return -1;
}

static int
regname(As *a, const char **pp, int *reg, int *rc, int *rexbyte)
{
	const char *p = *pp;
	char name[16];
	int n = 0;
	if (*p != '%')
		return as_err(a, "expected register");
	p++;
	while ((*p >= 'a' && *p <= 'z') || (*p >= '0' && *p <= '9'))
		if (n < 15)
			name[n++] = *p++;
		else
			return as_err(a, "bad register");
	name[n] = 0;
	*reg = parse_reg(name, rc, rexbyte);
	if (*reg < 0)
		return as_err(a, "unknown register '%%%s'", name);
	*pp = p;
	return 0;
}

/* split a trailing @modifier off an expression: sym@tpoff+4 */
static int
expr_mod(As *a, const char *s, AsVal *v, int *mod)
{
	char buf[512];
	const char *at = strchr(s, '@');
	*mod = MOD_NONE;
	if (!at)
		return as_expr_all(a, s, v);
	{
		size_t n = at - s;
		const char *m = at + 1, *rest;
		size_t ml = 0;
		while (m[ml] && (m[ml] >= 'a' && m[ml] <= 'z'))
			ml++;
		if (ml == 5 && !strncasecmp(m, "tpoff", 5)) *mod = MOD_TPOFF;
		else if (ml == 8 && !strncasecmp(m, "gottpoff", 8)) *mod = MOD_GOTTPOFF;
		else if (ml == 8 && !strncasecmp(m, "gotpcrel", 8)) *mod = MOD_GOTPCREL;
		else if (ml == 3 && !strncasecmp(m, "plt", 3)) *mod = MOD_PLT;
		else if (ml == 5 && !strncasecmp(m, "tlsgd", 5)) *mod = MOD_TLSGD;
		else
			return as_err(a, "unsupported relocation modifier '@%.*s'", (int)ml, m);
		if (*mod != MOD_PLT) {
			/* GAS references the GOT symbol for these, so linkers
			 * see it undefined in the object */
			AsSym *g = as_sym(a, "_GLOBAL_OFFSET_TABLE_");
			if (g->bind == OBJELF_STB_LOCAL)
				g->bind = OBJELF_STB_GLOBAL;
		}
		rest = m + ml;
		if (n + strlen(rest) + 1 > sizeof buf)
			return as_err(a, "expression too long");
		memcpy(buf, s, n);
		strcpy(buf + n, rest);
		return as_expr_all(a, buf, v);
	}
}

static int
parse_mem(As *a, const char *s, Op *o)
{
	const char *lp;
	char dbuf[512];
	int rc, rb;

	o->kind = O_MEM;
	o->base = o->index = -1;
	o->scale = 1;
	o->seg = -1;
	s = as_skipws(s);
	if (s[0] == '%' && strchr(s, ':')) {
		int seg;
		if (regname(a, &s, &seg, &rc, &rb))
			return -1;
		if (rc != RC_SEG || *s != ':')
			return as_err(a, "bad segment override");
		o->seg = seg;
		s++;
	}
	lp = strchr(s, '(');
	if (lp) {
		size_t n = lp - s;
		if (n >= sizeof dbuf)
			return as_err(a, "operand too long");
		memcpy(dbuf, s, n);
		dbuf[n] = 0;
	} else {
		if (strlen(s) >= sizeof dbuf)
			return as_err(a, "operand too long");
		strcpy(dbuf, s);
	}
	{
		char *e = dbuf + strlen(dbuf);
		while (e > dbuf && (e[-1] == ' ' || e[-1] == '\t'))
			*--e = 0;
	}
	if (*dbuf) {
		if (expr_mod(a, dbuf, &o->disp, &o->dmod))
			return -1;
		o->hasdisp = 1;
	}
	if (lp) {
		const char *p = as_skipws(lp + 1);
		if (*p == '%') {
			if (regname(a, &p, &o->base, &rc, &rb))
				return -1;
			if (rc == RC_RIP)
				o->rip = 1, o->base = -1;
			else if (rc != RC_GP64)
				return as_err(a, "base register must be 64-bit");
		}
		p = as_skipws(p);
		if (*p == ',') {
			p = as_skipws(p + 1);
			if (*p == '%') {
				if (regname(a, &p, &o->index, &rc, &rb))
					return -1;
				if (rc != RC_GP64 || o->index == 4)
					return as_err(a, "bad index register");
			}
			p = as_skipws(p);
			if (*p == ',') {
				o->scale = (int)strtol(p + 1, (char **)&p, 10);
				if (o->scale != 1 && o->scale != 2 && o->scale != 4 && o->scale != 8)
					return as_err(a, "bad scale");
			}
		}
		p = as_skipws(p);
		if (*p != ')')
			return as_err(a, "bad memory operand");
	}
	return 0;
}

static int
parse_op(As *a, const char *s, Op *o)
{
	int rb;
	memset(o, 0, sizeof *o);
	s = as_skipws(s);
	if (*s == '$') {
		o->kind = O_IMM;
		return expr_mod(a, s + 1, &o->imm, &o->imod);
	}
	if (*s == '*') {
		s++;
		if (*s == '%' && !strchr(s, '(') && !strchr(s, ':')) {
			o->kind = O_IND_REG;
			if (regname(a, &s, &o->reg, &o->rc, &rb))
				return -1;
			return 0;
		}
		if (parse_mem(a, s, o))
			return -1;
		o->kind = O_IND_MEM;
		return 0;
	}
	if (*s == '%' && !strchr(s, ':') && !strchr(s, '(')) {
		const char *p = s;
		o->kind = O_REG;
		if (regname(a, &p, &o->reg, &o->rc, &o->rexbyte))
			return -1;
		if (*as_skipws(p))
			return as_err(a, "junk after register");
		return 0;
	}
	if (strchr(s, '(') || (*s == '%' && strchr(s, ':')))
		return parse_mem(a, s, o);
	/* bare expression: a branch target (or an absolute memory operand) */
	o->kind = O_LABEL;
	return expr_mod(a, s, &o->imm, &o->imod);
}

/* Intel syntax is the surface syntax accepted by Sigma's @asm x86_64
 * blocks. Parse its destination-first operands into the same Op model as
 * AT&T, then reverse the operand vector before calling the shared encoder. */
static int
parse_intel_op(As *a, const char *s, Op *o)
{
	char *copy, *p, *end;
	int rc, rb, width = 0;

	memset(o, 0, sizeof *o);
	copy = as_dupn(s, strlen(s));
	p = (char *)as_skipws(copy);
	if (!strncasecmp(p, "byte ptr", 8))
		width = RC_GP8, p += 8;
	else if (!strncasecmp(p, "word ptr", 8))
		width = RC_GP16, p += 8;
	else if (!strncasecmp(p, "dword ptr", 9))
		width = RC_GP32, p += 9;
	else if (!strncasecmp(p, "qword ptr", 9))
		width = RC_GP64, p += 9;
	p = (char *)as_skipws(p);
	if (*p == '[') {
		char *close = strrchr(p, ']');
		char *inside, *plus;
		if (!close || *as_skipws(close + 1)) {
			free(copy);
			return as_err(a, "bad Intel memory operand '%s'", s);
		}
		*close = 0;
		inside = (char *)as_skipws(p + 1);
		end = inside + strlen(inside);
		while (end > inside && isspace((unsigned char)end[-1]))
			*--end = 0;
		o->kind = O_MEM;
		o->base = o->index = o->seg = -1;
		o->scale = 1;
		o->rc = width;
		/* Intel RIP-relative symbols are common in address materialization
		 * (lea reg, [rip + symbol]) and map directly to the existing PC32
		 * relocation path. */
		plus = strchr(inside, '+');
		if (plus) {
			int64_t disp;
			*plus++ = 0;
			end = inside + strlen(inside);
			while (end > inside && isspace((unsigned char)end[-1]))
				*--end = 0;
			inside = (char *)as_skipws(inside);
			if (!strcasecmp(inside, "rip")) {
				o->rip = 1;
				o->hasdisp = 1;
				if (expr_mod(a, as_skipws(plus), &o->disp, &o->dmod)) {
					free(copy);
					return -1;
				}
			} else {
				if (as_expr_all(a, as_skipws(plus), &o->disp)
				|| !as_const(a, &o->disp, &disp)) {
					free(copy);
					return as_err(a, "unsupported Intel displacement '%s'", s);
				}
				o->hasdisp = 1;
			}
		}
		inside = (char *)as_skipws(inside);
		end = inside + strlen(inside);
		while (end > inside && isspace((unsigned char)end[-1]))
			*--end = 0;
		if (o->rip) {
			o->base = -1;
		} else if (parse_reg(inside, &rc, &rb) < 0 || rc != RC_GP64) {
			free(copy);
			return as_err(a, "unsupported Intel memory base '%s'", inside);
		} else {
			o->base = parse_reg(inside, &rc, &rb);
		}
	} else {
		end = p + strlen(p);
		while (end > p && isspace((unsigned char)end[-1]))
			*--end = 0;
		rc = parse_reg(p, &o->rc, &rb);
		if (rc >= 0) {
			o->kind = O_REG;
			o->reg = rc;
			o->rexbyte = rb;
		} else {
			AsVal v;
			int64_t value;
			if (expr_mod(a, p, &o->imm, &o->imod)) {
				free(copy);
				return -1;
			}
			v = o->imm;
			o->kind = o->imod == MOD_NONE && as_const(a, &v, &value)
				? O_IMM : O_LABEL;
		}
	}
	free(copy);
	return 0;
}

static int
amd64_directive(As *a, AsStmt *st, AsBuf *out, int final)
{
	const char *arg = as_skipws(st->args);
	(void)out;
	(void)final;
	if (!strcmp(st->op, ".intel_syntax")) {
		if (strcmp(arg, "noprefix"))
			return as_err(a, "only .intel_syntax noprefix is supported");
		a->intel_syntax = 1;
		return 1;
	}
	if (!strcmp(st->op, ".att_syntax")) {
		if (strcmp(arg, "prefix"))
			return as_err(a, "only .att_syntax prefix is supported");
		a->intel_syntax = 0;
		return 1;
	}
	return 0;
}

/* ── encoding ───────────────────────────────────────────────────────── */

static int
fits8(int64_t x)
{
	return x >= -128 && x <= 127;
}

static int
fits32(int64_t x)
{
	return x >= INT32_MIN && x <= INT32_MAX;
}

/* emit legacy prefixes, REX, opcode, ModRM/SIB/disp for reg field `r`
 * (register number or /digit) and r/m operand `m`. tail = number of
 * immediate bytes that will follow the displacement. */
static int
emit_rm(Ins *in, const uint8_t *opc, int nopc, int r, Op *m, int tail)
{
	As *a = in->a;
	AsBuf *out = in->out;
	int rex = 0x40 | (in->rexw ? 8 : 0) | (r & 8 ? 4 : 0);
	int need = in->rexw || (r & 8) || in->forcerex;
	int mod, rm, sib = -1, dsz = 0;
	int64_t d = 0;
	int symdisp = 0;
	int i;

	if (m->kind == O_REG || m->kind == O_IND_REG) {
		if (m->reg & 8)
			rex |= 1, need = 1;
		if (m->rexbyte)
			need = 1;
		mod = 3;
		rm = m->reg & 7;
	} else {
		if (m->base >= 8)
			rex |= 1, need = 1;
		if (m->index >= 8)
			rex |= 2, need = 1;
		if (m->hasdisp) {
			AsVal v = m->disp;
			if (m->dmod != MOD_NONE || !as_const(a, &v, &d))
				symdisp = 1;
		}
		if (m->rip) {
			mod = 0;
			rm = 5;
			dsz = 4;
		} else if (m->base < 0) {
			mod = 0;
			rm = 4;
			sib = ((m->index < 0 ? 4 : (m->index & 7)) << 3) | 5;
			switch (m->scale) {
			case 2: sib |= 0x40; break;
			case 4: sib |= 0x80; break;
			case 8: sib |= 0xc0; break;
			}
			dsz = 4;
		} else {
			if (symdisp) {
				mod = 2;
				dsz = 4;
			} else if (d == 0 && (m->base & 7) != 5) {
				mod = 0;
			} else if (fits8(d)) {
				mod = 1;
				dsz = 1;
			} else if (fits32(d)) {
				mod = 2;
				dsz = 4;
			} else
				return as_err(a, "displacement out of range");
			if (m->index >= 0 || (m->base & 7) == 4) {
				rm = 4;
				sib = ((m->index < 0 ? 4 : (m->index & 7)) << 3) | (m->base & 7);
				switch (m->scale) {
				case 2: sib |= 0x40; break;
				case 4: sib |= 0x80; break;
				case 8: sib |= 0xc0; break;
				}
			} else
				rm = m->base & 7;
		}
	}
	if (m->kind == O_MEM || m->kind == O_IND_MEM) {
		if (m->seg == 4)
			as_b8(out, 0x64);
		else if (m->seg == 5)
			as_b8(out, 0x65);
	}
	if (in->pfx66)
		as_b8(out, 0x66);
	if (in->pfxrep)
		as_b8(out, (uint8_t)in->pfxrep);
	if (need)
		as_b8(out, (uint8_t)rex);
	for (i = 0; i < nopc; i++)
		as_b8(out, opc[i]);
	as_b8(out, (uint8_t)(mod << 6 | (r & 7) << 3 | rm));
	if (sib >= 0)
		as_b8(out, (uint8_t)sib);
	if (dsz == 1)
		as_b8(out, (uint8_t)d);
	else if (dsz == 4) {
		if (symdisp || m->rip) {
			int kind;
			AsVal v = m->disp;
			if (!m->hasdisp)
				memset(&v, 0, sizeof v);
			switch (m->dmod) {
			case MOD_TPOFF: kind = FK_TPOFF32; break;
			case MOD_GOTTPOFF: kind = FK_GOTTPOFF; break;
			case MOD_TLSGD: kind = FK_TLSGD; break;
			case MOD_GOTPCREL:
				kind = need ? FK_REXGOTPCREL : FK_GOTPCREL;
				break;
			case MOD_NONE:
				kind = m->rip ? FK_PC32 : FK_ABS32S;
				break;
			default:
				return as_err(a, "bad relocation modifier on memory operand");
			}
			if (m->rip && kind != FK_GOTTPOFF && kind != FK_GOTPCREL
			&& kind != FK_REXGOTPCREL && kind != FK_PC32 && kind != FK_TLSGD)
				return as_err(a, "bad rip-relative operand");
			if (!m->rip && (kind == FK_GOTTPOFF || kind == FK_GOTPCREL
			|| kind == FK_REXGOTPCREL || kind == FK_TLSGD))
				return as_err(a, "GOT reference needs %%rip");
			as_fix(a, out, kind | tail << 8, &v);
			as_b32(out, 0);
		} else
			as_b32(out, (uint32_t)d);
	}
	return 0;
}

static int
emit_imm(Ins *in, Op *o, int size)
{
	As *a = in->a;
	int64_t x;
	AsVal v = o->imm;

	if (o->imod == MOD_NONE && as_const(a, &v, &x)) {
		int i;
		for (i = 0; i < size; i++)
			as_b8(in->out, (uint8_t)(x >> (8 * i)));
		return 0;
	}
	if (o->imod == MOD_TPOFF && size == 4) {
		as_fix(a, in->out, FK_TPOFF32, &o->imm);
		as_b32(in->out, 0);
		return 0;
	}
	if (o->imod != MOD_NONE)
		return as_err(a, "bad relocation modifier on immediate");
	switch (size) {
	case 1: as_fix(a, in->out, FK_ABS8, &o->imm); break;
	case 2: as_fix(a, in->out, FK_ABS16, &o->imm); break;
	case 4: as_fix(a, in->out, in->rexw ? FK_ABS32S : FK_ABS32, &o->imm); break;
	case 8: as_fix(a, in->out, FK_ABS64, &o->imm); break;
	}
	{
		int i;
		for (i = 0; i < size; i++)
			as_b8(in->out, 0);
	}
	return 0;
}

static int
imm_const(As *a, Op *o, int64_t *x)
{
	AsVal v = o->imm;
	return o->imod == MOD_NONE && as_const(a, &v, x);
}

/* an immediate as the operation size sees it: GAS folds $0xffffffff
 * in a 32-bit operation to -1 (and so may pick the imm8 form) */
static int
imm_sized(As *a, Op *o, int size, int64_t *x)
{
	if (!imm_const(a, o, x))
		return 0;
	if (size == 4 && *x >= 0 && *x <= (int64_t)UINT32_MAX)
		*x = (int32_t)(uint32_t)*x;
	else if (size == 2 && *x >= 0 && *x <= 0xffff)
		*x = (int16_t)(uint16_t)*x;
	return 1;
}

static int
opsize_rc(int rc)
{
	switch (rc) {
	case RC_GP8: return 1;
	case RC_GP16: return 2;
	case RC_GP32: return 4;
	case RC_GP64: return 8;
	}
	return 0;
}

static void
setsize(Ins *in, int size)
{
	in->pfx66 = size == 2;
	in->rexw = size == 8;
}

/* plain legacy opcode with no ModRM */
static void
emit_plain(Ins *in, const uint8_t *opc, int nopc, int rexb)
{
	int i;
	if (in->pfx66)
		as_b8(in->out, 0x66);
	if (in->pfxrep)
		as_b8(in->out, (uint8_t)in->pfxrep);
	if (in->rexw || rexb || in->forcerex)
		as_b8(in->out, (uint8_t)(0x40 | (in->rexw ? 8 : 0) | (rexb ? 1 : 0)));
	for (i = 0; i < nopc; i++)
		as_b8(in->out, opc[i]);
}

/* ── condition codes ────────────────────────────────────────────────── */

static int
cond(const char *s)
{
	static const struct { const char *n; int c; } t[] = {
		{"o",0},{"no",1},{"b",2},{"c",2},{"nae",2},{"ae",3},{"nb",3},
		{"nc",3},{"e",4},{"z",4},{"ne",5},{"nz",5},{"be",6},{"na",6},
		{"a",7},{"nbe",7},{"s",8},{"ns",9},{"p",10},{"pe",10},{"np",11},
		{"po",11},{"l",12},{"nge",12},{"ge",13},{"nl",13},{"le",14},
		{"ng",14},{"g",15},{"nle",15},
	};
	size_t i;
	for (i = 0; i < sizeof t / sizeof t[0]; i++)
		if (!strcmp(s, t[i].n))
			return t[i].c;
	return -1;
}

/* ── SSE / AVX tables ───────────────────────────────────────────────── */

enum { X_RM, X_RMI, X_STORE, X_GX, X_XG, X_SHIFT };

typedef struct Sse {
	const char *name;
	uint8_t pfx;     /* 0, 0x66, 0xf2, 0xf3 */
	uint8_t map;     /* 1: 0f, 2: 0f38, 3: 0f3a */
	uint8_t op;
	uint8_t kind;
	int8_t imm;      /* fixed imm8 (cmpps predicates), -1 none */
	uint8_t w;       /* REX.W / VEX.W */
	uint8_t shgrp;   /* shift-by-immediate group opcode (0x71/72/73) */
	uint8_t shdig;   /* its /digit */
} Sse;

static const Sse sse[] = {
	/* moves: load form; store/reg handled specially */
	{"movss", 0xf3, 1, 0x10, X_RM, -1, 0, 0, 0},
	{"movsd", 0xf2, 1, 0x10, X_RM, -1, 0, 0, 0},
	{"movaps", 0, 1, 0x28, X_RM, -1, 0, 0, 0},
	{"movapd", 0x66, 1, 0x28, X_RM, -1, 0, 0, 0},
	{"movups", 0, 1, 0x10, X_RM, -1, 0, 0, 0},
	{"movupd", 0x66, 1, 0x10, X_RM, -1, 0, 0, 0},
	{"movdqa", 0x66, 1, 0x6f, X_RM, -1, 0, 0, 0},
	{"movdqu", 0xf3, 1, 0x6f, X_RM, -1, 0, 0, 0},
	/* scalar/packed float arithmetic */
	{"addss", 0xf3, 1, 0x58, X_RM, -1, 0, 0, 0},
	{"addsd", 0xf2, 1, 0x58, X_RM, -1, 0, 0, 0},
	{"addps", 0, 1, 0x58, X_RM, -1, 0, 0, 0},
	{"addpd", 0x66, 1, 0x58, X_RM, -1, 0, 0, 0},
	{"mulss", 0xf3, 1, 0x59, X_RM, -1, 0, 0, 0},
	{"mulsd", 0xf2, 1, 0x59, X_RM, -1, 0, 0, 0},
	{"mulps", 0, 1, 0x59, X_RM, -1, 0, 0, 0},
	{"mulpd", 0x66, 1, 0x59, X_RM, -1, 0, 0, 0},
	{"subss", 0xf3, 1, 0x5c, X_RM, -1, 0, 0, 0},
	{"subsd", 0xf2, 1, 0x5c, X_RM, -1, 0, 0, 0},
	{"subps", 0, 1, 0x5c, X_RM, -1, 0, 0, 0},
	{"subpd", 0x66, 1, 0x5c, X_RM, -1, 0, 0, 0},
	{"minss", 0xf3, 1, 0x5d, X_RM, -1, 0, 0, 0},
	{"minsd", 0xf2, 1, 0x5d, X_RM, -1, 0, 0, 0},
	{"minps", 0, 1, 0x5d, X_RM, -1, 0, 0, 0},
	{"minpd", 0x66, 1, 0x5d, X_RM, -1, 0, 0, 0},
	{"divss", 0xf3, 1, 0x5e, X_RM, -1, 0, 0, 0},
	{"divsd", 0xf2, 1, 0x5e, X_RM, -1, 0, 0, 0},
	{"divps", 0, 1, 0x5e, X_RM, -1, 0, 0, 0},
	{"divpd", 0x66, 1, 0x5e, X_RM, -1, 0, 0, 0},
	{"maxss", 0xf3, 1, 0x5f, X_RM, -1, 0, 0, 0},
	{"maxsd", 0xf2, 1, 0x5f, X_RM, -1, 0, 0, 0},
	{"maxps", 0, 1, 0x5f, X_RM, -1, 0, 0, 0},
	{"maxpd", 0x66, 1, 0x5f, X_RM, -1, 0, 0, 0},
	{"sqrtss", 0xf3, 1, 0x51, X_RM, -1, 0, 0, 0},
	{"sqrtsd", 0xf2, 1, 0x51, X_RM, -1, 0, 0, 0},
	{"sqrtps", 0, 1, 0x51, X_RM, -1, 0, 0, 0},
	{"sqrtpd", 0x66, 1, 0x51, X_RM, -1, 0, 0, 0},
	{"andps", 0, 1, 0x54, X_RM, -1, 0, 0, 0},
	{"andpd", 0x66, 1, 0x54, X_RM, -1, 0, 0, 0},
	{"andnps", 0, 1, 0x55, X_RM, -1, 0, 0, 0},
	{"andnpd", 0x66, 1, 0x55, X_RM, -1, 0, 0, 0},
	{"orps", 0, 1, 0x56, X_RM, -1, 0, 0, 0},
	{"orpd", 0x66, 1, 0x56, X_RM, -1, 0, 0, 0},
	{"xorps", 0, 1, 0x57, X_RM, -1, 0, 0, 0},
	{"xorpd", 0x66, 1, 0x57, X_RM, -1, 0, 0, 0},
	{"unpcklps", 0, 1, 0x14, X_RM, -1, 0, 0, 0},
	{"unpcklpd", 0x66, 1, 0x14, X_RM, -1, 0, 0, 0},
	{"unpckhps", 0, 1, 0x15, X_RM, -1, 0, 0, 0},
	{"unpckhpd", 0x66, 1, 0x15, X_RM, -1, 0, 0, 0},
	{"movhlps", 0, 1, 0x12, X_RM, -1, 0, 0, 0},
	{"movlhps", 0, 1, 0x16, X_RM, -1, 0, 0, 0},
	{"ucomiss", 0, 1, 0x2e, X_RM, -1, 0, 0, 0},
	{"ucomisd", 0x66, 1, 0x2e, X_RM, -1, 0, 0, 0},
	{"comiss", 0, 1, 0x2f, X_RM, -1, 0, 0, 0},
	{"comisd", 0x66, 1, 0x2f, X_RM, -1, 0, 0, 0},
	{"cvtss2sd", 0xf3, 1, 0x5a, X_RM, -1, 0, 0, 0},
	{"cvtsd2ss", 0xf2, 1, 0x5a, X_RM, -1, 0, 0, 0},
	{"cvtdq2ps", 0, 1, 0x5b, X_RM, -1, 0, 0, 0},
	{"cvttps2dq", 0xf3, 1, 0x5b, X_RM, -1, 0, 0, 0},
	{"shufps", 0, 1, 0xc6, X_RMI, -1, 0, 0, 0},
	{"shufpd", 0x66, 1, 0xc6, X_RMI, -1, 0, 0, 0},
	{"pshufd", 0x66, 1, 0x70, X_RMI, -1, 0, 0, 0},
	{"pshuflw", 0xf2, 1, 0x70, X_RMI, -1, 0, 0, 0},
	{"pshufhw", 0xf3, 1, 0x70, X_RMI, -1, 0, 0, 0},
	/* packed integer */
	{"paddb", 0x66, 1, 0xfc, X_RM, -1, 0, 0, 0},
	{"paddw", 0x66, 1, 0xfd, X_RM, -1, 0, 0, 0},
	{"paddd", 0x66, 1, 0xfe, X_RM, -1, 0, 0, 0},
	{"paddq", 0x66, 1, 0xd4, X_RM, -1, 0, 0, 0},
	{"psubb", 0x66, 1, 0xf8, X_RM, -1, 0, 0, 0},
	{"psubw", 0x66, 1, 0xf9, X_RM, -1, 0, 0, 0},
	{"psubd", 0x66, 1, 0xfa, X_RM, -1, 0, 0, 0},
	{"psubq", 0x66, 1, 0xfb, X_RM, -1, 0, 0, 0},
	{"pmullw", 0x66, 1, 0xd5, X_RM, -1, 0, 0, 0},
	{"pmulhw", 0x66, 1, 0xe5, X_RM, -1, 0, 0, 0},
	{"pmuludq", 0x66, 1, 0xf4, X_RM, -1, 0, 0, 0},
	{"pand", 0x66, 1, 0xdb, X_RM, -1, 0, 0, 0},
	{"pandn", 0x66, 1, 0xdf, X_RM, -1, 0, 0, 0},
	{"por", 0x66, 1, 0xeb, X_RM, -1, 0, 0, 0},
	{"pxor", 0x66, 1, 0xef, X_RM, -1, 0, 0, 0},
	{"pcmpeqb", 0x66, 1, 0x74, X_RM, -1, 0, 0, 0},
	{"pcmpeqw", 0x66, 1, 0x75, X_RM, -1, 0, 0, 0},
	{"pcmpeqd", 0x66, 1, 0x76, X_RM, -1, 0, 0, 0},
	{"pcmpgtb", 0x66, 1, 0x64, X_RM, -1, 0, 0, 0},
	{"pcmpgtw", 0x66, 1, 0x65, X_RM, -1, 0, 0, 0},
	{"pcmpgtd", 0x66, 1, 0x66, X_RM, -1, 0, 0, 0},
	{"punpcklbw", 0x66, 1, 0x60, X_RM, -1, 0, 0, 0},
	{"punpcklwd", 0x66, 1, 0x61, X_RM, -1, 0, 0, 0},
	{"punpckldq", 0x66, 1, 0x62, X_RM, -1, 0, 0, 0},
	{"punpcklqdq", 0x66, 1, 0x6c, X_RM, -1, 0, 0, 0},
	{"punpckhbw", 0x66, 1, 0x68, X_RM, -1, 0, 0, 0},
	{"punpckhwd", 0x66, 1, 0x69, X_RM, -1, 0, 0, 0},
	{"punpckhdq", 0x66, 1, 0x6a, X_RM, -1, 0, 0, 0},
	{"punpckhqdq", 0x66, 1, 0x6d, X_RM, -1, 0, 0, 0},
	{"packsswb", 0x66, 1, 0x63, X_RM, -1, 0, 0, 0},
	{"packssdw", 0x66, 1, 0x6b, X_RM, -1, 0, 0, 0},
	{"packuswb", 0x66, 1, 0x67, X_RM, -1, 0, 0, 0},
	{"pminub", 0x66, 1, 0xda, X_RM, -1, 0, 0, 0},
	{"pmaxub", 0x66, 1, 0xde, X_RM, -1, 0, 0, 0},
	{"pminsw", 0x66, 1, 0xea, X_RM, -1, 0, 0, 0},
	{"pmaxsw", 0x66, 1, 0xee, X_RM, -1, 0, 0, 0},
	{"pavgb", 0x66, 1, 0xe0, X_RM, -1, 0, 0, 0},
	{"pavgw", 0x66, 1, 0xe3, X_RM, -1, 0, 0, 0},
	{"psadbw", 0x66, 1, 0xf6, X_RM, -1, 0, 0, 0},
	{"pmulld", 0x66, 2, 0x40, X_RM, -1, 0, 0, 0},
	{"pcmpeqq", 0x66, 2, 0x29, X_RM, -1, 0, 0, 0},
	{"pcmpgtq", 0x66, 2, 0x37, X_RM, -1, 0, 0, 0},
	{"pminsb", 0x66, 2, 0x38, X_RM, -1, 0, 0, 0},
	{"pminsd", 0x66, 2, 0x39, X_RM, -1, 0, 0, 0},
	{"pminuw", 0x66, 2, 0x3a, X_RM, -1, 0, 0, 0},
	{"pminud", 0x66, 2, 0x3b, X_RM, -1, 0, 0, 0},
	{"pmaxsb", 0x66, 2, 0x3c, X_RM, -1, 0, 0, 0},
	{"pmaxsd", 0x66, 2, 0x3d, X_RM, -1, 0, 0, 0},
	{"pmaxuw", 0x66, 2, 0x3e, X_RM, -1, 0, 0, 0},
	{"pmaxud", 0x66, 2, 0x3f, X_RM, -1, 0, 0, 0},
	{"pshufb", 0x66, 2, 0x00, X_RM, -1, 0, 0, 0},
	{"pabsb", 0x66, 2, 0x1c, X_RM, -1, 0, 0, 0},
	{"pabsw", 0x66, 2, 0x1d, X_RM, -1, 0, 0, 0},
	{"pabsd", 0x66, 2, 0x1e, X_RM, -1, 0, 0, 0},
	{"packusdw", 0x66, 2, 0x2b, X_RM, -1, 0, 0, 0},
	{"pmovsxbw", 0x66, 2, 0x20, X_RM, -1, 0, 0, 0},
	{"pmovsxbd", 0x66, 2, 0x21, X_RM, -1, 0, 0, 0},
	{"pmovsxbq", 0x66, 2, 0x22, X_RM, -1, 0, 0, 0},
	{"pmovsxwd", 0x66, 2, 0x23, X_RM, -1, 0, 0, 0},
	{"pmovsxwq", 0x66, 2, 0x24, X_RM, -1, 0, 0, 0},
	{"pmovsxdq", 0x66, 2, 0x25, X_RM, -1, 0, 0, 0},
	/* shifts: by xmm count, or by immediate (group form) */
	{"psrlw", 0x66, 1, 0xd1, X_SHIFT, -1, 0, 0x71, 2},
	{"psrld", 0x66, 1, 0xd2, X_SHIFT, -1, 0, 0x72, 2},
	{"psrlq", 0x66, 1, 0xd3, X_SHIFT, -1, 0, 0x73, 2},
	{"psraw", 0x66, 1, 0xe1, X_SHIFT, -1, 0, 0x71, 4},
	{"psrad", 0x66, 1, 0xe2, X_SHIFT, -1, 0, 0x72, 4},
	{"psllw", 0x66, 1, 0xf1, X_SHIFT, -1, 0, 0x71, 6},
	{"pslld", 0x66, 1, 0xf2, X_SHIFT, -1, 0, 0x72, 6},
	{"psllq", 0x66, 1, 0xf3, X_SHIFT, -1, 0, 0x73, 6},
	{"psrldq", 0x66, 1, 0, X_SHIFT, -1, 0, 0x73, 3},
	{"pslldq", 0x66, 1, 0, X_SHIFT, -1, 0, 0x73, 7},
	/* AVX2-only variable shifts (VEX encoded) */
	{"psllvd", 0x66, 2, 0x47, X_RM, -1, 0, 0, 0},
	{"psllvq", 0x66, 2, 0x47, X_RM, -1, 1, 0, 0},
	{"psrlvd", 0x66, 2, 0x45, X_RM, -1, 0, 0, 0},
	{"psrlvq", 0x66, 2, 0x45, X_RM, -1, 1, 0, 0},
	{"psravd", 0x66, 2, 0x46, X_RM, -1, 0, 0, 0},
	/* gpr <- xmm */
	{"pmovmskb", 0x66, 1, 0xd7, X_GX, -1, 0, 0, 0},
	{"movmskps", 0, 1, 0x50, X_GX, -1, 0, 0, 0},
	{"movmskpd", 0x66, 1, 0x50, X_GX, -1, 0, 0, 0},
	{"cvttss2si", 0xf3, 1, 0x2c, X_GX, -1, 0, 0, 0},
	{"cvttsd2si", 0xf2, 1, 0x2c, X_GX, -1, 0, 0, 0},
	{"cvtss2si", 0xf3, 1, 0x2d, X_GX, -1, 0, 0, 0},
	{"cvtsd2si", 0xf2, 1, 0x2d, X_GX, -1, 0, 0, 0},
	{"pextrw", 0x66, 1, 0xc5, X_GX, -1, 0, 0, 0},
	/* xmm <- gpr */
	{"cvtsi2ss", 0xf3, 1, 0x2a, X_XG, -1, 0, 0, 0},
	{"cvtsi2sd", 0xf2, 1, 0x2a, X_XG, -1, 0, 0, 0},
	{"pinsrw", 0x66, 1, 0xc4, X_XG, -1, 0, 0, 0},
	{0},
};

static const struct { const char *n; int pred; } cmppred[] = {
	{"eq",0},{"lt",1},{"le",2},{"unord",3},{"neq",4},{"nlt",5},{"nle",6},{"ord",7},
};

static const Sse *
find_sse(const char *n)
{
	const Sse *s;
	for (s = sse; s->name; s++)
		if (!strcmp(s->name, n))
			return s;
	return 0;
}

/* legacy SSE: [pfx] [REX] 0f [38|3a] op modrm */
static int
sse_rm(Ins *in, const Sse *s, uint8_t op, int r, Op *m, int tail)
{
	uint8_t opc[3];
	int n = 0;
	in->pfx66 = s->pfx == 0x66;
	in->pfxrep = s->pfx == 0xf2 || s->pfx == 0xf3 ? s->pfx : 0;
	opc[n++] = 0x0f;
	if (s->map == 2)
		opc[n++] = 0x38;
	else if (s->map == 3)
		opc[n++] = 0x3a;
	opc[n++] = op;
	return emit_rm(in, opc, n, r, m, tail);
}

/* VEX: vvvv is the extra source (or -1), L 0/1 */
static int
vex_rm(Ins *in, int pfx, int map, int w, int l, uint8_t op, int r, int vvvv,
	Op *m, int tail)
{
	As *a = in->a;
	AsBuf *out = in->out;
	int R = (r & 8) != 0, X = 0, B = 0, pp;
	int mod, rm, sib = -1, dsz = 0, symdisp = 0;
	int64_t d = 0;

	pp = pfx == 0x66 ? 1 : pfx == 0xf3 ? 2 : pfx == 0xf2 ? 3 : 0;
	if (vvvv < 0)
		vvvv = 0;
	if (m->kind == O_REG) {
		B = (m->reg & 8) != 0;
		mod = 3;
		rm = m->reg & 7;
	} else {
		/* reuse emit_rm's addressing by building into a temp: simpler to
		 * duplicate the subset VEX needs */
		if (m->base >= 8) B = 1;
		if (m->index >= 8) X = 1;
		if (m->hasdisp) {
			AsVal v = m->disp;
			if (m->dmod != MOD_NONE || !as_const(a, &v, &d))
				symdisp = 1;
		}
		if (m->rip) {
			mod = 0; rm = 5; dsz = 4;
		} else if (m->base < 0) {
			mod = 0; rm = 4; dsz = 4;
			sib = ((m->index < 0 ? 4 : (m->index & 7)) << 3) | 5;
			sib |= (m->scale == 2 ? 1 : m->scale == 4 ? 2 : m->scale == 8 ? 3 : 0) << 6;
		} else {
			if (symdisp) { mod = 2; dsz = 4; }
			else if (d == 0 && (m->base & 7) != 5) mod = 0;
			else if (fits8(d)) { mod = 1; dsz = 1; }
			else { mod = 2; dsz = 4; }
			if (m->index >= 0 || (m->base & 7) == 4) {
				rm = 4;
				sib = ((m->index < 0 ? 4 : (m->index & 7)) << 3) | (m->base & 7);
				sib |= (m->scale == 2 ? 1 : m->scale == 4 ? 2 : m->scale == 8 ? 3 : 0) << 6;
			} else
				rm = m->base & 7;
		}
	}
	if (map == 1 && !w && !X && !B) {
		as_b8(out, 0xc5);
		as_b8(out, (uint8_t)((!R) << 7 | ((~vvvv) & 15) << 3 | l << 2 | pp));
	} else {
		as_b8(out, 0xc4);
		as_b8(out, (uint8_t)((!R) << 7 | (!X) << 6 | (!B) << 5 | map));
		as_b8(out, (uint8_t)(w << 7 | ((~vvvv) & 15) << 3 | l << 2 | pp));
	}
	as_b8(out, op);
	as_b8(out, (uint8_t)(mod << 6 | (r & 7) << 3 | rm));
	if (sib >= 0)
		as_b8(out, (uint8_t)sib);
	if (dsz == 1)
		as_b8(out, (uint8_t)d);
	else if (dsz == 4) {
		if (symdisp || m->rip) {
			AsVal v = m->disp;
			if (!m->hasdisp)
				memset(&v, 0, sizeof v);
			if (m->dmod != MOD_NONE)
				return as_err(a, "relocation modifier in a VEX operand");
			as_fix(a, out, (m->rip ? FK_PC32 : FK_ABS32S) | tail << 8, &v);
			as_b32(out, 0);
		} else
			as_b32(out, (uint32_t)d);
	}
	return 0;
}

static int
isx(Op *o)
{
	return o->kind == O_REG && (o->rc == RC_XMM || o->rc == RC_YMM);
}

static int
isgp(Op *o)
{
	return o->kind == O_REG && o->rc >= RC_GP8 && o->rc <= RC_GP64;
}

static int
ismem(Op *o)
{
	return o->kind == O_MEM;
}

static int
imm8_of(Ins *in, Op *o, int *x)
{
	int64_t v;
	if (o->kind != O_IMM || !imm_const(in->a, o, &v))
		return as_err(in->a, "expected a constant immediate");
	*x = (int)(v & 0xff);
	return 0;
}

/* SSE (legacy encoded) instructions; returns 1 if handled */
static int
enc_sse(Ins *in, const char *mn, Op *o, int n)
{
	As *a = in->a;
	const Sse *s = 0;
	char base[32];
	int pred = -1;
	size_t k;

	/* cmp<pred>{ps,pd,ss,sd} */
	if (!strncmp(mn, "cmp", 3) && strlen(mn) > 5) {
		size_t l = strlen(mn);
		const char *sfx = mn + l - 2;
		if (!strcmp(sfx, "ps") || !strcmp(sfx, "pd") || !strcmp(sfx, "ss")
		|| !strcmp(sfx, "sd")) {
			for (k = 0; k < sizeof cmppred / sizeof cmppred[0]; k++)
				if (strlen(cmppred[k].n) == l - 5
				&& !strncmp(mn + 3, cmppred[k].n, l - 5))
					pred = cmppred[k].pred;
			if (pred >= 0) {
				static const Sse c[] = {
					{"ps", 0, 1, 0xc2, X_RM, -1, 0, 0, 0},
					{"pd", 0x66, 1, 0xc2, X_RM, -1, 0, 0, 0},
					{"ss", 0xf3, 1, 0xc2, X_RM, -1, 0, 0, 0},
					{"sd", 0xf2, 1, 0xc2, X_RM, -1, 0, 0, 0},
				};
				for (k = 0; k < 4; k++)
					if (!strcmp(c[k].name, sfx))
						s = &c[k];
				if (n != 2 || !isx(&o[1]) || !(isx(&o[0]) || ismem(&o[0])))
					return as_err(a, "bad operands");
				if (sse_rm(in, s, 0xc2, o[1].reg, &o[0], 1))
					return -1;
				as_b8(in->out, (uint8_t)pred);
				return 1;
			}
		}
	}
	/* movq / movd between xmm and gpr/mem */
	if (!strcmp(mn, "movq") || !strcmp(mn, "movd")) {
		int q = mn[3] == 'q';
		if (n == 2 && (isx(&o[0]) || isx(&o[1]))) {
			static const Sse p66 = {"", 0x66, 1, 0, X_RM, -1, 0, 0, 0};
			static const Sse pf3 = {"", 0xf3, 1, 0, X_RM, -1, 0, 0, 0};
			if (isx(&o[0]) && isx(&o[1])) {
				if (!q)
					return as_err(a, "movd between xmm registers");
				return sse_rm(in, &pf3, 0x7e, o[1].reg, &o[0], 0) ? -1 : 1;
			}
			if (isx(&o[1])) { /* gpr/mem -> xmm */
				if (ismem(&o[0]) && q)
					return sse_rm(in, &pf3, 0x7e, o[1].reg, &o[0], 0) ? -1 : 1;
				in->rexw = q;
				return sse_rm(in, &p66, 0x6e, o[1].reg, &o[0], 0) ? -1 : 1;
			}
			/* xmm -> gpr/mem */
			if (ismem(&o[1]) && q)
				return sse_rm(in, &p66, 0xd6, o[0].reg, &o[1], 0) ? -1 : 1;
			in->rexw = q;
			return sse_rm(in, &p66, 0x7e, o[0].reg, &o[1], 0) ? -1 : 1;
		}
		return 0;
	}
	/* cvtsi2s{s,d}{l,q} */
	snprintf(base, sizeof base, "%s", mn);
	if ((!strncmp(mn, "cvtsi2ss", 8) || !strncmp(mn, "cvtsi2sd", 8)) && mn[8]) {
		base[8] = 0;
		in->rexw = mn[8] == 'q';
	}
	if ((!strncmp(mn, "cvttss2si", 9) || !strncmp(mn, "cvttsd2si", 9)) && mn[9]) {
		base[9] = 0;
		in->rexw = mn[9] == 'q';
	}
	s = find_sse(base);
	if (!s)
		return 0;
	if (s->map == 2 && s->w)
		return as_err(a, "'%s' needs AVX2 (use the v-form)", mn);
	switch (s->kind) {
	case X_RM:
		if (n != 2 || !isx(&o[1])) {
			/* store forms */
			if (n == 2 && isx(&o[0]) && ismem(&o[1])) {
				uint8_t op;
				if (!strcmp(mn, "movss") || !strcmp(mn, "movsd")
				|| !strcmp(mn, "movups") || !strcmp(mn, "movupd"))
					op = 0x11;
				else if (!strcmp(mn, "movaps") || !strcmp(mn, "movapd"))
					op = 0x29;
				else if (!strcmp(mn, "movdqa") || !strcmp(mn, "movdqu"))
					op = 0x7f;
				else
					return as_err(a, "bad operands");
				return sse_rm(in, s, op, o[0].reg, &o[1], 0) ? -1 : 1;
			}
			return as_err(a, "bad operands");
		}
		if (!isx(&o[0]) && !ismem(&o[0]))
			return as_err(a, "bad operands");
		return sse_rm(in, s, s->op, o[1].reg, &o[0], 0) ? -1 : 1;
	case X_RMI: {
		int x;
		if (n != 3 || !isx(&o[2]) || imm8_of(in, &o[0], &x))
			return a->errors ? -1 : as_err(a, "bad operands");
		if (sse_rm(in, s, s->op, o[2].reg, &o[1], 1))
			return -1;
		as_b8(in->out, (uint8_t)x);
		return 1;
	}
	case X_SHIFT:
		if (n != 2 || !isx(&o[1]))
			return as_err(a, "bad operands");
		if (o[0].kind == O_IMM) {
			int x;
			Op r = o[1];
			if (imm8_of(in, &o[0], &x))
				return -1;
			if (sse_rm(in, s, s->shgrp, s->shdig, &r, 1))
				return -1;
			as_b8(in->out, (uint8_t)x);
			return 1;
		}
		if (!s->op)
			return as_err(a, "bad operands");
		return sse_rm(in, s, s->op, o[1].reg, &o[0], 0) ? -1 : 1;
	case X_GX: /* gpr dst in reg field */
		if (!strcmp(mn, "pextrw")) {
			int x;
			if (n != 3 || !isgp(&o[2]) || !isx(&o[1]) || imm8_of(in, &o[0], &x))
				return a->errors ? -1 : as_err(a, "bad operands");
			if (sse_rm(in, s, s->op, o[2].reg, &o[1], 1))
				return -1;
			as_b8(in->out, (uint8_t)x);
			return 1;
		}
		if (n != 2 || !isgp(&o[1]))
			return as_err(a, "bad operands");
		if (o[1].rc == RC_GP64 && s->op == 0x2c)
			in->rexw = 1;
		return sse_rm(in, s, s->op, o[1].reg, &o[0], 0) ? -1 : 1;
	case X_XG:
		if (!strcmp(mn, "pinsrw")) {
			int x;
			if (n != 3 || !isx(&o[2]) || imm8_of(in, &o[0], &x))
				return a->errors ? -1 : as_err(a, "bad operands");
			if (sse_rm(in, s, s->op, o[2].reg, &o[1], 1))
				return -1;
			as_b8(in->out, (uint8_t)x);
			return 1;
		}
		if (n != 2 || !isx(&o[1]))
			return as_err(a, "bad operands");
		if (isgp(&o[0]) && o[0].rc == RC_GP64)
			in->rexw = 1;
		return sse_rm(in, s, s->op, o[1].reg, &o[0], 0) ? -1 : 1;
	}
	return 0;
}

/* AVX (VEX encoded) instructions; returns 1 if handled */
static int
enc_avx(Ins *in, const char *mn, Op *o, int n)
{
	As *a = in->a;
	const Sse *s;
	int l;
	static const struct {
		const char *n;
		uint8_t pfx, map, op, w;
	} bc[] = {
		{"pbroadcastb", 0x66, 2, 0x78, 0}, {"pbroadcastw", 0x66, 2, 0x79, 0},
		{"pbroadcastd", 0x66, 2, 0x58, 0}, {"pbroadcastq", 0x66, 2, 0x59, 0},
		{"broadcastss", 0x66, 2, 0x18, 0}, {"broadcastsd", 0x66, 2, 0x19, 0},
	};
	size_t k;

	if (mn[0] != 'v')
		return 0;
	mn++;
	if (!strcmp(mn, "zeroupper")) {
		as_b8(in->out, 0xc5); as_b8(in->out, 0xf8); as_b8(in->out, 0x77);
		return 1;
	}
	if (!strcmp(mn, "extracti128")) {
		int x;
		if (n != 3 || imm8_of(in, &o[0], &x) || !isx(&o[1]))
			return a->errors ? -1 : as_err(a, "bad operands");
		if (vex_rm(in, 0x66, 3, 0, 1, 0x39, o[1].reg, -1, &o[2], 1))
			return -1;
		as_b8(in->out, (uint8_t)x);
		return 1;
	}
	if (!strcmp(mn, "inserti128")) {
		int x;
		if (n != 4 || imm8_of(in, &o[0], &x) || !isx(&o[2]) || !isx(&o[3]))
			return a->errors ? -1 : as_err(a, "bad operands");
		if (vex_rm(in, 0x66, 3, 0, 1, 0x38, o[3].reg, o[2].reg, &o[1], 1))
			return -1;
		as_b8(in->out, (uint8_t)x);
		return 1;
	}
	if (!strcmp(mn, "movq") || !strcmp(mn, "movd")) {
		int q = mn[3] == 'q';
		if (n != 2 || !isx(&o[1]) || !isgp(&o[0]))
			return as_err(a, "bad operands");
		return vex_rm(in, 0x66, 1, q, 0, 0x6e, o[1].reg, -1, &o[0], 0) ? -1 : 1;
	}
	if (!strcmp(mn, "pinsrw")) {
		int x;
		if (n != 4 || imm8_of(in, &o[0], &x) || !isx(&o[2]) || !isx(&o[3]))
			return a->errors ? -1 : as_err(a, "bad operands");
		if (vex_rm(in, 0x66, 1, 0, 0, 0xc4, o[3].reg, o[2].reg, &o[1], 1))
			return -1;
		as_b8(in->out, (uint8_t)x);
		return 1;
	}
	if (!strcmp(mn, "pmovmskb")) {
		if (n != 2 || !isx(&o[0]) || !isgp(&o[1]))
			return as_err(a, "bad operands");
		return vex_rm(in, 0x66, 1, 0, o[0].rc == RC_YMM, 0xd7, o[1].reg, -1,
			&o[0], 0) ? -1 : 1;
	}
	for (k = 0; k < sizeof bc / sizeof bc[0]; k++)
		if (!strcmp(mn, bc[k].n)) {
			if (n != 2 || !isx(&o[1]))
				return as_err(a, "bad operands");
			return vex_rm(in, bc[k].pfx, bc[k].map, bc[k].w,
				o[1].rc == RC_YMM, bc[k].op, o[1].reg, -1, &o[0], 0) ? -1 : 1;
		}
	if (!strncmp(mn, "pmovsx", 6)) {
		s = find_sse(mn);
		if (!s || n != 2 || !isx(&o[1]))
			return as_err(a, "bad operands");
		return vex_rm(in, s->pfx, s->map, 0, o[1].rc == RC_YMM, s->op,
			o[1].reg, -1, &o[0], 0) ? -1 : 1;
	}
	if (!strcmp(mn, "movaps") || !strcmp(mn, "movdqu") || !strcmp(mn, "movdqa")
	|| !strcmp(mn, "movups")) {
		int pfx = mn[3] == 'a' && mn[4] == 'p' ? 0 : mn[3] == 'u' && mn[4] == 'p' ? 0
			: mn[5] == 'u' ? 0xf3 : 0x66;
		int ld = mn[3] == 'a' && mn[4] == 'p' ? 0x28 : mn[4] == 'p' ? 0x10 : 0x6f;
		int stv = ld == 0x28 ? 0x29 : ld == 0x10 ? 0x11 : 0x7f;
		if (n != 2)
			return as_err(a, "bad operands");
		if (isx(&o[1]))
			return vex_rm(in, pfx, 1, 0, o[1].rc == RC_YMM, (uint8_t)ld,
				o[1].reg, -1, &o[0], 0) ? -1 : 1;
		if (isx(&o[0]) && ismem(&o[1]))
			return vex_rm(in, pfx, 1, 0, o[0].rc == RC_YMM, (uint8_t)stv,
				o[0].reg, -1, &o[1], 0) ? -1 : 1;
		return as_err(a, "bad operands");
	}
	if (!strcmp(mn, "psrldq") || !strcmp(mn, "pslldq")) {
		int x;
		Op r;
		if (n != 3 || imm8_of(in, &o[0], &x) || !isx(&o[1]) || !isx(&o[2]))
			return a->errors ? -1 : as_err(a, "bad operands");
		r = o[1];
		if (vex_rm(in, 0x66, 1, 0, o[2].rc == RC_YMM, 0x73,
			mn[2] == 'r' ? 3 : 7, o[2].reg, &r, 1))
			return -1;
		as_b8(in->out, (uint8_t)x);
		return 1;
	}
	/* three-operand: v<op> src2, src1, dst (and imm forms) */
	s = find_sse(mn);
	if (!s && !strncmp(mn, "cmp", 3))
		return as_err(a, "VEX compare forms are not supported");
	if (!s)
		return as_err(a, "unsupported AVX instruction 'v%s'", mn);
	if (s->kind == X_RMI) {
		int x;
		if (n != 4 || imm8_of(in, &o[0], &x) || !isx(&o[2]) || !isx(&o[3]))
			return a->errors ? -1 : as_err(a, "bad operands");
		l = o[3].rc == RC_YMM;
		if (vex_rm(in, s->pfx, s->map, s->w, l, s->op, o[3].reg, o[2].reg,
			&o[1], 1))
			return -1;
		as_b8(in->out, (uint8_t)x);
		return 1;
	}
	if (s->kind == X_SHIFT && n == 3 && o[0].kind == O_IMM) {
		int x;
		Op r = o[1];
		if (imm8_of(in, &o[0], &x) || !isx(&o[1]) || !isx(&o[2]))
			return a->errors ? -1 : as_err(a, "bad operands");
		if (vex_rm(in, 0x66, 1, 0, o[2].rc == RC_YMM, s->shgrp, s->shdig,
			o[2].reg, &r, 1))
			return -1;
		as_b8(in->out, (uint8_t)x);
		return 1;
	}
	if ((s->kind != X_RM && s->kind != X_SHIFT) || n != 3 || !isx(&o[1]) || !isx(&o[2]))
		return as_err(a, "bad operands for 'v%s'", mn);
	l = o[2].rc == RC_YMM;
	return vex_rm(in, s->pfx, s->map, s->w, l, s->op, o[2].reg, o[1].reg,
		&o[0], 0) ? -1 : 1;
}

/* ── integer instructions ───────────────────────────────────────────── */

static int
infer_size(Op *o, int n)
{
	int i;
	for (i = n - 1; i >= 0; i--)
		if (isgp(&o[i]) || (ismem(&o[i]) && o[i].rc))
			return opsize_rc(o[i].rc);
	return 0;
}

static int
check_size(As *a, Op *o, int n, int size)
{
	int i;
	for (i = 0; i < n; i++)
		if ((isgp(&o[i]) || (ismem(&o[i]) && o[i].rc))
		&& opsize_rc(o[i].rc) != size)
			return as_err(a, "operand size mismatch");
	return 0;
}

static int
need_byte_rex(Op *o, int n)
{
	int i;
	for (i = 0; i < n; i++)
		if (o[i].kind == O_REG && o[i].rexbyte)
			return 1;
	return 0;
}

static int
is_acc(Op *o)
{
	return isgp(o) && o->reg == 0;
}

static int
branch(Ins *in, AsStmt *st, int cc, int call, Op *t)
{
	As *a = in->a;
	AsBuf *out = in->out;
	int64_t delta;

	if (t->kind == O_IND_REG || t->kind == O_IND_MEM) {
		Op m = *t;
		static const uint8_t ff = 0xff;
		if (cc >= 0)
			return as_err(a, "indirect conditional jump");
		m.kind = t->kind == O_IND_REG ? O_REG : O_MEM;
		if (m.kind == O_REG && m.rc != RC_GP64)
			return as_err(a, "indirect target must be a 64-bit register");
		return emit_rm(in, &ff, 1, call ? 2 : 4, &m, 0);
	}
	if (t->kind != O_LABEL)
		return as_err(a, "bad branch target");
	if (t->imod != MOD_NONE && t->imod != MOD_PLT)
		return as_err(a, "bad relocation modifier on branch");
	if (call) {
		as_b8(out, 0xe8);
		as_fix(a, out, FK_CALL32, &t->imm);
		as_b32(out, 0);
		return 0;
	}
	/* relaxation: start short, go long (for good) once the target is
	 * out of rel8 range or not a local label in this section */
	st->fixed = 0;
	if (!st->relax) {
		AsVal v = t->imm;
		AsSym *s = v.add;
		if (s && !s->defined && a->pass > 0)
			as_undefreads++;  /* placed later: as_flush must not decide now */
		if (!s || v.sub || !as_sym_local(s)
		|| (s->defined && s->sec != a->cursec)
		|| (!s->defined && a->pass > 0)
		|| (!s->defined && !(s->name[0] == '.' && s->name[1] == 'L')))
			st->relax = 1;
		else if (s->defined && a->pass > 0) {
			/* pass 0 lays every local branch out short, as GAS's
			 * initial frag layout does; growth starts in pass 1 */
			int64_t ta;
			if (as_label_addr(a, s, &ta)) {
				delta = ta + v.off - (int64_t)(as_pc(a) + 2);
				if (!fits8(delta))
					st->relax = 1;
			}
		}
	}
	if (!st->relax) {
		as_b8(out, cc < 0 ? 0xeb : (uint8_t)(0x70 + cc));
		as_fix(a, out, FK_REL8, &t->imm);
		as_b8(out, 0);
		return 0;
	}
	if (cc < 0)
		as_b8(out, 0xe9);
	else {
		as_b8(out, 0x0f);
		as_b8(out, (uint8_t)(0x80 + cc));
	}
	as_fix(a, out, FK_BR32, &t->imm);
	as_b32(out, 0);
	return 0;
}

/* ── integer instruction encoders ───────────────────────────────────── */

/* Every encoder takes the mnemonic's table argument and returns 0 when
 * it emitted the instruction, -1 on an error it reported, or NOMATCH when
 * the operands do not fit its forms: enc() then tries SSE/AVX before
 * reporting the mnemonic as unsupported.
 *
 * Table argument: bits 0-3 the ModRM /digit or variant, bits 4-7 the
 * AT&T size suffix (0 none, else 1/2/4/8), bits 8 and up per encoder. */
enum { NOMATCH = 1 };

typedef int EncFn(Ins *in, AsStmt *st, const char *mn, uint64_t arg, Op *o, int n);

#define ARG_K(arg)     ((int)((arg) & 15))
#define ARG_SIZE(arg)  ((int)((arg) >> 4 & 15))

/* no-operand instructions: arg holds up to four bytes, low first, and
 * their count in bits 32 and up */
static int
enc_bytes(Ins *in, AsStmt *st, const char *mn, uint64_t arg, Op *o, int n)
{
	uint8_t b[4];
	int i, len = (int)(arg >> 32);

	(void)st;
	(void)mn;
	(void)o;
	if (n != 0)
		return NOMATCH;
	for (i = 0; i < len; i++)
		b[i] = (uint8_t)(arg >> 8 * i);
	as_bytes(in->out, b, len);
	return 0;
}

/* jmp/call: arg 1 for call */
static int
enc_jmp(Ins *in, AsStmt *st, const char *mn, uint64_t arg, Op *o, int n)
{
	(void)mn;
	return n == 1 ? branch(in, st, -1, (int)arg, &o[0])
		: as_err(in->a, "bad operands");
}

/* add or adc sbb and sub xor cmp: arg's k is the /digit */
static int
enc_alu(Ins *in, AsStmt *st, const char *mn, uint64_t arg, Op *o, int n)
{
	As *a = in->a;
	int k = ARG_K(arg), size = ARG_SIZE(arg);
	int64_t x;
	uint8_t opc;

	(void)st;
	(void)mn;
	if (n != 2)
		return as_err(a, "bad operands");
	if (!size)
		size = infer_size(o, n);
	if (!size || check_size(a, o, n, size))
		return a->errors ? -1 : as_err(a, "operand size unknown");
	setsize(in, size);
	in->forcerex = need_byte_rex(o, n);
	if (o[0].kind == O_IMM) {
		int isc = imm_sized(a, &o[0], size, &x);
		if (size == 1) {
			if (is_acc(&o[1])) {
				emit_plain(in, (uint8_t[]){(uint8_t)(k * 8 + 4)}, 1, 0);
				return emit_imm(in, &o[0], 1);
			}
			opc = 0x80;
			if (emit_rm(in, &opc, 1, k, &o[1], 1))
				return -1;
			return emit_imm(in, &o[0], 1);
		}
		if (isc && fits8(x)) {
			opc = 0x83;
			if (emit_rm(in, &opc, 1, k, &o[1], 1))
				return -1;
			as_b8(in->out, (uint8_t)x);
			return 0;
		}
		if (is_acc(&o[1])) {
			emit_plain(in, (uint8_t[]){(uint8_t)(k * 8 + 5)}, 1, 0);
			return emit_imm(in, &o[0], size == 2 ? 2 : 4);
		}
		opc = 0x81;
		if (emit_rm(in, &opc, 1, k, &o[1], size == 2 ? 2 : 4))
			return -1;
		return emit_imm(in, &o[0], size == 2 ? 2 : 4);
	}
	if (isgp(&o[0])) {
		opc = (uint8_t)(k * 8 + (size == 1 ? 0 : 1));
		return emit_rm(in, &opc, 1, o[0].reg, &o[1], 0);
	}
	if (ismem(&o[0]) && isgp(&o[1])) {
		opc = (uint8_t)(k * 8 + (size == 1 ? 2 : 3));
		return emit_rm(in, &opc, 1, o[1].reg, &o[0], 0);
	}
	return as_err(a, "bad operands");
}

static int
enc_test(Ins *in, AsStmt *st, const char *mn, uint64_t arg, Op *o, int n)
{
	As *a = in->a;
	int size = ARG_SIZE(arg);
	uint8_t opc;

	(void)st;
	(void)mn;
	if (n != 2)
		return as_err(a, "bad operands");
	if (!size)
		size = infer_size(o, n);
	if (!size || check_size(a, o, n, size))
		return a->errors ? -1 : as_err(a, "operand size unknown");
	setsize(in, size);
	in->forcerex = need_byte_rex(o, n);
	if (o[0].kind == O_IMM) {
		int isz = size == 1 ? 1 : size == 2 ? 2 : 4;
		if (is_acc(&o[1])) {
			emit_plain(in, (uint8_t[]){size == 1 ? 0xa8 : 0xa9}, 1, 0);
			return emit_imm(in, &o[0], isz);
		}
		opc = size == 1 ? 0xf6 : 0xf7;
		if (emit_rm(in, &opc, 1, 0, &o[1], isz))
			return -1;
		return emit_imm(in, &o[0], isz);
	}
	opc = size == 1 ? 0x84 : 0x85;
	/* test is symmetric: GNU as takes `test mem, reg` too */
	if (ismem(&o[0]) && isgp(&o[1]))
		return emit_rm(in, &opc, 1, o[1].reg, &o[0], 0);
	if (!isgp(&o[0]))
		return as_err(a, "bad operands");
	return emit_rm(in, &opc, 1, o[0].reg, &o[1], 0);
}

/* rol ror rcl rcr shl shr sal sar: arg's k is the /digit */
static int
enc_shift(Ins *in, AsStmt *st, const char *mn, uint64_t arg, Op *o, int n)
{
	As *a = in->a;
	int k = ARG_K(arg), size = ARG_SIZE(arg);
	Op *dst = &o[n - 1];
	int64_t x;
	uint8_t opc;

	(void)st;
	(void)mn;
	if (n < 1 || n > 2)
		return as_err(a, "bad operands");
	if (!size)
		size = infer_size(dst, 1);
	if (!size)
		return as_err(a, "operand size unknown");
	setsize(in, size);
	in->forcerex = need_byte_rex(o, n);
	if (n == 1 || (o[0].kind == O_IMM && imm_const(a, &o[0], &x) && x == 1)) {
		opc = size == 1 ? 0xd0 : 0xd1;
		return emit_rm(in, &opc, 1, k, dst, 0);
	}
	if (o[0].kind == O_IMM) {
		opc = size == 1 ? 0xc0 : 0xc1;
		if (emit_rm(in, &opc, 1, k, dst, 1))
			return -1;
		return emit_imm(in, &o[0], 1);
	}
	if (isgp(&o[0]) && o[0].rc == RC_GP8 && o[0].reg == 1) {
		opc = size == 1 ? 0xd2 : 0xd3;
		return emit_rm(in, &opc, 1, k, dst, 0);
	}
	return as_err(a, "bad shift count");
}

/* group 3 unary: not neg mul imul div idiv; arg's k is the /digit */
static int
enc_grp3(Ins *in, AsStmt *st, const char *mn, uint64_t arg, Op *o, int n)
{
	As *a = in->a;
	int size = ARG_SIZE(arg);
	uint8_t opc;

	(void)st;
	(void)mn;
	if (n != 1)
		return as_err(a, "bad operands");
	if (!size)
		size = infer_size(o, 1);
	if (!size)
		return as_err(a, "operand size unknown");
	setsize(in, size);
	in->forcerex = need_byte_rex(o, n);
	opc = size == 1 ? 0xf6 : 0xf7;
	return emit_rm(in, &opc, 1, ARG_K(arg), &o[0], 0);
}

/* imul with two or three operands; the one-operand form is group 3 */
static int
enc_imul(Ins *in, AsStmt *st, const char *mn, uint64_t arg, Op *o, int n)
{
	As *a = in->a;
	int size = ARG_SIZE(arg);
	Op *dst, *src;
	int64_t x;

	if (n < 2)
		return enc_grp3(in, st, mn, arg, o, n);
	dst = &o[n - 1];
	src = &o[n - 2];
	if (!size)
		size = infer_size(o, n);
	if (!size || check_size(a, o, n, size))
		return a->errors ? -1 : as_err(a, "operand size unknown");
	setsize(in, size);
	if (!isgp(dst))
		return as_err(a, "bad operands");
	if (n == 3 || o[0].kind == O_IMM) {
		Op *imm = &o[0];
		Op *rm = n == 3 ? &o[1] : dst;
		uint8_t opc;
		if (imm->kind != O_IMM)
			return as_err(a, "bad operands");
		if (imm_sized(a, imm, size, &x) && fits8(x)) {
			opc = 0x6b;
			if (emit_rm(in, &opc, 1, dst->reg, rm, 1))
				return -1;
			as_b8(in->out, (uint8_t)x);
			return 0;
		}
		opc = 0x69;
		if (emit_rm(in, &opc, 1, dst->reg, rm, size == 2 ? 2 : 4))
			return -1;
		return emit_imm(in, imm, size == 2 ? 2 : 4);
	}
	{
		uint8_t opc[2] = {0x0f, 0xaf};
		return emit_rm(in, opc, 2, dst->reg, src, 0);
	}
}

/* inc/dec: arg's k is the /digit (0 inc, 1 dec) */
static int
enc_incdec(Ins *in, AsStmt *st, const char *mn, uint64_t arg, Op *o, int n)
{
	As *a = in->a;
	int size = ARG_SIZE(arg);
	uint8_t opc;

	(void)st;
	(void)mn;
	if (n != 1)
		return as_err(a, "bad operands");
	if (!size)
		size = infer_size(o, 1);
	if (!size)
		return as_err(a, "operand size unknown");
	setsize(in, size);
	in->forcerex = need_byte_rex(o, n);
	opc = size == 1 ? 0xfe : 0xff;
	return emit_rm(in, &opc, 1, ARG_K(arg), &o[0], 0);
}

static int
enc_lea(Ins *in, AsStmt *st, const char *mn, uint64_t arg, Op *o, int n)
{
	static const uint8_t opc = 0x8d;
	int size = ARG_SIZE(arg);

	(void)st;
	(void)mn;
	if (n != 2 || !ismem(&o[0]) || !isgp(&o[1]))
		return as_err(in->a, "bad operands");
	if (!size)
		size = opsize_rc(o[1].rc);
	setsize(in, size);
	return emit_rm(in, &opc, 1, o[1].reg, &o[0], 0);
}

static int
enc_prefetch(Ins *in, AsStmt *st, const char *mn, uint64_t arg, Op *o, int n)
{
	static const uint8_t opc[2] = {0x0f, 0x18};

	(void)st;
	(void)mn;
	(void)arg;
	if (n != 1 || !ismem(&o[0]))
		return as_err(in->a, "bad operands");
	return emit_rm(in, opc, 2, 1, &o[0], 0);
}

/* movz and movs extensions: arg's k is the source size, its size field
 * the destination size, bits 8-15 the opcode byte after 0x0f (or the
 * only byte, for movslq's 0x63) */
#define MOVX(src, dst, op)  ((src) | (dst) << 4 | (uint64_t)(op) << 8)

static int
enc_movx(Ins *in, AsStmt *st, const char *mn, uint64_t arg, Op *o, int n)
{
	int src = ARG_K(arg), dst = ARG_SIZE(arg);
	uint8_t opc[2] = {0x0f, (uint8_t)(arg >> 8)};
	int one = opc[1] == 0x63;

	(void)st;
	(void)mn;
	if (n != 2 || !isgp(&o[1]) || opsize_rc(o[1].rc) != dst
	|| (isgp(&o[0]) && opsize_rc(o[0].rc) != src))
		return as_err(in->a, "bad operands");
	setsize(in, dst);
	in->forcerex = need_byte_rex(o, n);
	return emit_rm(in, opc + one, 2 - one, o[1].reg, &o[0], 0);
}

/* push/pop: arg 1 for push */
static int
enc_push(Ins *in, AsStmt *st, const char *mn, uint64_t arg, Op *o, int n)
{
	As *a = in->a;
	int push = (int)arg;
	int64_t x;

	(void)st;
	(void)mn;
	if (n != 1)
		return as_err(a, "bad operands");
	if (isgp(&o[0])) {
		if (o[0].rc != RC_GP64)
			return as_err(a, "push/pop needs a 64-bit register");
		emit_plain(in, (uint8_t[]){(uint8_t)((push ? 0x50 : 0x58) + (o[0].reg & 7))},
			1, o[0].reg >= 8);
		return 0;
	}
	if (push && o[0].kind == O_IMM) {
		if (imm_const(a, &o[0], &x) && fits8(x)) {
			as_b8(in->out, 0x6a);
			as_b8(in->out, (uint8_t)x);
			return 0;
		}
		as_b8(in->out, 0x68);
		return emit_imm(in, &o[0], 4);
	}
	if (ismem(&o[0])) {
		uint8_t opc = push ? 0xff : 0x8f;
		return emit_rm(in, &opc, 1, push ? 6 : 0, &o[0], 0);
	}
	return as_err(a, "bad operands");
}

static int
enc_xchg(Ins *in, AsStmt *st, const char *mn, uint64_t arg, Op *o, int n)
{
	As *a = in->a;
	int size = ARG_SIZE(arg);
	uint8_t opc;

	(void)st;
	(void)mn;
	if (n != 2)
		return as_err(a, "bad operands");
	if (!size)
		size = infer_size(o, n);
	if (!size || check_size(a, o, n, size))
		return a->errors ? -1 : as_err(a, "operand size unknown");
	setsize(in, size);
	in->forcerex = need_byte_rex(o, n);
	if (size > 1 && isgp(&o[0]) && isgp(&o[1]) && (is_acc(&o[0]) || is_acc(&o[1]))) {
		Op *other = is_acc(&o[0]) ? &o[1] : &o[0];
		emit_plain(in, (uint8_t[]){(uint8_t)(0x90 + (other->reg & 7))}, 1,
			other->reg >= 8);
		return 0;
	}
	opc = size == 1 ? 0x86 : 0x87;
	if (isgp(&o[0]))
		return emit_rm(in, &opc, 1, o[0].reg, &o[1], 0);
	if (isgp(&o[1]))
		return emit_rm(in, &opc, 1, o[1].reg, &o[0], 0);
	return as_err(a, "bad operands");
}

/* cmpxchg / xadd: arg's k is the opcode's high nibble (0xb, 0xc) */
static int
enc_cmpxchg(Ins *in, AsStmt *st, const char *mn, uint64_t arg, Op *o, int n)
{
	int size = ARG_SIZE(arg);
	uint8_t opc[2] = {0x0f, 0};

	(void)st;
	(void)mn;
	if (n != 2 || !isgp(&o[0]))
		return as_err(in->a, "bad operands");
	if (!size)
		size = opsize_rc(o[0].rc);
	setsize(in, size);
	in->forcerex = need_byte_rex(o, n);
	opc[1] = (uint8_t)(ARG_K(arg) << 4 | (size == 1 ? 0 : 1));
	return emit_rm(in, opc, 2, o[0].reg, &o[1], 0);
}

static int
enc_movabs(Ins *in, AsStmt *st, const char *mn, uint64_t arg, Op *o, int n)
{
	(void)st;
	(void)mn;
	(void)arg;
	if (n != 2 || o[0].kind != O_IMM || !isgp(&o[1]) || o[1].rc != RC_GP64)
		return as_err(in->a, "bad operands");
	in->rexw = 1;
	emit_plain(in, (uint8_t[]){(uint8_t)(0xb8 + (o[1].reg & 7))}, 1, o[1].reg >= 8);
	return emit_imm(in, &o[0], 8);
}

/* mov between general registers, memory and immediates; movq/movd with
 * an XMM operand are SSE's */
static int
enc_mov(Ins *in, AsStmt *st, const char *mn, uint64_t arg, Op *o, int n)
{
	As *a = in->a;
	int size = ARG_SIZE(arg), r;
	int64_t x;
	uint8_t opc;

	(void)st;
	(void)mn;
	if (n != 2 || isx(&o[0]) || isx(&o[1]))
		return NOMATCH;
	if (!size)
		size = infer_size(o, n);
	if (!size || check_size(a, o, n, size))
		return a->errors ? -1 : as_err(a, "operand size unknown");
	setsize(in, size);
	in->forcerex = need_byte_rex(o, n);
	if (o[0].kind == O_IMM) {
		int isc = imm_const(a, &o[0], &x);
		if (isgp(&o[1])) {
			if (size == 8) {
				if (isc && !fits32(x)) {
					emit_plain(in, (uint8_t[]){(uint8_t)(0xb8 + (o[1].reg & 7))},
						1, o[1].reg >= 8);
					return emit_imm(in, &o[0], 8);
				}
				opc = 0xc7;
				if (emit_rm(in, &opc, 1, 0, &o[1], 4))
					return -1;
				return emit_imm(in, &o[0], 4);
			}
			emit_plain(in, (uint8_t[]){(uint8_t)((size == 1 ? 0xb0 : 0xb8)
				+ (o[1].reg & 7))}, 1, o[1].reg >= 8);
			return emit_imm(in, &o[0], size);
		}
		if (!ismem(&o[1]))
			return as_err(a, "bad operands");
		opc = size == 1 ? 0xc6 : 0xc7;
		r = size == 1 ? 1 : size == 2 ? 2 : 4;
		if (emit_rm(in, &opc, 1, 0, &o[1], r))
			return -1;
		return emit_imm(in, &o[0], r);
	}
	if (isgp(&o[0])) {
		opc = size == 1 ? 0x88 : 0x89;
		return emit_rm(in, &opc, 1, o[0].reg, &o[1], 0);
	}
	if (ismem(&o[0]) && isgp(&o[1])) {
		opc = size == 1 ? 0x8a : 0x8b;
		return emit_rm(in, &opc, 1, o[1].reg, &o[0], 0);
	}
	return as_err(a, "bad operands");
}

/* ── instruction dispatch ───────────────────────────────────────────── */

typedef struct Enc {
	const char *mn;
	EncFn *fn;
	uint64_t arg;
} Enc;

#define K(k, size)  ((k) | (size) << 4)
#define B(len, b0, b1, b2, b3) \
	((uint64_t)(len) << 32 | (b0) | (b1) << 8 | (b2) << 16 | (uint64_t)(b3) << 24)

/* sorted by mnemonic (strcmp order): lookup() searches it with bsearch.
 * Generated with every AT&T size suffix spelled out. */
static const Enc enctab[] = {
	{"adc",        enc_alu, K(2, 0)},
	{"adcb",       enc_alu, K(2, 1)},
	{"adcl",       enc_alu, K(2, 4)},
	{"adcq",       enc_alu, K(2, 8)},
	{"adcw",       enc_alu, K(2, 2)},
	{"add",        enc_alu, K(0, 0)},
	{"addb",       enc_alu, K(0, 1)},
	{"addl",       enc_alu, K(0, 4)},
	{"addq",       enc_alu, K(0, 8)},
	{"addw",       enc_alu, K(0, 2)},
	{"and",        enc_alu, K(4, 0)},
	{"andb",       enc_alu, K(4, 1)},
	{"andl",       enc_alu, K(4, 4)},
	{"andq",       enc_alu, K(4, 8)},
	{"andw",       enc_alu, K(4, 2)},
	{"call",       enc_jmp, 1},
	{"callq",      enc_jmp, 1},
	{"cdq",        enc_bytes, B(1, 0x99, 0x00, 0x00, 0x00)},
	{"cdqe",       enc_bytes, B(2, 0x48, 0x98, 0x00, 0x00)},
	{"cltd",       enc_bytes, B(1, 0x99, 0x00, 0x00, 0x00)},
	{"cltq",       enc_bytes, B(2, 0x48, 0x98, 0x00, 0x00)},
	{"cmp",        enc_alu, K(7, 0)},
	{"cmpb",       enc_alu, K(7, 1)},
	{"cmpl",       enc_alu, K(7, 4)},
	{"cmpq",       enc_alu, K(7, 8)},
	{"cmpw",       enc_alu, K(7, 2)},
	{"cmpxchg",    enc_cmpxchg, K(0xb, 0)},
	{"cmpxchgb",   enc_cmpxchg, K(0xb, 1)},
	{"cmpxchgl",   enc_cmpxchg, K(0xb, 4)},
	{"cmpxchgq",   enc_cmpxchg, K(0xb, 8)},
	{"cmpxchgw",   enc_cmpxchg, K(0xb, 2)},
	{"cqo",        enc_bytes, B(2, 0x48, 0x99, 0x00, 0x00)},
	{"cqto",       enc_bytes, B(2, 0x48, 0x99, 0x00, 0x00)},
	{"cwtl",       enc_bytes, B(1, 0x98, 0x00, 0x00, 0x00)},
	{"dec",        enc_incdec, K(1, 0)},
	{"decb",       enc_incdec, K(1, 1)},
	{"decl",       enc_incdec, K(1, 4)},
	{"decq",       enc_incdec, K(1, 8)},
	{"decw",       enc_incdec, K(1, 2)},
	{"div",        enc_grp3, K(6, 0)},
	{"divb",       enc_grp3, K(6, 1)},
	{"divl",       enc_grp3, K(6, 4)},
	{"divq",       enc_grp3, K(6, 8)},
	{"divw",       enc_grp3, K(6, 2)},
	{"endbr64",    enc_bytes, B(4, 0xf3, 0x0f, 0x1e, 0xfa)},
	{"hlt",        enc_bytes, B(1, 0xf4, 0x00, 0x00, 0x00)},
	{"idiv",       enc_grp3, K(7, 0)},
	{"idivb",      enc_grp3, K(7, 1)},
	{"idivl",      enc_grp3, K(7, 4)},
	{"idivq",      enc_grp3, K(7, 8)},
	{"idivw",      enc_grp3, K(7, 2)},
	{"imul",       enc_imul, K(5, 0)},
	{"imulb",      enc_grp3, K(5, 1)},
	{"imull",      enc_imul, K(5, 4)},
	{"imulq",      enc_imul, K(5, 8)},
	{"imulw",      enc_imul, K(5, 2)},
	{"inc",        enc_incdec, K(0, 0)},
	{"incb",       enc_incdec, K(0, 1)},
	{"incl",       enc_incdec, K(0, 4)},
	{"incq",       enc_incdec, K(0, 8)},
	{"incw",       enc_incdec, K(0, 2)},
	{"int3",       enc_bytes, B(1, 0xcc, 0x00, 0x00, 0x00)},
	{"jmp",        enc_jmp, 0},
	{"jmpq",       enc_jmp, 0},
	{"lea",        enc_lea, K(0, 0)},
	{"leal",       enc_lea, K(0, 4)},
	{"leaq",       enc_lea, K(0, 8)},
	{"leave",      enc_bytes, B(1, 0xc9, 0x00, 0x00, 0x00)},
	{"leaveq",     enc_bytes, B(1, 0xc9, 0x00, 0x00, 0x00)},
	{"leaw",       enc_lea, K(0, 2)},
	{"lfence",     enc_bytes, B(3, 0x0f, 0xae, 0xe8, 0x00)},
	{"lock",       enc_bytes, B(1, 0xf0, 0x00, 0x00, 0x00)},
	{"mfence",     enc_bytes, B(3, 0x0f, 0xae, 0xf0, 0x00)},
	{"mov",        enc_mov, K(0, 0)},
	{"movabs",     enc_movabs, 0},
	{"movabsq",    enc_movabs, 0},
	{"movb",       enc_mov, K(0, 1)},
	{"movl",       enc_mov, K(0, 4)},
	{"movq",       enc_mov, K(0, 8)},
	{"movsbl",     enc_movx, MOVX(1, 4, 0xbe)},
	{"movsbq",     enc_movx, MOVX(1, 8, 0xbe)},
	{"movsbw",     enc_movx, MOVX(1, 2, 0xbe)},
	{"movslq",     enc_movx, MOVX(4, 8, 0x63)},
	{"movswl",     enc_movx, MOVX(2, 4, 0xbf)},
	{"movswq",     enc_movx, MOVX(2, 8, 0xbf)},
	{"movw",       enc_mov, K(0, 2)},
	{"movzbl",     enc_movx, MOVX(1, 4, 0xb6)},
	{"movzbq",     enc_movx, MOVX(1, 8, 0xb6)},
	{"movzbw",     enc_movx, MOVX(1, 2, 0xb6)},
	{"movzwl",     enc_movx, MOVX(2, 4, 0xb7)},
	{"movzwq",     enc_movx, MOVX(2, 8, 0xb7)},
	{"mul",        enc_grp3, K(4, 0)},
	{"mulb",       enc_grp3, K(4, 1)},
	{"mull",       enc_grp3, K(4, 4)},
	{"mulq",       enc_grp3, K(4, 8)},
	{"mulw",       enc_grp3, K(4, 2)},
	{"neg",        enc_grp3, K(3, 0)},
	{"negb",       enc_grp3, K(3, 1)},
	{"negl",       enc_grp3, K(3, 4)},
	{"negq",       enc_grp3, K(3, 8)},
	{"negw",       enc_grp3, K(3, 2)},
	{"nop",        enc_bytes, B(1, 0x90, 0x00, 0x00, 0x00)},
	{"not",        enc_grp3, K(2, 0)},
	{"notb",       enc_grp3, K(2, 1)},
	{"notl",       enc_grp3, K(2, 4)},
	{"notq",       enc_grp3, K(2, 8)},
	{"notw",       enc_grp3, K(2, 2)},
	{"or",         enc_alu, K(1, 0)},
	{"orb",        enc_alu, K(1, 1)},
	{"orl",        enc_alu, K(1, 4)},
	{"orq",        enc_alu, K(1, 8)},
	{"orw",        enc_alu, K(1, 2)},
	{"pause",      enc_bytes, B(2, 0xf3, 0x90, 0x00, 0x00)},
	{"pop",        enc_push, 0},
	{"popq",       enc_push, 0},
	{"prefetcht0", enc_prefetch, 0},
	{"push",       enc_push, 1},
	{"pushq",      enc_push, 1},
	{"rcl",        enc_shift, K(2, 0)},
	{"rclb",       enc_shift, K(2, 1)},
	{"rcll",       enc_shift, K(2, 4)},
	{"rclq",       enc_shift, K(2, 8)},
	{"rclw",       enc_shift, K(2, 2)},
	{"rcr",        enc_shift, K(3, 0)},
	{"rcrb",       enc_shift, K(3, 1)},
	{"rcrl",       enc_shift, K(3, 4)},
	{"rcrq",       enc_shift, K(3, 8)},
	{"rcrw",       enc_shift, K(3, 2)},
	{"ret",        enc_bytes, B(1, 0xc3, 0x00, 0x00, 0x00)},
	{"retq",       enc_bytes, B(1, 0xc3, 0x00, 0x00, 0x00)},
	{"rol",        enc_shift, K(0, 0)},
	{"rolb",       enc_shift, K(0, 1)},
	{"roll",       enc_shift, K(0, 4)},
	{"rolq",       enc_shift, K(0, 8)},
	{"rolw",       enc_shift, K(0, 2)},
	{"ror",        enc_shift, K(1, 0)},
	{"rorb",       enc_shift, K(1, 1)},
	{"rorl",       enc_shift, K(1, 4)},
	{"rorq",       enc_shift, K(1, 8)},
	{"rorw",       enc_shift, K(1, 2)},
	{"sal",        enc_shift, K(6, 0)},
	{"salb",       enc_shift, K(6, 1)},
	{"sall",       enc_shift, K(6, 4)},
	{"salq",       enc_shift, K(6, 8)},
	{"salw",       enc_shift, K(6, 2)},
	{"sar",        enc_shift, K(7, 0)},
	{"sarb",       enc_shift, K(7, 1)},
	{"sarl",       enc_shift, K(7, 4)},
	{"sarq",       enc_shift, K(7, 8)},
	{"sarw",       enc_shift, K(7, 2)},
	{"sbb",        enc_alu, K(3, 0)},
	{"sbbb",       enc_alu, K(3, 1)},
	{"sbbl",       enc_alu, K(3, 4)},
	{"sbbq",       enc_alu, K(3, 8)},
	{"sbbw",       enc_alu, K(3, 2)},
	{"sfence",     enc_bytes, B(3, 0x0f, 0xae, 0xf8, 0x00)},
	{"shl",        enc_shift, K(4, 0)},
	{"shlb",       enc_shift, K(4, 1)},
	{"shll",       enc_shift, K(4, 4)},
	{"shlq",       enc_shift, K(4, 8)},
	{"shlw",       enc_shift, K(4, 2)},
	{"shr",        enc_shift, K(5, 0)},
	{"shrb",       enc_shift, K(5, 1)},
	{"shrl",       enc_shift, K(5, 4)},
	{"shrq",       enc_shift, K(5, 8)},
	{"shrw",       enc_shift, K(5, 2)},
	{"sub",        enc_alu, K(5, 0)},
	{"subb",       enc_alu, K(5, 1)},
	{"subl",       enc_alu, K(5, 4)},
	{"subq",       enc_alu, K(5, 8)},
	{"subw",       enc_alu, K(5, 2)},
	{"syscall",    enc_bytes, B(2, 0x0f, 0x05, 0x00, 0x00)},
	{"test",       enc_test, K(0, 0)},
	{"testb",      enc_test, K(0, 1)},
	{"testl",      enc_test, K(0, 4)},
	{"testq",      enc_test, K(0, 8)},
	{"testw",      enc_test, K(0, 2)},
	{"ud2",        enc_bytes, B(2, 0x0f, 0x0b, 0x00, 0x00)},
	{"vzeroupper", enc_bytes, B(3, 0xc5, 0xf8, 0x77, 0x00)},
	{"xadd",       enc_cmpxchg, K(0xc, 0)},
	{"xaddb",      enc_cmpxchg, K(0xc, 1)},
	{"xaddl",      enc_cmpxchg, K(0xc, 4)},
	{"xaddq",      enc_cmpxchg, K(0xc, 8)},
	{"xaddw",      enc_cmpxchg, K(0xc, 2)},
	{"xchg",       enc_xchg, K(0, 0)},
	{"xchgb",      enc_xchg, K(0, 1)},
	{"xchgl",      enc_xchg, K(0, 4)},
	{"xchgq",      enc_xchg, K(0, 8)},
	{"xchgw",      enc_xchg, K(0, 2)},
	{"xor",        enc_alu, K(6, 0)},
	{"xorb",       enc_alu, K(6, 1)},
	{"xorl",       enc_alu, K(6, 4)},
	{"xorq",       enc_alu, K(6, 8)},
	{"xorw",       enc_alu, K(6, 2)},
};

#undef K
#undef B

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
				fprintf(stderr, "as_amd64: enctab not sorted at %s\n",
					enctab[i].mn);
				abort();
			}
#endif
	return bsearch(mn, enctab, sizeof enctab / sizeof enctab[0],
		sizeof enctab[0], enc_cmp_mn);
}

/* j<cc>, set<cc>, cmov<cc>[wlq]: the condition is parsed, not listed */
static int
enc_cc(Ins *in, AsStmt *st, const char *mn, Op *o, int n)
{
	As *a = in->a;
	int k, size;

	if (mn[0] == 'j' && (k = cond(mn + 1)) >= 0)
		return n == 1 ? branch(in, st, k, 0, &o[0]) : as_err(a, "bad operands");
	if (!strncmp(mn, "set", 3) && (k = cond(mn + 3)) >= 0) {
		uint8_t opc[2] = {0x0f, (uint8_t)(0x90 + k)};
		if (n != 1 || (isgp(&o[0]) && o[0].rc != RC_GP8))
			return as_err(a, "bad operands");
		in->forcerex = need_byte_rex(o, n);
		return emit_rm(in, opc, 2, 0, &o[0], 0);
	}
	if (!strncmp(mn, "cmov", 4)) {
		char cb[8];
		size_t l = strlen(mn + 4);
		uint8_t opc[2];
		if (n != 2 || !isgp(&o[1]) || l == 0 || l > 4)
			return as_err(a, "bad operands");
		strcpy(cb, mn + 4);
		k = cond(cb);
		size = opsize_rc(o[1].rc);
		if (k < 0 && (cb[l-1] == 'q' || cb[l-1] == 'l' || cb[l-1] == 'w')) {
			cb[l-1] = 0;
			k = cond(cb);
		}
		if (k < 0)
			return as_err(a, "bad condition");
		setsize(in, size);
		opc[0] = 0x0f;
		opc[1] = (uint8_t)(0x40 + k);
		return emit_rm(in, opc, 2, o[1].reg, &o[0], 0);
	}
	return NOMATCH;
}

static int
enc(Ins *in, AsStmt *st, const Enc *e, const char *mn, Op *o, int n)
{
	int r;

	if (e ? (r = e->fn(in, st, mn, e->arg, o, n)) != NOMATCH
	: (r = enc_cc(in, st, mn, o, n)) != NOMATCH)
		return r;
	/* SSE and AVX */
	r = enc_sse(in, mn, o, n);
	if (r)
		return r < 0 ? -1 : 0;
	if (mn[0] == 'v') {
		r = enc_avx(in, mn, o, n);
		if (r)
			return r < 0 ? -1 : 0;
	}
	return as_err(in->a, "unsupported instruction '%s'", mn);
}

static int
amd64_insn(As *a, AsStmt *st, AsBuf *out, int final)
{
	char *args, *f[6];
	Op o[6];
	int n, i;
	Ins in;
	const char *mn = st->op;
	const Enc *e;

	memset(&in, 0, sizeof in);
	in.a = a;
	in.out = out;
	in.final = final;
	/* "lock cmpxchg ..." on one line */
	if (!strcmp(mn, "lock") && *st->args) {
		AsStmt sub = *st;
		char *sp;
		as_b8(out, 0xf0);
		sub.op = as_dupn(st->args, strlen(st->args));
		sp = sub.op;
		while (*sp && *sp != ' ' && *sp != '\t')
			sp++;
		sub.args = (char *)as_skipws(sp);
		*sp = 0;
		i = amd64_insn(a, &sub, out, final);
		st->fixed = sub.fixed;
		st->relax = sub.relax;
		return i;
	}
	e = lookup(mn);
	args = as_dupn(st->args, strlen(st->args));
	n = as_split(args, f, 6);
	if (n > 6) {
		free(args);
		return as_err(a, "too many operands");
	}
	for (i = 0; i < n; i++)
		if ((a->intel_syntax ? parse_intel_op(a, f[i], &o[i])
		                     : parse_op(a, f[i], &o[i]))) {
			free(args);
			return -1;
		}
	if (a->intel_syntax) {
		for (i = 0; i < n / 2; i++) {
			Op tmp = o[i];
			o[i] = o[n - i - 1];
			o[n - i - 1] = tmp;
		}
		/* Intel uses a bare register/memory operand for indirect control
		 * transfers; AT&T spells the same operand with an explicit '*'. */
		if (n == 1 && e && e->fn == enc_jmp) {
			if (o[0].kind == O_REG)
				o[0].kind = O_IND_REG;
			else if (o[0].kind == O_MEM)
				o[0].kind = O_IND_MEM;
		}
	}
	/* a bare expression is a branch target, or else an absolute
	 * memory operand */
	if (mn[0] != 'j' && !(e && e->fn == enc_jmp))
		for (i = 0; i < n; i++)
			if (o[i].kind == O_LABEL) {
				AsVal v = o[i].imm;
				int mod = o[i].imod;
				memset(&o[i], 0, sizeof o[i]);
				o[i].kind = O_MEM;
				o[i].base = o[i].index = o[i].seg = -1;
				o[i].scale = 1;
				o[i].disp = v;
				o[i].dmod = mod;
				o[i].hasdisp = 1;
			}
	i = enc(&in, st, e, mn, o, n);
	free(args);
	return i;
}

/* ── fixups ─────────────────────────────────────────────────────────── */

static int
amd64_fixup(As *a, AsSec *sec, AsFix *f)
{
	int kind = f->kind & 0xff, tail = f->kind >> 8;
	uint8_t *p = sec->data.p + f->off;
	AsVal v = f->v;
	int64_t delta, x;
	uint32_t type;

	switch (kind) {
	case FK_REL8:
		if (!as_pcrel_local(a, &v, f->sec, f->off + 1, &delta) || !as_sym_local(v.add))
			return as_err(a, "short branch target not local");
		if (delta < -128 || delta > 127)
			return as_err(a, "short branch out of range");
		*p = (uint8_t)delta;
		return 0;
	case FK_BR32:
	case FK_CALL32:
	case FK_PC32:
	case FK_GOTTPOFF:
	case FK_TLSGD:
	case FK_GOTPCREL:
	case FK_REXGOTPCREL:
		if (kind != FK_GOTTPOFF && kind != FK_GOTPCREL && kind != FK_REXGOTPCREL
		&& kind != FK_TLSGD
		&& as_pcrel_local(a, &v, f->sec, f->off + 4 + tail, &delta)
		&& as_sym_local(v.add)) {
			as_wr32(p, (uint32_t)delta);
			return 0;
		}
		if (v.sub || !v.add)
			return as_err(a, "bad PC-relative expression");
		switch (kind) {
		case FK_BR32:
		case FK_CALL32:
			/* PLT32 for branches to preemptible symbols; a branch to a
			 * local symbol in another section is a plain PC32 */
			type = v.add->defined && as_sym_local(v.add)
				? R_X86_64_PC32 : R_X86_64_PLT32;
			break;
		case FK_GOTTPOFF:
			type = R_X86_64_GOTTPOFF;
			tls_sym(v.add);
			break;
		case FK_TLSGD:
			type = R_X86_64_TLSGD;
			tls_sym(v.add);
			break;
		case FK_GOTPCREL: type = R_X86_64_GOTPCRELX; break;
		case FK_REXGOTPCREL: type = R_X86_64_REX_GOTPCRELX; break;
		default: type = R_X86_64_PC32;
		}
		if (kind == FK_GOTTPOFF || kind == FK_GOTPCREL || kind == FK_REXGOTPCREL
		|| kind == FK_TLSGD)
			v.add->used = 2; /* keep the symbol */
		return as_reloc(a, sec, f->off, type, v.add, v.off - 4 - tail, 0);
	case FK_TPOFF32:
		if (v.sub || !v.add)
			return as_err(a, "bad @tpoff expression");
		tls_sym(v.add);
		v.add->used = 2;
		return as_reloc(a, sec, f->off, R_X86_64_TPOFF32, v.add, v.off, 0);
	case FK_ABS8: case FK_ABS16: case FK_ABS32: case FK_ABS32S: case FK_ABS64: {
		int size = kind == FK_ABS8 ? 1 : kind == FK_ABS16 ? 2
			: kind == FK_ABS64 ? 8 : 4;
		if (as_const(a, &v, &x)) {
			int i;
			for (i = 0; i < size; i++)
				p[i] = (uint8_t)(x >> (8 * i));
			return 0;
		}
		if (v.sub || !v.add)
			return as_err(a, "bad absolute expression");
		type = kind == FK_ABS8 ? R_X86_64_8 : kind == FK_ABS16 ? R_X86_64_16
			: kind == FK_ABS32 ? R_X86_64_32 : kind == FK_ABS32S ? R_X86_64_32S
			: R_X86_64_64;
		return as_reloc(a, sec, f->off, type, v.add, v.off, 0);
	}
	}
	return as_err(a, "bad fixup kind %d", kind);
}

static int
amd64_datareloc(int size, int pcrel)
{
	if (pcrel)
		return size == 4 ? R_X86_64_PC32 : size == 8 ? R_X86_64_PC64
			: size == 2 ? R_X86_64_PC16 : size == 1 ? R_X86_64_PC8 : -1;
	return size == 8 ? R_X86_64_64 : size == 4 ? R_X86_64_32
		: size == 2 ? R_X86_64_16 : size == 1 ? R_X86_64_8 : -1;
}

/* GAS's x86-64 code-alignment padding: the longest multi-byte NOPs */
static void
amd64_codepad(As *a, AsBuf *out, uint64_t off, uint64_t n)
{
	static const uint8_t nops[][11] = {
		{0},
		{0x90},
		{0x66, 0x90},
		{0x0f, 0x1f, 0x00},
		{0x0f, 0x1f, 0x40, 0x00},
		{0x0f, 0x1f, 0x44, 0x00, 0x00},
		{0x66, 0x0f, 0x1f, 0x44, 0x00, 0x00},
		{0x0f, 0x1f, 0x80, 0x00, 0x00, 0x00, 0x00},
		{0x0f, 0x1f, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00},
		{0x66, 0x0f, 0x1f, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00},
		{0x66, 0x2e, 0x0f, 0x1f, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00},
		{0x66, 0x66, 0x2e, 0x0f, 0x1f, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00},
	};
	(void)a;
	(void)off;
	while (n) {
		uint64_t k = n > 11 ? 11 : n;
		as_bytes(out, nops[k], k);
		n -= k;
	}
}

static int
amd64_dwarfreg(const char *n)
{
	static const char *r[] = {
		"rax", "rdx", "rcx", "rbx", "rsi", "rdi", "rbp", "rsp",
		"r8", "r9", "r10", "r11", "r12", "r13", "r14", "r15", "rip",
	};
	int i;
	char *end;
	long k;

	if (*n == '%')
		n++;
	for (i = 0; i < 17; i++)
		if (!strcmp(n, r[i]))
			return i;
	if (!strncmp(n, "xmm", 3)) {
		k = strtol(n + 3, &end, 10);
		if (end != n + 3 && !*end && k < 16)
			return 17 + (int)k;
	}
	return -1;
}

const AsArch as_amd64 = {
	.name = "amd64",
	.target = objelf_target_amd64,
	.wordsize = 2,
	.alignpow2 = 0,
	.elfclass64 = 1,
	.chunked = 1,
	.insn = amd64_insn,
	.directive = amd64_directive,
	.fixup = amd64_fixup,
	.datareloc = amd64_datareloc,
	.codepad = amd64_codepad,
	.dwarfreg = amd64_dwarfreg,
	.cfi_code_align = 1,
	.cfi_data_align = -8,
	.cfi_ra = 16,
	.cfi_sp = 7,
	.cfi_cfa_off = 8,
	.cfi_ra_off = -8,
	.cfi_version = 1,
	.line_min_insn = 1,
};
