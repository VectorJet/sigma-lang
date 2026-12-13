/*
 * sigil built-in assembler: ARMv4T ARM state (GAS unified syntax, as
 * emitted by arm32/emit.c).  This is the Linux ELF/EABI backend; it does
 * not implement Thumb, VFP, or the full GNU assembler language.
 */
#include <ctype.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include "as.h"

enum {
	R_ARM_ABS32 = 2,
	R_ARM_REL32 = 3,
	R_ARM_CALL = 28,
	R_ARM_JUMP24 = 29,
	R_ARM_V4BX = 40,
};

enum { FK_BRANCH = 1, FK_LITERAL, FK_V4BX };

enum {
	DP_AND = 0, DP_EOR = 1, DP_SUB = 2, DP_RSB = 3, DP_ADD = 4,
	DP_CMP = 10, DP_CMN = 11, DP_ORR = 12, DP_MOV = 13,
	DP_BIC = 14, DP_MVN = 15,
};

typedef struct Mem Mem;
struct Mem {
	int base;
	int pre, writeback, up;
	int regoff, index, shift, shiftbyreg, shiftamount;
	uint32_t off;
};

typedef struct Arm32Literal Arm32Literal;
struct Arm32Literal {
	AsStmt *stmt;
	AsSym *sym;
	AsVal value;
	unsigned pool;
	uint8_t emit;
};

typedef struct Arm32State Arm32State;
struct Arm32State {
	Arm32Literal *literals;
	size_t nliteral, cliteral;
	size_t *pending;
	size_t npending, cpending;
	unsigned next_label;
	unsigned pool;
	int archused;  /* 0: no instruction; else 1 + highest level below */
};

/* architecture levels the encoder's instructions need, for the
 * .ARM.attributes GAS derives from the instructions actually used */
enum { ARM_PRE_V4, ARM_V4, ARM_V4T };

static const struct { const char *name; int cond; } conditions[] = {
	{"eq", 0}, {"ne", 1}, {"hs", 2}, {"cs", 2}, {"lo", 3}, {"cc", 3},
	{"mi", 4}, {"pl", 5}, {"vs", 6}, {"vc", 7}, {"hi", 8}, {"ls", 9},
	{"ge", 10}, {"lt", 11}, {"gt", 12}, {"le", 13}, {"al", 14},
};

static Arm32State *
arm32_state(As *a)
{
	Arm32State *s = a->archstate;
	if (!s) {
		s = calloc(1, sizeof *s);
		if (!s) {
			as_err(a, "out of memory for ARM literal pools");
			return 0;
		}
		a->archstate = s;
	}
	return s;
}

static Arm32Literal *
arm32_literal(As *a, AsStmt *st, AsVal *value)
{
	Arm32State *s = arm32_state(a);
	Arm32Literal *l;
	size_t i;
	char name[64];
	if (!s)
		return 0;
	for (i = 0; i < s->nliteral; i++)
		if (s->literals[i].stmt == st) {
			s->literals[i].value = *value;
			return &s->literals[i];
		}
	if (s->nliteral == s->cliteral) {
		size_t cap = s->cliteral ? s->cliteral * 2 : 16;
		l = realloc(s->literals, cap * sizeof *l);
		if (!l) {
			as_err(a, "out of memory for ARM literals");
			return 0;
		}
		s->literals = l;
		s->cliteral = cap;
	}
	l = &s->literals[s->nliteral++];
	memset(l, 0, sizeof *l);
	l->stmt = st;
	l->value = *value;
	l->pool = s->pool;
	l->emit = 1;
	for (i = 0; i + 1 < s->nliteral; i++) {
		Arm32Literal *prev = &s->literals[i];
		if (prev->pool == l->pool && prev->value.add == value->add
		&& prev->value.sub == value->sub && prev->value.off == value->off) {
			l->sym = prev->sym;
			l->emit = 0;
			break;
		}
	}
	if (l->emit) {
		snprintf(name, sizeof name, ".L__arm_lit_%u", s->next_label++);
		l->sym = as_sym(a, name);
		l->sym->bind = OBJELF_STB_LOCAL;
	}
	return l;
}

static int
arm32_queue_literal(As *a, AsStmt *st, AsVal *value)
{
	Arm32State *s = arm32_state(a);
	Arm32Literal *l;
	size_t *p;
	if (!s || !(l = arm32_literal(a, st, value)))
		return -1;
	if (!l->emit)
		return 0;
	if (s->npending == s->cpending) {
		size_t cap = s->cpending ? s->cpending * 2 : 16;
		p = realloc(s->pending, cap * sizeof *p);
		if (!p)
			return as_err(a, "out of memory for ARM literal pool");
		s->pending = p;
		s->cpending = cap;
	}
	s->pending[s->npending++] = (size_t)(l - s->literals);
	return 0;
}

static int
arm32_flush_literals(As *a, AsBuf *out, int final)
{
	Arm32State *s = arm32_state(a);
	size_t i;
	if (!s)
		return -1;
	for (i = 0; i < s->npending; i++) {
		Arm32Literal *l = &s->literals[s->pending[i]];
		AsSec *sec = &a->secs[a->cursec];
		l->sym->defined = 1;
		l->sym->sec = a->cursec;
		l->sym->off = sec->size + out->n;
		l->sym->lastpass = a->pass;
		l->sym->region = sec->region;
		if (final)
			as_fix(a, out, -4, &l->value);
		as_b32(out, 0);
	}
	s->npending = 0;
	s->pool++;
	return 1;
}

static int
regno(const char *s)
{
	char *end;
	long n;

	if (!strcasecmp(s, "fp")) return 11;
	if (!strcasecmp(s, "ip")) return 12;
	if (!strcasecmp(s, "sp")) return 13;
	if (!strcasecmp(s, "lr")) return 14;
	if (!strcasecmp(s, "pc")) return 15;
	if ((s[0] != 'r' && s[0] != 'R') || !isdigit((unsigned char)s[1]))
		return -1;
	n = strtol(s + 1, &end, 10);
	return *end || n < 0 || n > 15 ? -1 : (int)n;
}

static int
constant(As *a, const char *s, int64_t *x)
{
	AsVal v;

	s = as_skipws(s);
	if (*s == '#')
		s = as_skipws(s + 1);
	if (as_expr_all(a, s, &v))
		return -1;
	if (!as_const(a, &v, x))
		return as_err(a, "expected a constant");
	return 0;
}

/* ARM data-processing immediates are an 8-bit value rotated right by an
 * even number of bits. Return rotate:imm8, or -1 when it cannot be encoded. */
static int
arm_imm(uint32_t x)
{
	int r;
	for (r = 0; r < 16; r++) {
		uint32_t y = r ? (x << (2 * r)) | (x >> (32 - 2 * r)) : x;
		if ((y & ~0xffu) == 0)
			return (r << 8) | (int)y;
	}
	return -1;
}

static int
parse_shift(As *a, const char *s, int *type, int *amount, int *byreg)
{
	char *args, *p, *end;
	int64_t x;

	args = as_dupn(s, strlen(s));
	p = (char *)as_skipws(args);
	end = p;
	while (*end && !isspace((unsigned char)*end))
		end++;
	if (*end)
		*end++ = 0;
	if (!strcasecmp(p, "lsl")) *type = 0;
	else if (!strcasecmp(p, "lsr")) *type = 1;
	else if (!strcasecmp(p, "asr")) *type = 2;
	else if (!strcasecmp(p, "ror")) *type = 3;
	else
		goto bad;
	*byreg = 0;
	*amount = 0;
	end = (char *)as_skipws(end);
	if (*end) {
		int r;
		if (*end == '#') {
			if (constant(a, end, &x) || x < 0 || x > 31)
				goto bad;
			*amount = (int)x;
		} else if ((r = regno(end)) >= 0) {
			*amount = r;
			*byreg = 1;
		} else
			goto bad;
	}
	free(args);
	return 0;
bad:
	free(args);
	return as_err(a, "bad ARM shift operand");
}

static int
parse_op2(As *a, const char *s, uint32_t *bits)
{
	char *args, *f[2];
	int n, rm, type, amount, byreg, imm;
	int64_t x;

	s = as_skipws(s);
	if (*s == '#') {
		if (constant(a, s, &x))
			return -1;
		imm = arm_imm((uint32_t)x);
		if (imm < 0)
			return as_err(a, "ARM immediate %#llx is not encodable",
				(unsigned long long)x);
		*bits = (1u << 25) | (uint32_t)imm;
		return 0;
	}
	args = as_dupn(s, strlen(s));
	n = as_split(args, f, 2);
	if (n < 1 || n > 2 || (rm = regno(f[0])) < 0) {
		free(args);
		return as_err(a, "bad ARM operand2 '%s'", s);
	}
	*bits = (uint32_t)rm;
	if (n == 2) {
		if (parse_shift(a, f[1], &type, &amount, &byreg)) {
			free(args);
			return -1;
		}
		if (byreg)
			*bits |= (uint32_t)amount << 8 | 1u << 4 | (uint32_t)type << 5;
		else
			*bits |= (uint32_t)amount << 7 | (uint32_t)type << 5;
	}
	free(args);
	return 0;
}

static int
parse_mem(As *a, const char *s, Mem *m)
{
	char *copy, *inside, *close, *f[3];
	int n;
	int64_t x;

	memset(m, 0, sizeof *m);
	m->pre = 1;
	m->up = 1;
	s = as_skipws(s);
	copy = as_dupn(s, strlen(s));
	inside = copy;
	if (*inside != '[' || !(close = strchr(inside, ']'))) {
		free(copy);
		return as_err(a, "bad ARM memory operand '%s'", s);
	}
	*close = 0;
	if (close[1] == '!')
		m->writeback = 1;
	else if (close[1]) {
		free(copy);
		return as_err(a, "junk after ARM memory operand");
	}
	n = as_split(inside + 1, f, 3);
	if (n < 1 || n > 3 || (m->base = regno(f[0])) < 0)
		goto bad;
	if (n >= 2) {
		if (f[1][0] == '#') {
			if (constant(a, f[1], &x))
				goto fail;
			if (x < 0) {
				m->up = 0;
				x = -x;
			}
			if (x > 4095)
				goto bad;
			m->off = (uint32_t)x;
		} else {
			if ((m->index = regno(f[1])) < 0)
				goto bad;
			m->regoff = 1;
			if (n == 3) {
				if (parse_shift(a, f[2], &m->shift, &m->shiftamount,
					&m->shiftbyreg))
					goto fail;
				if (m->shiftbyreg)
					goto bad;
			}
		}
	} else if (n == 3)
		goto bad;
	free(copy);
	return 0;
bad:
	as_err(a, "bad ARM memory operand '%s'", s);
fail:
	free(copy);
	return -1;
}

static int
arm32_branch(As *a, AsStmt *st, AsBuf *out, int final)
{
	const char *mn = st->op;
	int link = 0, cond = 14, i;
	AsVal v;
	uint32_t word;

	if (*mn != 'b')
		return 0;
	if (mn[1] == 'l') {
		const char *suffix = mn + 2;
		for (i = 0; i < (int)(sizeof conditions / sizeof conditions[0]); i++)
			if (!strcasecmp(suffix, conditions[i].name))
				break;
		if (!*suffix || i < (int)(sizeof conditions / sizeof conditions[0])) {
			link = 1;
			mn = suffix;
		} else
			mn++;
	} else
		mn++;
	if (*mn) {
		for (i = 0; i < (int)(sizeof conditions / sizeof conditions[0]); i++)
			if (!strcasecmp(mn, conditions[i].name)) {
				cond = conditions[i].cond;
				break;
			}
		if (i == (int)(sizeof conditions / sizeof conditions[0]))
			return 0;
	}
	if (!*st->args)
		return as_err(a, "branch needs a target");
	if (as_expr_all(a, st->args, &v))
		return -1;
	word = ((uint32_t)cond << 28) | 0x0a000000u | (link ? 1u << 24 : 0);
	if (final)
		as_fix(a, out, FK_BRANCH | (cond << 8) | (link << 12), &v);
	as_b32(out, word);
	return 1;
}

static int
arm32_data_proc(As *a, AsStmt *st, AsBuf *out, int final,
	const char *mn, int cond)
{
	char *args, *f[3];
	int n, opcode, rd, rn = 0, setflags = 0;
	uint32_t op2, word;
	int ismov = 0, testop = 0;

	if (!strcmp(mn, "and")) opcode = DP_AND;
	else if (!strcmp(mn, "eor")) opcode = DP_EOR;
	else if (!strcmp(mn, "sub")) opcode = DP_SUB;
	else if (!strcmp(mn, "rsb")) opcode = DP_RSB;
	else if (!strcmp(mn, "add")) opcode = DP_ADD;
	else if (!strcmp(mn, "cmp")) opcode = DP_CMP, setflags = 1, testop = 1;
	else if (!strcmp(mn, "cmn")) opcode = DP_CMN, setflags = 1, testop = 1;
	else if (!strcmp(mn, "orr")) opcode = DP_ORR;
	else if (!strcmp(mn, "mov")) opcode = DP_MOV, ismov = 1;
	else if (!strcmp(mn, "bic")) opcode = DP_BIC;
	else if (!strcmp(mn, "mvn")) opcode = DP_MVN, ismov = 1;
	else
		return 0;
	args = as_dupn(st->args, strlen(st->args));
	n = as_split(args, f, 3);
	if (testop) {
		if (n != 2 || (rn = regno(f[0])) < 0
		|| parse_op2(a, f[1], &op2))
			goto bad;
	} else if (ismov) {
		if (n != 2 || (rd = regno(f[0])) < 0
		|| parse_op2(a, f[1], &op2))
			goto bad;
	} else {
		if (n != 3 || (rd = regno(f[0])) < 0 || (rn = regno(f[1])) < 0
		|| parse_op2(a, f[2], &op2))
			goto bad;
	}
	word = ((uint32_t)cond << 28) | ((uint32_t)opcode << 21)
		| (setflags ? 1u << 20 : 0) | ((uint32_t)rn << 16)
		| ((uint32_t)(testop ? 0 : rd) << 12) | op2;
	if (final)
		st->fixed = 1;
	as_b32(out, word);
	free(args);
	return 1;
bad:
	free(args);
	return as_err(a, "bad operands for ARM %s", st->op);
}

static int
arm32_mul(As *a, AsStmt *st, AsBuf *out, int cond)
{
	char *args, *f[3];
	int n, rd, rm, rs;
	uint32_t word;
	args = as_dupn(st->args, strlen(st->args));
	n = as_split(args, f, 3);
	if (n != 3 || (rd = regno(f[0])) < 0 || (rm = regno(f[1])) < 0
	|| (rs = regno(f[2])) < 0) {
		free(args);
		return as_err(a, "bad operands for ARM mul");
	}
	free(args);
	word = ((uint32_t)cond << 28) | 0x00000090u
		| ((uint32_t)rd << 16) | ((uint32_t)rs << 8) | (uint32_t)rm;
	as_b32(out, word);
	return 1;
}

static int
arm32_shift(As *a, AsStmt *st, AsBuf *out, const char *mn, int cond)
{
	char *args, *f[3];
	int n, rd, rm, type, amount, byreg;
	uint32_t op2, word;
	int64_t x;
	args = as_dupn(st->args, strlen(st->args));
	n = as_split(args, f, 3);
	if (n != 3 || (rd = regno(f[0])) < 0 || (rm = regno(f[1])) < 0) {
		free(args);
		return as_err(a, "bad operands for ARM shift");
	}
	if (!strcasecmp(mn, "lsl")) type = 0;
	else if (!strcasecmp(mn, "lsr")) type = 1;
	else if (!strcasecmp(mn, "asr")) type = 2;
	else if (!strcasecmp(mn, "ror")) type = 3;
	else {
		free(args);
		return as_err(a, "unsupported ARM shift '%s'", mn);
	}
	if (f[2][0] == '#') {
		if (constant(a, f[2], &x) || x < 0 || x > 32) {
			free(args);
			return as_err(a, "bad ARM shift amount");
		}
		amount = (int)x;
		if (amount == 0 && type != 0)
			amount = 32;
		byreg = 0;
	} else {
		amount = regno(f[2]);
		if (amount < 0) {
			free(args);
			return as_err(a, "bad ARM shift register");
		}
		byreg = 1;
	}
	op2 = (uint32_t)rm | ((uint32_t)type << 5);
	if (byreg)
		op2 |= (uint32_t)amount << 8 | 1u << 4;
	else
		op2 |= (uint32_t)amount << 7;
	word = ((uint32_t)cond << 28) | (DP_MOV << 21)
		| ((uint32_t)rd << 12) | op2;
	as_b32(out, word);
	free(args);
	return 1;
}

static int
arm32_reglist(As *a, const char *s, uint32_t *mask)
{
	char *copy, *f[32], *p, *dash;
	int n, i, lo, hi;
	uint32_t m = 0;

	copy = as_dupn(s, strlen(s));
	p = (char *)as_skipws(copy);
	if (*p != '{' || !(dash = strrchr(p, '}')) || dash[1]) {
		free(copy);
		return as_err(a, "bad ARM register list");
	}
	*dash = 0;
	n = as_split(p + 1, f, 32);
	if (n < 1 || n > 32) {
		free(copy);
		return as_err(a, "empty or oversized ARM register list");
	}
	for (i = 0; i < n; i++) {
		dash = strchr(f[i], '-');
		if (dash) {
			*dash = 0;
			lo = regno(f[i]);
			hi = regno(dash + 1);
			if (lo < 0 || hi < lo)
				goto bad;
		} else {
			lo = hi = regno(f[i]);
			if (lo < 0)
				goto bad;
		}
		while (lo <= hi) {
			if (m & (1u << lo))
				goto bad;
			m |= 1u << lo++;
		}
	}
	free(copy);
	*mask = m;
	return 0;
bad:
	free(copy);
	return as_err(a, "bad ARM register list");
}

static int
arm32_block(As *a, AsStmt *st, AsBuf *out, int cond, int pop)
{
	uint32_t mask = 0, word;
	if (arm32_reglist(a, st->args, &mask))
		return -1;
	/* PUSH = STMDB sp!, list; POP = LDMIA sp!, list. */
	word = ((uint32_t)cond << 28) | 0x08000000u | (1u << 21)
		| (13u << 16) | mask;
	if (pop)
		word |= (1u << 23) | (1u << 20);
	else
		word |= 1u << 24;
	as_b32(out, word);
	return 1;
}

static int
arm32_loadstore(As *a, AsStmt *st, AsBuf *out, int cond, const char *mn)
{
	char *args, *f[3];
	int n, rd, load, byte = 0, half = 0, sign = 0, post = 0;
	int p, u, w, l, rn;
	uint32_t word, offset;
	Mem m;
	int64_t x;

	if (!strcmp(mn, "ldr")) load = 1;
	else if (!strcmp(mn, "str")) load = 0;
	else if (!strcmp(mn, "ldrb")) load = 1, byte = 1;
	else if (!strcmp(mn, "strb")) load = 0, byte = 1;
	else if (!strcmp(mn, "ldrh")) load = 1, half = 1;
	else if (!strcmp(mn, "strh")) load = 0, half = 1;
	else if (!strcmp(mn, "ldrsb")) load = 1, half = 1, sign = 1;
	else if (!strcmp(mn, "ldrsh")) load = 1, half = 1, sign = 3;
	else
		return 0;
	args = as_dupn(st->args, strlen(st->args));
	n = as_split(args, f, 3);
	if ((n != 2 && n != 3) || (rd = regno(f[0])) < 0
	|| parse_mem(a, f[1], &m))
		goto bad;
	if (n == 3) {
		/* [Rn], #offset is post-indexed. */
		if (m.writeback || constant(a, f[2], &x))
			goto bad;
		m.pre = 0;
		m.writeback = 0;
		if (x < 0) m.up = 0, x = -x;
		if (x > (half ? 255 : 4095))
			goto bad;
		m.off = (uint32_t)x;
		post = 1;
	}
	rn = m.base;
	p = post ? 0 : m.pre;
	u = m.up;
	w = m.writeback;
	l = load;
	if (half) {
		if (m.regoff || m.off > 255)
			goto bad;
		/* Extra load/store: P U I W L Rn Rd imm4H 1 S H 1 imm4L. */
		word = ((uint32_t)cond << 28) | (1u << 7) | (1u << 4)
			| (1u << 22) | ((uint32_t)p << 24) | ((uint32_t)u << 23)
			| ((uint32_t)w << 21) | ((uint32_t)l << 20)
			| ((uint32_t)rn << 16) | ((uint32_t)rd << 12)
			| ((m.off & 0xf0) << 4) | (m.off & 0xf);
		if (!load) {
			if (sign)
				goto bad;
			word |= 1u << 5;
		} else if (sign == 1)
			word |= 1u << 6;
		else if (sign == 3)
			word |= (1u << 6) | (1u << 5);
		else
			word |= 1u << 5;
	} else {
		if (m.regoff) {
			if (m.off || byte)
				goto bad;
			offset = (uint32_t)m.index;
			offset |= (uint32_t)m.shiftamount << 7
				| (uint32_t)m.shift << 5;
			/* Register-offset syntax has no separate writeback flag. */
			word = ((uint32_t)cond << 28) | 0x06000000u
				| (1u << 25) | ((uint32_t)p << 24)
				| ((uint32_t)u << 23) | ((uint32_t)byte << 22)
				| ((uint32_t)w << 21) | ((uint32_t)l << 20)
				| ((uint32_t)rn << 16) | ((uint32_t)rd << 12) | offset;
		} else {
			if (m.off > 4095)
				goto bad;
			word = ((uint32_t)cond << 28) | 0x04000000u
				| ((uint32_t)p << 24) | ((uint32_t)u << 23)
				| ((uint32_t)byte << 22) | ((uint32_t)w << 21)
				| ((uint32_t)l << 20) | ((uint32_t)rn << 16)
				| ((uint32_t)rd << 12) | m.off;
		}
	}
	as_b32(out, word);
	free(args);
	return 1;
bad:
	free(args);
	return as_err(a, "bad operands for ARM %s", st->op);
}

static int
arm32_insn(As *a, AsStmt *st, AsBuf *out, int final)
{
	const char *mn = st->op;
	char *args, *f[3];
	int n, rd, cond = 14, handled;
	int64_t imm;
	AsVal v;

	{
		Arm32State *as = arm32_state(a);
		int lv = !strcmp(mn, "bx") ? ARM_V4T
			: (!strcmp(mn, "ldrh") || !strcmp(mn, "strh")
			|| !strcmp(mn, "ldrsb") || !strcmp(mn, "ldrsh")) ? ARM_V4
			: ARM_PRE_V4;
		if (!as)
			return -1;
		if (as->archused < lv + 1)
			as->archused = lv + 1;
		/* GAS aligns a section holding ARM code to 4 */
		if (a->secs[a->cursec].align < 4)
			a->secs[a->cursec].align = 4;
	}
	if (!strncmp(mn, "b", 1) || !strncmp(mn, "bl", 2)) {
		handled = arm32_branch(a, st, out, final);
		if (handled)
			return handled < 0 ? -1 : 0;
	}
	/* Condition suffixes are emitted for MOV from flag-setting QBE ops. */
	if (!strncmp(mn, "mov", 3) && mn[3]) {
		int i;
		for (i = 0; i < (int)(sizeof conditions / sizeof conditions[0]); i++)
			if (!strcasecmp(mn + 3, conditions[i].name)) {
				cond = conditions[i].cond;
				break;
			}
		if (i == (int)(sizeof conditions / sizeof conditions[0]))
			cond = 14;
		else
			mn = "mov";
	}
	if (mn[0] == 'l' || mn[0] == 's') {
		if (!strcmp(mn, "ldr") && st->args[0] == 0) {
			/* not used; keeps empty operands from reaching the parser */
			return as_err(a, "missing ldr operand");
		}
	}
	if (!strcmp(mn, "bx")) {
		int r;
		if ((r = regno(st->args)) < 0)
			return as_err(a, "bad operand for ARM bx");
		if (final) {
			AsVal none = {0, 0, 0};
			as_fix(a, out, FK_V4BX, &none);
		}
		as_b32(out, 0xe12fff10u | (uint32_t)r);
		return 0;
	}
	if (!strcmp(mn, "svc")) {
		if (constant(a, st->args, &imm) || imm < 0 || imm > 0xffffff)
			return as_err(a, "bad operand for ARM svc");
		as_b32(out, 0xef000000u | (uint32_t)imm);
		return 0;
	}
	if (!strcmp(mn, "nop")) {
		if (*st->args)
			return as_err(a, "ARM nop takes no operands");
		as_b32(out, 0xe1a00000u);
		return 0;
	}
	if (!strcmp(mn, "push") || !strcmp(mn, "pop"))
		return arm32_block(a, st, out, 14, mn[1] == 'o') < 0 ? -1 : 0;
	if (!strcmp(mn, "mul"))
		return arm32_mul(a, st, out, 14) < 0 ? -1 : 0;
	if (!strcmp(mn, "lsl") || !strcmp(mn, "lsr") || !strcmp(mn, "asr"))
		return arm32_shift(a, st, out, mn, 14) < 0 ? -1 : 0;
	if (!strcmp(mn, "ldr") && strchr(st->args, '=')) {
		args = as_dupn(st->args, strlen(st->args));
		n = as_split(args, f, 3);
		if (n != 2 || (rd = regno(f[0])) < 0 || f[1][0] != '=') {
			free(args);
			return as_err(a, "bad ARM literal load");
		}
		if (as_expr_all(a, f[1] + 1, &v)) {
			free(args);
			return -1;
		}
		if (arm32_queue_literal(a, st, &v)) {
			free(args);
			return -1;
		}
		free(args);
		if (final) {
			Arm32Literal *lit = arm32_literal(a, st, &v);
			AsVal ref;
			if (!lit)
				return -1;
			ref = (AsVal){lit->sym, 0, 0};
			as_fix(a, out, FK_LITERAL | (rd << 8), &ref);
		}
		as_b32(out, 0xe59f0000u | ((uint32_t)rd << 12));
		return 0;
	}
	handled = arm32_loadstore(a, st, out, 14, mn);
	if (handled)
		return handled < 0 ? -1 : 0;
	/* Shifted register operations and data processing instructions. */
	if (!strcmp(mn, "and") || !strcmp(mn, "eor") || !strcmp(mn, "sub")
	|| !strcmp(mn, "rsb") || !strcmp(mn, "add") || !strcmp(mn, "cmp")
	|| !strcmp(mn, "cmn") || !strcmp(mn, "orr") || !strcmp(mn, "mov")
	|| !strcmp(mn, "mvn") || !strcmp(mn, "bic")) {
		handled = arm32_data_proc(a, st, out, final, mn, cond);
		return handled < 0 ? -1 : 0;
	}
	/* ldr pseudo-ops above; all remaining memory forms are checked here. */
	handled = arm32_loadstore(a, st, out, 14, mn);
	if (handled)
		return handled < 0 ? -1 : 0;
	return as_err(a, "unsupported ARM instruction '%s'", mn);
}

/* AEABI: Tag_CPU_raw_name, Tag_CPU_name, Tag_compatibility,
 * Tag_also_compatible_with and odd tags above 32 take strings. */
static int
arm32_attrstr(unsigned tag)
{
	return tag == 4 || tag == 5 || tag == 32 || tag == 65 || tag == 67
		|| (tag > 32 && (tag & 1));
}

/* GAS without -march/-mcpu records what the instructions used need:
 * nothing at all -> ARM and Thumb-1 allowed; pre-v4 -> ARM only;
 * v4 halfword loads -> Tag_CPU_arch v4; bx -> v4T plus Thumb-1. */
static void
arm32_attributes(As *a)
{
	enum {
		Tag_CPU_arch = 6, Tag_ARM_ISA_use = 8, Tag_THUMB_ISA_use = 9
	};
	Arm32State *s = arm32_state(a);
	int used = s ? s->archused : 0;

	if (used == 1 + ARM_V4 && !as_attr_get(a, Tag_CPU_arch))
		as_attr_int(a, Tag_CPU_arch, 1);
	if (used == 1 + ARM_V4T && !as_attr_get(a, Tag_CPU_arch))
		as_attr_int(a, Tag_CPU_arch, 2);
	if (!as_attr_get(a, Tag_ARM_ISA_use))
		as_attr_int(a, Tag_ARM_ISA_use, 1);
	if ((used == 0 || used == 1 + ARM_V4T)
	&& !as_attr_get(a, Tag_THUMB_ISA_use))
		as_attr_int(a, Tag_THUMB_ISA_use, 1);
}

static int
arm32_directive(As *a, AsStmt *st, AsBuf *out, int final)
{
	int64_t x;
	(void)final;
	if (!strcmp(st->op, ".syntax") || !strcmp(st->op, ".arm"))
		return 1;
	if (!strcmp(st->op, ".ltorg") || !strcmp(st->op, ".pool"))
		return arm32_flush_literals(a, out, final);
	if (!strcmp(st->op, ".eabi_attribute")) {
		char *args = as_dupn(st->args, strlen(st->args));
		char *f[2];
		int n = as_split(args, f, 2);
		int64_t tag;
		if (n != 2 || constant(a, f[0], &tag) || tag <= 0) {
			free(args);
			return a->errors ? -1 : as_err(a, "bad .eabi_attribute");
		}
		if (tag == 32) {
			free(args);
			return as_err(a, "Tag_compatibility is not supported");
		}
		if (arm32_attrstr((unsigned)tag)) {
			char *v = as_string_arg(a, f[1]);
			if (!v) {
				free(args);
				return -1;
			}
			as_attr_str(a, (unsigned)tag, v);
			free(v);
		} else {
			if (constant(a, f[1], &x) || x < 0) {
				free(args);
				return a->errors ? -1 : as_err(a, "bad .eabi_attribute value");
			}
			as_attr_int(a, (unsigned)tag, (uint64_t)x);
		}
		free(args);
		return 1;
	}
	if (!strcmp(st->op, ".inst")) {
		if (constant(a, st->args, &x) || x < 0 || (uint64_t)x > UINT32_MAX)
			return as_err(a, "bad .inst value");
		as_b32(out, (uint32_t)x);
		return 1;
	}
	return 0;
}

static int
arm32_fixup(As *a, AsSec *sec, AsFix *f)
{
	int cond = (f->kind >> 8) & 15;
	int link = (f->kind >> 12) & 1;
	AsVal v = f->v;
	uint8_t *p = sec->data.p + f->off;
	int64_t delta, add;
	uint32_t word = as_rd32(p);
	uint32_t type;

	if ((f->kind & 0xff) == FK_V4BX)
		return as_reloc(a, sec, f->off, R_ARM_V4BX, 0, 0, 0);
	if ((f->kind & 0xff) == FK_LITERAL) {
		int rd = (f->kind >> 8) & 15;
		if (!as_pcrel_local(a, &v, f->sec, f->off + 8, &delta)
		|| !as_sym_local(v.add))
			return as_err(a, "ARM literal pool entry is not local");
		if (delta < -4095 || delta > 4095)
			return as_err(a, "ARM literal pool is out of range");
		word = 0xe59f0000u | ((uint32_t)rd << 12);
		if (delta < 0) {
			word &= ~(1u << 23);
			delta = -delta;
		}
		word |= (uint32_t)delta;
		as_wr32(p, word);
		return 0;
	}
	if ((f->kind & 0xff) != FK_BRANCH)
		return as_err(a, "bad ARM fixup kind %d", f->kind);
	if (v.sub || !v.add)
		return as_err(a, "bad ARM branch target");
	if (as_pcrel_local(a, &v, f->sec, f->off + 8, &delta)
	&& as_sym_local(v.add)) {
		if ((delta & 3) || delta < -33554432 || delta > 33554428)
			return as_err(a, "ARM branch target out of range or unaligned");
		word |= (uint32_t)(delta >> 2) & 0x00ffffffu;
		as_wr32(p, word);
		return 0;
	}
	type = link ? R_ARM_CALL : R_ARM_JUMP24;
	if (as_reloc(a, sec, f->off, type, v.add, v.off - 8, &add))
		return -1;
	word |= (uint32_t)(add >> 2) & 0x00ffffffu;
	word = (word & 0x0fffffffu) | ((uint32_t)cond << 28);
	as_wr32(p, word);
	return 0;
}

static int
arm32_datareloc(int size, int pcrel)
{
	if (size != 4)
		return -1;
	return pcrel ? R_ARM_REL32 : R_ARM_ABS32;
}

static void
arm32_codepad(As *a, AsBuf *out, uint64_t off, uint64_t n)
{
	(void)a;
	(void)off;
	while (n--)
		as_b8(out, 0);
}

static void
arm32_begin(As *a, int final)
{
	Arm32State *s = arm32_state(a);
	if (!s)
		return;
	if (a->pass == 0) {
		s->nliteral = 0;
		s->next_label = 0;
		s->pool = 0;
	}
	s->npending = 0;
	(void)final;
}

static void
arm32_finish(As *a)
{
	Arm32State *s = a->archstate;
	if (!s)
		return;
	free(s->literals);
	free(s->pending);
	free(s);
	a->archstate = 0;
}

static int
arm32_dwarfreg(const char *n)
{
	int r = regno(n);
	return r;
}

const AsArch as_arm32 = {
	.name = "arm32",
	.target = objelf_target_arm32,
	.wordsize = 4,
	.alignpow2 = 1,
	.elfclass64 = 0,
	.insn = arm32_insn,
	.directive = arm32_directive,
	.fixup = arm32_fixup,
	.datareloc = arm32_datareloc,
	.codepad = arm32_codepad,
	.begin = arm32_begin,
	.finish = arm32_finish,
	.lpool = 1,
	.attrsec = ".ARM.attributes",
	.attrvendor = "aeabi",
	.attributes = arm32_attributes,
	.attrstr = arm32_attrstr,
	.attrfirst = 67,
	.dwarfreg = arm32_dwarfreg,
	.cfi_code_align = 2,
	.cfi_data_align = -4,
	.cfi_ra = 14,
	.cfi_sp = 13,
	.cfi_version = 1,
	.line_min_insn = 2,
};
