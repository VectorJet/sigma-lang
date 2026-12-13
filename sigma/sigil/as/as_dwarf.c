/*
 * DWARF line tables and call-frame information for sigil's assembler.
 *
 * .file/.loc build .debug_line; .cfi_* build .eh_frame. Both are recorded
 * during the final layout pass, when every address is known, and turned
 * into section bytes plus relocations afterwards. The encodings follow GNU
 * as (dwarf2dbg.c, dw2gencfi.c) closely enough that the objects compare
 * equal byte for byte: special-opcode selection, CIE sharing with the
 * FDE's leading instructions folded in, DW_CFA_nop padding, and on RISC-V
 * the linker-relaxation forms (fixed_advance_pc with ADD16/SUB16, ADD32/
 * SUB32 FDE ranges, SET6/SUB6 advances between GAS fragments).
 */
#include <ctype.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "as.h"

enum {
	DW_LNS_copy = 1, DW_LNS_advance_pc, DW_LNS_advance_line,
	DW_LNS_set_file, DW_LNS_set_column, DW_LNS_negate_stmt,
	DW_LNS_set_basic_block, DW_LNS_const_add_pc, DW_LNS_fixed_advance_pc,
	DW_LNS_set_prologue_end, DW_LNS_set_epilogue_begin,
	DW_LNE_end_sequence = 1, DW_LNE_set_address = 2,
	DW_LNE_set_discriminator = 4,
	LINE_BASE = -5, LINE_RANGE = 14, OPCODE_BASE = 13,
	MAX_SPECIAL_ADDR_DELTA = (255 - OPCODE_BASE) / LINE_RANGE,

	DW_CFA_advance_loc = 0x40, DW_CFA_offset = 0x80, DW_CFA_restore = 0xc0,
	DW_CFA_nop = 0, DW_CFA_advance_loc1 = 2, DW_CFA_advance_loc2 = 3,
	DW_CFA_advance_loc4 = 4, DW_CFA_offset_extended = 5,
	DW_CFA_restore_extended = 6, DW_CFA_undefined = 7,
	DW_CFA_same_value = 8, DW_CFA_register = 9,
	DW_CFA_remember_state = 10, DW_CFA_restore_state = 11,
	DW_CFA_def_cfa = 12, DW_CFA_def_cfa_register = 13,
	DW_CFA_def_cfa_offset = 14, DW_CFA_offset_extended_sf = 0x11,
	DW_CFA_def_cfa_sf = 0x12, DW_CFA_def_cfa_offset_sf = 0x13,
	DW_CFA_GNU_window_save = 0x2d,
	CFI_escape = 0x100, CFI_advance = 0x101,

	FLAG_IS_STMT = 1, FLAG_BASIC_BLOCK = 2, FLAG_PROLOGUE_END = 4,
	FLAG_EPILOGUE_BEGIN = 8,

	/* RISC-V relocations */
	R_RISCV_ADD16 = 34, R_RISCV_ADD32 = 35, R_RISCV_SUB8 = 37,
	R_RISCV_SUB16 = 38, R_RISCV_SUB32 = 39, R_RISCV_SUB6 = 52,
	R_RISCV_SET6 = 53, R_RISCV_SET8 = 54, R_RISCV_SET16 = 55,
	R_RISCV_SET32 = 56, R_RISCV_32_PCREL = 57,
};

/* a code position: section, offset, and GAS fragment number */
typedef struct Pos {
	int sec;
	uint64_t off;
	int frag;
} Pos;

typedef struct Row {
	Pos at;
	unsigned file, line, col, flags, disc;
} Row;

typedef struct Op {
	int op;
	unsigned reg, reg2;
	int64_t off;
	Pos from, to;        /* CFI_advance */
	uint8_t *esc;        /* CFI_escape */
	size_t nesc;
} Op;

typedef struct Fde {
	Pos start, end;
	unsigned ra;
	int signal;
	Op *ops;
	size_t nops, cops;
} Fde;

typedef struct File {
	char *dir, *name;
} File;

typedef struct Rel {
	int sec;
	uint64_t off;
	uint32_t type;
	AsSym *sym;
	int64_t addend;
	int size;            /* in-place bytes for REL targets; 0: none */
} Rel;

typedef struct Dw {
	int frozen;
	File *files;         /* index = .file number */
	unsigned nfiles;
	Row pend;
	int haspend;
	Row *rows;
	size_t nrows, crows;
	Fde *fdes;
	size_t nfdes, cfdes;
	Fde *cur;
	Pos last;
	int64_t cfaoff, cfastack[16];
	int ncfastack;
	Rel *rels;
	size_t nrels, crels;
	unsigned ntmp;
	AsSym **pos;         /* possym's symbols: not in the name table */
	size_t npos, cpos;
} Dw;

static void *
xrealloc(void *p, size_t n)
{
	p = realloc(p, n ? n : 1);
	if (!p) {
		fprintf(stderr, "sigil-as: out of memory\n");
		exit(1);
	}
	return p;
}

#define PUSH(arr, n, c) do { \
	if ((n) == (c)) { \
		(c) = (c) ? (c) * 2 : 16; \
		(arr) = xrealloc((arr), (c) * sizeof *(arr)); \
	} \
} while (0)

static Dw *
dw(As *a)
{
	if (!a->dwarf) {
		a->dwarf = calloc(1, sizeof(Dw));
		if (!a->dwarf) {
			fprintf(stderr, "sigil-as: out of memory\n");
			exit(1);
		}
	}
	return a->dwarf;
}

static Pos
here(As *a)
{
	Pos p;
	p.sec = a->cursec;
	p.off = as_pc(a);
	p.frag = a->secs[a->cursec].frag;
	return p;
}

/* ── .file / .loc ───────────────────────────────────────────────────── */

static int
dot_file(As *a, AsStmt *st)
{
	Dw *d = dw(a);
	const char *p = as_skipws(st->args);
	char *end, *s1, *s2 = 0, *slash, *dir, *name;
	unsigned long n;
	const char *q;

	if (*p == '"')
		return 0; /* .file "name": the symbol-table file name */
	n = strtoul(p, &end, 10);
	if (end == p)
		return as_err(a, "bad .file");
	if (n == 0)
		return as_err(a, ".file 0 (DWARF 5 line tables) is not supported");
	q = as_skipws(end);
	s1 = as_string_arg(a, q);
	if (!s1)
		return -1;
	/* .file N "dir" "name": as_string_arg concatenated both, NUL-split */
	{
		const char *r = q + 1;
		while (*r && *r != '"')
			r += *r == '\\' && r[1] ? 2 : 1;
		r = as_skipws(*r ? r + 1 : r);
		if (*r == '"') {
			s2 = as_string_arg(a, r);
			if (!s2) {
				free(s1);
				return -1;
			}
		} else if (*r)
			return as_err(a, ".file: MD5 and options are not supported");
	}
	if (s2) {
		size_t l1 = strlen(s1), l2 = strlen(s2);
		name = malloc(l1 + l2 + 2);
		if (!name)
			return as_err(a, "out of memory");
		sprintf(name, "%s/%s", s1, s2);
		free(s1);
		free(s2);
	} else
		name = s1;
	if (d->frozen) {
		free(name);
		return 0;
	}
	if (n >= d->nfiles) {
		d->files = xrealloc(d->files, (n + 1) * sizeof *d->files);
		memset(d->files + d->nfiles, 0, (n + 1 - d->nfiles) * sizeof *d->files);
		d->nfiles = (unsigned)n + 1;
	}
	free(d->files[n].dir);
	free(d->files[n].name);
	slash = strrchr(name, '/');
	if (slash) {
		dir = as_dupn(name, (size_t)(slash - name));
		d->files[n].name = as_dupn(slash + 1, strlen(slash + 1));
		free(name);
		d->files[n].dir = dir;
	} else {
		d->files[n].dir = 0;
		d->files[n].name = name;
	}
	return 0;
}

static void
add_row(Dw *d, Row *r)
{
	PUSH(d->rows, d->nrows, d->crows);
	d->rows[d->nrows++] = *r;
}

static int
dot_loc(As *a, AsStmt *st)
{
	Dw *d = dw(a);
	const char *p = as_skipws(st->args);
	char *end;
	Row r;

	memset(&r, 0, sizeof r);
	r.file = (unsigned)strtoul(p, &end, 10);
	if (end == p)
		return as_err(a, "bad .loc");
	p = as_skipws(end);
	r.line = (unsigned)strtoul(p, &end, 10);
	if (end == p)
		return as_err(a, "bad .loc line");
	p = as_skipws(end);
	if (isdigit((unsigned char)*p)) {
		r.col = (unsigned)strtoul(p, &end, 10);
		p = as_skipws(end);
	}
	r.flags = d->haspend ? (d->pend.flags & FLAG_IS_STMT) : FLAG_IS_STMT;
	if (d->nrows && !d->haspend)
		r.flags = d->rows[d->nrows - 1].flags & FLAG_IS_STMT;
	while (*p) {
		const char *w = p;
		size_t n;
		while (*p && !isspace((unsigned char)*p))
			p++;
		n = (size_t)(p - w);
		p = as_skipws(p);
		if (n == 12 && !strncmp(w, "prologue_end", n))
			r.flags |= FLAG_PROLOGUE_END;
		else if (n == 14 && !strncmp(w, "epilogue_begin", n))
			r.flags |= FLAG_EPILOGUE_BEGIN;
		else if (n == 11 && !strncmp(w, "basic_block", n))
			r.flags |= FLAG_BASIC_BLOCK;
		else if ((n == 7 && !strncmp(w, "is_stmt", n))
		|| (n == 13 && !strncmp(w, "discriminator", n))) {
			unsigned long v = strtoul(p, &end, 10);
			if (end == p)
				return as_err(a, "bad .loc %.*s", (int)n, w);
			p = as_skipws(end);
			if (*w == 'i')
				r.flags = v ? (r.flags | FLAG_IS_STMT)
					: (r.flags & ~(unsigned)FLAG_IS_STMT);
			else
				r.disc = (unsigned)v;
		} else
			return as_err(a, "unsupported .loc option '%.*s'", (int)n, w);
	}
	if (r.file == 0 || r.file >= d->nfiles || !d->files[r.file].name)
		return as_err(a, ".loc refers to undeclared file %u", r.file);
	if (!a->final || d->frozen)
		return 0;
	/* GAS: a second .loc before any instruction flushes the first at
	 * the current address */
	if (d->haspend) {
		d->pend.at = here(a);
		add_row(d, &d->pend);
	}
	d->pend = r;
	d->haspend = 1;
	return 0;
}

void
as_dwarf_insn(As *a)
{
	Dw *d = a->dwarf;

	if (!d || !d->haspend || !a->final || d->frozen)
		return;
	d->pend.at = here(a);
	add_row(d, &d->pend);
	d->haspend = 0;
}

/* ── .cfi_* ─────────────────────────────────────────────────────────── */

static Op *
add_op(As *a, int op)
{
	Dw *d = dw(a);
	Fde *f = d->cur;
	Pos p = here(a);
	Op *o;

	if (p.sec != d->last.sec || p.off != d->last.off
	|| p.frag != d->last.frag) {
		PUSH(f->ops, f->nops, f->cops);
		o = &f->ops[f->nops++];
		memset(o, 0, sizeof *o);
		o->op = CFI_advance;
		o->from = d->last;
		o->to = p;
		d->last = p;
	}
	PUSH(f->ops, f->nops, f->cops);
	o = &f->ops[f->nops++];
	memset(o, 0, sizeof *o);
	o->op = op;
	return o;
}

static int
cfi_reg(As *a, const char *s, unsigned *reg)
{
	char *end;
	unsigned long n;
	int r;

	s = as_skipws(s);
	if (isdigit((unsigned char)*s)) {
		n = strtoul(s, &end, 0);
		if (*as_skipws(end))
			return as_err(a, "bad register '%s'", s);
		*reg = (unsigned)n;
		return 0;
	}
	r = a->arch->dwarfreg ? a->arch->dwarfreg(s) : -1;
	if (r < 0)
		return as_err(a, "no DWARF number for register '%s'", s);
	*reg = (unsigned)r;
	return 0;
}

static int
cfi_num(As *a, const char *s, int64_t *x)
{
	AsVal v;
	if (as_expr_all(a, s, &v))
		return -1;
	if (!as_const(a, &v, x))
		return as_err(a, "expected a constant");
	return 0;
}

static int
dot_cfi(As *a, AsStmt *st)
{
	Dw *d = dw(a);
	const char *op = st->op + 5;
	char *args = as_dupn(st->args, strlen(st->args));
	char *f[64];
	int n = as_split(args, f, 64), r = 0, i;
	int record = a->final && !d->frozen;
	unsigned reg = 0, reg2 = 0;
	int64_t x = 0;
	Op *o;

	if (!strcmp(op, "sections")) {
		for (i = 0; i < n; i++)
			if (strcmp(f[i], ".eh_frame")) {
				r = as_err(a, ".cfi_sections %s is not supported", f[i]);
				break;
			}
		goto out;
	}
	if (!strcmp(op, "startproc")) {
		if (n > 1 || (n == 1 && strcmp(f[0], "simple"))) {
			r = as_err(a, "bad .cfi_startproc");
			goto out;
		}
		if (d->cur && record) {
			r = as_err(a, ".cfi_startproc inside a procedure");
			goto out;
		}
		if (!record)
			goto out;
		PUSH(d->fdes, d->nfdes, d->cfdes);
		d->cur = &d->fdes[d->nfdes++];
		memset(d->cur, 0, sizeof *d->cur);
		d->cur->start = d->last = here(a);
		d->cur->ra = (unsigned)a->arch->cfi_ra;
		d->cfaoff = n == 0 ? a->arch->cfi_cfa_off : 0;
		d->ncfastack = 0;
		if (n == 1)
			d->cur->signal = -1; /* simple: no initial instructions */
		goto out;
	}
	if (!record)
		goto out;
	if (!d->cur) {
		r = as_err(a, ".%s outside a procedure", st->op + 1);
		goto out;
	}
	if (!strcmp(op, "endproc")) {
		d->cur->end = here(a);
		d->cur = 0;
		goto out;
	}
	if (!strcmp(op, "def_cfa")) {
		if (n != 2 || cfi_reg(a, f[0], &reg) || cfi_num(a, f[1], &x))
			goto bad;
		o = add_op(a, DW_CFA_def_cfa);
		o->reg = reg;
		o->off = d->cfaoff = x;
	} else if (!strcmp(op, "def_cfa_register")) {
		if (n != 1 || cfi_reg(a, f[0], &reg))
			goto bad;
		add_op(a, DW_CFA_def_cfa_register)->reg = reg;
	} else if (!strcmp(op, "def_cfa_offset") || !strcmp(op, "adjust_cfa_offset")) {
		if (n != 1 || cfi_num(a, f[0], &x))
			goto bad;
		if (op[0] == 'a')
			x += d->cfaoff;
		add_op(a, DW_CFA_def_cfa_offset)->off = d->cfaoff = x;
	} else if (!strcmp(op, "offset") || !strcmp(op, "rel_offset")) {
		if (n != 2 || cfi_reg(a, f[0], &reg) || cfi_num(a, f[1], &x))
			goto bad;
		if (op[0] == 'r')
			x -= d->cfaoff;
		o = add_op(a, DW_CFA_offset);
		o->reg = reg;
		o->off = x;
	} else if (!strcmp(op, "restore") || !strcmp(op, "undefined")
	|| !strcmp(op, "same_value")) {
		int code = op[0] == 'r' ? DW_CFA_restore
			: op[0] == 'u' ? DW_CFA_undefined : DW_CFA_same_value;
		if (n < 1)
			goto bad;
		for (i = 0; i < n; i++) {
			if (cfi_reg(a, f[i], &reg))
				goto bad;
			add_op(a, code)->reg = reg;
		}
	} else if (!strcmp(op, "register")) {
		if (n != 2 || cfi_reg(a, f[0], &reg) || cfi_reg(a, f[1], &reg2))
			goto bad;
		o = add_op(a, DW_CFA_register);
		o->reg = reg;
		o->reg2 = reg2;
	} else if (!strcmp(op, "remember_state")) {
		if (d->ncfastack < 16)
			d->cfastack[d->ncfastack++] = d->cfaoff;
		add_op(a, DW_CFA_remember_state);
	} else if (!strcmp(op, "restore_state")) {
		if (d->ncfastack)
			d->cfaoff = d->cfastack[--d->ncfastack];
		add_op(a, DW_CFA_restore_state);
	} else if (!strcmp(op, "window_save") || !strcmp(op, "negate_ra_state")) {
		add_op(a, DW_CFA_GNU_window_save);
	} else if (!strcmp(op, "escape")) {
		o = add_op(a, CFI_escape);
		o->esc = malloc(n ? (size_t)n : 1);
		o->nesc = (size_t)n;
		for (i = 0; i < n; i++) {
			if (cfi_num(a, f[i], &x) || x < 0 || x > 255)
				goto bad;
			o->esc[i] = (uint8_t)x;
		}
	} else if (!strcmp(op, "signal_frame")) {
		d->cur->signal = 1;
	} else if (!strcmp(op, "return_column")) {
		if (n != 1 || cfi_reg(a, f[0], &reg))
			goto bad;
		d->cur->ra = reg;
	} else
		r = as_err(a, "unsupported directive '%s'", st->op);
	goto out;
bad:
	r = a->errors ? -1 : as_err(a, "bad %s", st->op);
out:
	free(args);
	return r;
}

int
as_dwarf_directive(As *a, AsStmt *st)
{
	if (!strcmp(st->op, ".file"))
		return dot_file(a, st) ? -1 : 1;
	if (!strcmp(st->op, ".loc"))
		return dot_loc(a, st) ? -1 : 1;
	if (!strncmp(st->op, ".cfi_", 5))
		return dot_cfi(a, st) ? -1 : 1;
	return 0;
}

/* ── output helpers ─────────────────────────────────────────────────── */

static void
uleb(AsBuf *b, uint64_t x)
{
	do {
		uint8_t c = x & 0x7f;
		x >>= 7;
		as_b8(b, c | (x ? 0x80 : 0));
	} while (x);
}

static void
sleb(AsBuf *b, int64_t x)
{
	for (;;) {
		uint8_t c = x & 0x7f;
		x >>= 7;
		if ((x == 0 && !(c & 0x40)) || (x == -1 && (c & 0x40))) {
			as_b8(b, c);
			return;
		}
		as_b8(b, c | 0x80);
	}
}

static AsSym *
possym(As *a, Pos p)
{
	Dw *d = a->dwarf;
	char name[32];
	AsSym *s;

	/* a temporary label only its relocations name: kept out of the
	 * symbol table's name hash and order (a .L name never comes first
	 * through them), freed once as_dwarf_relocs hands them to objelf */
	snprintf(name, sizeof name, ".Lsigil_dw%u", d->ntmp++);
	s = calloc(1, sizeof *s);
	if (!s) {
		fprintf(stderr, "sigil-as: out of memory\n");
		exit(1);
	}
	s->name = as_dupn(name, strlen(name));
	s->bind = OBJELF_STB_LOCAL;
	s->elfid = OBJELF_INVALID;
	s->lastpass = -1;
	PUSH(d->pos, d->npos, d->cpos);
	d->pos[d->npos++] = s;
	s->defined = 1;
	s->sec = p.sec;
	s->off = p.off;
	/* RISC-V: relocation pairs name the local label itself, as GAS's
	 * .L0 labels do, not the section symbol */
	if (a->arch->dwarf_linkrelax)
		s->used = 2;
	return s;
}

static void
add_rel(As *a, int sec, uint64_t off, uint32_t type, AsSym *s,
	int64_t addend, int size)
{
	Dw *d = a->dwarf;
	Rel *r;
	PUSH(d->rels, d->nrels, d->crels);
	r = &d->rels[d->nrels++];
	r->sec = sec;
	r->off = off;
	r->type = type;
	r->sym = s;
	r->addend = addend;
	r->size = size;
}

static int
new_sec(As *a, const char *name, uint64_t flags, uint64_t align)
{
	int i;
	for (i = 0; i < a->nsec; i++)
		if (!strcmp(a->secs[i].name, name) && !a->secs[i].group) {
			/* only labelled (".Ldebug_line0:", as gcc and sigil -g
			 * write to name the line program's start): the
			 * generated contents go there, at offset 0 */
			if (!a->secs[i].data.n && !a->secs[i].nfix) {
				a->secs[i].flags = flags;
				a->secs[i].align = align;
				return i;
			}
			return as_err(a, "%s is both written and generated", name) - 1;
		}
	if (a->nsec == a->csec) {
		a->csec = a->csec ? a->csec * 2 : 64;
		a->secs = xrealloc(a->secs, a->csec * sizeof *a->secs);
	}
	memset(&a->secs[a->nsec], 0, sizeof a->secs[0]);
	a->secs[a->nsec].name = as_dupn(name, strlen(name));
	a->secs[a->nsec].type = OBJELF_SHT_PROGBITS;
	a->secs[a->nsec].flags = flags;
	a->secs[a->nsec].align = align;
	a->secs[a->nsec].elfid = OBJELF_INVALID;
	a->secs[a->nsec].secsym = OBJELF_INVALID;
	return a->nsec++;
}

static void
buf_zero_n(AsBuf *b, size_t n)
{
	while (n--)
		as_b8(b, 0);
}

static void
put(AsBuf *b, uint64_t off, int size, uint64_t x)
{
	int i;
	for (i = 0; i < size; i++)
		b->p[off + i] = (uint8_t)(x >> (8 * i));
}

/* ── .debug_line ────────────────────────────────────────────────────── */

static void
inc_line_addr(AsBuf *b, int64_t line_delta, uint64_t addr_delta, int mil)
{
	uint64_t tmp, opcode;
	int need_copy = 0;

	addr_delta /= (uint64_t)mil;
	if (line_delta == INT64_MAX) {
		if (addr_delta == MAX_SPECIAL_ADDR_DELTA)
			as_b8(b, DW_LNS_const_add_pc);
		else if (addr_delta) {
			as_b8(b, DW_LNS_advance_pc);
			uleb(b, addr_delta);
		}
		as_b8(b, 0);
		as_b8(b, 1);
		as_b8(b, DW_LNE_end_sequence);
		return;
	}
	tmp = (uint64_t)(line_delta - LINE_BASE);
	if (tmp >= LINE_RANGE) {
		as_b8(b, DW_LNS_advance_line);
		sleb(b, line_delta);
		line_delta = 0;
		tmp = (uint64_t)(0 - LINE_BASE);
		need_copy = 1;
	}
	if (line_delta == 0 && addr_delta == 0) {
		as_b8(b, DW_LNS_copy);
		return;
	}
	tmp += OPCODE_BASE;
	if (addr_delta < 256 + MAX_SPECIAL_ADDR_DELTA) {
		opcode = tmp + addr_delta * LINE_RANGE;
		if (opcode <= 255) {
			as_b8(b, (uint8_t)opcode);
			return;
		}
		opcode = tmp + (addr_delta - MAX_SPECIAL_ADDR_DELTA) * LINE_RANGE;
		if (opcode <= 255) {
			as_b8(b, DW_LNS_const_add_pc);
			as_b8(b, (uint8_t)opcode);
			return;
		}
	}
	as_b8(b, DW_LNS_advance_pc);
	uleb(b, addr_delta);
	as_b8(b, need_copy ? DW_LNS_copy : (uint8_t)tmp);
}

static void set_address(As *, int, AsBuf *, Pos);

/* RISC-V: DW_LNS_fixed_advance_pc with an ADD16/SUB16 pair; GAS switches
 * to DW_LNE_set_address beyond 50000 bytes (the u16 operand's limit) */
static void
fixed_advance(As *a, int ls, AsBuf *b, Pos from, Pos to)
{
	if (to.off - from.off > 50000) {
		set_address(a, ls, b, to);
		return;
	}
	as_b8(b, DW_LNS_fixed_advance_pc);
	add_rel(a, ls, b->n, R_RISCV_ADD16, possym(a, to), 0, 0);
	add_rel(a, ls, b->n, R_RISCV_SUB16, possym(a, from), 0, 0);
	as_b16(b, 0);
}

static void
set_address(As *a, int ls, AsBuf *b, Pos p)
{
	int asz = a->arch->elfclass64 ? 8 : 4;
	as_b8(b, 0);
	uleb(b, (uint64_t)asz + 1);
	as_b8(b, DW_LNE_set_address);
	add_rel(a, ls, b->n, (uint32_t)a->arch->datareloc(asz, 0),
		possym(a, p), 0, asz);
	buf_zero_n(b, (size_t)asz);
}

static int
build_line(As *a)
{
	Dw *d = a->dwarf;
	AsBuf b = {0};
	int ls, mil = a->arch->line_min_insn ? a->arch->line_min_insn : 1;
	int relax = a->arch->dwarf_linkrelax;
	char **dirs = 0;
	unsigned ndirs = 0, i, k;
	unsigned *fdir;
	int *order, norder = 0;
	uint64_t hdrlen_at, hdr_start;
	size_t r;

	ls = new_sec(a, ".debug_line", 0, 1);
	if (ls < 0)
		return -1;
	/* header (DWARF 3, as GAS writes without .file 0) */
	as_b32(&b, 0);
	as_b16(&b, 3);
	hdrlen_at = b.n;
	as_b32(&b, 0);
	hdr_start = b.n;
	as_b8(&b, (uint8_t)mil);
	as_b8(&b, 1);
	as_b8(&b, (uint8_t)LINE_BASE);
	as_b8(&b, LINE_RANGE);
	as_b8(&b, OPCODE_BASE);
	{
		static const uint8_t len[] = {0, 1, 1, 1, 1, 0, 0, 0, 1, 0, 0, 1};
		as_bytes(&b, len, sizeof len);
	}
	fdir = calloc(d->nfiles ? d->nfiles : 1, sizeof *fdir);
	dirs = calloc(d->nfiles ? d->nfiles : 1, sizeof *dirs);
	for (i = 1; i < d->nfiles; i++) {
		if (!d->files[i].dir)
			continue;
		for (k = 0; k < ndirs; k++)
			if (!strcmp(dirs[k], d->files[i].dir))
				break;
		if (k == ndirs)
			dirs[ndirs++] = d->files[i].dir;
		fdir[i] = k + 1;
	}
	for (k = 0; k < ndirs; k++)
		as_bytes(&b, dirs[k], strlen(dirs[k]) + 1);
	as_b8(&b, 0);
	for (i = 1; i < d->nfiles; i++) {
		const char *nm = d->files[i].name ? d->files[i].name : "";
		as_bytes(&b, nm, strlen(nm) + 1);
		uleb(&b, fdir[i]);
		uleb(&b, 0);
		uleb(&b, 0);
	}
	as_b8(&b, 0);
	put(&b, hdrlen_at, 4, b.n - hdr_start);
	free(fdir);
	free(dirs);

	/* one sequence per section, in order of first row */
	order = malloc((size_t)(a->nsec + 1) * sizeof *order);
	for (r = 0; r < d->nrows; r++) {
		int s = d->rows[r].at.sec, j;
		for (j = 0; j < norder; j++)
			if (order[j] == s)
				break;
		if (j == norder)
			order[norder++] = s;
	}
	for (k = 0; k < (unsigned)norder; k++) {
		int s = order[k];
		unsigned file = 1, col = 0, flags = FLAG_IS_STMT;
		int64_t line = 1;
		Pos last = {0, 0, 0};
		int first = 1;
		for (r = 0; r < d->nrows; r++) {
			Row *e = &d->rows[r];
			if (e->at.sec != s)
				continue;
			if (e->file != file) {
				as_b8(&b, DW_LNS_set_file);
				uleb(&b, e->file);
				file = e->file;
			}
			if (e->col != col) {
				as_b8(&b, DW_LNS_set_column);
				uleb(&b, e->col);
				col = e->col;
			}
			if (e->disc) {
				AsBuf t = {0};
				uleb(&t, e->disc);
				as_b8(&b, 0);
				uleb(&b, t.n + 1);
				as_b8(&b, DW_LNE_set_discriminator);
				as_bytes(&b, t.p, t.n);
				free(t.p);
			}
			if ((e->flags ^ flags) & FLAG_IS_STMT) {
				as_b8(&b, DW_LNS_negate_stmt);
				flags ^= FLAG_IS_STMT;
			}
			if (e->flags & FLAG_BASIC_BLOCK)
				as_b8(&b, DW_LNS_set_basic_block);
			if (e->flags & FLAG_PROLOGUE_END)
				as_b8(&b, DW_LNS_set_prologue_end);
			if (e->flags & FLAG_EPILOGUE_BEGIN)
				as_b8(&b, DW_LNS_set_epilogue_begin);
			if (first) {
				set_address(a, ls, &b, e->at);
				inc_line_addr(&b, (int64_t)e->line - line, 0, mil);
				first = 0;
			} else if (!relax)
				inc_line_addr(&b, (int64_t)e->line - line,
					e->at.off - last.off, mil);
			else {
				if ((int64_t)e->line != line) {
					as_b8(&b, DW_LNS_advance_line);
					sleb(&b, (int64_t)e->line - line);
				}
				fixed_advance(a, ls, &b, last, e->at);
				as_b8(&b, DW_LNS_copy);
			}
			line = e->line;
			last = e->at;
		}
		{
			/* GAS ends the sequence before the section's
			 * round-up padding */
			Pos end = {s, a->secs[s].rawsize, a->secs[s].frag};
			if (!relax)
				inc_line_addr(&b, INT64_MAX, end.off - last.off, mil);
			else {
				fixed_advance(a, ls, &b, last, end);
				as_b8(&b, 0);
				as_b8(&b, 1);
				as_b8(&b, DW_LNE_end_sequence);
			}
		}
	}
	free(order);
	put(&b, 0, 4, b.n - 4);
	a->secs[ls].data = b;
	a->secs[ls].size = b.n;
	return 0;
}

/* ── .eh_frame ──────────────────────────────────────────────────────── */

static void
out_op(As *a, int es, AsBuf *b, Op *o)
{
	int64_t daf = a->arch->cfi_data_align;
	int64_t x;
	uint64_t delta;

	switch (o->op) {
	case CFI_advance:
		delta = (o->to.off - o->from.off) / (uint64_t)a->arch->cfi_code_align;
		if (a->arch->dwarf_linkrelax && o->from.frag != o->to.frag && delta) {
			/* GAS can't fold an advance across fragments on RISC-V:
			 * the opcode's low bits (or the operand) carry SETn/SUBn */
			uint32_t set, sub;
			int size;
			if (delta <= 0x3f) {
				as_b8(b, (uint8_t)(DW_CFA_advance_loc | delta));
				set = R_RISCV_SET6;
				sub = R_RISCV_SUB6;
				size = 0;
			} else if (delta <= 0xff) {
				as_b8(b, DW_CFA_advance_loc1);
				set = R_RISCV_SET8;
				sub = R_RISCV_SUB8;
				size = 1;
			} else if (delta <= 0xffff) {
				as_b8(b, DW_CFA_advance_loc2);
				set = R_RISCV_SET16;
				sub = R_RISCV_SUB16;
				size = 2;
			} else {
				as_b8(b, DW_CFA_advance_loc4);
				set = R_RISCV_SET32;
				sub = R_RISCV_SUB32;
				size = 4;
			}
			{
				uint64_t at = size ? b->n : b->n - 1;
				add_rel(a, es, at, set, possym(a, o->to), 0, 0);
				add_rel(a, es, at, sub, possym(a, o->from), 0, 0);
				for (; size > 0; size--, delta >>= 8)
					as_b8(b, (uint8_t)delta); /* GAS keeps the value */
			}
			return;
		}
		if (delta == 0)
			;
		else if (delta <= 0x3f)
			as_b8(b, (uint8_t)(DW_CFA_advance_loc + delta));
		else if (delta <= 0xff) {
			as_b8(b, DW_CFA_advance_loc1);
			as_b8(b, (uint8_t)delta);
		} else if (delta <= 0xffff) {
			as_b8(b, DW_CFA_advance_loc2);
			as_b16(b, (uint16_t)delta);
		} else {
			as_b8(b, DW_CFA_advance_loc4);
			as_b32(b, (uint32_t)delta);
		}
		return;
	case DW_CFA_def_cfa:
		if (o->off < 0) {
			as_b8(b, DW_CFA_def_cfa_sf);
			uleb(b, o->reg);
			sleb(b, o->off / daf);
		} else {
			as_b8(b, DW_CFA_def_cfa);
			uleb(b, o->reg);
			uleb(b, (uint64_t)o->off);
		}
		return;
	case DW_CFA_def_cfa_register:
		as_b8(b, DW_CFA_def_cfa_register);
		uleb(b, o->reg);
		return;
	case DW_CFA_def_cfa_offset:
		if (o->off < 0) {
			as_b8(b, DW_CFA_def_cfa_offset_sf);
			sleb(b, o->off / daf);
		} else {
			as_b8(b, DW_CFA_def_cfa_offset);
			uleb(b, (uint64_t)o->off);
		}
		return;
	case DW_CFA_offset:
		x = o->off / daf;
		if (x < 0) {
			as_b8(b, DW_CFA_offset_extended_sf);
			uleb(b, o->reg);
			sleb(b, x);
		} else if (o->reg <= 0x3f) {
			as_b8(b, (uint8_t)(DW_CFA_offset + o->reg));
			uleb(b, (uint64_t)x);
		} else {
			as_b8(b, DW_CFA_offset_extended);
			uleb(b, o->reg);
			uleb(b, (uint64_t)x);
		}
		return;
	case DW_CFA_restore:
		if (o->reg <= 0x3f)
			as_b8(b, (uint8_t)(DW_CFA_restore + o->reg));
		else {
			as_b8(b, DW_CFA_restore_extended);
			uleb(b, o->reg);
		}
		return;
	case DW_CFA_undefined:
	case DW_CFA_same_value:
		as_b8(b, (uint8_t)o->op);
		uleb(b, o->reg);
		return;
	case DW_CFA_register:
		as_b8(b, DW_CFA_register);
		uleb(b, o->reg);
		uleb(b, o->reg2);
		return;
	case CFI_escape:
		as_bytes(b, o->esc, o->nesc);
		return;
	default:
		as_b8(b, (uint8_t)o->op);
	}
}

static int
same_op(Op *x, Op *y)
{
	return x->op == y->op && x->reg == y->reg && x->reg2 == y->reg2
		&& x->off == y->off;
}

typedef struct Cie {
	uint64_t at;
	unsigned ra;
	int signal;
	Op *ops;
	size_t nops;
} Cie;

static void
pad(AsBuf *b, uint64_t start, unsigned align)
{
	(void)start; /* GAS aligns the section offset (frag_align) */
	while (b->n % align)
		as_b8(b, DW_CFA_nop);
}

static int
build_eh(As *a)
{
	Dw *d = a->dwarf;
	const AsArch *ar = a->arch;
	/* GAS pads the CIEs and FDEs to 4 bytes, the last FDE to the
	 * address size (EH_FRAME_ALIGNMENT) */
	unsigned align = ar->elfclass64 ? 8 : 4;
	int es;
	AsBuf b = {0};
	Cie *cies = 0;
	size_t ncies = 0, i, j, k;

	es = new_sec(a, ".eh_frame", OBJELF_SHF_ALLOC
		| (ar->ehwrite ? OBJELF_SHF_WRITE : 0), align);
	if (es < 0)
		return -1;
	cies = calloc(d->nfdes ? d->nfdes : 1, sizeof *cies);
	for (i = 0; i < d->nfdes; i++) {
		Fde *f = &d->fdes[i];
		size_t lead = 0;
		Cie *c = 0;
		uint64_t start, at;

		if (f->signal < 0)
			return as_err(a, ".cfi_startproc simple is not supported");
		/* leading instructions before the first advance join the CIE */
		while (lead < f->nops && f->ops[lead].op != CFI_advance
		&& f->ops[lead].op != DW_CFA_remember_state
		&& f->ops[lead].op != CFI_escape)
			lead++;
		/* GAS (select_cie_for_fde) searches the newest CIE first and
		 * takes one whose instructions are a prefix of the FDE's; the
		 * FDE keeps the rest */
		for (j = ncies; j-- > 0;) {
			Cie *x = &cies[j];
			if (x->ra != f->ra || x->signal != f->signal || x->nops > lead)
				continue;
			for (k = 0; k < x->nops && same_op(&x->ops[k], &f->ops[k]); k++)
				;
			if (k == x->nops) {
				c = x;
				lead = x->nops;
				break;
			}
		}
		if (!c) {
			Op init[2];
			int ninit = 0;
			c = &cies[ncies++];
			c->at = b.n;
			c->ra = f->ra;
			c->signal = f->signal;
			c->ops = f->ops;
			c->nops = lead;
			as_b32(&b, 0);
			start = b.n;
			as_b32(&b, 0);
			as_b8(&b, ar->cfi_version);
			as_bytes(&b, f->signal ? "zRS" : "zR", f->signal ? 4 : 3);
			uleb(&b, (uint64_t)ar->cfi_code_align);
			sleb(&b, ar->cfi_data_align);
			if (ar->cfi_version == 1)
				as_b8(&b, (uint8_t)f->ra);
			else
				uleb(&b, f->ra);
			uleb(&b, 1);
			as_b8(&b, 0x1b); /* DW_EH_PE_pcrel | DW_EH_PE_sdata4 */
			memset(init, 0, sizeof init);
			init[0].op = DW_CFA_def_cfa;
			init[0].reg = (unsigned)ar->cfi_sp;
			init[0].off = ar->cfi_cfa_off;
			ninit = 1;
			if (ar->cfi_ra_off) {
				init[1].op = DW_CFA_offset;
				init[1].reg = (unsigned)ar->cfi_ra;
				init[1].off = ar->cfi_ra_off;
				ninit = 2;
			}
			for (k = 0; k < (size_t)ninit; k++)
				out_op(a, es, &b, &init[k]);
			for (k = 0; k < lead; k++)
				out_op(a, es, &b, &f->ops[k]);
			pad(&b, start - 4, 4);
			put(&b, start - 4, 4, b.n - start);
		}
		/* FDE */
		at = b.n;
		as_b32(&b, 0);
		start = b.n;
		as_b32(&b, (uint32_t)(b.n - c->at));
		/* pc_begin: DW_EH_PE_pcrel | sdata4 */
		add_rel(a, es, b.n, ar->dwarf_linkrelax ? R_RISCV_32_PCREL
			: (uint32_t)ar->datareloc(4, 1), possym(a, f->start), 0, 4);
		as_b32(&b, 0);
		if (ar->dwarf_linkrelax) {
			add_rel(a, es, b.n, R_RISCV_ADD32, possym(a, f->end), 0, 0);
			add_rel(a, es, b.n, R_RISCV_SUB32, possym(a, f->start), 0, 0);
			as_b32(&b, 0);
		} else
			as_b32(&b, (uint32_t)(f->end.off - f->start.off));
		uleb(&b, 0);
		for (k = lead; k < f->nops; k++)
			out_op(a, es, &b, &f->ops[k]);
		pad(&b, at, i + 1 == d->nfdes ? align : 4);
		put(&b, at, 4, b.n - start);
	}
	free(cies);
	a->secs[es].data = b;
	a->secs[es].size = b.n;
	return 0;
}

int
as_dwarf_build(As *a)
{
	Dw *d = dw(a);
	size_t i;

	d->frozen = 1;
	d->haspend = 0; /* a trailing .loc with no instruction emits no row */
	if (d->cur)
		return as_err(a, "missing .cfi_endproc");
	for (i = 0; i < d->nfdes; i++)
		if (d->fdes[i].start.sec != d->fdes[i].end.sec)
			return as_err(a, ".cfi_startproc and .cfi_endproc in different sections");
	/* GAS writes a (possibly empty) line table whenever there are rows
	 * or the source supplies its own .debug_info */
	for (i = 0; i < (size_t)a->nsec; i++)
		if (!strcmp(a->secs[i].name, ".debug_info"))
			break;
	if (d->nrows && i == (size_t)a->nsec)
		return as_err(a, ".loc without .debug_info: GAS would generate "
			"the compile unit, which is not supported");
	if ((d->nrows || i < (size_t)a->nsec) && build_line(a))
		return -1;
	if (d->nfdes && build_eh(a))
		return -1;
	/* the rows and CFI programs are bytes now: not read again */
	free(d->rows);
	d->rows = 0;
	d->nrows = d->crows = 0;
	for (i = 0; i < d->nfdes; i++) {
		size_t j;
		for (j = 0; j < d->fdes[i].nops; j++)
			free(d->fdes[i].ops[j].esc);
		free(d->fdes[i].ops);
		d->fdes[i].ops = 0;
		d->fdes[i].nops = d->fdes[i].cops = 0;
	}
	return 0;
}

/* relocations for the generated sections, once ELF indexes exist */
int
as_dwarf_relocs(As *a)
{
	Dw *d = a->dwarf;
	size_t i;

	if (!d)
		return 0;
	if (objelf_reserve_relocs(a->obj, d->nrels))
		return as_err(a, "out of memory for relocations");
	for (i = 0; i < d->nrels; i++) {
		Rel *r = &d->rels[i];
		AsSec *s = &a->secs[r->sec];
		int64_t inplace = 0;
		if (as_reloc(a, s, r->off, r->type, r->sym, r->addend, &inplace))
			return -1;
		if (r->size && !a->arch->target().rela)
			put(&s->data, r->off, r->size, (uint64_t)inplace);
	}
	free(d->rels);  /* objelf has them now */
	d->rels = 0;
	d->nrels = d->crels = 0;
	for (i = 0; i < d->npos; i++) {
		free(d->pos[i]->name);
		free(d->pos[i]);
	}
	free(d->pos);
	d->pos = 0;
	d->npos = d->cpos = 0;
	return 0;
}

/* everything as_dwarf kept, once the object is written */
void
as_dwarf_free(As *a)
{
	Dw *d = a->dwarf;
	size_t i, j;

	if (!d)
		return;
	for (i = 0; i < d->nfdes; i++) {
		for (j = 0; j < d->fdes[i].nops; j++)
			free(d->fdes[i].ops[j].esc);
		free(d->fdes[i].ops);
	}
	free(d->fdes);
	free(d->rows);
	free(d->rels);
	for (i = 0; i < d->nfiles; i++) {
		free(d->files[i].dir);
		free(d->files[i].name);
	}
	free(d->files);
	free(d);
	a->dwarf = 0;
}
