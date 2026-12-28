#include <sys/stat.h>
#include "sigil.h"
#include "dwarf.h"
#include "srcpos/srcpos.h"
#include <ctype.h>
#include <errno.h>
#include <inttypes.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Manifest constants (`const <type> @name = <literal>;`) */
typedef struct SigilConst SigilConst;
struct SigilConst {
	char *name;
	SigilType *ty;
	int64_t ival;
	double dval;
	SigilConst *next;
};

/* Map a SigilType to a DWARF type id for the .debug_info DIEs (D3).
 * Aliases are unwrapped; struct/array values degrade to pointer-to-void
 * (their temps are pointers to the allocation). */
static int
ptr_ty_id(SigilType *t)
{
	while (t && t->kind == STY_ALIAS)
		t = t->u.alias.target;
	if (!t)
		return dw_ptr(-1);
	switch (t->kind) {
	case STY_INT:
		if (t->u.integer.bits == 1)
			return dw_base("bool", DW_ATE_boolean, 1);
		return dw_base(strf(PHeap, "%c%u", t->u.integer.sign ? 'i' : 'u',
			t->u.integer.bits),
			t->u.integer.sign ? DW_ATE_signed : DW_ATE_unsigned,
			(int)t->size);
	case STY_CHAR: return dw_base("char", DW_ATE_unsigned, 4);
	case STY_F32:  return dw_base("f32", DW_ATE_float, 4);
	case STY_F64:  return dw_base("f64", DW_ATE_float, 8);
	case STY_PTR:  return dw_ptr(ptr_ty_id(t->u.ptr_elem));
	default:       return dw_ptr(-1); /* struct/array: ptr to void */
	}
}

/* Blocks split by `chk`: the original block branches to a synthesized
 * panic block / continuation block, so phis that list the original block
 * as an argument predecessor must point at the continuation instead. */
typedef struct SplitPair SplitPair;
struct SplitPair {
	Blk *orig;
	Blk *cont;
	SplitPair *next;
};

/* Wide phis (limb band): lowered to copies on each incoming edge, so
 * split blocks are remapped here as well (see the limb-band section). */
typedef struct WidePhi WidePhi;
struct WidePhi {
	Ref dest;
	SigilType *ty;
	Blk *home;     /* the block the phi heads */
	uint narg;
	Blk **blk;
	Ref *arg;
	WidePhi *next;
};

typedef enum {
	TOK_EOF = 0,
	TOK_NL,
	
	/* Punctuation */
	TOK_LBRACE,   /* { */
	TOK_RBRACE,   /* } */
	TOK_LPAREN,   /* ( */
	TOK_RPAREN,   /* ) */
	TOK_LBRACKET, /* [ */
	TOK_RBRACKET, /* ] */
	TOK_COMMA,    /* , */
	TOK_COLON,    /* : */
	TOK_SEMI,     /* ; */
	TOK_EQ,       /* = */
	TOK_LT,       /* < */
	TOK_GT,       /* > */
	TOK_PLUS,     /* + */
	TOK_ELLIPSIS, /* ... (variadic parameters and arguments) */

	/* Sigils / Identifiers / Literals */
	TOK_GLOBAL,   /* @ident */
	TOK_TEMP,     /* %ident */
	TOK_IDENT,    /* bare ident */
	TOK_INT,      /* integer literal */
	TOK_FLOAT,    /* float literal */
	TOK_STR,      /* string literal */
	TOK_CHRLIT,   /* char literal 't' (u32 codepoint, book 28.1.1) */

	TOK_INTTY,    /* iN / uN / bool: int_val = N, int_sign = signedness */

	/* the reserved words (sigil_kw.h) */
#define KW(w, N) TOK_##N,
#include "sigil_kw.h"
} TokenKind;

typedef struct {
	TokenKind kind;
	int line;
	int col;
	int64_t int_val;
	int int_sign;     /* TOK_INTTY */
	double float_val;
	char *str_val;
} Token;

/* A string -> int map on the plain heap, reset per function: the name
 * lookups below were linear scans, quadratic in a function's size. */
typedef struct StrMap StrMap;
struct StrMap {
	char **k;
	int *v;
	uint *h; /* each key's hash: a probe compares it before the string */
	uint cap, n;
};

/* A set of names on the plain heap: the arena is freed after every data
 * definition and function (main.c), and these tables outlive both.
 * Open addressing over full strdup'd names (no length cap). */
typedef struct NameSet NameSet;
struct NameSet {
	char **k;
	uint cap, n;
};

/* one symbol's attributes, given before its definition and its uses */
typedef struct SymAttr SymAttr;
struct SymAttr {
	SymAttr *next;
	char *name;
	int weak;
	int align;
	char *sec;          /* quoted, as written */
};

/* One compilation: what lasts across its inputs (every --avail file, the
 * module's own text, the inliner's replay, the wide-helper prelude). main
 * makes it and hands it to each parse_sigil. */
struct SigilUnit {
	/* top-level symbols (func/data/const/type) defined so far (S079) */
	NameSet top_symbols;
	NameSet top_functions;
	/* names the --avail inputs declared (types and consts): this file
	 * and the other inputs declare them again, the same */
	NameSet avail_names;
	/* thread-local symbols: `thread data @x = {...}` defines one,
	 * `thread @x` declares one defined elsewhere (before its uses) */
	char (*tls_syms)[64];
	int n_tls_syms;
	/* names already used as ordinary symbols: a later `thread` line for
	 * one would leave those uses addressing it as a plain global, so it
	 * is an error (a hash set of the names, grown by doubling) */
	char **plain_syms;
	uint32_t plain_cap, plain_n;
	/* thread-locals reached through general-dynamic stubs (--pic=shared) */
	char (*tls_gd)[64];
	int n_tls_gd;
	/* what `weak @x`, `section @x "name"` and `align @x N` said */
	struct SymAttr *sym_attrs;
	int wide_used;      /* compile the wide-helper prelude at the end */
	int in_prelude;     /* ... and it is being compiled */
	int wide_nconst;    /* wide constants named so far: unique names */
	struct KwMemo *kw_memo; /* identifier -> keyword, memoized */
	uint kw_cap, kw_n;
	/* Token text lives as long as the compilation (it is never freed):
	 * a bump slab of 64 KiB blocks, not a calloc per token. */
	char *slab;
	size_t slab_left;
	SigilTypes types;    /* named types (per input) and interned ints */
};

/* One parse_sigil call: one input text, read top to bottom. parse_sigil
 * makes it on its stack and every function of the parser takes it. */
typedef struct Parser {
	SigilUnit *unit;
	ParseMode pmode;    /* how this text is parsed (Fn.pmode) */
	Sink *sink;         /* where the definitions read go (main.c) */

	/* the lexer: the whole input, read up front; next_char walks it */
	FILE *src_file;
	unsigned char *src_buf, *src_p, *src_end;
	char *src_path;
	int src_line;
	int src_rawline;    /* the line in the (maybe reordered) text */
	int src_col;
	int src_peek_char;
	Token cur_tok;
	Token peek_tok;
	bool has_peek;

	/* manifest constants (`const <type> @name = <literal>;`) */
	struct SigilConst *sigil_consts;

	/* Source location of the statement being parsed (-g, 29.6/D3):
	 * emitted as an Odbgloc before each instruction so GAS can build
	 * .debug_line. */
	int stmt_line;
	int stmt_col;
	int last_dbg_line;
	int last_dbg_col;
	/* Sigma source positions (29.3.1): `file <id> "<path>"` at the top
	 * level, `loc <id> <line> <col>` in a body. The table lives in
	 * srcpos.sig; here the directives are read and, under -g, each Sigma
	 * file gets a GAS file number, packed into Odbgloc's column as
	 * col | number << DBG_FILE_SHIFT. */
	uint sigil_gasfile;                /* the sigIL input's own number */
	uint src_gasfile[SRCPOS_MAXFILE];  /* Sigma file id -> number, 0 = none yet */

	/* the function being parsed (0 between functions) and its state */
	Fn *cur_fn;
	char *parsing_fn;
	struct FnBlocks *fb;
	/* Per-function temp name -> SigilType table (S075). The frontend
	 * knows each statement destination's exact SigilType (loads, arith,
	 * converts, params, ...); the verifier's S075 check (chk on a
	 * non-pointer) uses it to tell pointers from scalars, which the
	 * IR-level class (Kl) can't. */
	struct TempTy { char *name; SigilType *ty; } *temp_ty_tab;
	int ntemp_ty;
	StrMap temp_ty_idx; /* name -> temp_ty_tab index */
	StrMap tmp_idx;     /* name -> cur_fn->tmp index */
	int tmp_idx_upto;   /* cur_fn->tmp[Tmp0 .. tmp_idx_upto) are in tmp_idx */
	int cur_anyalias;   /* the statement being parsed is `load/store any` */
	struct WideSlot *wide_slots;   /* this function's start-block slots */
	struct WideConst *wide_consts; /* constants to emit after the function */
	/* wide values known (wknown_*), for wide_known_fn only */
	struct WideKnown *wide_known;
	Fn *wide_known_fn;
	struct WideKnown *wide_nz;
	/* per-function caches of the vector lowering (parse_vec.inc) */
	struct SplatSrc *splat_srcs;
	struct MaskChunks *mchunks;
} Parser;
int sigil_parsing; /* a function body is being read (die's report) */

/* the GAS file number of Sigma file `id` */
static uint
srcpos_gasfile(Parser *ps, int64_t id)
{
	if (id <= 0 || id >= SRCPOS_MAXFILE || !srcpos_file_path(id))
		return ps->sigil_gasfile;
	if (!ps->src_gasfile[id]) {
		ps->sink->dbgfile(ps->sink, (char *)(intptr_t)srcpos_file_path(id));
		ps->src_gasfile[id] = emitdbgcur();
	}
	return ps->src_gasfile[id];
}

/* the -g location of the next statement: the Sigma one if a `loc` applies */
static void
dbg_position(Parser *ps, int *line, int *col)
{
	if (srcpos_line(0) > 0) {
		*line = (int)srcpos_line(0);
		*col = (int)srcpos_col(0) | (int)(srcpos_gasfile(ps, srcpos_file_id(0)) << DBG_FILE_SHIFT);
	} else {
		*line = ps->stmt_line;
		/* by number: a Sigma file may have been named since */
		*col = ps->stmt_col | (int)(ps->sigil_gasfile << DBG_FILE_SHIFT);
	}
}


static int
sm_get(StrMap *m, char *name)
{
	uint i, h;

	if (!m->cap)
		return -1;
	h = hash(name);
	for (i = h & (m->cap - 1); m->k[i]; i = (i + 1) & (m->cap - 1))
		if (m->h[i] == h && strcmp(m->k[i], name) == 0)
			return m->v[i];
	return -1;
}

/* name -> v unless name is already there (the first entry wins, as the
 * scans it replaces returned the first match) */
static void
sm_add(StrMap *m, char *name, int v)
{
	char **ok;
	int *ov;
	uint *oh;
	uint i, j, ocap, h;

	if (2 * (m->n + 1) > m->cap) {
		ok = m->k;
		ov = m->v;
		oh = m->h;
		ocap = m->cap;
		m->cap = ocap ? 2 * ocap : 256;
		m->k = emalloc(m->cap * sizeof m->k[0]);
		m->v = emalloc(m->cap * sizeof m->v[0]);
		m->h = emalloc(m->cap * sizeof m->h[0]);
		for (j = 0; j < ocap; j++)
			if (ok[j]) {
				for (i = oh[j] & (m->cap - 1); m->k[i]; i = (i + 1) & (m->cap - 1))
					;
				m->k[i] = ok[j];
				m->v[i] = ov[j];
				m->h[i] = oh[j];
			}
		free(ok);
		free(ov);
		free(oh);
	}
	h = hash(name);
	for (i = h & (m->cap - 1); m->k[i]; i = (i + 1) & (m->cap - 1))
		if (m->h[i] == h && strcmp(m->k[i], name) == 0)
			return;
	m->k[i] = name;
	m->v[i] = v;
	m->h[i] = h;
	m->n++;
}

static void
sm_reset(StrMap *m)
{
	free(m->k);
	free(m->v);
	free(m->h);
	m->k = 0;
	m->v = 0;
	m->h = 0;
	m->cap = m->n = 0;
}


static void
record_temp_ty(Parser *ps, char *name, SigilType *ty)
{
	int i = sm_get(&ps->temp_ty_idx, name);

	if (i >= 0) {
		ps->temp_ty_tab[i].ty = ty;
		return;
	}
	vgrow(&ps->temp_ty_tab, ps->ntemp_ty + 1);
	ps->temp_ty_tab[ps->ntemp_ty].name = name;
	ps->temp_ty_tab[ps->ntemp_ty].ty = ty;
	sm_add(&ps->temp_ty_idx, name, ps->ntemp_ty);
	ps->ntemp_ty++;
}

static SigilType *
lookup_temp_ty(Parser *ps, char *name)
{
	int i = sm_get(&ps->temp_ty_idx, name);

	return i >= 0 ? ps->temp_ty_tab[i].ty : NULL;
}

/* S075: a chk operand must be a pointer.  Pointers are 8-byte Kl values
 * in this IR (and pointer arithmetic via add is legal), so only fire on
 * types that are provably not pointers: sub-8-byte scalars and floats. */
static int
is_definitely_non_ptr(SigilType *ty)
{
	ty = sigil_unalias(ty);
	if (!ty)
		return 0;
	switch (ty->kind) {
	case STY_INT:
		return ty->u.integer.bits != 64;
	case STY_CHAR: case STY_F32: case STY_F64:
		return 1;
	default:
		return 0;
	}
}

static const char *
type_name(SigilType *ty)
{
	while (ty && ty->kind == STY_ALIAS)
		ty = ty->u.alias.target;
	if (!ty)
		return "void";
	switch (ty->kind) {
	case STY_VOID: return "void";
	case STY_INT:
		return strf(PHeap, "%c%u", ty->u.integer.sign ? 'i' : 'u',
			ty->u.integer.bits);
	case STY_CHAR: return "char";
	case STY_F32:  return "f32";
	case STY_F64:  return "f64";
	case STY_F128: return "f128";
	case STY_PTR:  return "ptr";
	case STY_ARRAY: return "array";
	case STY_STRUCT: return "struct";
	case STY_UNION: return "union";
	case STY_VEC:
		return strf(PHeap, "vec<%s, %u>", type_name(ty->u.vec.elem),
			ty->u.vec.lanes);
	case STY_MASK:
		return strf(PHeap, "mask<%u>", ty->u.vec.lanes);
	default: return "?";
	}
}

/* A readable spelling for pointer diagnostics. Keep non-pointer aggregate
 * names compact; nested pointers retain enough structure to expose exactly
 * which pointee annotation is inconsistent. */
static char *
type_desc(SigilType *ty)
{
	ty = sigil_unalias(ty);
	if (ty && ty->kind == STY_PTR)
		return strf(PHeap, "ptr(%s)", ty->u.ptr_elem
			? type_desc(ty->u.ptr_elem) : "func");
	if (ty && ty->kind == STY_ARRAY)
		return strf(PHeap, "[%s x %"PRIu64"]",
			type_desc(ty->u.array.elem), ty->u.array.count);
	return (char *)type_name(ty);
}

/* The declared access type, not merely its byte size, must be the pointer's
 * pointee type. ptr(void) is accepted as an operand annotation through the
 * opaque-pointer compatibility rule, but a memory operation still needs a
 * concrete pointer annotation that agrees with the accessed value. */
static void
check_ldst_pointee(SigilType *elem_ty, SigilType *ptr_ty, const char *op)
{
	SigilType *p = sigil_unalias(ptr_ty);
	if (p && p->kind == STY_PTR
	&& (!p->u.ptr_elem || !sigil_type_equal(p->u.ptr_elem, elem_ty)))
		verr(SLdStType, "%s of %s through %s is a type mismatch",
			op, type_desc(elem_ty), type_desc(ptr_ty));
}

/* Aggregate and limb-band SSA values are represented as addresses in sigIL,
 * even though the frontend records their source value type rather than
 * ptr(T). Treat those values as an address to their own type when they are
 * consumed in a pointer-typed position. */
static int
temp_pointer_compatible(SigilType *actual_ty, SigilType *expected_ty)
{
	SigilType *a = sigil_unalias(actual_ty);
	SigilType *e = sigil_unalias(expected_ty);
	SigilType *pointee;

	if (!a || !e || e->kind != STY_PTR)
		return 0;
	if (a->kind == STY_PTR)
		return sigil_ptr_compatible(actual_ty, expected_ty);
	if (!sigil_is_mem(actual_ty))
		return 0;
	pointee = sigil_unalias(e->u.ptr_elem);
	return (pointee && pointee->kind == STY_VOID)
		|| sigil_type_equal(actual_ty, e->u.ptr_elem);
}

SIGIL_NORETURN static void parse_err(Parser *ps, char *fmt, ...) __attribute__((noreturn));
/* Integers wider than 64 bits are memory-resident limb arrays (book
 * 30.10); register-class operations on them are rejected until the limb
 * lowering handles them. */
static void
require_int_reg(Parser *ps, SigilType *ty, char *op)
{
	if (sigil_is_wide(ty))
		parse_err(ps, "%s on %s values is not supported yet", op, type_name(ty));
}

static void parse_err(Parser *ps, char *fmt, ...) {
	va_list ap;
	char *wp = ps->src_path ? ps->src_path : "<input>";
	int wl = ps->cur_tok.line, wc = ps->cur_tok.col;
	srcpos_where(&wp, &wl, &wc);
	va_start(ap, fmt);
	zork_vreport(ZORK_PARSE, "C086", wp, wl, wc, fmt, ap);
	va_end(ap);
	exit(1);
}

static int next_char(Parser *ps) {
	int c;
	if (ps->src_peek_char != EOF) {
		c = ps->src_peek_char;
		ps->src_peek_char = EOF;
	} else {
		c = ps->src_p < ps->src_end ? *ps->src_p++ : EOF;
	}
	if (c == '\n') {
		ps->src_line = inl_mapline(++ps->src_rawline);
		ps->src_col = 0;
	} else if (c != EOF) {
		ps->src_col++;
	}
	return c;
}

static void unget_char(Parser *ps, int c) {
	if (c == EOF) return;
	ps->src_peek_char = c;
	if (c == '\n') {
		ps->src_line--;
	} else {
		ps->src_col--;
	}
}


static char *
sigil_strdup(SigilUnit *unit, const char *s)
{
	size_t len;
	char *d;

	if (!s) return NULL;
	len = strlen(s) + 1;
	if (len > 4096)
		d = emalloc(len);
	else {
		if (len > unit->slab_left) {
			unit->slab = emalloc(1 << 16);
			unit->slab_left = 1 << 16;
		}
		d = unit->slab;
		unit->slab += len;
		unit->slab_left -= len;
	}
	memcpy(d, s, len);
	return d;
}

/* a token's name, one copy per spelling: names and keywords repeat
 * through a file (every function's %t1, every call's @callee); the
 * copies are never written to and live as long as the unit's slab */
static char *
sigil_intern(SigilUnit *unit, const char *s)
{
	static char **tab;
	static size_t cap, n;
	size_t i, h = 1469598103934665603ull, len = strlen(s);

	if (len >= 4096)
		return sigil_strdup(unit, s);
	for (i = 0; i < len; i++)
		h = (h ^ (unsigned char)s[i]) * 1099511628211ull;
	if (2 * (n + 1) > cap) {
		char **ot = tab;
		size_t j = cap, k;
		cap = cap ? 2 * cap : 4096;
		tab = emalloc(cap * sizeof *tab);
		while (j--)
			if (ot[j]) {
				size_t g = 1469598103934665603ull;
				const char *q;
				for (q = ot[j]; *q; q++)
					g = (g ^ (unsigned char)*q) * 1099511628211ull;
				for (k = g & (cap - 1); tab[k]; k = (k + 1) & (cap - 1))
					;
				tab[k] = ot[j];
			}
		free(ot);
	}
	for (i = h & (cap - 1); tab[i]; i = (i + 1) & (cap - 1))
		if (!strcmp(tab[i], s))
			return tab[i];
	tab[i] = sigil_strdup(unit, s);
	n++;
	return tab[i];
}

/* Hex digit value, or -1 if c is not a hex digit. */
static int
hexval(int c)
{
	if (c >= '0' && c <= '9') return c - '0';
	if (c >= 'a' && c <= 'f') return c - 'a' + 10;
	if (c >= 'A' && c <= 'F') return c - 'A' + 10;
	return -1;
}

static char
hexchar(int v)
{
	return v < 10 ? '0' + v : 'a' + v - 10;
}

/* UTF-8 encode a codepoint into out[] (1..4 bytes); returns the length. */
static int
utf8_encode(int cp, char out[4])
{
	if (cp < 0x80) {
		out[0] = cp;
		return 1;
	} else if (cp < 0x800) {
		out[0] = 0xC0 | (cp >> 6);
		out[1] = 0x80 | (cp & 0x3F);
		return 2;
	} else if (cp < 0x10000) {
		out[0] = 0xE0 | (cp >> 12);
		out[1] = 0x80 | ((cp >> 6) & 0x3F);
		out[2] = 0x80 | (cp & 0x3F);
		return 3;
	} else {
		out[0] = 0xF0 | (cp >> 18);
		out[1] = 0x80 | ((cp >> 12) & 0x3F);
		out[2] = 0x80 | ((cp >> 6) & 0x3F);
		out[3] = 0x80 | (cp & 0x3F);
		return 4;
	}
}

/* Decode one UTF-8 sequence starting with lead byte `lead` (>= 0x80),
 * consuming continuation bytes via next_char(); returns the codepoint. */
static int
utf8_decode(Parser *ps, int lead)
{
	int cp, n, i;
	if (lead < 0xC0 || lead > 0xF4)
		return lead;  /* not a valid lead byte; pass through */
	n = (lead >= 0xF0) ? 3 : (lead >= 0xE0) ? 2 : 1;
	cp = lead & (0x7F >> n);
	for (i = 0; i < n; i++) {
		int c = next_char(ps);
		if ((c & 0xC0) != 0x80)
			return lead;  /* malformed; pass the lead byte through */
		cp = (cp << 6) | (c & 0x3F);
	}
	return cp;
}

/* sigIL's reserved words and their tokens (sigil_kw.h, shared with the
 * interpreter's reader) */
static const struct { const char *word; TokenKind kind; } kw_table[] = {
#define KW(w, N) {#w, TOK_##N},
#define KA(w, N) {#w, TOK_##N},
#include "sigil_kw.h"
};

/* A word's token kind (keyword, type, opcode, or TOK_IDENT), with the
 * int_val/int_sign some kinds carry: a function of the word alone. */
static Token
kw_classify(Parser *ps, char *buf, Token tok)
{
	size_t i;

	/* bool is i1; iN/uN are int<N, 1>/int<N, 0> for any N >= 1
	 * (book 29.1.1). i1 is the boolean, so it is unsigned (0/1). */
	if (strcmp(buf, "bool") == 0) {
		tok.kind = TOK_INTTY; tok.int_val = 1; tok.int_sign = 0;
		return tok;
	}
	if ((buf[0] == 'i' || buf[0] == 'u') && isdigit((unsigned char)buf[1])) {
		char *end;
		unsigned long n = strtoul(buf + 1, &end, 10);
		if (*end == '\0' && buf[1] != '0') {
			if (n > SIGIL_MAX_INT_BITS)
				parse_err(ps, "integer width %s exceeds the "
					"implementation limit of %u bits",
					buf, SIGIL_MAX_INT_BITS);
			tok.kind = TOK_INTTY;
			tok.int_val = (int64_t)n;
			tok.int_sign = buf[0] == 'i' && n != 1;
			return tok;
		}
	}
	for (i = 0; i < sizeof kw_table / sizeof kw_table[0]; i++)
		if (strcmp(buf, kw_table[i].word) == 0) {
			tok.kind = kw_table[i].kind;
			if (tok.kind == TOK_TRUE || tok.kind == TOK_FALSE)
				tok.int_val = tok.kind == TOK_TRUE;
			return tok;
		}
	tok.kind = TOK_IDENT;
	return tok;
}

/* kw_classify's results by word: identifiers repeat (every temporary and
 * opcode), and the classification is a long chain of strcmp */
typedef struct KwMemo KwMemo;
struct KwMemo {
	char *word;
	int kind;
	int64_t int_val;
	int int_sign;
};

static void
kw_memo_put(KwMemo *tab, uint cap, KwMemo m)
{
	uint i;

	for (i = hash(m.word) & (cap - 1); tab[i].word; i = (i + 1) & (cap - 1))
		;
	tab[i] = m;
}

static Token
kw_lookup(Parser *ps, char *buf, Token tok)
{
	KwMemo m, *old;
	uint i, ocap;

	if (ps->unit->kw_cap)
		for (i = hash(buf) & (ps->unit->kw_cap - 1); ps->unit->kw_memo[i].word; i = (i + 1) & (ps->unit->kw_cap - 1))
			if (strcmp(ps->unit->kw_memo[i].word, buf) == 0) {
				tok.kind = ps->unit->kw_memo[i].kind;
				tok.int_val = ps->unit->kw_memo[i].int_val;
				tok.int_sign = ps->unit->kw_memo[i].int_sign;
				return tok;
			}
	tok = kw_classify(ps, buf, tok);
	if (2 * (ps->unit->kw_n + 1) > ps->unit->kw_cap) {
		old = ps->unit->kw_memo;
		ocap = ps->unit->kw_cap;
		ps->unit->kw_cap = ocap ? 2 * ocap : 1024;
		ps->unit->kw_memo = emalloc(ps->unit->kw_cap * sizeof ps->unit->kw_memo[0]);
		for (i = 0; i < ocap; i++)
			if (old[i].word)
				kw_memo_put(ps->unit->kw_memo, ps->unit->kw_cap, old[i]);
		free(old);
	}
	m.word = strdup(buf);
	m.kind = tok.kind;
	m.int_val = tok.int_val;
	m.int_sign = tok.int_sign;
	kw_memo_put(ps->unit->kw_memo, ps->unit->kw_cap, m);
	ps->unit->kw_n++;
	return tok;
}

static Token scan_token(Parser *ps) {
	Token tok;
	int c;

	for (;;) {
		c = next_char(ps);
		while (c == ' ' || c == '\t' || c == '\r') {
			c = next_char(ps);
		}

		if (c == '/') {
			int c2 = next_char(ps);
			if (c2 == '/') {
				while ((c = next_char(ps)) != '\n' && c != EOF)
					;
				if (c == '\n') {
					tok.kind = TOK_NL;
					tok.line = ps->src_line - 1;
					tok.col = ps->src_col;
					tok.str_val = NULL;
					return tok;
				}
			} else {
				unget_char(ps, c2);
				break;
			}
		} else if (c == '#') {
			while ((c = next_char(ps)) != '\n' && c != EOF)
				;
			if (c == '\n') {
				tok.kind = TOK_NL;
				tok.line = ps->src_line - 1;
				tok.col = ps->src_col;
				tok.str_val = NULL;
				return tok;
			}
		} else {
			break;
		}
	}

	tok.line = ps->src_line;
	tok.col = ps->src_col;
	tok.str_val = NULL;

	if (c == EOF) {
		tok.kind = TOK_EOF;
		return tok;
	}

	if (c == '\n') {
		tok.kind = TOK_NL;
		return tok;
	}

	switch (c) {
	case '{': tok.kind = TOK_LBRACE; return tok;
	case '}': tok.kind = TOK_RBRACE; return tok;
	case '(': tok.kind = TOK_LPAREN; return tok;
	case ')': tok.kind = TOK_RPAREN; return tok;
	case '[': tok.kind = TOK_LBRACKET; return tok;
	case ']': tok.kind = TOK_RBRACKET; return tok;
	case ',': tok.kind = TOK_COMMA; return tok;
	case ':': tok.kind = TOK_COLON; return tok;
	case ';': tok.kind = TOK_SEMI; return tok;
	case '=': tok.kind = TOK_EQ; return tok;
	case '<': tok.kind = TOK_LT; return tok;
	case '>': tok.kind = TOK_GT; return tok;
	case '+': tok.kind = TOK_PLUS; return tok;
	case '.':
		if (next_char(ps) != '.' || next_char(ps) != '.')
			parse_err(ps, "expected '...'");
		tok.kind = TOK_ELLIPSIS;
		return tok;
	case '"': {
		/* Keep the raw quoted text (escape sequences intact) like
		 * upstream QBE: emitdat prints `.ascii %s` and the target
		 * assembler decodes \n, \t, \xNN, \NNN, etc. The one
		 * exception is \u{...} codepoint escapes (book 28.6, 4.5):
		 * they decode to UTF-8 at compile time, since no target
		 * assembler understands them. The decoded bytes are emitted
		 * as \xNN escapes, which every target assembler decodes. */
		char buf[4096];
		int len = 0;
		buf[len++] = '"';
		while ((c = next_char(ps)) != '"' && c != EOF) {
			if (c == '\\') {
				int esc = next_char(ps);
				if (esc == EOF)
					break;
				if (esc == 'u') {
					/* \u{XXXX}: decode the codepoint, emit UTF-8 */
					if (next_char(ps) != '{') {
						if (len < (int)sizeof(buf) - 2)
							buf[len++] = '\\';
						if (len < (int)sizeof(buf) - 1)
							buf[len++] = esc;
						continue;
					}
					int cp = 0, nhex = 0;
					for (;;) {
						int h = next_char(ps);
						int v = hexval(h);
						if (h == '}')
							break;
						if (v < 0 || ++nhex > 6)
							parse_err(ps, "invalid \\u{} escape in string");
						cp = cp * 16 + v;
					}
					if (cp > 0x10FFFF)
						parse_err(ps, "\\u{} codepoint out of range");
					char u8[4];
					int n = utf8_encode(cp, u8), i;
					for (i = 0; i < n && len < (int)sizeof(buf) - 5; i++) {
						buf[len++] = '\\';
						buf[len++] = 'x';
						buf[len++] = hexchar((u8[i] >> 4) & 15);
						buf[len++] = hexchar(u8[i] & 15);
					}
					continue;
				}
				if (len < (int)sizeof(buf) - 2)
					buf[len++] = c;
				if (len < (int)sizeof(buf) - 1)
					buf[len++] = esc;
				continue;
			}
			if (len < (int)sizeof(buf) - 1)
				buf[len++] = c;
		}
		if (len < (int)sizeof(buf) - 1)
			buf[len++] = '"';
		buf[len] = '\0';
		tok.kind = TOK_STR;
		tok.str_val = emalloc(len + 1);
		memcpy(tok.str_val, buf, len + 1);
		return tok;
	}
	case '\'': {
		/* char literal (book 28.1.1, 4.4.4): a single Unicode
		 * scalar value (u32). Escapes: \n \t \r \0 \\ \' \"
		 * \xNN (byte value as scalar) and \u{...} (codepoint). */
		int cp = next_char(ps);
		if (cp == '\\') {
			int esc = next_char(ps);
			switch (esc) {
			case 'n':  cp = '\n'; break;
			case 't':  cp = '\t'; break;
			case 'r':  cp = '\r'; break;
			case '0':  cp = '\0'; break;
			case '\\': cp = '\\'; break;
			case '\'': cp = '\''; break;
			case '"':  cp = '"';  break;
			case 'x': {
				int hi = next_char(ps), lo = next_char(ps);
				int h = hexval(hi), l = hexval(lo);
				if (h < 0 || l < 0)
					parse_err(ps, "invalid \\x escape in char literal");
				cp = h * 16 + l;
				break;
			}
			case 'u': {
				if (next_char(ps) != '{')
					parse_err(ps, "expected '{' after \\u in char literal");
				cp = 0;
				int nhex = 0;
				for (;;) {
					int h = next_char(ps);
					int v = hexval(h);
					if (h == '}')
						break;
					if (v < 0 || ++nhex > 6)
						parse_err(ps, "invalid \\u{} escape in char literal");
					cp = cp * 16 + v;
				}
				if (cp > 0x10FFFF)
					parse_err(ps, "\\u{} codepoint out of range");
				break;
			}
			default:
				parse_err(ps, "unknown escape '\\%c' in char literal", esc);
			}
		} else if (cp >= 0x80) {
			/* raw multibyte UTF-8 in the source: decode it */
			cp = utf8_decode(ps, cp);
		}
		if (next_char(ps) != '\'')
			parse_err(ps, "unterminated char literal");
		tok.kind = TOK_CHRLIT;
		tok.int_val = cp;
		return tok;
	}
	case '@':
	case '%': {
		int sig = c;
		char buf[512];
		int len = 0;
		if (ps->src_peek_char == EOF) {
			/* straight from the buffer: a name has no newline */
			unsigned char *q = ps->src_p;
			while (q < ps->src_end && (isalnum(*q) || *q == '_' || *q == '.'))
				q++;
			len = (int)(q - ps->src_p);
			ps->src_col += len;
			if (len > (int)sizeof(buf) - 1)
				len = (int)sizeof(buf) - 1;
			memcpy(buf, ps->src_p, len);
			ps->src_p = q;
		} else {
			while (isalnum(c = next_char(ps)) || c == '_' || c == '.') {
				if (len < (int)sizeof(buf) - 1)
					buf[len++] = c;
			}
			unget_char(ps, c);
		}
		buf[len] = '\0';
		tok.kind = (sig == '@') ? TOK_GLOBAL : TOK_TEMP;
		tok.str_val = sigil_intern(ps->unit, buf);
		return tok;
	}
	default:
		break;
	}

	if (isdigit(c) || (c == '-' && isdigit(ps->src_peek_char != EOF ? ps->src_peek_char : '0'))) {
		/* literals of any length: a u65536 constant has 19729 digits */
		size_t cap = 64;
		char *buf = emalloc(cap);
		size_t len = 0;
		bool is_float = false, is_hex;
		buf[len++] = c;
		while (isalnum(c = next_char(ps)) || c == '.' || c == '+' || c == '-'
		|| c == '_') {
			if (len + 1 >= cap) {
				char *nb = emalloc(cap * 2);
				memcpy(nb, buf, len);
				free(buf);
				cap *= 2;
				buf = nb;
			}
			buf[len++] = c;
		}
		unget_char(ps, c);
		buf[len] = '\0';
		/* e/E are hex digits in 0x literals, an exponent elsewhere */
		is_hex = strstr(buf, "0x") == buf + (buf[0] == '-')
			|| strstr(buf, "0X") == buf + (buf[0] == '-');
		if (!is_hex && strpbrk(buf, ".eE"))
			is_float = true;
		/* a hex float (0x1.8p+1): exact, as the frontend writes the
		 * floats it computes at compile time */
		if (is_hex && strpbrk(buf, "pP"))
			is_float = true;
		if (is_float) {
			tok.kind = TOK_FLOAT;
			tok.float_val = strtod(buf, NULL);
		} else {
			/* decimal, 0x, or 0b (book 29.2.2); int_val is the low 64
			 * bits in two's complement, so the full u64 range reads
			 * exactly; wider literals are re-read from str_val */
			uint64_t lo;
			tok.kind = TOK_INT;
			if (!sigil_wide_literal(buf, &lo, 1))
				parse_err(ps, "malformed integer literal '%s'", buf);
			tok.int_val = (int64_t)lo;
		}
		/* one copy per spelling (literals repeat: 0, 1, 8 ...) */
		if (len < 4096) {
			tok.str_val = sigil_intern(ps->unit, buf);
			free(buf);
		} else
			tok.str_val = buf;
		return tok;
	}

	if (isalpha(c) || c == '_') {
		char buf[128];
		int len = 0;
		buf[len++] = c;
		if (ps->src_peek_char == EOF) {
			unsigned char *q = ps->src_p;
			int m;
			while (q < ps->src_end && (isalnum(*q) || *q == '_'))
				q++;
			m = (int)(q - ps->src_p);
			ps->src_col += m;
			if (m > (int)sizeof(buf) - 2)
				m = (int)sizeof(buf) - 2;
			memcpy(buf + 1, ps->src_p, m);
			len += m;
			ps->src_p = q;
		} else {
			while (isalnum(c = next_char(ps)) || c == '_') {
				if (len < (int)sizeof(buf) - 1)
					buf[len++] = c;
			}
			unget_char(ps, c);
		}
		buf[len] = '\0';
		tok.str_val = sigil_intern(ps->unit, buf);

		return kw_lookup(ps, buf, tok);
	}

	tok.kind = TOK_IDENT;
	return tok;
}

static Token get_token(Parser *ps) {
	if (ps->has_peek) {
		ps->has_peek = false;
		ps->cur_tok = ps->peek_tok;
	} else {
		ps->cur_tok = scan_token(ps);
	}
	return ps->cur_tok;
}

static Token peek_token(Parser *ps) {
	if (!ps->has_peek) {
		ps->peek_tok = scan_token(ps);
		ps->has_peek = true;
	}
	return ps->peek_tok;
}

static void skip_newlines(Parser *ps) {
	while (peek_token(ps).kind == TOK_NL)
		get_token(ps);
}

static Token expect_token(Parser *ps, TokenKind k) {
	Token t = get_token(ps);
	if (t.kind != k) {
		parse_err(ps, "unexpected token '%s'", t.str_val ? t.str_val : "symbol");
	}
	return t;
}

/* Forward declarations */
static SigilType *parse_sigil_type(Parser *ps);

/* The fields of `{ ... }`; the opening brace has been consumed. mode 0 is a
 * struct, 1 `packed` (no padding), 2 `overlap` (every member at offset 0). */
static SigilType *
parse_struct_body(Parser *ps, int mode)
{
	SigilType *fields[64];
	uint nf = 0;
	while (peek_token(ps).kind != TOK_RBRACE) {
		if (nf >= 64)
			parse_err(ps, "too many fields in struct");
		fields[nf++] = parse_sigil_type(ps);
		if (peek_token(ps).kind == TOK_COMMA)
			get_token(ps);
		else
			break;
	}
	expect_token(ps, TOK_RBRACE);
	if (mode == 2)
		return sigil_type_overlap(nf, fields);
	return sigil_type_struct(nf, fields, mode == 1);
}

static SigilType *
parse_sigil_type(Parser *ps)
{
	Token t = get_token(ps);
	switch (t.kind) {
	case TOK_VOID: return stype_void;
	case TOK_INTTY:
		return sigil_type_int(&ps->unit->types, (uint)t.int_val, t.int_sign);
	case TOK_INTKW: {
		/* int<N, signed> (book 29.1.1): the canonical spelling of the
		 * parameterized integer; iN/uN are its sugar. */
		Token n, sg;
		expect_token(ps, TOK_LT);
		n = expect_token(ps, TOK_INT);
		expect_token(ps, TOK_COMMA);
		sg = expect_token(ps, TOK_INT);
		expect_token(ps, TOK_GT);
		if (n.int_val < 1)
			parse_err(ps, "int<N, signed> needs a positive width N");
		if (n.int_val > SIGIL_MAX_INT_BITS)
			parse_err(ps, "integer width %"PRId64" exceeds the implementation "
				"limit of %u bits", n.int_val, SIGIL_MAX_INT_BITS);
		if (sg.int_val != 0 && sg.int_val != 1)
			parse_err(ps, "int<N, signed> needs signed = 0 or 1");
		return sigil_type_int(&ps->unit->types, (uint)n.int_val, n.int_val != 1 && sg.int_val);
	}
	case TOK_CHAR: return stype_char;
	case TOK_F32:  return stype_f32;
	case TOK_F64:  return stype_f64;
	case TOK_PTR: {
		expect_token(ps, TOK_LPAREN);
		if (peek_token(ps).kind == TOK_FUNC) {
			/* ptr(func): function pointer (book 28.1.4). Function
			 * types are implicit (defined by declarations); a
			 * function pointer is just an 8-byte pointer whose
			 * element is a function. NULL elem marks the func case. */
			get_token(ps); /* func */
			expect_token(ps, TOK_RPAREN);
			return sigil_type_ptr(NULL);
		}
		SigilType *elem = parse_sigil_type(ps);
		expect_token(ps, TOK_RPAREN);
		return sigil_type_ptr(elem);
	}
	case TOK_LBRACKET: {
		SigilType *elem = parse_sigil_type(ps);
		expect_token(ps, TOK_X);
		Token cnt = expect_token(ps, TOK_INT);
		expect_token(ps, TOK_RBRACKET);
		return sigil_type_array(elem, cnt.int_val);
	}
	case TOK_LBRACE:
		return parse_struct_body(ps, 0);
	case TOK_ALIGN: {
		/* `align N { ... }`: a struct passed as one C aligns to N (book
		 * 29.1); its size is its fields' */
		Token n = expect_token(ps, TOK_INT);
		SigilType *st;
		if (n.int_val < 1 || n.int_val > 4096 || (n.int_val & (n.int_val - 1)))
			parse_err(ps, "align N { ... } needs a power of two up to 4096");
		expect_token(ps, TOK_LBRACE);
		st = parse_struct_body(ps, 0);
		if (st->align < n.int_val)
			st->align = n.int_val;
		return st;
	}
	case TOK_IDENT:
		if (t.str_val && strcmp(t.str_val, "f128") == 0)
			return stype_f128;
		if (t.str_val && strcmp(t.str_val, "packed") == 0) {
			/* `packed { ... }`: no padding between members and alignment 1
			 * (book 26.5) */
			expect_token(ps, TOK_LBRACE);
			return parse_struct_body(ps, 1);
		}
		if (t.str_val && strcmp(t.str_val, "vec") == 0) {
			/* vec<T, N> (book 29.15.1) */
			SigilType *lane;
			Token n;
			expect_token(ps, TOK_LT);
			lane = parse_sigil_type(ps);
			expect_token(ps, TOK_COMMA);
			n = expect_token(ps, TOK_INT);
			expect_token(ps, TOK_GT);
			if (!sigil_is_lane_type(lane))
				parse_err(ps, "vec<T, N> needs a lane type T of i8..u64, "
					"f32 or f64");
			if (n.int_val < 1 || n.int_val > SIGIL_MAX_LANES)
				parse_err(ps, "vec<T, N> needs 1 <= N <= %u lanes",
					SIGIL_MAX_LANES);
			return sigil_type_vec(lane, (uint)n.int_val);
		}
		if (t.str_val && strcmp(t.str_val, "mask") == 0) {
			Token n;
			expect_token(ps, TOK_LT);
			n = expect_token(ps, TOK_INT);
			expect_token(ps, TOK_GT);
			if (n.int_val < 1 || n.int_val > SIGIL_MAX_LANES)
				parse_err(ps, "mask<N> needs 1 <= N <= %u lanes",
					SIGIL_MAX_LANES);
			return sigil_type_mask((uint)n.int_val);
		}
		if (t.str_val && strcmp(t.str_val, "overlap") == 0) {
			/* `overlap { ... }`: every member at offset 0, the largest
			 * one's size (an untagged C union, book 26.4.3) */
			expect_token(ps, TOK_LBRACE);
			return parse_struct_body(ps, 2);
		}
		parse_err(ps, "expected type, got '%s'", t.str_val);
		return stype_void;
	case TOK_UNION: {
		/* Tagged union (PLAN M4): `union { T1, T2, ... }`. A u64 tag
		 * sits at byte 0; variant i's payload starts at a shared offset.
		 * The tag is accessed as an i64 through the union pointer;
		 * `field` indexes variants. */
		SigilType *variants[64];
		uint nv = 0;
		expect_token(ps, TOK_LBRACE);
		while (peek_token(ps).kind != TOK_RBRACE) {
			if (nv >= 64) parse_err(ps, "too many variants in union");
			variants[nv++] = parse_sigil_type(ps);
			if (peek_token(ps).kind == TOK_COMMA)
				get_token(ps);
			else
				break;
		}
		expect_token(ps, TOK_RBRACE);
		if (nv == 0)
			parse_err(ps, "union must have at least one variant");
		return sigil_type_union(nv, variants);
	}
	case TOK_GLOBAL: {
		SigilType *named = sigil_find_type(&ps->unit->types, t.str_val);
		if (!named)
			parse_err(ps, "undefined type @%s", t.str_val);
		return named;
	}
	default:
		parse_err(ps, "expected type, got '%s'", t.str_val ? t.str_val : "symbol");
		return stype_void;
	}
}



static int
ns_has(NameSet *s, char *name)
{
	uint i;

	if (!s->cap)
		return 0;
	for (i = hash(name) & (s->cap - 1); s->k[i]; i = (i + 1) & (s->cap - 1))
		if (strcmp(s->k[i], name) == 0)
			return 1;
	return 0;
}

static void
ns_put(NameSet *s, char *name)
{
	uint i;

	for (i = hash(name) & (s->cap - 1); s->k[i]; i = (i + 1) & (s->cap - 1))
		;
	s->k[i] = name;
}

/* adds name; 0 if it was already there */
static int
ns_add(NameSet *s, char *name)
{
	char **old;
	uint i, ocap;

	if (ns_has(s, name))
		return 0;
	if (2 * (s->n + 1) > s->cap) {
		old = s->k;
		ocap = s->cap;
		s->cap = ocap ? 2 * ocap : 64;
		s->k = emalloc(s->cap * sizeof s->k[0]);
		for (i = 0; i < ocap; i++)
			if (old[i])
				ns_put(s, old[i]);
		free(old);
	}
	ns_put(s, strdup(name));
	s->n++;
	return 1;
}

static void
ns_clear(NameSet *s)
{
	uint i;

	for (i = 0; i < s->cap; i++)
		free(s->k[i]);
	free(s->k);
	s->k = 0;
	s->cap = s->n = 0;
}

/* Names of top-level symbols (func/data/const/type) already defined in
 * this compilation (S079). */

static int
top_symbol_defined(SigilUnit *unit, char *name)
{
	return ns_has(&unit->top_symbols, name);
}

/* whether this compilation defines top-level symbol name (the no-libc
 * _start calls the runtime's TLS setup only when it is linked in) */
int
sigil_defines(SigilUnit *unit, char *name)
{
	return top_symbol_defined(unit, name);
}

static void
top_symbol_add(SigilUnit *unit, char *name)
{
	ns_add(&unit->top_symbols, name);
}

static int
top_function_defined(SigilUnit *unit, char *name)
{
	return ns_has(&unit->top_functions, name);
}


/* "defined already?" as the original text order answers it: inline.c may
 * have reordered the functions (callees first) */
static int
fn_defined_already(Parser *ps, char *name)
{
	int d = ps->parsing_fn ? inl_orig_before(ps->parsing_fn, name, 1) : -1;
	return d >= 0 ? d : top_function_defined(ps->unit, name);
}

static int
symbol_defined_already(Parser *ps, char *name)
{
	int d = ps->parsing_fn ? inl_orig_before(ps->parsing_fn, name, 0) : -1;
	return d >= 0 ? d : top_symbol_defined(ps->unit, name);
}

static void
top_function_add(SigilUnit *unit, char *name)
{
	ns_add(&unit->top_functions, name);
}

static int
avail_redecl(Parser *ps, char *name)
{
	if (ps->pmode == PM_Replay)
		return top_symbol_defined(ps->unit, name);
	if (ps->pmode == PM_Avail) {
		if (top_symbol_defined(ps->unit, name))
			return 1;
		ns_add(&ps->unit->avail_names, name);
		return 0;
	}
	return ns_has(&ps->unit->avail_names, name);
}

/* S078: does a `ret <type>` match the function's declared return
 * type?  Aliases are transparent; `char` is distinct from `u32` for
 * type checking (book 28.1.1), so the kind must match. */
static int
ret_type_matches(SigilType *decl, SigilType *got)
{
	while (decl && decl->kind == STY_ALIAS)
		decl = decl->u.alias.target;
	while (got && got->kind == STY_ALIAS)
		got = got->u.alias.target;
	if (decl == got)
		return 1;
	if (!decl || !got)
		return 0;
	if ((decl->kind == STY_VOID) != (got->kind == STY_VOID))
		return 0;
	return decl->kind == got->kind && decl->size == got->size;
}

/* The blocks of the function being parsed. parse_sigil_func owns them and
 * hands them to the statement forms that open, close, split and name
 * blocks, and to phi, which names predecessors. */
typedef struct FnBlocks {
	Blk *cur;            /* the open block; 0 after a jump */
	Blk **link;          /* where the next closed block is chained */
	uint n;              /* blocks made so far: the next one's id */
	Blk *hash[256];      /* by label */
	/* labels defined so far (S077): a block may be referenced (a
	 * jmp/jnz target) before its label is written, so only actual
	 * `@label:` definitions are here */
	NameSet labels;
	SplitPair *splits;   /* blocks a chk split, newest first */
	WidePhi *wide_phis;  /* wide phis, lowered to copies at the end */
	/* the declared return type (S078, book 28.7): every `ret <type>
	 * %val` matches it; `ret void` only in a void function */
	SigilType *decl_ret;
} FnBlocks;

/* S077: record a `@label:` definition; error if it was already
 * defined in this function. Forward *references* (jmp/jnz targets) are
 * legal and do not go through here. */
static void
block_label_defined(Parser *ps, char *name)
{
	if (!ns_add(&ps->fb->labels, name))
		verr(SDupBlock,
			"block label @%s is defined more than once", name);
}

static Blk *
get_or_create_blk(Parser *ps, char *name)
{
	uint32_t h = hash(name) % 256;
	Blk *b;
	for (b = ps->fb->hash[h]; b; b = b->dlink) {
		if (strcmp(b->name, name) == 0)
			return b;
	}
	b = newblk();
	b->id = ps->fb->n++;
	b->name = strf(PFn, "%s", name);
	b->dlink = ps->fb->hash[h];
	ps->fb->hash[h] = b;
	return b;
}

/* If block b was split by a chk, return its continuation block
 * (the actual CFG successor); otherwise return b itself. */
static Blk *
split_target(Parser *ps, Blk *b)
{
	SplitPair *p;
	for (p = ps->fb->splits; p; p = p->next)
		if (p->orig == b)
			return p->cont;
	return b;
}

/* Record that block b was split by a chk, and rewrite any phi argument
 * that lists b as a predecessor to the continuation block. */
static void
register_split(Parser *ps, Blk *b, Blk *cont)
{
	SplitPair *p = emalloc(sizeof *p);
	Blk *x;
	Phi *ph;
	WidePhi *wp;
	uint n;

	p->orig = b;
	p->cont = cont;
	p->next = ps->fb->splits;
	ps->fb->splits = p;

	for (x = ps->cur_fn->start; x; x = x->link)
		for (ph = x->phi; ph; ph = ph->link)
			for (n = 0; n < ph->narg; n++)
				if (ph->blk[n] == b)
					ph->blk[n] = cont;
	for (wp = ps->fb->wide_phis; wp; wp = wp->next)
		for (n = 0; n < wp->narg; n++)
			if (wp->blk[n] == b)
				wp->blk[n] = cont;
}

static void
close_current_blk(Parser *ps)
{
	if (!ps->fb->cur) return;
	if (curi > insb || ps->fb->cur->nins == 0) {
		idup(ps->fb->cur, insb, curi - insb);
		curi = insb;
	}
	ps->fb->link = &ps->fb->cur->link;
}

static Ref
get_temp_ref(Parser *ps, char *name, int cls)
{
	int t;

	/* index the temporaries made since the last lookup (by any pass,
	 * named or not), then look the name up */
	if (ps->tmp_idx_upto < Tmp0)
		ps->tmp_idx_upto = Tmp0;
	for (; ps->tmp_idx_upto < (int)ps->cur_fn->ntmp; ps->tmp_idx_upto++)
		if (ps->cur_fn->tmp[ps->tmp_idx_upto].name)
			sm_add(&ps->tmp_idx, ps->cur_fn->tmp[ps->tmp_idx_upto].name, ps->tmp_idx_upto);
	t = sm_get(&ps->tmp_idx, name);
	if (t >= 0)
		return TMP(t);
	t = ps->cur_fn->ntmp;
	newtmp(0, cls, ps->cur_fn);
	ps->cur_fn->tmp[t].name = strf(PFn, "%s", name);
	/* -g: record every source variable (params + statement destinations)
	 * for the .debug_info subprogram DIE (book 26.2, D3). Type starts
	 * cls-based; params are upgraded with their exact SigilType. */
	if (gflag)
		dwarf_fn_var(ps->cur_fn->dbg, ps->cur_fn->tmp[t].name, 0, dw_cls_base(cls));
	return TMP(t);
}

static Ref
new_anon_temp(Parser *ps, char *pfx, int cls)
{
	int t = ps->cur_fn->ntmp;
	newtmp(0, cls, ps->cur_fn);
	ps->cur_fn->tmp[t].name = strf(PFn, "%s_%d", pfx, t);
	return TMP(t);
}

/* Frontend constant evaluation (book 29.12, -O levels). QBE's own fold
 * pass is gated off at -O0/-O1, but its backends cannot lower some ops
 * with constant operands (e.g. amd64 has no movzx-immediate form, and
 * its isel asserts on const-vs-const compares). Real compilers fold
 * constant expressions in the frontend regardless of -O, so do the
 * same here for the ops the frontend emits. Returns 1 and stores the
 * folded value when r is an integer constant. */
static int
is_int_const(Parser *ps, Ref r, int64_t *val)
{
	Con *c;

	if (rtype(r) != RCon)
		return 0;
	c = &ps->cur_fn->con[r.val];
	if (c->type != CBits || c->flt)
		return 0;
	*val = c->bits.i;
	return 1;
}

static Ref
make_int_con(Parser *ps, int64_t val)
{
	Con c;
	memset(&c, 0, sizeof c);
	c.type = CBits;
	c.bits.i = val;
	return newcon(&c, ps->cur_fn);
}


static Ref
make_float_con(Parser *ps, double val, bool is_double)
{
	Con c;
	memset(&c, 0, sizeof c);
	c.type = CBits;
	if (is_double) {
		c.bits.d = val;
		c.flt = 2;
	} else {
		c.bits.s = (float)val;
		c.flt = 1;
	}
	return newcon(&c, ps->cur_fn);
}

static int
tls_sym_known(SigilUnit *unit, char *name)
{
	int i;
	for (i = 0; i < unit->n_tls_syms; i++)
		if (strcmp(unit->tls_syms[i], name) == 0)
			return 1;
	return 0;
}

/* names already used as ordinary symbols: a later `thread` line for one
 * would leave those uses addressing it as a plain global, so it is an
 * error (a hash set of the names, grown by doubling) */

static uint32_t
plain_hash(char *s)
{
	uint32_t h = 2166136261u;
	while (*s)
		h = (h ^ (uint8_t)*s++) * 16777619u;
	return h;
}

static SymAttr *
sym_attr(SigilUnit *unit, char *name)
{
	SymAttr *a;

	for (a = unit->sym_attrs; a; a = a->next)
		if (strcmp(a->name, name) == 0)
			return a;
	return 0;
}

static int
sym_weak(SigilUnit *unit, char *name)
{
	SymAttr *a = sym_attr(unit, name);
	return a && a->weak;
}

static int
plain_sym_seen(SigilUnit *unit, char *name)
{
	uint32_t i;
	if (!unit->plain_cap)
		return 0;
	for (i = plain_hash(name) & (unit->plain_cap - 1); unit->plain_syms[i];
	     i = (i + 1) & (unit->plain_cap - 1))
		if (strcmp(unit->plain_syms[i], name) == 0)
			return 1;
	return 0;
}

static void
plain_sym_note(SigilUnit *unit, char *name)
{
	uint32_t i, j, oc;
	char **old;

	if (plain_sym_seen(unit, name))
		return;
	if (2 * (unit->plain_n + 1) > unit->plain_cap) {
		old = unit->plain_syms;
		oc = unit->plain_cap;
		unit->plain_cap = oc ? 2 * oc : 256;
		unit->plain_syms = emalloc(unit->plain_cap * sizeof *unit->plain_syms);
		memset(unit->plain_syms, 0, unit->plain_cap * sizeof *unit->plain_syms);
		for (j = 0; j < oc; j++) {
			if (!old[j])
				continue;
			for (i = plain_hash(old[j]) & (unit->plain_cap - 1); unit->plain_syms[i];
			     i = (i + 1) & (unit->plain_cap - 1))
				;
			unit->plain_syms[i] = old[j];
		}
		free(old);
	}
	for (i = plain_hash(name) & (unit->plain_cap - 1); unit->plain_syms[i];
	     i = (i + 1) & (unit->plain_cap - 1))
		;
	unit->plain_syms[i] = strcpy(emalloc(strlen(name) + 1), name);
	unit->plain_n++;
}

static void
tls_sym_add(Parser *ps, char *name)
{
	char (*old)[64];
	int i;

	if (tls_sym_known(ps->unit, name))
		return;
	if (plain_sym_seen(ps->unit, name))
		parse_err(ps, "@%s is used before its `thread` line, so those uses "
			"would address it as an ordinary global; define or declare "
			"thread-locals before their first use", name);
	if (strlen(name) >= sizeof ps->unit->tls_syms[0])
		parse_err(ps, "thread-local name '%s' is too long", name);
	old = ps->unit->tls_syms;
	ps->unit->tls_syms = emalloc((ps->unit->n_tls_syms + 1) * sizeof ps->unit->tls_syms[0]);
	for (i = 0; i < ps->unit->n_tls_syms; i++)
		memcpy(ps->unit->tls_syms[i], old[i], sizeof ps->unit->tls_syms[0]);
	strcpy(ps->unit->tls_syms[ps->unit->n_tls_syms++], name);
	free(old);
}

/* the attributes of a top-level symbol, for its definition's Lnk */
static void
sym_attr_apply(Parser *ps, char *name, Lnk *l, int fn)
{
	SymAttr *a = sym_attr(ps->unit, name);
	char *s, at = T.at ? T.at : '@';

	if (!a)
		return;
	if (a->weak) {
		if (!l->export)
			parse_err(ps, "weak @%s is not exported", name);
		l->weak = 2;
	}
	if (a->align)
		l->align = a->align;
	if (!(s = a->sec))
		return;
	l->sec = s++;
	if (strncmp(s, ".init_array", 11) == 0 || strncmp(s, ".fini_array", 11) == 0
	|| strncmp(s, ".preinit_array", 14) == 0)
		return; /* the assembler knows their type and flags */
	l->secf = strf(PHeap, "\"a%s\",%c%s",
		fn ? "x" : l->thread ? "wT" : strncmp(s, ".rodata", 7) == 0 ? "" : "w", at,
		!fn && (strncmp(s, ".bss", 4) == 0 || strncmp(s, ".tbss", 5) == 0)
			? "nobits" : "progbits");
}

/* `weak @x`, `section @x "name"`, `align @x N` */
static void
parse_sym_attr(Parser *ps, char *what)
{
	char *name = expect_token(ps, TOK_GLOBAL).str_val;
	SymAttr *a = sym_attr(ps->unit, name);

	if (top_symbol_defined(ps->unit, name) || plain_sym_seen(ps->unit, name))
		parse_err(ps, "'%s @%s' must come before the symbol's definition and uses",
			what, name);
	if (!a) {
		a = emalloc(sizeof *a);
		memset(a, 0, sizeof *a);
		a->name = strcpy(emalloc(strlen(name) + 1), name);
		a->next = ps->unit->sym_attrs;
		ps->unit->sym_attrs = a;
	}
	if (strcmp(what, "weak") == 0)
		a->weak = 1;
	else if (strcmp(what, "section") == 0) {
		char *s = expect_token(ps, TOK_STR).str_val;
		if (strlen(s) < 3 || strpbrk(s, "\\\n"))
			parse_err(ps, "invalid section name %s", s);
		a->sec = strcpy(emalloc(strlen(s) + 1), s);
	} else {
		int64_t n = expect_token(ps, TOK_INT).int_val;
		if (n <= 0 || n > 1 << 16 || (n & (n - 1)))
			parse_err(ps, "alignment %" PRId64 " is not a power of two up to 65536", n);
		a->align = n;
	}
}

/* weak names stay weak in the object where they are only used: the linker
 * gives an address of 0 to one nobody defines */
void
sigil_emit_weak(SigilUnit *unit, FILE *f)
{
	SymAttr *a;

	for (a = unit->sym_attrs; a; a = a->next)
		if (a->weak)
			fprintf(f, ".weak %s%s\n", T.assym, a->name);
}

static void emit_instruction(Parser *ps, int op, int cls, Ref to, Ref arg0, Ref arg1);

static void
tls_gd_add(SigilUnit *unit, char *name)
{
	char (*old)[64];
	int i;

	for (i = 0; i < unit->n_tls_gd; i++)
		if (strcmp(unit->tls_gd[i], name) == 0)
			return;
	old = unit->tls_gd;
	unit->tls_gd = emalloc((unit->n_tls_gd + 1) * sizeof unit->tls_gd[0]);
	for (i = 0; i < unit->n_tls_gd; i++)
		memcpy(unit->tls_gd[i], old[i], sizeof unit->tls_gd[0]);
	strcpy(unit->tls_gd[unit->n_tls_gd++], name);
	free(old);
}

/* One local function per thread-local used under --pic=shared: the
 * target's general-dynamic sequence (a GOT pair resolved by the dynamic
 * linker, then __tls_get_addr), returning the variable's address. */
void
sigil_emit_tlsgd(SigilUnit *unit, FILE *f)
{
	int i, at = T.at ? T.at : '@';

	for (i = 0; i < unit->n_tls_gd; i++) {
		char *x = unit->tls_gd[i];
		fprintf(f, ".section .text.__sigil_tlsgd.%s,\"ax\",%cprogbits\n"
			".balign 16\n__sigil_tlsgd.%s:\n", x, at, x);
		if (!strcmp(T.name, "amd64_sysv"))
			/* the 16-byte sequence linkers recognise: data16 lea,
			 * data16 data16 rex64 call */
			fprintf(f, "\tsubq $8, %%rsp\n"
				"\t.byte 0x66\n"
				"\tleaq %s@tlsgd(%%rip), %%rdi\n"
				"\t.byte 0x66, 0x66, 0x48\n"
				"\tcall __tls_get_addr@plt\n"
				"\taddq $8, %%rsp\n"
				"\tret\n", x);
		else if (!strcmp(T.name, "arm64"))
			fprintf(f, "\tstp x29, x30, [sp, -16]!\n"
				"\tmov x29, sp\n"
				"\tadrp x0, :tlsgd:%s\n"
				"\tadd x0, x0, :tlsgd_lo12:%s\n"
				"\tbl __tls_get_addr\n"
				"\tnop\n"
				"\tldp x29, x30, [sp], 16\n"
				"\tret\n", x, x);
		else if (!strcmp(T.name, "rv64"))
			fprintf(f, "\taddi sp, sp, -16\n"
				"\tsd ra, 8(sp)\n"
				"\tla.tls.gd a0, %s\n"
				"\tcall __tls_get_addr\n"
				"\tld ra, 8(sp)\n"
				"\taddi sp, sp, 16\n"
				"\tret\n", x);
		else
			die("general-dynamic TLS is not implemented for %s", T.name);
		fprintf(f, ".type __sigil_tlsgd.%s, %cfunction\n"
			".size __sigil_tlsgd.%s, .-__sigil_tlsgd.%s\n", x, at, x, x);
	}
}

/* A symbol's address. Thread-locals use local-exec TLS, or initial-exec
 * (the offset from the GOT) under --pic when the module does not define
 * them (yet); other symbols under --pic go through the GOT unless this
 * module defined them already, so calls get PLT relocations. */
static Ref
make_sym_con(Parser *ps, char *name)
{
	Con c;
	int local = symbol_defined_already(ps, name);

	memset(&c, 0, sizeof c);
	c.type = CAddr;
	if (tls_sym_known(ps->unit, name) && picflag == 2 && ps->cur_fn) {
		/* --pic=shared: general-dynamic TLS. The address comes from a
		 * call to a local stub around __tls_get_addr (emitted once by
		 * sigil_emit_tlsgd), so the call's clobbers are an ordinary
		 * call's. */
		char stub[96];
		Ref r = new_anon_temp(ps, "tls", Kl);
		/* an address: typed ptr(void) so a load or store through it
		 * keeps its pointer metadata (verify S071) */
		record_temp_ty(ps, ps->cur_fn->tmp[r.val].name, sigil_type_ptr(stype_void));
		tls_gd_add(ps->unit, name);
		snprintf(stub, sizeof stub, "__sigil_tlsgd.%s", name);
		c.sym.id = intern(stub);
		emit_instruction(ps, Ocall, Kl, r, newcon(&c, ps->cur_fn), R);
		ps->cur_fn->leaf = 0;
		return r;
	}
	c.sym.id = intern(name);
	if (tls_sym_known(ps->unit, name))
		c.sym.type = picflag && !local ? SExtThr : SThr;
	else {
		plain_sym_note(ps->unit, name);
		/* a weak symbol may have no definition: 0 is out of reach of
		 * pc-relative code, so its address comes from the GOT */
		if ((picflag && !local)
		|| (SIGIL_PTRSZ == 8 && sym_weak(ps->unit, name)))
			c.sym.type = SExt;
	}
	return newcon(&c, ps->cur_fn);
}

/* Syscalls by name (book 29.10: "syscall write %fd, %buf, %len"): the
 * backend picks the number for the target. The table is every call musl
 * knows for the three Linux targets, generated by
 * tools/platform/gen_syscalls.sigs (syscall_table.inc); -1 marks a call the
 * target does not have (arm64 and rv64 lack the legacy open, stat, pipe...
 * that amd64 keeps). */
static const struct {
	const char *name;
	int64_t nr[4];            /* amd64, arm64, rv64, arm32 */
} syscall_names[] = {
#define X(n, a, b, c, d) { n, { a, b, c, d } },
#include "syscall_table.inc"
#undef X
};

/* the column of the syscall table for a target name, or -1 (the apple and
 * windows targets have no syscall op, book 29.10/29.2) */
static int
syscall_col(const char *tgt)
{
	if (strcmp(tgt, "amd64_sysv") == 0)
		return 0;
	if (strcmp(tgt, "arm64") == 0)
		return 1;
	if (strcmp(tgt, "rv64") == 0)
		return 2;
	if (strcmp(tgt, "arm32") == 0)
		return 3;
	return -1;
}

/* the number of a named syscall for the target, or -1 */
static int64_t
syscall_by_name(const char *tgt, const char *name)
{
	uint i;
	int col = syscall_col(tgt);

	if (col < 0)
		return -1;
	for (i = 0; i < sizeof syscall_names / sizeof syscall_names[0]; i++)
		if (strcmp(syscall_names[i].name, name) == 0)
			return syscall_names[i].nr[col];
	return -1;
}

/* C085 — a syscall number is known when the target's table has it
 * (book 29.14); anything else is rejected before any code is emitted. */
static int
syscall_known(const char *tgt, int64_t num)
{
	uint k;
	int col = syscall_col(tgt);

	if (col < 0 || num < 0)
		return 0;
	for (k = 0; k < sizeof syscall_names / sizeof syscall_names[0]; k++)
		if (syscall_names[k].nr[col] == num)
			return 1;
	return 0;
}

/* C080 — unsupported sigIL op for the target architecture (book 29.14).
 * Every op the sigIL parser can produce today is supported by the amd64,
 * arm64, and rv64 backends alike; per-target restrictions (e.g. a syscall
 * op that one target cannot lower) are recorded here as they are added. */
static int
op_supported(int op, const char *tgt)
{
	if (op < 0 || op >= NOp)
		return 0;
	(void)tgt;
	return 1;
}

static void
emit_instruction(Parser *ps, int op, int cls, Ref to, Ref arg0, Ref arg1)
{
	/* -g: mark the source location of this statement (29.6). The
	 * Odbgloc instruction is pinned, so it survives GCM and reaches
	 * the emitters, which turn it into `.loc line col`. Deduplicate
	 * consecutive identical locations to keep the stream compact.
	 *
	 * ABI contiguity rules: `par` must head the start block, and a
	 * call/syscall's args must run straight into the call — so the
	 * dbgloc goes before the first Oarg/Osysarg (the statement start)
	 * and is skipped before Ocall/Osyscall and the par family. */
	int dl = ps->stmt_line, dc = ps->stmt_col;
	if (gflag)
		dbg_position(ps, &dl, &dc);
	if (gflag && op != Odbgloc && !ispar(op)
	&& op != Ocall && op != Osyscall
	&& (dl != ps->last_dbg_line || dc != ps->last_dbg_col)) {
		if (curi - insb >= NIns)
			parse_err(ps, "too many instructions in function");
		*curi = (Ins){ .op = Odbgloc, .cls = Kw, .to = R,
		               .arg = {INT(dl), INT(dc)} };
		curi++;
		ps->last_dbg_line = dl;
		ps->last_dbg_col = dc;
	}
	if (curi - insb >= NIns)
		parse_err(ps, "too many instructions in function");
	if (!op_supported(op, T.name))
		codeerr(CUnsupportedOp,
			"unsupported sigIL op '%s' for target %s",
			(uint)op < NOp && optab[op].name ? optab[op].name : "?", T.name);
	*curi = (Ins){ .op = op, .cls = cls, .to = to, .arg = {arg0, arg1},
		.anyalias = ps->cur_anyalias && (isload(op) || isstore(op)) };
	/* Snapshot this definition's type. A source name may have multiple
	 * definitions in different blocks, so the parser's name map is temporary. */
	if (rtype(to) == RTmp && ps->cur_fn->tmp[to.val].name)
		curi->sigil_ty = lookup_temp_ty(ps, ps->cur_fn->tmp[to.val].name);
	curi++;
}

/* one popcnt expansion step: a fresh temp = op a, b */
static Ref
pc_ins(Parser *ps, int op, int k, Ref a, Ref b)
{
	Ref t = new_anon_temp(ps, "pc", k);
	emit_instruction(ps, op, k, t, a, b);
	return t;
}

/* Canonical integer form (book 29.1.1; 30.10 native band). A value of
 * int<N, s> narrower than its register class (32 bits for w, 64 for l)
 * is always held sign-extended (s = 1) or zero-extended (s = 0) to the
 * full register, so it carries exactly N bits. Loads, constants, and
 * every op that can leave stray high bits (add, sub, mul, shl, neg, not,
 * signed-division overflow) re-establish the form; ops that need the
 * other signedness of the same N-bit pattern (udiv on a signed type,
 * signed compares on an unsigned one, ...) take an int_view first. */
static int
narrow_int(SigilType *ty, uint *bits, int *sign, int *cb)
{
	if (!sigil_int_info(ty, bits, sign) || *bits > 64)
		return 0;
	*cb = sigil_unalias(ty)->qbe_cls == Kl ? 64 : 32;
	return *bits < (uint)*cb;
}

static int64_t
canon_val(int64_t v, uint bits, int sign)
{
	uint64_t m, u;

	if (bits >= 64)
		return v;
	m = (1ULL << bits) - 1;
	u = (uint64_t)v & m;
	if (sign && ((u >> (bits - 1)) & 1))
		u |= ~m;
	return (int64_t)u;
}

/* dest = v put in canonical form for ty (a plain copy when ty has no
 * spare high bits). */
static void
emit_canon(Parser *ps, Ref dest, Ref v, SigilType *ty)
{
	uint bits;
	int sign, cb, cls = sigil_unalias(ty)->qbe_cls;
	int64_t c;
	Ref t;

	if (!narrow_int(ty, &bits, &sign, &cb)) {
		emit_instruction(ps, Ocopy, cls, dest, v, R);
		return;
	}
	if (is_int_const(ps, v, &c)) {
		emit_instruction(ps, Ocopy, cls, dest,
			make_int_con(ps, canon_val(c, bits, sign)), R);
		return;
	}
	if (bits == 8)
		emit_instruction(ps, sign ? Oextsb : Oextub, cls, dest, v, R);
	else if (bits == 16)
		emit_instruction(ps, sign ? Oextsh : Oextuh, cls, dest, v, R);
	else if (!sign)
		emit_instruction(ps, Oand, cls, dest, v,
			make_int_con(ps, (int64_t)((1ULL << bits) - 1)));
	else {
		t = new_anon_temp(ps, "canon", cls);
		emit_instruction(ps, Oshl, cls, t, v, make_int_con(ps, cb - bits));
		emit_instruction(ps, Osar, cls, dest, t, make_int_con(ps, cb - bits));
	}
}

/* The N-bit pattern of v (canonical for ty) re-extended as signed
 * (want_sign = 1) or unsigned (0). */
static Ref
int_view(Parser *ps, Ref v, SigilType *ty, int want_sign)
{
	uint bits;
	int sign, cb;
	int64_t c;
	Ref t;

	if (!narrow_int(ty, &bits, &sign, &cb) || sign == want_sign)
		return v;
	if (is_int_const(ps, v, &c))
		return make_int_con(ps, canon_val(c, bits, want_sign));
	t = new_anon_temp(ps, "view", sigil_unalias(ty)->qbe_cls);
	emit_canon(ps, t, v, sigil_type_int(&ps->unit->types, bits, want_sign));
	return t;
}

/* Limb band (book 29.14, 30.10). A temp of a wide type (N > 64) holds
 * the address of its value: ceil(N/64) canonical limbs. Every wide
 * definition owns a slot allocated once in the start block, so the
 * address dominates all uses and re-executing a definition (in a loop)
 * rewrites its own slot, exactly as an SSA value is redefined; phis copy
 * into their own slot along each incoming edge. Params and call results
 * already arrive as addresses of private copies (QBE's aggregate ABI).
 * Ops are calls to the helper prelude in sigil_wide.c. */

typedef struct WideSlot WideSlot;
struct WideSlot {
	Ref r;
	uint64_t size;
	int align;
	WideSlot *next;
};

typedef struct WideConst WideConst;
struct WideConst {
	char *name;
	uint nl;
	uint64_t *limbs;
	WideConst *next;
};


static uint
wide_nl(SigilType *ty)
{
	return (sigil_unalias(ty)->u.integer.bits + 63) / 64;
}

static uint
wide_top(SigilType *ty)
{
	return sigil_unalias(ty)->u.integer.bits - 64 * (wide_nl(ty) - 1);
}

static int
wide_sign(SigilType *ty)
{
	return sigil_unalias(ty)->u.integer.sign;
}

/* a fresh start-block slot for size bytes */
static Ref
wide_slot_bytes(Parser *ps, uint64_t size, int align)
{
	WideSlot *s = emalloc(sizeof *s);
	s->r = new_anon_temp(ps, "wslot", PCLS);
	s->size = size;
	s->align = align;
	s->next = ps->wide_slots;
	ps->wide_slots = s;
	return s->r;
}

static Ref
wide_slot(Parser *ps, SigilType *ty)
{
	return wide_slot_bytes(ps, sigil_unalias(ty)->size, sigil_unalias(ty)->align);
}

static void wknown_forget(Parser *ps, Ref r);

/* the destination of a wide definition: a named temp bound to its slot */
static Ref
wide_def(Parser *ps, char *name, SigilType *ty)
{
	Ref r = get_temp_ref(ps, name, PCLS);
	WideSlot *s;

	record_temp_ty(ps, name, ty);
	wknown_forget(ps, r);
	for (s = ps->wide_slots; s; s = s->next)
		if (req(s->r, r))
			return r;
	s = emalloc(sizeof *s);
	s->r = r;
	s->size = sigil_unalias(ty)->size;
	s->align = sigil_unalias(ty)->align;
	s->next = ps->wide_slots;
	ps->wide_slots = s;
	return r;
}

/* the class of an argument of a wide-integer helper: numbers (counts,
 * flags) are 64-bit, addresses are pointers */
static int
wcls(Parser *ps, Ref r)
{
	if (rtype(r) == RCon)
		return ps->cur_fn->con[r.val].type == CAddr ? PCLS : Kl;
	return PCLS;
}

/* ---- small wide values inline ----------------------------------------
 * Up to WIDE_INLINE_NL limbs (512 bits), the helpers whose work is one
 * pass over the limbs (copy, zero, canon, add, sub, and/or/xor) are
 * emitted unrolled in place of the call: no call, no loop counter, and
 * the limb loads and stores are visible to the later passes. The limb
 * order matches the helpers', so a destination that is also a source is
 * still read before it is written, limb by limb. */
enum {
	WIDE_INLINE_NL = 16,     /* one-pass helpers unrolled up to 1024 bits */
	WIDE_INLINE_MULPROD = 64 /* limb products an unrolled multiply may form */
};

#ifndef KI
#define KI(v) make_int_con(ps, (int64_t)(v))
#endif

/* the value of an integer constant ref, or 0 with *ok = 0 */
static int64_t
wconst(Parser *ps, Ref r, int *ok)
{
	if (rtype(r) != RCon || ps->cur_fn->con[r.val].type != CBits) {
		*ok = 0;
		return 0;
	}
	return ps->cur_fn->con[r.val].bits.i;
}

static Ref
wlimb_at(Parser *ps, Ref p, int i)
{
	Ref a, b = p;
	if (i == 0)
		return p;
	/* a symbol base (a global wide value) goes through Oaddr into a temp:
	 * sym + offset would fold into an address constant that PIE targets
	 * (rv64 --pie) cannot relocate */
	if (rtype(p) == RCon) {
		b = new_anon_temp(ps, "wlb", PCLS);
		emit_instruction(ps, Ocopy, PCLS, b, p, R);
	}
	a = new_anon_temp(ps, "wla", PCLS);
	emit_instruction(ps, Oadd, PCLS, a, b, KI(8 * i));
	return a;
}

static int wide_const_limb(Parser *ps, Ref r, int i, uint64_t *v);

static Ref
wload(Parser *ps, Ref p, int i)
{
	Ref v;
	uint64_t c;
	/* a wide constant's limb is an immediate: no load, and no sym + off
	 * address for PIE targets to relocate */
	if (wide_const_limb(ps, p, i, &c))
		return make_int_con(ps, (int64_t)c);
	v = new_anon_temp(ps, "wl", Kl);
	emit_instruction(ps, Oload, Kl, v, wlimb_at(ps, p, i), R);
	return v;
}

static void
wstore(Parser *ps, Ref p, int i, Ref v)
{
	emit_instruction(ps, Ostorel, Kw, R, v, wlimb_at(ps, p, i));
}

static Ref
wop(Parser *ps, int op, int cls, Ref a, Ref b)
{
	Ref r = new_anon_temp(ps, "wt", cls);
	emit_instruction(ps, op, cls, r, a, b);
	return r;
}

static void
winl_canon(Parser *ps, Ref p, int nl, int top, int sgn)
{
	Ref v;
	if (top == 64)
		return;
	v = wload(ps, p, nl - 1);
	v = wop(ps, Oshl, Kl, v, KI(64 - top));
	v = wop(ps, sgn ? Osar : Oshr, Kl, v, KI(64 - top));
	wstore(ps, p, nl - 1, v);
}

/* o = a + b (sub: a - b), carry or borrow rippling through the limbs */
static void
winl_addsub(Parser *ps, int sub, Ref o, Ref a, Ref b, int nl, int top, int sgn)
{
	Ref c = R, x, y, s, k, k2, s2;
	int i;
	for (i = 0; i < nl; i++) {
		x = wload(ps, a, i);
		y = wload(ps, b, i);
		if (!sub) {
			s = wop(ps, Oadd, Kl, x, y);
			if (i + 1 < nl)
				k = wop(ps, Ocultl, Kw, s, x);
			if (i > 0) {
				s2 = wop(ps, Oadd, Kl, s, c);
				if (i + 1 < nl) {
					k2 = wop(ps, Ocultl, Kw, s2, s);
					k = wop(ps, Oor, Kw, k, k2);
				}
				s = s2;
			}
		} else {
			s = wop(ps, Osub, Kl, x, y);
			if (i + 1 < nl)
				k = wop(ps, Ocultl, Kw, x, y);
			if (i > 0) {
				s2 = wop(ps, Osub, Kl, s, c);
				if (i + 1 < nl) {
					k2 = wop(ps, Ocultl, Kw, s, c);
					k = wop(ps, Oor, Kw, k, k2);
				}
				s = s2;
			}
		}
		wstore(ps, o, i, s);
		if (i + 1 < nl)
			c = wop(ps, Oextuw, Kl, k, R);
	}
	winl_canon(ps, o, nl, top, sgn);
}

/* wide temps whose value is a known small constant (from `copy` of a
 * literal), so a shift by it can be specialised; reset per function and
 * forgotten when the temp is redefined */
typedef struct WideKnown WideKnown;
struct WideKnown { Ref r; uint64_t v; WideKnown *next; };
/* wide temps whose limbs from some index up are known to be zero (a
 * zero-extension): v holds the count of limbs that may be non-zero */

static WideKnown **
wknown_find(Parser *ps, Ref r)
{
	WideKnown **k;
	if (ps->wide_known_fn != ps->cur_fn) {
		ps->wide_known = 0;
		ps->wide_nz = 0;
		ps->wide_known_fn = ps->cur_fn;
	}
	for (k = &ps->wide_known; *k; k = &(*k)->next)
		if (req((*k)->r, r))
			return k;
	return k;
}

static void
wknown_forget(Parser *ps, Ref r)
{
	WideKnown **k = wknown_find(ps, r);
	if (*k)
		*k = (*k)->next;
	for (k = &ps->wide_nz; *k; k = &(*k)->next)
		if (req((*k)->r, r)) {
			*k = (*k)->next;
			break;
		}
}

static void
wnz_note(Parser *ps, Ref r, int n)
{
	WideKnown *k = emalloc(sizeof *k);
	wknown_find(ps, r); /* resets the lists on a new function */
	k->r = r;
	k->v = (uint64_t)n;
	k->next = ps->wide_nz;
	ps->wide_nz = k;
}

/* how many low limbs of r may be non-zero (nl when nothing is known) */
static int
wnz_get(Parser *ps, Ref r, int nl)
{
	WideKnown *k;
	wknown_find(ps, r);
	for (k = ps->wide_nz; k; k = k->next)
		if (req(k->r, r))
			return (int)k->v < nl ? (int)k->v : nl;
	return nl;
}

/* the value of a wide constant symbol (__sigil_wcN) if it fits 64 bits */
static int wide_const_value(Parser *ps, Ref r, uint64_t *v);
static void wnz_note(Parser *ps, Ref r, int n);

static void
wknown_note(Parser *ps, Ref d, Ref src)
{
	uint64_t v;
	WideKnown *k;
	if (!wide_const_value(ps, src, &v))
		return;
	k = emalloc(sizeof *k);
	k->r = d;
	k->v = v;
	wknown_forget(ps, d);
	k->next = ps->wide_known;
	ps->wide_known = k;
	wnz_note(ps, d, 1);
}

static int
wknown_get(Parser *ps, Ref r, uint64_t *v)
{
	WideKnown **k;
	if (wide_const_value(ps, r, v))
		return 1;
	k = wknown_find(ps, r);
	if (!*k)
		return 0;
	*v = (*k)->v;
	return 1;
}

/* o = a << k or a >> k (logical or arithmetic) for a constant k below
 * 64 * nl: every source limb is loaded once, then the output limbs are
 * pairs of them shifted and joined */
static void
winl_shift(Parser *ps, int right, int arith, Ref o, Ref a, uint64_t k, int nl, int top, int sgn)
{
	Ref lim[WIDE_INLINE_NL], fill = KI(0), v, w, r;
	int ls = (int)(k / 64), bs = (int)(k % 64), i, src;
	for (i = 0; i < nl; i++)
		lim[i] = wload(ps, a, i);
	if (right && arith)
		fill = wop(ps, Osar, Kl, lim[nl - 1], KI(63));
	for (i = 0; i < nl; i++) {
		if (!right) {
			src = i - ls;
			v = src >= 0 ? lim[src] : KI(0);
			w = src - 1 >= 0 ? lim[src - 1] : KI(0);
			if (src < 0) {
				r = KI(0);
			} else if (bs == 0) {
				r = v;
			} else {
				r = wop(ps, Oshl, Kl, v, KI(bs));
				if (src - 1 >= 0)
					r = wop(ps, Oor, Kl, r, wop(ps, Oshr, Kl, w, KI(64 - bs)));
			}
		} else {
			src = i + ls;
			v = src < nl ? lim[src] : fill;
			w = src + 1 < nl ? lim[src + 1] : fill;
			if (bs == 0) {
				r = v;
			} else {
				r = wop(ps, Oshr, Kl, v, KI(bs));
				r = wop(ps, Oor, Kl, r, wop(ps, Oshl, Kl, w, KI(64 - bs)));
			}
		}
		wstore(ps, o, i, r);
	}
	winl_canon(ps, o, nl, top, sgn);
}

/* -1, 0 or 1 as a <, ==, > b, without branches: lt / gt ripple up from
 * the low limb, a higher limb's verdict winning unless its limbs are equal */
static Ref
winl_cmp(Parser *ps, Ref a, Ref b, int nl, int sgn)
{
	Ref lt = R, gt = R, x, y, l, g, e;
	int i, top_signed;
	for (i = 0; i < nl; i++) {
		x = wload(ps, a, i);
		y = wload(ps, b, i);
		top_signed = sgn && i == nl - 1;
		l = wop(ps, top_signed ? Ocsltl : Ocultl, Kw, x, y);
		g = wop(ps, top_signed ? Ocsltl : Ocultl, Kw, y, x);
		if (i > 0) {
			e = wop(ps, Oceql, Kw, x, y);
			l = wop(ps, Oor, Kw, l, wop(ps, Oand, Kw, e, lt));
			g = wop(ps, Oor, Kw, g, wop(ps, Oand, Kw, e, gt));
		}
		lt = l;
		gt = g;
	}
	return wop(ps, Osub, Kl, wop(ps, Oextuw, Kl, gt, R), wop(ps, Oextuw, Kl, lt, R));
}

/* o = a * b mod 2^(64 nl), unrolled: the limbs of a and b in temps, each
 * row a[i] * b added into the running result limbs with umulh for the
 * high halves; only the nl(nl+1)/2 products below 2^(64 nl) are formed */
static void
winl_mul(Parser *ps, Ref o, Ref a, Ref b, int nl, int top, int sgn, int na, int nb)
{
	Ref al[WIDE_INLINE_NL], bl[WIDE_INLINE_NL], acc[WIDE_INLINE_NL];
	Ref cy, pl, ph, s1, s2, c1, c2;
	int i, j, k;
	for (i = 0; i < nl; i++) {
		al[i] = i < na ? wload(ps, a, i) : R;
		bl[i] = i < nb ? wload(ps, b, i) : R;
		acc[i] = R;
	}
	for (i = 0; i < na; i++) {
		cy = R;
		for (j = 0; i + j < nl && (j < nb || !req(cy, R)); j++) {
			k = i + j;
			if (j >= nb) {
				/* past b's non-zero limbs: only the carry is left */
				if (req(acc[k], R)) {
					acc[k] = cy;
					cy = R;
					break;
				}
				s1 = wop(ps, Oadd, Kl, acc[k], cy);
				c1 = k + 1 < nl ? wop(ps, Oextuw, Kl, wop(ps, Ocultl, Kw, s1, cy), R) : R;
				acc[k] = s1;
				cy = c1;
				continue;
			}
			k = i + j;
			pl = wop(ps, Omul, Kl, al[i], bl[j]);
			ph = k + 1 < nl ? wop(ps, Oumulh, Kl, al[i], bl[j]) : R;
			/* s = acc[k] + pl + cy; next cy = ph + carries */
			s1 = pl;
			c1 = R;
			if (!req(acc[k], R)) {
				s1 = wop(ps, Oadd, Kl, acc[k], pl);
				if (k + 1 < nl)
					c1 = wop(ps, Oextuw, Kl, wop(ps, Ocultl, Kw, s1, pl), R);
			}
			s2 = s1;
			c2 = R;
			if (!req(cy, R)) {
				s2 = wop(ps, Oadd, Kl, s1, cy);
				if (k + 1 < nl)
					c2 = wop(ps, Oextuw, Kl, wop(ps, Ocultl, Kw, s2, cy), R);
			}
			acc[k] = s2;
			if (k + 1 < nl) {
				cy = ph;
				if (!req(c1, R))
					cy = wop(ps, Oadd, Kl, cy, c1);
				if (!req(c2, R))
					cy = wop(ps, Oadd, Kl, cy, c2);
			}
		}
	}
	for (i = 0; i < nl; i++)
		wstore(ps, o, i, req(acc[i], R) ? KI(0) : acc[i]);
	winl_canon(ps, o, nl, top, sgn);
}

/* the inline form of helper fn, if it has one at this size; 1 when done */
static int
wcall_inline(Parser *ps, char *fn, int n, Ref *args)
{
	int ok = 1, i, nl, top, sgn;
	int64_t op;

	if (strncmp(fn, "__sigil_w_", 10) != 0)
		return 0;
	fn += 10;
	if (strcmp(fn, "copy") == 0 && n == 3) {
		nl = (int)wconst(ps, args[2], &ok);
		if (!ok || nl > WIDE_INLINE_NL)
			return 0;
		for (i = 0; i < nl; i++)
			wstore(ps, args[0], i, wload(ps, args[1], i));
		return 1;
	}
	if (strcmp(fn, "zero") == 0 && n == 2) {
		nl = (int)wconst(ps, args[1], &ok);
		if (!ok || nl > WIDE_INLINE_NL)
			return 0;
		for (i = 0; i < nl; i++)
			wstore(ps, args[0], i, KI(0));
		return 1;
	}
	if (strcmp(fn, "canon") == 0 && n == 4) {
		nl = (int)wconst(ps, args[1], &ok);
		top = (int)wconst(ps, args[2], &ok);
		sgn = (int)wconst(ps, args[3], &ok);
		if (!ok || nl > WIDE_INLINE_NL)
			return 0;
		winl_canon(ps, args[0], nl, top, sgn);
		return 1;
	}
	if (strcmp(fn, "resize") == 0 && n == 8) {
		/* (o, a, nlo, nla, ta, sext, to, so) */
		int nlo = (int)wconst(ps, args[2], &ok), nla = (int)wconst(ps, args[3], &ok);
		int ta = (int)wconst(ps, args[4], &ok), sext = (int)wconst(ps, args[5], &ok);
		int to = (int)wconst(ps, args[6], &ok), so = (int)wconst(ps, args[7], &ok);
		Ref lim[WIDE_INLINE_NL], topv = R, fill = KI(0);
		int m;
		if (!ok || nlo > WIDE_INLINE_NL || nla > WIDE_INLINE_NL || nla < 1)
			return 0;
		m = nla < nlo ? nla : nlo;
		for (i = 0; i < m; i++)
			lim[i] = wload(ps, args[1], i);
		if (nla - 1 < nlo || sext) {
			topv = i == nla ? lim[nla - 1] : wload(ps, args[1], nla - 1);
			if (ta < 64) {
				topv = wop(ps, Oshl, Kl, topv, KI(64 - ta));
				topv = wop(ps, sext ? Osar : Oshr, Kl, topv, KI(64 - ta));
			}
			if (sext)
				fill = wop(ps, Osar, Kl, topv, KI(63));
			if (nla - 1 < nlo)
				lim[nla - 1] = topv;
		}
		for (i = 0; i < nlo; i++)
			wstore(ps, args[0], i, i < m ? lim[i] : fill);
		winl_canon(ps, args[0], nlo, to, so);
		if (!sext && nla < nlo)
			wnz_note(ps, args[0], nla);
		return 1;
	}
	if (strcmp(fn, "mul") == 0 && n == 6) {
		nl = (int)wconst(ps, args[3], &ok);
		top = (int)wconst(ps, args[4], &ok);
		sgn = (int)wconst(ps, args[5], &ok);
		if (!ok || nl > WIDE_INLINE_NL)
			return 0;
		{
			int na = wnz_get(ps, args[1], nl), nb = wnz_get(ps, args[2], nl), prods = 0;
			for (i = 0; i < na; i++)
				prods += (nl - i < nb ? nl - i : nb);
			if (prods > WIDE_INLINE_MULPROD)
				return 0;
			winl_mul(ps, args[0], args[1], args[2], nl, top, sgn, na, nb);
		}
		return 1;
	}
	if ((strcmp(fn, "add") == 0 || strcmp(fn, "sub") == 0) && n == 6) {
		nl = (int)wconst(ps, args[3], &ok);
		top = (int)wconst(ps, args[4], &ok);
		sgn = (int)wconst(ps, args[5], &ok);
		if (!ok || nl > WIDE_INLINE_NL)
			return 0;
		winl_addsub(ps, fn[0] == 's', args[0], args[1], args[2], nl, top, sgn);
		return 1;
	}
	if ((strcmp(fn, "shl") == 0 && n == 6) || (strcmp(fn, "shr") == 0 && n == 7)) {
		uint64_t k;
		int arith = 0;
		nl = (int)wconst(ps, args[3], &ok);
		top = (int)wconst(ps, args[4], &ok);
		sgn = (int)wconst(ps, args[5], &ok);
		if (n == 7)
			arith = (int)wconst(ps, args[6], &ok);
		if (!ok || nl > WIDE_INLINE_NL || !wknown_get(ps, args[2], &k) || k >= 64 * (uint64_t)nl)
			return 0;
		winl_shift(ps, n == 7, arith, args[0], args[1], k, nl, top, sgn);
		return 1;
	}
	if (strcmp(fn, "bit") == 0 && n == 7) {
		nl = (int)wconst(ps, args[3], &ok);
		top = (int)wconst(ps, args[4], &ok);
		sgn = (int)wconst(ps, args[5], &ok);
		op = wconst(ps, args[6], &ok);
		if (!ok || nl > WIDE_INLINE_NL || op < 0 || op > 2)
			return 0;
		for (i = 0; i < nl; i++) {
			Ref x = wload(ps, args[1], i), y = wload(ps, args[2], i);
			wstore(ps, args[0], i, wop(ps, op == 0 ? Oand : op == 1 ? Oor : Oxor, Kl, x, y));
		}
		winl_canon(ps, args[0], nl, top, sgn);
		return 1;
	}
	return 0;
}

/* call a void helper with l-class arguments */
static void
wcall(Parser *ps, char *fn, int n, Ref *args)
{
	int i;
	if (getenv("SIGIL_WIDE_NOINLINE") == 0 && wcall_inline(ps, fn, n, args))
		return;
	for (i = 0; i < n; i++)
		emit_instruction(ps, Oarg, wcls(ps, args[i]), R, args[i], R);
	emit_instruction(ps, Ocall, Kw, R, make_sym_con(ps, fn), R);
	ps->cur_fn->leaf = 0;
	ps->unit->wide_used = 1;
}

static Ref
wcall_ret(Parser *ps, char *fn, int n, Ref *args)
{
	int i, ok = 1;
	Ref r;
	if (getenv("SIGIL_WIDE_NOINLINE") == 0 && strcmp(fn, "__sigil_w_cmp") == 0 && n == 4) {
		int nl = (int)wconst(ps, args[2], &ok), sgn = (int)wconst(ps, args[3], &ok);
		if (ok && nl <= WIDE_INLINE_NL) {
			ps->unit->wide_used = 1;
			return winl_cmp(ps, args[0], args[1], nl, sgn);
		}
	}
	r = new_anon_temp(ps, "wret", Kl);
	for (i = 0; i < n; i++)
		emit_instruction(ps, Oarg, wcls(ps, args[i]), R, args[i], R);
	emit_instruction(ps, Ocall, Kl, r, make_sym_con(ps, fn), R);
	ps->cur_fn->leaf = 0;
	ps->unit->wide_used = 1;
	return r;
}

#define WCALL(fn, ...) wcall(ps, fn, sizeof((Ref[]){__VA_ARGS__}) / sizeof(Ref), (Ref[]){__VA_ARGS__})
#define WCALLR(fn, ...) wcall_ret(ps, fn, sizeof((Ref[]){__VA_ARGS__}) / sizeof(Ref), (Ref[]){__VA_ARGS__})
#ifndef KI
#define KI(v) make_int_con(ps, (int64_t)(v))
#endif

/* an integer type whose packed size (3, 5, 6, 7 bytes) has no single
 * load/store: those go in 4/2/1-byte pieces (book 2.2.5.5) */
static int
packed_size(SigilType *ty)
{
	uint64_t sz = sigil_unalias(ty)->size;
	if (sigil_is_wide(ty))
		return 0;
	return sz == 3 || (sz >= 5 && sz <= 7);
}

/* the address p + off */
static Ref
packed_at(Parser *ps, Ref p, int off)
{
	Ref a;
	if (off == 0)
		return p;
	a = new_anon_temp(ps, "pk", PCLS);
	emit_instruction(ps, Oadd, PCLS, a, p, KI(off));
	return a;
}

/* dest (of ty's class) = the packed bytes at p, zero-extended */
static void
load_packed(Parser *ps, Ref dest, Ref p, SigilType *ty)
{
	uint64_t sz = sigil_unalias(ty)->size;
	int k = ty->qbe_cls;
	Ref lo = new_anon_temp(ps, "pk", k), hi = new_anon_temp(ps, "pk", k);
	Ref sh = new_anon_temp(ps, "pk", k);
	if (sz == 3) {
		Ref b = new_anon_temp(ps, "pk", k);
		emit_instruction(ps, Oloaduh, k, lo, p, R);
		emit_instruction(ps, Oloadub, k, b, packed_at(ps, p, 2), R);
		emit_instruction(ps, Oshl, k, sh, b, KI(16));
		emit_instruction(ps, Oor, k, dest, lo, sh);
		return;
	}
	/* 5, 6, 7: a low word, then 1, 2 or 2+1 bytes above bit 32 */
	emit_instruction(ps, Oloaduw, Kl, lo, p, R);
	if (sz == 5)
		emit_instruction(ps, Oloadub, Kl, hi, packed_at(ps, p, 4), R);
	else
		emit_instruction(ps, Oloaduh, Kl, hi, packed_at(ps, p, 4), R);
	emit_instruction(ps, Oshl, Kl, sh, hi, KI(32));
	if (sz == 7) {
		Ref top = new_anon_temp(ps, "pk", Kl), tsh = new_anon_temp(ps, "pk", Kl);
		Ref mid = new_anon_temp(ps, "pk", Kl);
		emit_instruction(ps, Oloadub, Kl, top, packed_at(ps, p, 6), R);
		emit_instruction(ps, Oshl, Kl, tsh, top, KI(48));
		emit_instruction(ps, Oor, Kl, mid, lo, sh);
		emit_instruction(ps, Oor, Kl, dest, mid, tsh);
		return;
	}
	emit_instruction(ps, Oor, Kl, dest, lo, sh);
}

/* the packed bytes at p = v */
static void
store_packed(Parser *ps, Ref v, Ref p, SigilType *ty)
{
	uint64_t sz = sigil_unalias(ty)->size;
	int k = ty->qbe_cls;
	Ref t = new_anon_temp(ps, "pk", k);
	if (sz == 3) {
		emit_instruction(ps, Ostoreh, Kw, R, v, p);
		emit_instruction(ps, Oshr, k, t, v, KI(16));
		emit_instruction(ps, Ostoreb, Kw, R, t, packed_at(ps, p, 2));
		return;
	}
	emit_instruction(ps, Ostorew, Kw, R, v, p);
	emit_instruction(ps, Oshr, Kl, t, v, KI(32));
	if (sz == 5)
		emit_instruction(ps, Ostoreb, Kw, R, t, packed_at(ps, p, 4));
	else
		emit_instruction(ps, Ostoreh, Kw, R, t, packed_at(ps, p, 4));
	if (sz == 7) {
		Ref t2 = new_anon_temp(ps, "pk", Kl);
		emit_instruction(ps, Oshr, Kl, t2, v, KI(48));
		emit_instruction(ps, Ostoreb, Kw, R, t2, packed_at(ps, p, 6));
	}
}

/* dest = canonical(dest) for ty */
static void
wide_canon(Parser *ps, Ref p, SigilType *ty)
{
	WCALL("__sigil_w_canon", p, KI(wide_nl(ty)), KI(wide_top(ty)),
		KI(wide_sign(ty)));
}

/* the same N bits re-extended with the other signedness (int_view for
 * wide values), in a fresh slot */
static Ref
wide_view(Parser *ps, Ref v, SigilType *ty, int want_sign)
{
	Ref t;
	if (wide_sign(ty) == want_sign)
		return v;
	t = wide_slot(ps, ty);
	WCALL("__sigil_w_resize", t, v, KI(wide_nl(ty)), KI(wide_nl(ty)),
		KI(wide_top(ty)), KI(want_sign), KI(64), KI(0));
	return t;
}

/* a wide constant: read-only limbs in .data, addressed like any value */
static Ref
wide_const(Parser *ps, Token *t, SigilType *ty)
{
	uint nl = wide_nl(ty), bits = sigil_unalias(ty)->u.integer.bits;
	WideConst *c = emalloc(sizeof *c);

	c->nl = nl;
	c->limbs = emalloc(nl * sizeof c->limbs[0]);
	if (t->kind == TOK_INT) {
		if (!sigil_wide_literal(t->str_val, c->limbs, nl))
			parse_err(ps, "malformed integer literal '%s'", t->str_val);
	} else {
		/* char literal, true/false/null: a small value */
		uint i;
		c->limbs[0] = (uint64_t)t->int_val;
		for (i = 1; i < nl; i++)
			c->limbs[i] = t->int_val < 0 ? ~0ULL : 0;
	}
	sigil_wide_canon(c->limbs, bits, wide_sign(ty));
	c->name = strf(PHeap, "__sigil_wc%d", ps->unit->wide_nconst++);
	c->next = ps->wide_consts;
	ps->wide_consts = c;
	return make_sym_con(ps, c->name);
}

/* limb i of the wide constant symbol r */
static int
wide_const_limb(Parser *ps, Ref r, int i, uint64_t *v)
{
	WideConst *c;
	char *name;
	if (rtype(r) != RCon || ps->cur_fn->con[r.val].type != CAddr)
		return 0;
	name = str(ps->cur_fn->con[r.val].sym.id);
	for (c = ps->wide_consts; c; c = c->next)
		if (strcmp(c->name, name) == 0) {
			if ((uint)i >= c->nl)
				return 0;
			*v = c->limbs[i];
			return 1;
		}
	return 0;
}

static int
wide_const_value(Parser *ps, Ref r, uint64_t *v)
{
	WideConst *c;
	char *name;
	uint i;
	if (rtype(r) != RCon || ps->cur_fn->con[r.val].type != CAddr)
		return 0;
	name = str(ps->cur_fn->con[r.val].sym.id);
	for (c = ps->wide_consts; c; c = c->next) {
		if (strcmp(c->name, name) != 0)
			continue;
		for (i = 1; i < c->nl; i++)
			if (c->limbs[i] != 0)
				return 0;
		*v = c->limbs[0];
		return 1;
	}
	return 0;
}

static void
emit_wide_consts(Parser *ps)
{
	WideConst *c;
	Dat d;
	Lnk lnk = (Lnk){ .export = 0, .align = 16 };
	uint i;

	for (c = ps->wide_consts; c; c = c->next) {
		memset(&d, 0, sizeof d);
		d.type = DStart;
		d.name = c->name;
		d.lnk = &lnk;
		ps->sink->data(ps->sink, &d);
		for (i = 0; i < c->nl; i++) {
			memset(&d, 0, sizeof d);
			d.type = DL;
			d.name = c->name;
			d.lnk = &lnk;
			d.u.num = (int64_t)c->limbs[i];
			ps->sink->data(ps->sink, &d);
		}
		memset(&d, 0, sizeof d);
		d.type = DEnd;
		d.name = c->name;
		d.lnk = &lnk;
		ps->sink->data(ps->sink, &d);
	}
	ps->wide_consts = NULL;
}

/* Parse Operands: %temp, literal, @symbol */
/* optional `volatile` marker after load/store (hardware registers) */
/* `any` before a load's or store's type: the access may alias memory of
 * every type (see Ins.anyalias) */
static int
parse_any(Parser *ps)
{
	if (peek_token(ps).kind == TOK_IDENT
	&& strcmp(peek_token(ps).str_val, "any") == 0) {
		get_token(ps);
		return 1;
	}
	return 0;
}

/* a flag before an operation's type: `mul contract` (the product may round
 * once with the add or sub that uses it, see Ins.contract), `add nsw` */
static int
parse_word(Parser *ps, const char *word)
{
	if (peek_token(ps).kind == TOK_IDENT
	&& strcmp(peek_token(ps).str_val, word) == 0) {
		get_token(ps);
		return 1;
	}
	return 0;
}

static int
parse_volatile(Parser *ps)
{
	if (peek_token(ps).kind == TOK_IDENT
	&& strcmp(peek_token(ps).str_val, "volatile") == 0) {
		get_token(ps);
		return 1;
	}
	return 0;
}

static Ref
parse_operand(Parser *ps, SigilType *expected_ty)
{
	Token t = get_token(ps);
	int wide = expected_ty && sigil_is_wide(expected_ty);
	if (wide) {
		switch (t.kind) {
		case TOK_INT: case TOK_CHRLIT: case TOK_TRUE: case TOK_FALSE:
		case TOK_NULL:
			if (t.kind == TOK_NULL)
				t.int_val = 0;
			return wide_const(ps, &t, expected_ty);
		default:
			break;
		}
	}
	switch (t.kind) {
	case TOK_TEMP: {
		SigilType *actual_ty;
		SigilType *want_ty = sigil_unalias(expected_ty);
		actual_ty = lookup_temp_ty(ps, t.str_val);
		/* SSA carries a single static type for each temporary. Do not let
		 * a use-site annotation silently reinterpret a typed pointer; an
		 * explicit bitcast is the only typed-to-typed conversion. */
		if (want_ty && want_ty->kind == STY_PTR && actual_ty
		&& !temp_pointer_compatible(actual_ty, expected_ty))
			verr(STypeMismatch,
				"%s:%d: pointer operand %%%s has type %s, expected %s",
				ps->src_path, t.line, t.str_val,
				type_desc(actual_ty), type_desc(expected_ty));
		return get_temp_ref(ps, t.str_val, expected_ty ? expected_ty->qbe_cls : Kw);
	}
	case TOK_GLOBAL: {
		SigilConst *c;
		for (c = ps->sigil_consts; c; c = c->next)
			if (strcmp(c->name, t.str_val) == 0) {
				if (c->ty->kind == STY_F32 || c->ty->kind == STY_F64)
					return make_float_con(ps, c->dval, c->ty == stype_f64);
				if (wide) {
					Token v = t;
					v.kind = TOK_CHRLIT; /* a small value */
					v.int_val = c->ival;
					return wide_const(ps, &v, expected_ty);
				}
				return make_int_con(ps, c->ival);
			}
		return make_sym_con(ps, t.str_val);
	}
	case TOK_INT:
	case TOK_CHRLIT: {
		/* integer or char literal (a char is its u32 codepoint),
		 * canonical for the expected type: `cult i8 %x, 200` compares
		 * against -56, the i8 reading of those 8 bits. */
		uint bits;
		int sign, cb;
		if (expected_ty && narrow_int(expected_ty, &bits, &sign, &cb))
			return make_int_con(ps, canon_val(t.int_val, bits, sign));
		return make_int_con(ps, t.int_val);
	}
	case TOK_NULL:
		return make_int_con(ps, 0);
	case TOK_TRUE:
		return make_int_con(ps, 1);
	case TOK_FALSE:
		return make_int_con(ps, 0);
	case TOK_FLOAT:
		return make_float_con(ps, t.float_val, expected_ty == stype_f64);
	default:
		parse_err(ps, "expected operand (%s)", t.str_val ? t.str_val : "symbol");
		return R;
	}
}

/* Type definition parsing */
static void
parse_sigil_type_def(Parser *ps)
{
	Token name_tok = expect_token(ps, TOK_GLOBAL);
	/* a type an --avail input declared already (inline.c): the same one,
	 * declared again (each input file has its own types) */
	int again = avail_redecl(ps, name_tok.str_val);
	/* S079: no duplicate top-level type definitions */
	if (!again && top_symbol_defined(ps->unit, name_tok.str_val))
		verr(SDupSymbol,
			"type @%s is defined more than once",
			name_tok.str_val);
	top_symbol_add(ps->unit, name_tok.str_val);
	expect_token(ps, TOK_EQ);
	SigilType *ty = parse_sigil_type(ps);
	expect_token(ps, TOK_SEMI);
	sigil_type_alias(&ps->unit->types, name_tok.str_val, ty);
}

/* Manifest constant parsing: `const <type> @name = <literal>;` */
static void
parse_sigil_const(Parser *ps)
{
	SigilType *ty = parse_sigil_type(ps);
	Token name_tok = expect_token(ps, TOK_GLOBAL);
	int again = avail_redecl(ps, name_tok.str_val);
	/* S079: no duplicate top-level const definitions */
	if (!again && top_symbol_defined(ps->unit, name_tok.str_val))
		verr(SDupSymbol,
			"const @%s is defined more than once",
			name_tok.str_val);
	top_symbol_add(ps->unit, name_tok.str_val);
	expect_token(ps, TOK_EQ);
	Token val = get_token(ps);

	SigilConst *c = emalloc(sizeof *c);
	c->name = sigil_strdup(ps->unit, name_tok.str_val);
	c->ty = ty;
	switch (val.kind) {
	case TOK_INT:
	case TOK_CHRLIT:
		c->ival = val.int_val;
		break;
	case TOK_FLOAT:
		c->dval = val.float_val;
		break;
	case TOK_TRUE:
		c->ival = 1;
		break;
	case TOK_FALSE:
		c->ival = 0;
		break;
	default:
		parse_err(ps, "expected constant literal for @%s", name_tok.str_val);
		break;
	}
	expect_token(ps, TOK_SEMI);
	c->next = ps->sigil_consts;
	ps->sigil_consts = c;
}

/* Data definition parsing */
static void
parse_sigil_data(Parser *ps, int thread)
{
	Token name_tok = expect_token(ps, TOK_GLOBAL);
	/* S079: no duplicate top-level data definitions */
	if (top_symbol_defined(ps->unit, name_tok.str_val))
		verr(SDupSymbol,
			"data @%s is defined more than once",
			name_tok.str_val);
	top_symbol_add(ps->unit, name_tok.str_val);
	expect_token(ps, TOK_EQ);
	expect_token(ps, TOK_LBRACE);

	/* flags: 1 thread-local, 2 static (not exported), 4 common (a C
	 * tentative definition under -fcommon: zero-filled, merged by the
	 * linker with the other objects' commons and definitions) */
	if ((thread & 4) && (thread & 3))
		parse_err(ps, "'common' data is neither thread-local nor static");
	Lnk lnk = (Lnk){ .export = !(thread & 2), .align = 8,
		.thread = (thread & 1) != 0, .common = (thread & 4) != 0 };
	if (thread & 1)
		tls_sym_add(ps, name_tok.str_val);
	sym_attr_apply(ps, name_tok.str_val, &lnk, 0);
	if (lnk.common && (lnk.weak || lnk.sec))
		parse_err(ps, "'common' data is neither weak nor in a section");
	Dat d;
	memset(&d, 0, sizeof d);
	d.type = DStart;
	d.name = name_tok.str_val;
	d.lnk = &lnk;
	ps->sink->data(ps->sink, &d);

	while (peek_token(ps).kind != TOK_RBRACE) {
		Token item = get_token(ps);
		memset(&d, 0, sizeof d);
		d.lnk = &lnk;
		d.name = name_tok.str_val;
		if (item.kind == TOK_IDENT && strcmp(item.str_val, "b") == 0) {
			Token val = get_token(ps);
			if (val.kind == TOK_STR) {
				d.type = DB;
				d.isstr = 1;
				d.u.str = val.str_val;
				ps->sink->data(ps->sink, &d);
			} else if (val.kind == TOK_INT) {
				d.type = DB;
				d.u.num = val.int_val;
				ps->sink->data(ps->sink, &d);
			}
		} else if (item.kind == TOK_INTTY && item.int_val <= 64) {
			/* int<N, s> initializer, stored in the type's size */
			Token val = get_token(ps);
			int64_t n = item.int_val;
			uint64_t cv = (uint64_t)canon_val(val.int_val, (uint)n, item.int_sign);
			uint sz = (uint)((n + 7) / 8);
			if (sz == 3 || (sz >= 5 && sz <= 7)) {
				/* a packed odd size: its bytes, least significant first */
				uint i;
				for (i = 0; i < sz; i++) {
					d.type = DB;
					d.u.num = (int64_t)((cv >> (8 * i)) & 0xff);
					ps->sink->data(ps->sink, &d);
				}
			} else {
				d.type = n <= 8 ? DB : n <= 16 ? DH : n <= 32 ? DW : DL;
				d.u.num = (int64_t)cv;
				ps->sink->data(ps->sink, &d);
			}
		} else if (item.kind == TOK_INTTY) {
			/* wider: ceil(N/64) canonical limbs, least significant
			 * first (target-endian on every supported target; book
			 * 29.14 step 2, 30.10) */
			uint nl = (uint)((item.int_val + 63) / 64), i;
			uint64_t *limbs = emalloc(nl * sizeof *limbs);
			Token val = get_token(ps);
			if (val.kind != TOK_INT
			|| !sigil_wide_literal(val.str_val, limbs, nl))
				parse_err(ps, "expected an integer literal for %s",
					item.str_val);
			sigil_wide_canon(limbs, (uint)item.int_val, item.int_sign);
			for (i = 0; i < nl; i++) {
				memset(&d, 0, sizeof d);
				d.lnk = &lnk;
				d.name = name_tok.str_val;
				d.type = DL;
				d.u.num = (int64_t)limbs[i];
				ps->sink->data(ps->sink, &d);
			}
		} else if (item.kind == TOK_CHAR) {
			Token val = get_token(ps);
			d.type = DW;
			d.u.num = val.int_val;
			ps->sink->data(ps->sink, &d);
		} else if (item.kind == TOK_F32) {
			Token val = get_token(ps);
			d.type = DW;
			d.u.flts = (float)val.float_val;
			ps->sink->data(ps->sink, &d);
		} else if (item.kind == TOK_F64) {
			Token val = get_token(ps);
			d.type = DL;
			d.u.fltd = val.float_val;
			ps->sink->data(ps->sink, &d);
		} else if (item.kind == TOK_SKIP) {
			Token val = expect_token(ps, TOK_INT);
			d.type = DZ;
			d.u.num = val.int_val;
			ps->sink->data(ps->sink, &d);
		} else if (item.kind == TOK_ADDR) {
			Token sym = expect_token(ps, TOK_GLOBAL);
			d.type = SIGIL_PTRSZ == 4 ? DW : DL;
			d.isref = 1;
			d.u.ref.name = sym.str_val;
			d.u.ref.off = 0;
			if (peek_token(ps).kind == TOK_PLUS) {
				get_token(ps);
				Token off = expect_token(ps, TOK_INT);
				d.u.ref.off = off.int_val;
			} else if (peek_token(ps).kind == TOK_INT
			&& peek_token(ps).int_val < 0) {
				Token off = get_token(ps);
				d.u.ref.off = off.int_val;
			}
			ps->sink->data(ps->sink, &d);
		} else {
			/* an unknown item used to be skipped silently, so
			 * `{ z 4096 }` (QBE's spelling; sigIL says skip)
			 * became an empty object */
			parse_err(ps, "unexpected '%s' in a data initializer "
				"(expected b, an integer type, f32, f64, skip or addr)",
				item.str_val ? item.str_val : "token");
		}

		if (peek_token(ps).kind == TOK_COMMA)
			get_token(ps);
	}
	expect_token(ps, TOK_RBRACE);

	memset(&d, 0, sizeof d);
	d.type = DEnd;
	d.name = name_tok.str_val;
	d.lnk = &lnk;
	ps->sink->data(ps->sink, &d);
}

/* Parse a call target: direct `@fn` or indirect `ptr(func) %fp`
 * (book 28.4.9). Returns a symbol Ref for direct calls and a temp
 * Ref for indirect ones; the backends emit callq/blr/jalr for both. */
static Ref
parse_callee(Parser *ps)
{
	if (peek_token(ps).kind == TOK_PTR) {
		SigilType *fp_ty = parse_sigil_type(ps);
		if (fp_ty->kind != STY_PTR || fp_ty->u.ptr_elem != NULL)
			parse_err(ps, "indirect call target must be ptr(func)");
		return parse_operand(ps, fp_ty);
	}
	Token fn_name = expect_token(ps, TOK_GLOBAL);
	return make_sym_con(ps, fn_name.str_val);
}

/* [%r =] syscall <i64 number | name> args (book 29.10). The number must
 * be a compile-time constant validated against the target (C085); a name
 * is resolved per target. Arguments are typed (`, i64 %a`) or untyped
 * (`%a`, taken as a 64-bit value); at most 6. */
static int
is_type_start(TokenKind k)
{
	return k == TOK_INTTY || k == TOK_INTKW || k == TOK_PTR || k == TOK_CHAR;
}

static void
parse_syscall(Parser *ps, Ref dest)
{
	int64_t numval;
	Ref num;
	int nargs = 0;
	/* arm32 has no syscall table of names (its programs are the GBA's, and
	 * the gate's qemu-arm fixtures that use numbers): a call the target does
	 * not know is not an instruction (svc #0 would be the GBA BIOS's
	 * SoftReset) but the constant -ENOSYS, so portable library code compiles
	 * and its freestanding paths decide */
	int arm32 = strcmp(T.name, "arm32") == 0;
	int nosys = 0;

	if (peek_token(ps).kind == TOK_IDENT) {
		Token name = get_token(ps);
		numval = syscall_by_name(T.name, name.str_val);
		if (numval < 0 && arm32)
			nosys = 1;
		else if (numval < 0)
			codeerr(CUnknownSyscall,
				"unknown syscall '%s' for target %s",
				name.str_val, T.name);
		num = make_int_con(ps, numval);
	} else {
		SigilType *num_ty = parse_sigil_type(ps);
		if (num_ty->qbe_cls != Kl)
			parse_err(ps, "syscall number must be i64");
		num = parse_operand(ps, num_ty);
		if (rtype(num) != RCon || ps->cur_fn->con[num.val].type != CBits)
			parse_err(ps, "syscall number must be a constant");
		numval = ps->cur_fn->con[num.val].bits.i;
		/* C085 — unknown syscall number for the target (book 29.14) */
		if (!syscall_known(T.name, numval) && arm32)
			nosys = 1;
		else if (!syscall_known(T.name, numval))
			codeerr(CUnknownSyscall,
				"unknown syscall number %"PRId64" for target %s",
				numval, T.name);
	}
	if (!nosys)
		emit_instruction(ps, Osysarg, Kl, R, num, R);
	for (;;) {
		TokenKind k = peek_token(ps).kind;
		SigilType *arg_ty = ps->unit->types.i64;
		if (k == TOK_COMMA) {
			get_token(ps);
			k = peek_token(ps).kind;
		} else if (k != TOK_TEMP && k != TOK_INT && k != TOK_GLOBAL && !is_type_start(k))
			break;
		if (is_type_start(k)) {
			/* a typed operand (`ptr(void) %p`), the first one included */
			arg_ty = parse_sigil_type(ps);
			if (arg_ty->qbe_cls != Kl && arg_ty->qbe_cls != PCLS)
				parse_err(ps, "syscall arguments must be 64-bit integers or pointers");
		}
		if (nosys) {
			(void)parse_operand(ps, arg_ty);
		} else {
			emit_instruction(ps, Osysarg, arg_ty->qbe_cls, R, parse_operand(ps, arg_ty), R);
			if (sigil_type_is_address(arg_ty))
				curi[-1].sigil_arg_ty[0] = arg_ty;
		}
		if (++nargs > 6)
			parse_err(ps, "too many syscall arguments (max 6)");
	}
	if (nosys) {
		if (!req(dest, R))
			emit_instruction(ps, Ocopy, Kl, dest, make_int_con(ps, -38), R);
		return;
	}
	/* arg[1] stays empty here (like Ocall): each target's ABI pass
	 * installs the CALL ref that encodes the syscall's register usage */
	emit_instruction(ps, Osyscall, Kl, dest, R, R);
}

/* `(args)` of a call: typed operands, optionally led by the closure
 * environment `env ptr(void) %e` (book 29.9), which travels in the
 * target's env register (rax on amd64, x9 on arm64, t5 on rv64). */
static void
parse_call_args(Parser *ps)
{
	int first = 1;

	expect_token(ps, TOK_LPAREN);
	int dots = 0;
	while (peek_token(ps).kind != TOK_RPAREN) {
		if (peek_token(ps).kind == TOK_ELLIPSIS) {
			/* `...`: the arguments after it are variadic (amd64
			 * counts the vector registers in al, rv64 passes floats
			 * in integer registers) */
			get_token(ps);
			if (dots++)
				parse_err(ps, "only one '...' allowed in a call");
			emit_instruction(ps, Oargv, Kw, R, R, R);
		} else if (peek_token(ps).kind == TOK_ENV) {
			get_token(ps);
			if (!first)
				parse_err(ps, "env must be the first call argument");
			SigilType *ety = parse_sigil_type(ps);
			if (sigil_unalias(ety)->kind != STY_PTR)
				parse_err(ps, "env argument must be a pointer");
			emit_instruction(ps, Oarge, PCLS, R, parse_operand(ps, ety), R);
			curi[-1].sigil_arg_ty[0] = ety;
		} else {
			SigilType *arg_ty = parse_sigil_type(ps);
			Ref arg_val = parse_operand(ps, arg_ty);
			if (sigil_is_mem(arg_ty)) {
				emit_instruction(ps, Oargc, PCLS, R, TYPE(sigil_qbe_ty(arg_ty)), arg_val);
				curi[-1].sigil_arg_ty[1] = arg_ty;
			} else {
				emit_instruction(ps, Oarg, arg_ty->qbe_cls, R, arg_val, R);
				if (sigil_type_is_address(arg_ty))
					curi[-1].sigil_arg_ty[0] = arg_ty;
			}
		}
		first = 0;
		if (peek_token(ps).kind == TOK_COMMA)
			get_token(ps);
	}
	expect_token(ps, TOK_RPAREN);
}

#include "parse_vec.inc"

/* Parse Instruction / Block / Function Body
 *
 * A sigIL body line is either a statement without a destination (a
 * terminator, a store, a void call, a chk, ...) or `%dest = <op> ...`.
 * parse_sigil_instruction picks the form by its first token and runs the
 * matching handler from a table; each handler reads the rest of its form
 * and emits the instructions. The per-op data (binary ops, comparisons)
 * lives in tables too, so one builder serves every op of its group. */

/* ---- forms without a destination ---- */

static void
ps_stmt_label(Parser *ps)
{
	/* Block Label */
	Token t = peek_token(ps);
	get_token(ps);
	expect_token(ps, TOK_COLON);
	block_label_defined(ps, t.str_val); /* S077 */
	Blk *b = get_or_create_blk(ps, t.str_val);
	if (!ps->cur_fn->start)
		ps->cur_fn->start = b;
	if (ps->fb->cur && ps->fb->cur != b) {
		if (ps->fb->cur->jmp.type == Jxxx) {
			close_current_blk(ps);
			ps->fb->cur->jmp.type = Jjmp;
			ps->fb->cur->s1 = b;
		}
		*ps->fb->link = b;
	}
	ps->fb->cur = b;
}

static void
ps_stmt_ret(Parser *ps)
{
	get_token(ps);
	if (peek_token(ps).kind == TOK_VOID) {
		get_token(ps);
		/* S078: `ret void` is only legal in a void function */
		if (!ps->fb->decl_ret || ps->fb->decl_ret->kind != STY_VOID)
			verr(SRetMismatch,
				"ret void in a function whose return type is not void");
		ps->fb->cur->jmp.type = Jret0;
	} else {
		SigilType *ret_ty = parse_sigil_type(ps);
		/* S078: the return value type must match the declaration */
		if (ps->fb->decl_ret && !ret_type_matches(ps->fb->decl_ret, ret_ty))
			verr(SRetMismatch,
				"ret %s does not match the function's declared "
				"return type %s",
				type_name(ret_ty), type_name(ps->fb->decl_ret));
		Ref val = parse_operand(ps, ret_ty);
		if (sigil_is_mem(ret_ty)) {
			/* aggregates and wide integers return through QBE's
			 * aggregate ABI, which copies the bytes out */
			ps->fb->cur->jmp.type = Jretc;
			ps->fb->cur->jmp.arg = val;
			ps->cur_fn->retty = sigil_qbe_ty(ret_ty);
		} else {
			switch (ret_ty->qbe_cls) {
			case Kw: ps->fb->cur->jmp.type = Jretw; break;
			case Kl: ps->fb->cur->jmp.type = Jretl; break;
			case Ks: ps->fb->cur->jmp.type = Jrets; break;
			case Kd: ps->fb->cur->jmp.type = Jretd; break;
			default: ps->fb->cur->jmp.type = Jret0; break;
			}
			ps->fb->cur->jmp.arg = val;
		}
	}
	close_current_blk(ps);
}

static void
ps_stmt_jmp(Parser *ps)
{
	get_token(ps);
	Token target = expect_token(ps, TOK_GLOBAL);
	ps->fb->cur->jmp.type = Jjmp;
	ps->fb->cur->s1 = get_or_create_blk(ps, target.str_val);
	close_current_blk(ps);
}

static void
ps_stmt_jnz(Parser *ps)
{
	get_token(ps);
	Ref cond = parse_operand(ps, ps->unit->types.i1);
	expect_token(ps, TOK_COMMA);
	Token t1 = expect_token(ps, TOK_GLOBAL);
	expect_token(ps, TOK_COMMA);
	Token t2 = expect_token(ps, TOK_GLOBAL);
	ps->fb->cur->jmp.type = Jjnz;
	ps->fb->cur->jmp.arg = cond;
	ps->fb->cur->s1 = get_or_create_blk(ps, t1.str_val);
	ps->fb->cur->s2 = get_or_create_blk(ps, t2.str_val);
	close_current_blk(ps);
}

static void
ps_stmt_switch(Parser *ps)
{
	/* switch %idx, @default, @t0, @t1, ...: a jump table. idx is an
	 * i64 taken as unsigned: below the number of targets it picks
	 * the target at that position, otherwise @default. Every edge
	 * goes through a block of its own, so no edge ever carries phi
	 * arguments or register moves for another edge. */
	Token tt[4096];
	Blk *tramp;
	uint n = 0, k;

	get_token(ps);
	Ref idx = parse_operand(ps, ps->unit->types.i64);
	expect_token(ps, TOK_COMMA);
	tt[n++] = expect_token(ps, TOK_GLOBAL); /* the default */
	while (peek_token(ps).kind == TOK_COMMA) {
		get_token(ps);
		if (n == sizeof tt / sizeof tt[0])
			verr(SNoTerminator, "switch has too many targets");
		tt[n++] = expect_token(ps, TOK_GLOBAL);
	}
	ps->fb->cur->jmp.type = Jswitch;
	ps->fb->cur->jmp.arg = idx;
	ps->fb->cur->sw = alloc((n - 1 ? n - 1 : 1) * sizeof(Blk *));
	ps->fb->cur->nsw = n - 1;
	close_current_blk(ps);
	for (k = 0; k < n; k++) {
		tramp = newblk();
		tramp->id = ps->fb->n++;
		tramp->name = strf(PFn, "__sw_%d", tramp->id);
		tramp->jmp.type = Jjmp;
		tramp->s1 = get_or_create_blk(ps, tt[k].str_val);
		if (k == 0)
			ps->fb->cur->s1 = tramp;
		else
			ps->fb->cur->sw[k - 1] = tramp;
		*ps->fb->link = tramp;
		ps->fb->link = &tramp->link;
	}
}

static void
ps_stmt_hlt(Parser *ps)
{
	get_token(ps);
	ps->fb->cur->jmp.type = Jhlt;
	close_current_blk(ps);
}

static void
ps_stmt_trap(Parser *ps)
{
	/* deliberate fault (book 29.10): the block ends in the target's
	 * trap instruction; anything after it is unreachable */
	Blk *dead;
	get_token(ps);
	ps->fb->cur->jmp.type = Jhlt;
	close_current_blk(ps);
	dead = newblk();
	dead->id = ps->fb->n++;
	dead->name = strf(PFn, "__after_trap_%d", dead->id);
	*ps->fb->link = dead;
	ps->fb->cur = dead;
}

static void
ps_stmt_barrier(Parser *ps)
{
	/* barrier memory (book 29.10): a full fence */
	get_token(ps);
	if (peek_token(ps).kind == TOK_IDENT
	&& strcmp(peek_token(ps).str_val, "memory") == 0)
		get_token(ps);
	emit_instruction(ps, Ocall, Kw, R, make_sym_con(ps, "__sigil_fence"), R);
	ps->cur_fn->leaf = 0;
	sigil_fence_used = 1;
}

/* prefetch ptr(T) %p: the bytes at %p will be read soon. A hint, so the targets
 * that do not select it leave it out */
static void
ps_stmt_prefetch(Parser *ps)
{
	SigilType *ty;
	Ref a;

	get_token(ps);
	ty = parse_sigil_type(ps);
	if (ty->kind != STY_PTR)
		parse_err(ps, "prefetch needs a pointer, got %s", type_name(ty));
	a = parse_operand(ps, ty);
	if (strncmp(T.name, "arm64", 5) == 0 || strncmp(T.name, "amd64", 5) == 0)
		emit_instruction(ps, Oprefetch, Kw, R, a, R);
}

static void
ps_stmt_syscall(Parser *ps)
{
	/* a syscall whose result is not needed */
	get_token(ps);
	parse_syscall(ps, new_anon_temp(ps, "sys", Kl));
}

static void
ps_stmt_store(Parser *ps)
{
	get_token(ps);
	ps->cur_anyalias = parse_any(ps);
	int vol = parse_volatile(ps);
	SigilType *elem_ty = parse_sigil_type(ps);
	Ref val = parse_operand(ps, elem_ty);
	expect_token(ps, TOK_COMMA);
	SigilType *ptr_ty = parse_sigil_type(ps);
	Ref ptr = parse_operand(ps, ptr_ty);
	/* S074: exact pointee type, not merely equal storage size. */
	check_ldst_pointee(elem_ty, ptr_ty, "store");

	if (vol && (sigil_is_wide(elem_ty) || sigil_is_agg(elem_ty)
	    || sigil_is_vec(elem_ty) || sigil_is_mask(elem_ty)))
		parse_err(ps, "volatile store of a %s value is not supported",
			type_name(elem_ty));
	if (sigil_is_vec(elem_ty) || sigil_is_mask(elem_ty)) {
		vec_store(ps, elem_ty, val, ptr);
		return;
	}
	if (sigil_is_wide(elem_ty)) {
		WCALL("__sigil_w_copy", ptr, val, KI(wide_nl(elem_ty)));
		return;
	}
	int op = Ostorew;
	uint bits;
	int sign;
	if (vol && sigil_int_info(elem_ty, &bits, &sign)
	&& (packed_size(elem_ty) || (bits != 8 && bits != 16
	    && bits != 32 && bits != 64)))
		parse_err(ps, "volatile store needs a 8/16/32/64-bit integer, got %s",
			type_name(elem_ty));
	if (sigil_int_info(elem_ty, &bits, &sign) && packed_size(elem_ty)) {
		store_packed(ps, val, ptr, elem_ty);
		return;
	}
	if (sigil_int_info(elem_ty, &bits, &sign))
		op = bits <= 8 ? Ostoreb : bits <= 16 ? Ostoreh
			: bits <= 32 ? Ostorew : Ostorel;
	else switch (sigil_unalias(elem_ty)->kind) {
	case STY_PTR: op = SIGIL_PTRSZ == 4 ? Ostorew : Ostorel; break;
	case STY_F32: op = Ostores; break;
	case STY_F64: op = Ostored; break;
	default:
		parse_err(ps, "store of a %s value is not supported", type_name(elem_ty));
		break;
	}
	if (vol)
		op += Ovstoreb - Ostoreb;
	emit_instruction(ps, op, Kw, R, val, ptr);
	/* promote() may turn this store into an SSA copy whose result is
	 * the stack slot's stored value. Preserve that value type. */
	curi[-1].sigil_ty = elem_ty;
	curi[-1].sigil_arg_ty[1] = ptr_ty;
	if (sigil_type_is_address(elem_ty))
		curi[-1].sigil_arg_ty[0] = elem_ty;
}

static void
ps_stmt_vastart(Parser *ps)
{
	/* `vastart ptr(T) %ap`: the va_list at %ap reads this variadic
	 * function's unnamed arguments (24 bytes on amd64, 32 on arm64,
	 * 8 on rv64) */
	get_token(ps);
	if (!ps->cur_fn->vararg)
		parse_err(ps, "vastart in a function that is not variadic");
	SigilType *ap_ty = parse_sigil_type(ps);
	if (sigil_unalias(ap_ty)->kind != STY_PTR)
		parse_err(ps, "vastart needs a pointer to a va_list");
	emit_instruction(ps, Ovastart, Kw, R, parse_operand(ps, ap_ty), R);
}

static void
ps_stmt_call(Parser *ps)
{
	/* void call: direct `call void @fn(...)` or indirect
	 * `call void ptr(func) %fp(...)` (book 28.4.9) */
	get_token(ps);
	expect_token(ps, TOK_VOID);
	Ref callee = parse_callee(ps);
	parse_call_args(ps);
	emit_instruction(ps, Ocall, Kw, R, callee, R);
	if (rtype(callee) == RTmp)
		curi[-1].sigil_arg_ty[0] = sigil_type_ptr(NULL);
	/* void calls still make the function non-leaf (alignment; see
	 * the comment at the dest-call case below). */
	ps->cur_fn->leaf = 0;
}

/* chk union @U ptr(@U) %p, i64 %tag: load the u64 discriminant at byte 0
 * and compare it with %tag. Returns the condition that panics; *ptr_out
 * gets %p. The annotation is mandatory so the check knows the layout. */
static Ref
ps_chk_union(Parser *ps, SigilType *ptr_ann, Ref *ptr_out)
{
	SigilType *ut = ptr_ann;
	Ref exp, stored, cond;

	if (!ut)
		parse_err(ps, "chk union requires a ptr(T) annotation naming a union type");
	if (ut->kind == STY_PTR)
		ut = ut->u.ptr_elem;
	while (ut && ut->kind == STY_ALIAS)
		ut = ut->u.alias.target;
	if (!ut || ut->kind != STY_UNION)
		parse_err(ps, "chk union requires a pointer to a union type");
	*ptr_out = parse_operand(ps, ptr_ann);
	expect_token(ps, TOK_COMMA);
	SigilType *tag_ty = parse_sigil_type(ps);
	if (tag_ty->qbe_cls != Kl)
		parse_err(ps, "chk union tag must be an i64/u64 value");
	exp = parse_operand(ps, tag_ty);
	stored = new_anon_temp(ps, "chk", Kl);
	emit_instruction(ps, Oload, Kl, stored, *ptr_out, R);
	cond = new_anon_temp(ps, "chk", Kw);
	emit_instruction(ps, Ocnel, Kw, cond, stored, exp);
	return cond;
}

/* chk range <ty> %v, i64 %lo, i64 %hi: the runtime half of checked `as`
 * (book 7.3, R013). Returns the condition that panics: %v outside
 * [%lo, %hi], with comparisons following the signedness of <ty>. *ptr_out
 * gets %v (the shared S075 check reads it, though range is exempt). */
static Ref
ps_chk_range(Parser *ps, Ref *ptr_out)
{
	SigilType *vty = parse_sigil_type(ps);
	Ref v, lo, hi, under, over, cond;
	int64_t c;
	int sgn;

	if (vty->qbe_cls != Kw && vty->qbe_cls != Kl)
		parse_err(ps, "chk range requires an integer value with a register class");
	v = parse_operand(ps, vty);
	*ptr_out = v;
	expect_token(ps, TOK_COMMA);
	SigilType *bty = parse_sigil_type(ps);
	if (bty->qbe_cls != Kl)
		parse_err(ps, "chk range bounds must be i64");
	lo = parse_operand(ps, bty);
	expect_token(ps, TOK_COMMA);
	bty = parse_sigil_type(ps);
	if (bty->qbe_cls != Kl)
		parse_err(ps, "chk range bounds must be i64");
	hi = parse_operand(ps, bty);
	{
		uint bits;
		if (!sigil_int_info(vty, &bits, &sgn))
			sgn = 0;
	}
	under = new_anon_temp(ps, "chk", Kw);
	over = new_anon_temp(ps, "chk", Kw);
	if (vty->qbe_cls == Kl) {
		/* no value of the type is past its own first or last */
		if (is_int_const(ps, lo, &c) && c == (sgn ? INT64_MIN : 0))
			emit_instruction(ps, Ocopy, Kw, under, make_int_con(ps, 0), R);
		else
			emit_instruction(ps, sgn ? Ocsltl : Ocultl, Kw, under, v, lo);
		if (is_int_const(ps, hi, &c) && c == (sgn ? INT64_MAX : -1))
			emit_instruction(ps, Ocopy, Kw, over, make_int_con(ps, 0), R);
		else
			emit_instruction(ps, sgn ? Ocsgtl : Ocugtl, Kw, over, v, hi);
	} else {
		/* a w-class value only holds [vmin, vmax] of its own type,
		 * but the bounds are i64: comparing against a bound that
		 * does not fit (u32's 4294967295 is -1 as a word) would
		 * truncate it. Decide such sides at compile time. */
		uint wb = 32;
		int ws = sgn;
		int64_t vmin, vmax;
		if (sigil_int_info(vty, &wb, &ws) && wb > 32)
			wb = 32;
		vmin = sgn ? -((int64_t)1 << (wb - 1)) : 0;
		vmax = sgn ? ((int64_t)1 << (wb - 1)) - 1 : ((int64_t)1 << wb) - 1;
		if (rtype(lo) == RCon && ps->cur_fn->con[lo.val].type == CBits) {
			int64_t L = ps->cur_fn->con[lo.val].bits.i;
			if (L <= vmin)
				emit_instruction(ps, Ocopy, Kw, under, make_int_con(ps, 0), R);
			else if (L > vmax)
				emit_instruction(ps, Ocopy, Kw, under, make_int_con(ps, 1), R);
			else
				emit_instruction(ps, sgn ? Ocsltw : Ocultw, Kw, under, v, make_int_con(ps, L));
		} else
			emit_instruction(ps, sgn ? Ocsltw : Ocultw, Kw, under, v, lo);
		if (rtype(hi) == RCon && ps->cur_fn->con[hi.val].type == CBits) {
			int64_t H = ps->cur_fn->con[hi.val].bits.i;
			if (H >= vmax)
				emit_instruction(ps, Ocopy, Kw, over, make_int_con(ps, 0), R);
			else if (H < vmin)
				emit_instruction(ps, Ocopy, Kw, over, make_int_con(ps, 1), R);
			else
				emit_instruction(ps, sgn ? Ocsgtw : Ocugtw, Kw, over, v, make_int_con(ps, H));
		} else
			emit_instruction(ps, sgn ? Ocsgtw : Ocugtw, Kw, over, v, hi);
	}
	cond = new_anon_temp(ps, "chk", Kw);
	emit_instruction(ps, Oor, Kw, cond, under, over);
	return cond;
}

static void
ps_stmt_chk(Parser *ps)
{
	get_token(ps);
	Token chk_kind = get_token(ps);
	Ref ptr, cond;
	const char *panic_sym;
	int64_t align_val = 0;
	int has_bounds_len = 0;
	Ref bounds_len = R;
	/* book 28.4.10: chk operands are typed pointers `ptr(T) %ptr`.
	 * Accept the type annotation when present; bare operands remain
	 * accepted for backward compatibility. With an annotation, the
	 * bounds form also takes `i64 %len` and does a real check. */
	SigilType *ptr_ann = NULL;
	if (peek_token(ps).kind == TOK_PTR)
		ptr_ann = parse_sigil_type(ps);
	if (chk_kind.kind == TOK_NULL) {
		ptr = parse_operand(ps, ptr_ann ? ptr_ann : sigil_type_int(&ps->unit->types, 8 * SIGIL_PTRSZ, 1));
		panic_sym = "__panic_null";
	} else if (chk_kind.kind == TOK_BOUNDS) {
		ptr = parse_operand(ps, ptr_ann ? ptr_ann : sigil_type_int(&ps->unit->types, 8 * SIGIL_PTRSZ, 1));
		expect_token(ps, TOK_COMMA);
		/* book grammar: `chk bounds ptr(T) %ptr, i64 %len` — a
		 * length operand enables a real bounds check (panic if
		 * %ptr is null or %ptr + %len wraps past the end of the
		 * address space). The legacy bare form `chk bounds %p,
		 * <elem-type>` (element type only, no annotation) keeps
		 * degrading to a null check: a null pointer is out of
		 * bounds everywhere. */
		SigilType *arg_ty = parse_sigil_type(ps);
		if (ptr_ann) {
			switch (peek_token(ps).kind) {
			case TOK_TEMP: case TOK_INT: case TOK_GLOBAL:
			case TOK_NULL: case TOK_TRUE: case TOK_FALSE:
			case TOK_FLOAT: case TOK_CHRLIT:
				bounds_len = parse_operand(ps, arg_ty);
				has_bounds_len = 1;
				break;
			default:
				break;
			}
		}
		panic_sym = "__panic_bounds";
	} else if (chk_kind.kind == TOK_ALIGN) {
		/* chk align ptr, i64 %align: panic when ptr % align != 0.
		 * Requires a constant power-of-two alignment so the check
		 * lowers to `ptr & (align-1)` (book 28, 29.3.2). */
		ptr = parse_operand(ps, ptr_ann ? ptr_ann : sigil_type_int(&ps->unit->types, 8 * SIGIL_PTRSZ, 1));
		expect_token(ps, TOK_COMMA);
		SigilType *al_ty = parse_sigil_type(ps);
		if (al_ty->qbe_cls != Kl)
			parse_err(ps, "chk align requires an i64 alignment");
		Ref align = parse_operand(ps, al_ty);
		if (rtype(align) != RCon || ps->cur_fn->con[align.val].type != CBits) {
			parse_err(ps, "chk align requires a constant alignment");
			return;
		}
		align_val = ps->cur_fn->con[align.val].bits.i;
		if (align_val < 1 || (align_val & (align_val - 1)) != 0) {
			parse_err(ps, "chk align requires a power-of-two alignment");
			return;
		}
		panic_sym = "__panic_align";
	} else if (chk_kind.kind == TOK_UNION) {
		/* the discriminant compare is emitted here, in the dispatch */
		cond = ps_chk_union(ps, ptr_ann, &ptr);
		panic_sym = "__panic_union";
	} else if (chk_kind.kind == TOK_RANGE) {
		cond = ps_chk_range(ps, &ptr);
		panic_sym = "__panic_range";
	} else {
		parse_err(ps, "expected 'null', 'bounds', 'align', 'union', or 'range' after 'chk'");
		return;
	}
	/* S075: the chk operand must be a pointer.  If the frontend
	 * recorded the operand temp's SigilType and it is provably a
	 * non-pointer scalar (sub-8-byte int, char, float, i128), the
	 * check is on a non-pointer (book 28.7).  Constants (null,
	 * addresses) and 8-byte values (pointers are Kl; pointer
	 * arithmetic via add i64 is legal) pass.  chk range is exempt:
	 * its operand is deliberately a scalar (book 7.3 R013). */
	if (chk_kind.kind != TOK_RANGE && rtype(ptr) == RTmp) {
		SigilType *pty = lookup_temp_ty(ps, ps->cur_fn->tmp[ptr.val].name);
		if (pty && is_definitely_non_ptr(pty))
			verr(SChkNonPtr,
				"chk on a non-pointer (%%%s has type %s)",
				ps->cur_fn->tmp[ptr.val].name, type_name(pty));
	}
	if (!ps->fb->cur)
		parse_err(ps, "chk outside of a block");

	/* the panicking condition for null/bounds/align is computed here;
	 * union and range computed theirs above */
	if (chk_kind.kind == TOK_ALIGN) {
		/* misaligned when ptr & (align-1) != 0 */
		Ref mis = new_anon_temp(ps, "chk", PCLS);
		cond = new_anon_temp(ps, "chk", Kw);
		emit_instruction(ps, Oand, PCLS, mis, ptr, make_int_con(ps, align_val - 1));
		emit_instruction(ps, PCLS == Kl ? Ocnel : Ocnew, Kw, cond, mis, make_int_con(ps, 0));
	} else if (has_bounds_len) {
		/* book 28.4.10 fat-pointer check: panic if %ptr is null OR
		 * %ptr + %len wraps past the end of the address space. */
		Ref end = new_anon_temp(ps, "chk", PCLS);
		Ref nul = new_anon_temp(ps, "chk", Kw);
		Ref wrap = new_anon_temp(ps, "chk", Kw);
		emit_instruction(ps, Oadd, PCLS, end, ptr, bounds_len);
		emit_instruction(ps, PCLS == Kl ? Oceql : Oceqw, Kw, nul, ptr, make_int_con(ps, 0));
		emit_instruction(ps, PCLS == Kl ? Ocultl : Ocultw, Kw, wrap, end, ptr);
		cond = new_anon_temp(ps, "chk", Kw);
		emit_instruction(ps, Oor, Kw, cond, nul, wrap);
	} else if (chk_kind.kind == TOK_NULL || chk_kind.kind == TOK_BOUNDS) {
		cond = new_anon_temp(ps, "chk", Kw);
		emit_instruction(ps, PCLS == Kl ? Oceql : Oceqw, Kw, cond, ptr, make_int_con(ps, 0));
	}
	close_current_blk(ps);

	/* Split the block (book 29.3.2): the original block branches to
	 * a synthesized panic block that calls the runtime panic routine
	 * (which exits, never returning), otherwise falls through to a
	 * fresh continuation block. */
	Blk *src = ps->fb->cur;
	Blk *panic = newblk();
	Blk *cont = newblk();
	panic->id = ps->fb->n++;
	cont->id = ps->fb->n++;
	panic->name = strf(PFn, "__chk_panic_%d", panic->id);
	cont->name = strf(PFn, "__chk_cont_%d", cont->id);

	/* panic block: call the runtime routine, then trap (the
	 * routine exits, so the trap is unreachable) */
	ps->fb->cur = panic;
	emit_instruction(ps, Ocall, Kw, R, make_sym_con(ps, (char *)panic_sym), R);
	ps->cur_fn->leaf = 0;
	panic->jmp.type = Jhlt;
	idup(panic, insb, curi - insb);
	curi = insb;

	src->jmp.type = Jjnz;
	src->jmp.arg = cond;
	src->s1 = panic;
	src->s2 = cont;

	*ps->fb->link = panic;
	panic->link = cont;
	ps->fb->link = &cont->link;
	register_split(ps, src, cont);
	ps->fb->cur = cont;
}

/* ---- %dest = <op> forms ---- */

/* Binary ops share one builder. A narrow integer is first viewed as
 * signed or unsigned where the op needs it (view_a1 before view_a0, the
 * order the views are emitted in; -1 means the operand is not viewed). */
typedef struct {
	int tok;
	int qop;
	int view_a0;
	int view_a1;
} BinOp;

static const BinOp binops[] = {
	{TOK_ADD,   Oadd,   -1, -1},
	{TOK_SUB,   Osub,   -1, -1},
	{TOK_MUL,   Omul,   -1, -1},
	{TOK_UMULH, Oumulh, -1, -1},
	{TOK_SMULH, Osmulh, -1, -1},
	{TOK_DIV,   Odiv,    1,  1},
	{TOK_UDIV,  Oudiv,   0,  0},
	{TOK_REM,   Orem,    1,  1},
	{TOK_UREM,  Ourem,   0,  0},
	{TOK_AND,   Oand,   -1, -1},
	{TOK_OR,    Oor,    -1, -1},
	{TOK_XOR,   Oxor,   -1, -1},
	{TOK_SHL,   Oshl,   -1, -1},
	{TOK_SHR,   Oshr,    0, -1},
	{TOK_SAR,   Osar,    1, -1},
};

static const BinOp *
binop_info(int tok)
{
	size_t i;
	for (i = 0; i < sizeof binops / sizeof binops[0]; i++)
		if (binops[i].tok == tok)
			return &binops[i];
	return NULL;
}

/* limb band binary op: helper calls (sigil_wide.c) */
static void
ps_wide_binop(Parser *ps, Token dest_tok, Token op_tok, SigilType *ty, Ref a0, Ref a1)
{
	Ref d = wide_def(ps, dest_tok.str_val, ty);
	Ref nl = KI(wide_nl(ty)), top = KI(wide_top(ty));
	Ref sg = KI(wide_sign(ty)), x, y, other, scr;
	int un = op_tok.kind == TOK_UDIV || op_tok.kind == TOK_UREM;
	switch (op_tok.kind) {
	case TOK_ADD: WCALL("__sigil_w_add", d, a0, a1, nl, top, sg); break;
	case TOK_SUB: WCALL("__sigil_w_sub", d, a0, a1, nl, top, sg); break;
	case TOK_MUL:
		/* truncated Karatsuba from 64 limbs (4096 bits);
		 * its scratch is 24nl+128 digits (sigil_wide.c) */
		if (wide_nl(ty) >= 64) {
			scr = wide_slot_bytes(ps, (24 * wide_nl(ty) + 128) * 4, 8);
			WCALL("__sigil_w_mul_big", d, a0, a1, nl, top, sg, scr);
		} else
			WCALL("__sigil_w_mul", d, a0, a1, nl, top, sg);
		break;
	case TOK_AND: WCALL("__sigil_w_bit", d, a0, a1, nl, top, sg, KI(0)); break;
	case TOK_OR:  WCALL("__sigil_w_bit", d, a0, a1, nl, top, sg, KI(1)); break;
	case TOK_XOR: WCALL("__sigil_w_bit", d, a0, a1, nl, top, sg, KI(2)); break;
	case TOK_SHL: WCALL("__sigil_w_shl", d, a0, a1, nl, top, sg); break;
	case TOK_SHR:
		x = wide_view(ps, a0, ty, 0);
		WCALL("__sigil_w_shr", d, x, a1, nl, top, sg, KI(0));
		break;
	case TOK_SAR:
		x = wide_view(ps, a0, ty, 1);
		WCALL("__sigil_w_shr", d, x, a1, nl, top, sg, KI(1));
		break;
	default: /* div, udiv, rem, urem (and umulh/smulh, which share this path) */
		x = wide_view(ps, a0, ty, !un);
		y = wide_view(ps, a1, ty, !un);
		other = wide_slot(ps, ty);
		Ref q = (op_tok.kind == TOK_DIV || op_tok.kind == TOK_UDIV) ? d : other;
		Ref r = req(q, d) ? other : d;
		/* udivrem's scratch: 2*nl+1 limbs; sdivrem's adds
		 * the two magnitudes in front (sigil_wide.c) */
		if (un) {
			scr = wide_slot_bytes(ps, 2 * wide_nl(ty) * 8 + 8, 8);
			WCALL("__sigil_w_udivrem", q, r, x, y, nl, scr);
		} else {
			scr = wide_slot_bytes(ps, 4 * wide_nl(ty) * 8 + 8, 8);
			WCALL("__sigil_w_sdivrem", q, r, x, y, nl, top, scr);
		}
		wide_canon(ps, d, ty);
		break;
	}
}

static void
ps_asgn_binop(Parser *ps, Token dest_tok, Token op_tok)
{
	const BinOp *bo = binop_info(op_tok.kind);
	int contract = op_tok.kind == TOK_MUL && parse_word(ps, "contract");
	int nsw = (op_tok.kind == TOK_ADD || op_tok.kind == TOK_SUB
		|| op_tok.kind == TOK_MUL) && parse_word(ps, "nsw");
	SigilType *ty = parse_sigil_type(ps);
	if (contract && ty->qbe_cls != Ks && ty->qbe_cls != Kd)
		parse_err(ps, "mul contract needs f32 or f64");
	if (nsw && strcmp(type_name(ty), "i32") != 0)
		parse_err(ps, "nsw needs i32");
	Ref a0 = parse_operand(ps, ty);
	expect_token(ps, TOK_COMMA);
	Ref a1 = parse_operand(ps, ty);
	if (sigil_is_wide(ty)) {
		ps_wide_binop(ps, dest_tok, op_tok, ty, a0, a1);
		return;
	}
	Ref dest = get_temp_ref(ps, dest_tok.str_val, ty->qbe_cls);
	record_temp_ty(ps, dest_tok.str_val, ty);

	uint bits;
	int sign, cb;
	if (narrow_int(ty, &bits, &sign, &cb)) {
		/* the views read the N bits as the op needs them: udiv/urem/shr
		 * unsigned, div/rem/sar signed (the shift amount is a plain count) */
		if (bo->view_a1 >= 0)
			a1 = int_view(ps, a1, ty, bo->view_a1);
		if (bo->view_a0 >= 0)
			a0 = int_view(ps, a0, ty, bo->view_a0);
		/* and/or/xor of canonical values stay canonical */
		if (bo->qop != Oand && bo->qop != Oor && bo->qop != Oxor) {
			Ref raw = new_anon_temp(ps, "raw", ty->qbe_cls);
			emit_instruction(ps, bo->qop, ty->qbe_cls, raw, a0, a1);
			emit_canon(ps, dest, raw, ty);
			return;
		}
	}
	emit_instruction(ps, bo->qop, ty->qbe_cls, dest, a0, a1);
	if (contract)
		curi[-1].contract = MulContract;
	curi[-1].nsw = nsw;
}

static void
ps_asgn_neg(Parser *ps, Token dest_tok, Token op_tok)
{
	SigilType *ty = parse_sigil_type(ps);
	Ref a = parse_operand(ps, ty);
	(void)op_tok;
	if (sigil_is_wide(ty)) {
		Ref d = wide_def(ps, dest_tok.str_val, ty);
		WCALL("__sigil_w_neg", d, a, KI(wide_nl(ty)), KI(wide_top(ty)),
			KI(wide_sign(ty)));
		return;
	}
	Ref dest = get_temp_ref(ps, dest_tok.str_val, ty->qbe_cls);
	record_temp_ty(ps, dest_tok.str_val, ty);
	if (ty->qbe_cls == Ks || ty->qbe_cls == Kd)
		emit_instruction(ps, Oneg, ty->qbe_cls, dest, a, R);
	else {
		Ref raw = new_anon_temp(ps, "raw", ty->qbe_cls);
		emit_instruction(ps, Osub, ty->qbe_cls, raw, make_int_con(ps, 0), a);
		emit_canon(ps, dest, raw, ty);
	}
}

static void
ps_asgn_not(Parser *ps, Token dest_tok, Token op_tok)
{
	SigilType *ty = parse_sigil_type(ps);
	Ref a = parse_operand(ps, ty);
	(void)op_tok;
	if (sigil_is_wide(ty)) {
		Ref d = wide_def(ps, dest_tok.str_val, ty);
		WCALL("__sigil_w_bit", d, a, a, KI(wide_nl(ty)), KI(wide_top(ty)),
			KI(wide_sign(ty)), KI(3));
		return;
	}
	Ref dest = get_temp_ref(ps, dest_tok.str_val, ty->qbe_cls);
	record_temp_ty(ps, dest_tok.str_val, ty);
	Ref raw = new_anon_temp(ps, "raw", ty->qbe_cls);
	emit_instruction(ps, Oxor, ty->qbe_cls, raw, a, make_int_con(ps, -1));
	emit_canon(ps, dest, raw, ty);
}

/* %r = clz T %x / ctz T %x: leading / trailing zero bits of a 32- or
 * 64-bit integer, its width for 0 */
static void
ps_asgn_clz_ctz(Parser *ps, Token dest_tok, Token op_tok)
{
	SigilType *ty = parse_sigil_type(ps);
	Ref a = parse_operand(ps, ty);
	uint bits;
	int sign, k, w, s;
	Ref dest, x, n;

	if (!sigil_int_info(ty, &bits, &sign) || (bits != 32 && bits != 64))
		parse_err(ps, "%s needs a 32- or 64-bit integer",
			op_tok.kind == TOK_CLZ ? "clz" : "ctz");
	k = bits == 64 ? Kl : Kw;
	w = (int)bits;
	dest = get_temp_ref(ps, dest_tok.str_val, k);
	record_temp_ty(ps, dest_tok.str_val, ty);
	if (strncmp(T.name, "arm64", 5) == 0) {
		emit_instruction(ps, op_tok.kind == TOK_CLZ ? Oclz : Octz, k, dest, a, R);
		return;
	}
	/* elsewhere, branch-free: ctz(x) = w - clz(~x & (x - 1)); clz by
	 * halving: when the top s bits are 0, count s and shift them out;
	 * the last bit still 0 only for x = 0, which counts one more */
	x = a;
	if (op_tok.kind == TOK_CTZ) {
		Ref nx = new_anon_temp(ps, "cz", k), xm = new_anon_temp(ps, "cz", k);
		x = new_anon_temp(ps, "cz", k);
		emit_instruction(ps, Oxor, k, nx, a, make_int_con(ps, -1));
		emit_instruction(ps, Osub, k, xm, a, make_int_con(ps, 1));
		emit_instruction(ps, Oand, k, x, nx, xm);
	}
	n = new_anon_temp(ps, "cz", k);
	emit_instruction(ps, Ocopy, k, n, make_int_con(ps, 0), R);
	for (s = w / 2; s >= 1; s /= 2) {
		Ref hi = new_anon_temp(ps, "cz", k), z = new_anon_temp(ps, "cz", Kw);
		Ref sw = new_anon_temp(ps, "cz", Kw), sk = sw, n2, x2;

		emit_instruction(ps, Oshr, k, hi, x, make_int_con(ps, w - s));
		emit_instruction(ps, k == Kl ? Oceql : Oceqw, Kw, z, hi, make_int_con(ps, 0));
		emit_instruction(ps, Omul, Kw, sw, z, make_int_con(ps, s));
		if (k == Kl) {
			sk = new_anon_temp(ps, "cz", Kl);
			emit_instruction(ps, Oextuw, Kl, sk, sw, R);
		}
		n2 = new_anon_temp(ps, "cz", k);
		emit_instruction(ps, Oadd, k, n2, n, sk);
		x2 = new_anon_temp(ps, "cz", k);
		emit_instruction(ps, Oshl, k, x2, x, sw);
		n = n2;
		x = x2;
	}
	{
		Ref top = new_anon_temp(ps, "cz", k), f = new_anon_temp(ps, "cz", k);
		Ref c = op_tok.kind == TOK_CLZ ? dest : new_anon_temp(ps, "cz", k);

		emit_instruction(ps, Oshr, k, top, x, make_int_con(ps, w - 1));
		emit_instruction(ps, Oxor, k, f, top, make_int_con(ps, 1));
		emit_instruction(ps, Oadd, k, c, n, f);
		if (op_tok.kind == TOK_CTZ)
			emit_instruction(ps, Osub, k, dest, make_int_con(ps, w), c);
	}
}

/* %r = popcnt T %x: set bits of a 32- or 64-bit integer; native on arm64
 * (through v31), SWAR elsewhere */
static void
ps_asgn_popcnt(Parser *ps, Token dest_tok, Token op_tok)
{
	SigilType *ty = parse_sigil_type(ps);
	Ref a = parse_operand(ps, ty);
	uint bits;
	int sign, k;
	Ref dest, x;
	static const int64_t m[3] = {0x5555555555555555, 0x3333333333333333,
		0x0f0f0f0f0f0f0f0f};
	(void)op_tok;

	if (!sigil_int_info(ty, &bits, &sign) || (bits != 32 && bits != 64))
		parse_err(ps, "popcnt needs a 32- or 64-bit integer");
	k = bits == 64 ? Kl : Kw;
	dest = get_temp_ref(ps, dest_tok.str_val, k);
	record_temp_ty(ps, dest_tok.str_val, ty);
	if (strncmp(T.name, "arm64", 5) == 0) {
		emit_instruction(ps, Opopcnt, k, dest, a, R);
		return;
	}
	{
		Ref c1 = make_int_con(ps, k == Kl ? m[0] : (int32_t)m[0]),
			c2 = make_int_con(ps, k == Kl ? m[1] : (int32_t)m[1]),
			c4 = make_int_con(ps, k == Kl ? m[2] : (int32_t)m[2]);
		x = pc_ins(ps, Osub, k, a, pc_ins(ps, Oand, k, pc_ins(ps, Oshr, k, a, make_int_con(ps, 1)), c1));
		x = pc_ins(ps, Oadd, k, pc_ins(ps, Oand, k, x, c2),
			pc_ins(ps, Oand, k, pc_ins(ps, Oshr, k, x, make_int_con(ps, 2)), c2));
		x = pc_ins(ps, Oand, k, pc_ins(ps, Oadd, k, x, pc_ins(ps, Oshr, k, x, make_int_con(ps, 4))), c4);
		x = pc_ins(ps, Omul, k, x, make_int_con(ps, k == Kl ? 0x0101010101010101 : 0x01010101));
		emit_instruction(ps, Oshr, k, dest, x, make_int_con(ps, bits - 8));
	}
}

/* Comparisons: one row per op. cls[] is indexed by the operand class
 * (w, l, s, d). The float rows fall back to Oceqw for the orderings
 * QBE has no float op for (the unsigned ones), as they always did. */
enum { REL_EQ, REL_NE, REL_LT, REL_LE, REL_GT, REL_GE };
enum { CLS_W, CLS_L, CLS_S, CLS_D };

typedef struct {
	int tok;
	int rel;        /* relation, for constant folding */
	int unsig;      /* the unsigned orderings */
	int wview;      /* limb band: view the operands signed (1) or not (0) */
	int nview;      /* narrow integer: signed (1), unsigned (0), none (-1) */
	int wide_cop;   /* limb band: the test on __sigil_w_cmp's -1/0/1 */
	int cls[4];     /* native: w, l, s, d */
} CmpOp;

static const CmpOp cmps[] = {
	{TOK_CEQ,  REL_EQ, 0, 0, -1, Oceql,  {Oceqw, Oceql, Oceqs, Oceqd}},
	{TOK_CNE,  REL_NE, 0, 0, -1, Ocnel,  {Ocnew, Ocnel, Ocnes, Ocned}},
	{TOK_CSLT, REL_LT, 0, 1,  1, Ocsltl, {Ocsltw, Ocsltl, Oclts, Ocltd}},
	{TOK_CSLE, REL_LE, 0, 1,  1, Ocslel, {Ocslew, Ocslel, Ocles, Ocled}},
	{TOK_CSGT, REL_GT, 0, 1,  1, Ocsgtl, {Ocsgtw, Ocsgtl, Ocgts, Ocgtd}},
	{TOK_CSGE, REL_GE, 0, 1,  1, Ocsgel, {Ocsgew, Ocsgel, Ocges, Ocged}},
	{TOK_CULT, REL_LT, 1, 0,  0, Ocsltl, {Ocultw, Ocultl, Oceqw, Oceqw}},
	{TOK_CULE, REL_LE, 1, 0,  0, Ocslel, {Oculew, Oculel, Oceqw, Oceqw}},
	{TOK_CUGT, REL_GT, 1, 0,  0, Ocsgtl, {Ocugtw, Ocugtl, Oceqw, Oceqw}},
	{TOK_CUGE, REL_GE, 1, 0,  0, Ocsgel, {Ocugew, Ocugel, Oceqw, Oceqw}},
};

static const CmpOp *
cmp_info(int tok)
{
	size_t i;
	for (i = 0; i < sizeof cmps / sizeof cmps[0]; i++)
		if (cmps[i].tok == tok)
			return &cmps[i];
	return NULL;
}

/* the result of comparing two constants, in the operand's width */
static int
fold_cmp(const CmpOp *c, int is_long, int64_t l, int64_t r)
{
	uint64_t lu, ru;
	if (is_long) {
		lu = l; ru = r;
	} else {
		lu = (uint32_t)l; ru = (uint32_t)r;
	}
	switch (c->rel) {
	case REL_EQ: return lu == ru;
	case REL_NE: return lu != ru;
	case REL_LT:
		return c->unsig ? lu < ru : is_long ? l < r : (int32_t)l < (int32_t)r;
	case REL_LE:
		return c->unsig ? lu <= ru : is_long ? l <= r : (int32_t)l <= (int32_t)r;
	case REL_GT:
		return c->unsig ? lu > ru : is_long ? l > r : (int32_t)l > (int32_t)r;
	default: /* REL_GE */
		return c->unsig ? lu >= ru : is_long ? l >= r : (int32_t)l >= (int32_t)r;
	}
}

static void
ps_asgn_cmp(Parser *ps, Token dest_tok, Token op_tok)
{
	const CmpOp *c = cmp_info(op_tok.kind);
	SigilType *ty = parse_sigil_type(ps);
	Ref a0 = parse_operand(ps, ty);
	expect_token(ps, TOK_COMMA);
	Ref a1 = parse_operand(ps, ty);
	Ref dest = get_temp_ref(ps, dest_tok.str_val, Kw);
	record_temp_ty(ps, dest_tok.str_val, ps->unit->types.i1);

	if (sigil_is_wide(ty)) {
		/* __sigil_w_cmp gives -1/0/1 on the view the op needs */
		Ref cres;
		a0 = wide_view(ps, a0, ty, c->wview);
		a1 = wide_view(ps, a1, ty, c->wview);
		cres = WCALLR("__sigil_w_cmp", a0, a1, KI(wide_nl(ty)), KI(c->wview));
		emit_instruction(ps, c->wide_cop, Kw, dest, cres, KI(0));
		return;
	}
	{
		uint bits;
		int sign, cb;
		if (narrow_int(ty, &bits, &sign, &cb) && c->nview >= 0) {
			a0 = int_view(ps, a0, ty, c->nview);
			a1 = int_view(ps, a1, ty, c->nview);
		}
	}
	int op = c->cls[ty->qbe_cls == Kl ? CLS_L
		: ty->qbe_cls == Ks ? CLS_S
		: ty->qbe_cls == Kd ? CLS_D : CLS_W];
	/* constant-fold: comparing two constants yields a constant,
	 * needed because amd64's isel asserts on const-vs-const
	 * compares at -O0/-O1 (QBE's fold is gated off there) */
	if (ty->qbe_cls != Ks && ty->qbe_cls != Kd) {
		int64_t l, r;
		if (is_int_const(ps, a0, &l) && is_int_const(ps, a1, &r)) {
			emit_instruction(ps, Ocopy, Kw, dest,
				make_int_con(ps, fold_cmp(c, ty->qbe_cls == Kl, l, r)), R);
			return;
		}
	}
	emit_instruction(ps, op, Kw, dest, a0, a1);
	if (sigil_type_is_address(ty)) {
		curi[-1].sigil_arg_ty[0] = ty;
		curi[-1].sigil_arg_ty[1] = ty;
	}
}

static void
ps_asgn_load(Parser *ps, Token dest_tok, Token op_tok)
{
	(void)op_tok;
	ps->cur_anyalias = parse_any(ps);
	int vol = parse_volatile(ps);
	SigilType *elem_ty = parse_sigil_type(ps);
	expect_token(ps, TOK_COMMA);
	SigilType *ptr_ty = parse_sigil_type(ps);
	Ref ptr = parse_operand(ps, ptr_ty);
	if (vol && (sigil_is_wide(elem_ty) || sigil_is_agg(elem_ty)
	    || sigil_is_vec(elem_ty) || sigil_is_mask(elem_ty)))
		parse_err(ps, "volatile load of a %s value is not supported",
			type_name(elem_ty));
	if (sigil_is_vec(elem_ty) || sigil_is_mask(elem_ty)) {
		check_ldst_pointee(elem_ty, ptr_ty, "load");
		vec_load(ps, dest_tok, elem_ty, ptr);
		return;
	}
	if (sigil_is_wide(elem_ty)) {
		/* copy the limbs out, then make them canonical: memory need
		 * not hold an exact N-bit value */
		Ref d = wide_def(ps, dest_tok.str_val, elem_ty);
		check_ldst_pointee(elem_ty, ptr_ty, "load");
		WCALL("__sigil_w_copy", d, ptr, KI(wide_nl(elem_ty)));
		wide_canon(ps, d, elem_ty);
		return;
	}
	/* S074: loads require exact pointee identity (book 28.7). */
	check_ldst_pointee(elem_ty, ptr_ty, "load");
	Ref dest = get_temp_ref(ps, dest_tok.str_val, elem_ty->qbe_cls);
	record_temp_ty(ps, dest_tok.str_val, elem_ty);

	int op = Oload;
	uint bits;
	int sign;
	if (vol && sigil_int_info(elem_ty, &bits, &sign)
	&& (packed_size(elem_ty) || (bits != 8 && bits != 16
	    && bits != 32 && bits != 64)))
		parse_err(ps, "volatile load needs a 8/16/32/64-bit integer, got %s",
			type_name(elem_ty));
	if (sigil_int_info(elem_ty, &bits, &sign) && packed_size(elem_ty)) {
		Ref raw = new_anon_temp(ps, "raw", elem_ty->qbe_cls);
		load_packed(ps, raw, ptr, elem_ty);
		emit_canon(ps, dest, raw, elem_ty);
		return;
	}
	if (sigil_int_info(elem_ty, &bits, &sign)) {
		if (bits <= 8)
			op = sign ? Oloadsb : Oloadub;
		else if (bits <= 16)
			op = sign ? Oloadsh : Oloaduh;
		/* odd widths (i1, i7, u48, ...) are re-canonicalized: the
		 * bytes in memory need not hold an exact N-bit value */
		if (bits != 8 && bits != 16 && bits != 32 && bits != 64) {
			Ref raw = new_anon_temp(ps, "raw", elem_ty->qbe_cls);
			emit_instruction(ps, op, elem_ty->qbe_cls, raw, ptr, R);
			emit_canon(ps, dest, raw, elem_ty);
			return;
		}
	} else if (sigil_is_agg(elem_ty))
		parse_err(ps, "load of an aggregate value is not supported; "
			"use its address");
	if (vol)
		op += Ovloadsb - Oloadsb;
	emit_instruction(ps, op, elem_ty->qbe_cls, dest, ptr, R);
	curi[-1].sigil_arg_ty[0] = ptr_ty;
}

static void
ps_asgn_alloca(Parser *ps, Token dest_tok, Token op_tok)
{
	(void)op_tok;
	SigilType *elem_ty = parse_sigil_type(ps);
	Ref count_ref = R;
	SigilType *cnt_ty = NULL;
	if (peek_token(ps).kind == TOK_COMMA) {
		get_token(ps);
		cnt_ty = parse_sigil_type(ps);
		count_ref = parse_operand(ps, cnt_ty);
	}
	Ref dest = get_temp_ref(ps, dest_tok.str_val, PCLS);
	record_temp_ty(ps, dest_tok.str_val, sigil_type_ptr(elem_ty));
	int op = (elem_ty->align >= 16) ? Oalloc16 : (elem_ty->align >= 8 ? Oalloc8 : Oalloc4);

	if (req(count_ref, R)) {
		emit_instruction(ps, op, PCLS, dest, make_int_con(ps, elem_ty->size), R);
	} else if (rtype(count_ref) == RCon) {
		int64_t total = ps->cur_fn->con[count_ref.val].bits.i * elem_ty->size;
		emit_instruction(ps, op, PCLS, dest, make_int_con(ps, total), R);
	} else {
		uint cbits;
		int csign;
		Ref cnt, sz;
		if (!sigil_int_info(cnt_ty, &cbits, &csign) || cbits > 64)
			parse_err(ps, "dynamic alloca count must be a 1..64-bit integer, got %s",
				type_name(cnt_ty));
		cnt = int_view(ps, count_ref, cnt_ty, csign);
		if (PCLS == Kl && cnt_ty->qbe_cls == Kw) {
			Ref w = new_anon_temp(ps, "alloca.cnt", Kl);
			emit_instruction(ps, csign ? Oextsw : Oextuw, Kl, w, cnt, R);
			cnt = w;
		} else if (PCLS == Kw && cnt_ty->qbe_cls == Kl) {
			Ref w = new_anon_temp(ps, "alloca.cnt", Kw);
			emit_instruction(ps, Ocopy, Kw, w, cnt, R);
			cnt = w;
		}
		if (elem_ty->size == 1) {
			sz = cnt;
		} else if (elem_ty->size == 0) {
			sz = make_int_con(ps, 0);
		} else {
			sz = new_anon_temp(ps, "alloca.sz", PCLS);
			emit_instruction(ps, Omul, PCLS, sz, cnt,
				make_int_con(ps, elem_ty->size));
		}
		emit_instruction(ps, op, PCLS, dest, sz, R);
	}
}

static void
ps_asgn_addr(Parser *ps, Token dest_tok, Token op_tok)
{
	Token sym;
	Ref dest;
	(void)op_tok;
	sym = expect_token(ps, TOK_GLOBAL);
	dest = get_temp_ref(ps, dest_tok.str_val, PCLS);
	/* `addr` has two distinct source-level results: data addresses
	 * are opaque ptr(void), while function addresses are ptr(func).
	 * Keep that distinction so a data address cannot be called. */
	record_temp_ty(ps, dest_tok.str_val, sigil_type_ptr(
		fn_defined_already(ps, sym.str_val) ? NULL : stype_void));
	if (gflag)
		dwarf_fn_var(ps->cur_fn->dbg, dest_tok.str_val, 0, dw_ptr(-1));
	emit_instruction(ps, Ocopy, PCLS, dest, make_sym_con(ps, sym.str_val), R);
}

static void
ps_asgn_offset(Parser *ps, Token dest_tok, Token op_tok)
{
	(void)op_tok;
	SigilType *ptr_ty = parse_sigil_type(ps);
	Ref base = parse_operand(ps, ptr_ty);
	expect_token(ps, TOK_COMMA);
	SigilType *off_ty = parse_sigil_type(ps);
	Ref off = parse_operand(ps, off_ty);
	Ref dest = get_temp_ref(ps, dest_tok.str_val, PCLS);
	record_temp_ty(ps, dest_tok.str_val, ptr_ty);
	emit_instruction(ps, Oadd, PCLS, dest, base, off);
	curi[-1].sigil_arg_ty[0] = ptr_ty;
}

static void
ps_asgn_field(Parser *ps, Token dest_tok, Token op_tok)
{
	(void)op_tok;
	SigilType *struct_ptr_ty = parse_sigil_type(ps);
	Ref base = parse_operand(ps, struct_ptr_ty);
	expect_token(ps, TOK_COMMA);
	SigilType *idx_ty = parse_sigil_type(ps);
	Ref idx = parse_operand(ps, idx_ty);
	Ref dest = get_temp_ref(ps, dest_tok.str_val, PCLS);

	SigilType *st = struct_ptr_ty->kind == STY_PTR ? struct_ptr_ty->u.ptr_elem : struct_ptr_ty;
	while (st && st->kind == STY_ALIAS)
		st = st->u.alias.target;

	if (!st || (st->kind != STY_STRUCT && st->kind != STY_UNION))
		parse_err(ps, "field requires a pointer to a struct or union type");
	if (rtype(idx) != RCon)
		parse_err(ps, "field index must be a constant");
	uint fidx = (uint)ps->cur_fn->con[idx.val].bits.i;
	if (fidx >= st->u.structure.nfields)
		parse_err(ps, "field index %u out of range", fidx);

	uint64_t field_off = st->u.structure.offsets[fidx];
	/* field returns a pointer to the selected field, not to the
	 * containing aggregate. Retain that exact pointee for S071/S074. */
	record_temp_ty(ps, dest_tok.str_val,
		sigil_type_ptr(st->u.structure.fields[fidx]));
	if (field_off == 0)
		emit_instruction(ps, Ocopy, PCLS, dest, base, R);
	else
		emit_instruction(ps, Oadd, PCLS, dest, base, make_int_con(ps, field_off));
	curi[-1].sigil_arg_ty[0] = struct_ptr_ty;
}

static void
ps_asgn_elem(Parser *ps, Token dest_tok, Token op_tok)
{
	(void)op_tok;
	SigilType *arr_ptr_ty = parse_sigil_type(ps);
	Ref base = parse_operand(ps, arr_ptr_ty);
	expect_token(ps, TOK_COMMA);
	SigilType *idx_ty = parse_sigil_type(ps);
	Ref idx = parse_operand(ps, idx_ty);
	Ref dest = get_temp_ref(ps, dest_tok.str_val, PCLS);
	record_temp_ty(ps, dest_tok.str_val, arr_ptr_ty);

	SigilType *at = arr_ptr_ty->kind == STY_PTR ? arr_ptr_ty->u.ptr_elem : arr_ptr_ty;
	while (at && at->kind == STY_ALIAS)
		at = at->u.alias.target;

	uint64_t elem_sz = 1;
	if (at && at->kind == STY_ARRAY)
		elem_sz = at->u.array.elem->size;
	else if (at && at->size > 1)
		elem_sz = at->size;
	/* Indexing an array changes the pointee from [T x N] to T. */
	if (at && at->kind == STY_ARRAY)
		record_temp_ty(ps, dest_tok.str_val, sigil_type_ptr(at->u.array.elem));
	else
		record_temp_ty(ps, dest_tok.str_val, arr_ptr_ty);

	if (elem_sz == 1) {
		emit_instruction(ps, Oadd, PCLS, dest, base, idx);
	} else {
		Ref byte_off = new_anon_temp(ps, "elem_off", PCLS);
		emit_instruction(ps, Omul, PCLS, byte_off, idx, make_int_con(ps, elem_sz));
		emit_instruction(ps, Oadd, PCLS, dest, base, byte_off);
	}
	curi[-1].sigil_arg_ty[0] = arr_ptr_ty;
}

/* the `to` keyword of a conversion is optional: `zext T %x to U` or
 * `zext T %x, U` */
static void
skip_to_or_comma(Parser *ps)
{
	if (peek_token(ps).kind == TOK_TO || peek_token(ps).kind == TOK_COMMA)
		get_token(ps);
}

static void
ps_asgn_bitcast(Parser *ps, Token dest_tok, Token op_tok)
{
	(void)op_tok;
	SigilType *src_ty = parse_sigil_type(ps);
	Ref src_val = parse_operand(ps, src_ty);
	SigilType *dst_ty = NULL;
	if (peek_token(ps).kind == TOK_TO || peek_token(ps).kind == TOK_COMMA) {
		get_token(ps);
		dst_ty = parse_sigil_type(ps);
	} else {
		dst_ty = src_ty;
	}
	if (sigil_is_wide(src_ty) || sigil_is_wide(dst_ty)) {
		/* same-size reinterpretation of limbs (i128 <-> u128) */
		Ref d;
		if (!sigil_is_wide(src_ty) || !sigil_is_wide(dst_ty)
		|| wide_nl(src_ty) != wide_nl(dst_ty))
			parse_err(ps, "bitcast %s to %s changes the size; use "
				"zext/sext/trunc", type_name(src_ty), type_name(dst_ty));
		d = wide_def(ps, dest_tok.str_val, dst_ty);
		WCALL("__sigil_w_copy", d, src_val, KI(wide_nl(dst_ty)));
		wide_canon(ps, d, dst_ty);
		return;
	}
	Ref dest = get_temp_ref(ps, dest_tok.str_val, dst_ty->qbe_cls);
	record_temp_ty(ps, dest_tok.str_val, dst_ty);
	if ((src_ty->qbe_cls == Ks || src_ty->qbe_cls == Kd) != (dst_ty->qbe_cls == Ks || dst_ty->qbe_cls == Kd))
		emit_instruction(ps, Ocast, dst_ty->qbe_cls, dest, src_val, R);
	else
		/* same class: i8 -> u8 and the like keep the bits, which
		 * emit_canon re-extends for the destination */
		emit_canon(ps, dest, src_val, dst_ty);
	if (sigil_type_is_address(src_ty) || sigil_type_is_address(dst_ty))
		curi[-1].sigil_arg_ty[0] = src_ty;
}

/* zext / sext: the source's N bits, extended per the op (book 29.4.7),
 * widened to the destination class, then canonical for it. Into the
 * limb band they fill the higher limbs instead. */
static void
ps_asgn_ext(Parser *ps, Token dest_tok, Token op_tok)
{
	SigilType *src_ty = parse_sigil_type(ps);
	Ref src = parse_operand(ps, src_ty);
	skip_to_or_comma(ps);
	SigilType *dst_ty = parse_sigil_type(ps);
	if (sigil_is_wide(dst_ty)) {
		/* into the limb band: from a native value (one limb plus
		 * fill) or from narrower limbs (resize) */
		uint sb, db;
		int ss, ds, want = op_tok.kind == TOK_SEXT;
		int64_t c;
		Ref d, v, fill, nl = KI(wide_nl(dst_ty)), top = KI(wide_top(dst_ty));
		Ref sg = KI(wide_sign(dst_ty));
		if (!sigil_int_info(src_ty, &sb, &ss)
		|| !sigil_int_info(dst_ty, &db, &ds))
			parse_err(ps, "%s needs integer types", op_tok.str_val);
		if (db < sb)
			parse_err(ps, "%s cannot narrow %s to %s; use trunc",
				op_tok.str_val, type_name(src_ty), type_name(dst_ty));
		d = wide_def(ps, dest_tok.str_val, dst_ty);
		if (sigil_is_wide(src_ty)) {
			WCALL("__sigil_w_resize", d, src, nl, KI(wide_nl(src_ty)),
				KI(wide_top(src_ty)), KI(want), top, sg);
			return;
		}
		v = int_view(ps, src, src_ty, want);
		if (src_ty->qbe_cls == Kw) {
			if (is_int_const(ps, v, &c))
				v = make_int_con(ps, want ? (int64_t)(int32_t)c
					: (int64_t)(uint32_t)c);
			else {
				Ref w = new_anon_temp(ps, "ext", Kl);
				emit_instruction(ps, want ? Oextsw : Oextuw, Kl, w, v, R);
				v = w;
			}
		}
		if (!want)
			fill = KI(0);
		else if (is_int_const(ps, v, &c))
			fill = KI(c < 0 ? -1 : 0);
		else {
			fill = new_anon_temp(ps, "fill", Kl);
			emit_instruction(ps, Osar, Kl, fill, v, KI(63));
		}
		WCALL("__sigil_w_from64", d, v, fill, nl, top, sg);
		return;
	}
	if (sigil_is_wide(src_ty))
		parse_err(ps, "%s cannot narrow %s to %s; use trunc",
			op_tok.str_val, type_name(src_ty), type_name(dst_ty));
	Ref dest = get_temp_ref(ps, dest_tok.str_val, dst_ty->qbe_cls);
	record_temp_ty(ps, dest_tok.str_val, dst_ty);

	{
		uint sb, db;
		int ss, ds, want = op_tok.kind == TOK_SEXT;
		int64_t c;
		Ref v;
		if (!sigil_int_info(src_ty, &sb, &ss)
		|| !sigil_int_info(dst_ty, &db, &ds))
			parse_err(ps, "%s needs integer types", op_tok.str_val);
		if (db < sb)
			parse_err(ps, "%s cannot narrow %s to %s; use trunc",
				op_tok.str_val, type_name(src_ty), type_name(dst_ty));
		v = int_view(ps, src, src_ty, want);
		if (src_ty->qbe_cls == Kw && dst_ty->qbe_cls == Kl) {
			if (is_int_const(ps, v, &c))
				v = make_int_con(ps, want ? (int64_t)(int32_t)c
					: (int64_t)(uint32_t)c);
			else {
				Ref w = new_anon_temp(ps, "ext", Kl);
				emit_instruction(ps, want ? Oextsw : Oextuw, Kl, w, v, R);
				v = w;
			}
		}
		emit_canon(ps, dest, v, dst_ty);
	}
}

static void
ps_asgn_trunc(Parser *ps, Token dest_tok, Token op_tok)
{
	(void)op_tok;
	SigilType *src_ty = parse_sigil_type(ps);
	Ref src = parse_operand(ps, src_ty);
	skip_to_or_comma(ps);
	SigilType *dst_ty = parse_sigil_type(ps);
	if (sigil_is_wide(dst_ty) && !sigil_is_wide(src_ty))
		parse_err(ps, "trunc cannot widen %s to %s",
			type_name(src_ty), type_name(dst_ty));
	if (sigil_is_wide(dst_ty)) {
		/* keep the low limbs, then the destination's N bits */
		Ref d;
		if (wide_nl(dst_ty) > wide_nl(src_ty)
		|| sigil_unalias(dst_ty)->u.integer.bits
			> sigil_unalias(src_ty)->u.integer.bits)
			parse_err(ps, "trunc cannot widen %s to %s",
				type_name(src_ty), type_name(dst_ty));
		d = wide_def(ps, dest_tok.str_val, dst_ty);
		WCALL("__sigil_w_resize", d, src, KI(wide_nl(dst_ty)),
			KI(wide_nl(src_ty)), KI(64), KI(0), KI(wide_top(dst_ty)),
			KI(wide_sign(dst_ty)));
		return;
	}
	Ref dest = get_temp_ref(ps, dest_tok.str_val, dst_ty->qbe_cls);
	if (sigil_is_wide(src_ty)) {
		/* down to a native width: the low limb, canonical for it */
		Ref lo = new_anon_temp(ps, "wlo", Kl);
		uint db;
		int ds;
		record_temp_ty(ps, dest_tok.str_val, dst_ty);
		if (!sigil_int_info(dst_ty, &db, &ds))
			parse_err(ps, "trunc needs integer types");
		emit_instruction(ps, Oload, Kl, lo, src, R);
		emit_canon(ps, dest, lo, dst_ty);
		return;
	}
	record_temp_ty(ps, dest_tok.str_val, dst_ty);

	/* QBE has no integer narrowing op: a w-class use of an l value
	 * reads its low 32 bits, and emit_canon then keeps exactly the
	 * destination's N bits (book 29.4.7). */
	{
		uint sb, db;
		int ss, ds;
		if (!sigil_int_info(src_ty, &sb, &ss)
		|| !sigil_int_info(dst_ty, &db, &ds))
			parse_err(ps, "trunc needs integer types");
		if (db > sb)
			parse_err(ps, "trunc cannot widen %s to %s",
				type_name(src_ty), type_name(dst_ty));
		emit_canon(ps, dest, src, dst_ty);
	}
}

/* float <-> integer conversions: fptosi/fptoui, sitofp/uitofp */
static void
ps_asgn_fcvt(Parser *ps, Token dest_tok, Token op_tok)
{
	SigilType *src_ty = parse_sigil_type(ps);
	if (!sigil_is_wide(src_ty))
		require_int_reg(ps, src_ty, op_tok.str_val);
	Ref src = parse_operand(ps, src_ty);
	skip_to_or_comma(ps);
	SigilType *dst_ty = parse_sigil_type(ps);
	if (sigil_is_wide(src_ty) && (op_tok.kind == TOK_SITOFP || op_tok.kind == TOK_UITOFP)) {
		/* limb band to float (book 30.10): the prelude sums the
		 * limbs in f64; an f32 result is narrowed after */
		Ref scr = wide_slot_bytes(ps, sigil_unalias(src_ty)->size, 8);
		Ref r = new_anon_temp(ps, "wflt", Kd);
		Ref dest;
		require_int_reg(ps, dst_ty, op_tok.str_val);
		emit_instruction(ps, Oarg, Kl, R, src, R);
		emit_instruction(ps, Oarg, Kl, R, KI(wide_nl(src_ty)), R);
		emit_instruction(ps, Oarg, Kl, R, KI(op_tok.kind == TOK_SITOFP), R);
		emit_instruction(ps, Oarg, Kl, R, scr, R);
		emit_instruction(ps, Ocall, Kd, r, make_sym_con(ps, "__sigil_w_tof64"), R);
		ps->cur_fn->leaf = 0;
		ps->unit->wide_used = 1;
		dest = get_temp_ref(ps, dest_tok.str_val, dst_ty->qbe_cls);
		record_temp_ty(ps, dest_tok.str_val, dst_ty);
		if (dst_ty->qbe_cls == Ks)
			emit_instruction(ps, Otruncd, Ks, dest, r, R);
		else
			emit_instruction(ps, Ocopy, Kd, dest, r, R);
		return;
	}
	if (sigil_is_wide(dst_ty) && (op_tok.kind == TOK_FPTOSI || op_tok.kind == TOK_FPTOUI)) {
		/* float to the limb band: mantissa placed by exponent */
		Ref x = src, d;
		require_int_reg(ps, src_ty, op_tok.str_val);
		if (src_ty->qbe_cls == Ks) {
			x = new_anon_temp(ps, "wext", Kd);
			emit_instruction(ps, Oexts, Kd, x, src, R);
		}
		d = wide_def(ps, dest_tok.str_val, dst_ty);
		emit_instruction(ps, Oarg, Kl, R, d, R);
		emit_instruction(ps, Oarg, Kd, R, x, R);
		emit_instruction(ps, Oarg, Kl, R, KI(wide_nl(dst_ty)), R);
		emit_instruction(ps, Oarg, Kl, R, KI(wide_top(dst_ty)), R);
		emit_instruction(ps, Oarg, Kl, R, KI(wide_sign(dst_ty)), R);
		emit_instruction(ps, Ocall, Kw, R, make_sym_con(ps, "__sigil_w_fromf64"), R);
		ps->cur_fn->leaf = 0;
		ps->unit->wide_used = 1;
		return;
	}
	require_int_reg(ps, src_ty, op_tok.str_val);
	require_int_reg(ps, dst_ty, op_tok.str_val);
	Ref dest = get_temp_ref(ps, dest_tok.str_val, dst_ty->qbe_cls);
	record_temp_ty(ps, dest_tok.str_val, dst_ty);

	int op;
	switch (op_tok.kind) {
	case TOK_FPTOSI:
		op = src_ty->qbe_cls == Ks ? Ostosi : Odtosi;
		break;
	case TOK_FPTOUI:
		op = src_ty->qbe_cls == Ks ? Ostoui : Odtoui;
		break;
	case TOK_SITOFP:
		op = src_ty->qbe_cls == Kl ? Osltof : Oswtof;
		src = int_view(ps, src, src_ty, 1);
		break;
	default: /* TOK_UITOFP */
		op = src_ty->qbe_cls == Kl ? Oultof : Ouwtof;
		src = int_view(ps, src, src_ty, 0);
		break;
	}
	if (op_tok.kind == TOK_FPTOSI || op_tok.kind == TOK_FPTOUI) {
		Ref raw = new_anon_temp(ps, "raw", dst_ty->qbe_cls);
		emit_instruction(ps, op, dst_ty->qbe_cls, raw, src, R);
		emit_canon(ps, dest, raw, dst_ty);
		return;
	}
	emit_instruction(ps, op, dst_ty->qbe_cls, dest, src, R);
}

/* fext (f32 -> f64 widening) and ftrunc (f64 -> f32): the same shape,
 * one QBE op each */
static void
ps_fpconv(Parser *ps, Token dest_tok, char *name, int qop, int qcls, Token op_tok)
{
	(void)op_tok;
	SigilType *src_ty = parse_sigil_type(ps);
	require_int_reg(ps, src_ty, name);
	Ref src = parse_operand(ps, src_ty);
	skip_to_or_comma(ps);
	SigilType *dst_ty = parse_sigil_type(ps);
	require_int_reg(ps, dst_ty, name);
	Ref dest = get_temp_ref(ps, dest_tok.str_val, dst_ty->qbe_cls);
	record_temp_ty(ps, dest_tok.str_val, dst_ty);
	emit_instruction(ps, qop, qcls, dest, src, R);
}

static void
ps_asgn_copy(Parser *ps, Token dest_tok, Token op_tok)
{
	(void)op_tok;
	SigilType *ty = parse_sigil_type(ps);
	Ref src = parse_operand(ps, ty);
	if (sigil_is_wide(ty)) {
		Ref d = wide_def(ps, dest_tok.str_val, ty);
		WCALL("__sigil_w_copy", d, src, KI(wide_nl(ty)));
		wknown_note(ps, d, src);
		return;
	}
	Ref dest = get_temp_ref(ps, dest_tok.str_val, ty->qbe_cls);
	record_temp_ty(ps, dest_tok.str_val, ty);
	emit_instruction(ps, Ocopy, ty->qbe_cls, dest, src, R);
	if (sigil_type_is_address(ty))
		curi[-1].sigil_arg_ty[0] = ty;
}

static void
ps_asgn_prov(Parser *ps, Token dest_tok, Token op_tok)
{
	/* %q = prov ptr(T) %p, N: %q is %p, tagged with alias group
	 * N > 0.  Pointers carrying different groups never overlap;
	 * the producer vouches for that (docs: sigIL alias groups). */
	Token g;
	(void)op_tok;
	SigilType *ty = parse_sigil_type(ps);
	Ref src = parse_operand(ps, ty);
	if (sigil_is_wide(ty) || (ty->qbe_cls != Kl && ty->qbe_cls != Kw))
		parse_err(ps, "prov needs a pointer operand");
	expect_token(ps, TOK_COMMA);
	g = expect_token(ps, TOK_INT);
	if (g.int_val <= 0 || g.int_val > 0x7fffffff)
		parse_err(ps, "prov group must be in 1..2147483647");
	Ref dest = get_temp_ref(ps, dest_tok.str_val, ty->qbe_cls);
	record_temp_ty(ps, dest_tok.str_val, ty);
	emit_instruction(ps, Oprov, ty->qbe_cls, dest, src,
		make_int_con(ps, g.int_val));
	curi[-1].sigil_arg_ty[0] = ty;
}

static void
ps_asgn_call(Parser *ps, Token dest_tok, Token op_tok)
{
	(void)op_tok;
	SigilType *ret_ty = parse_sigil_type(ps);
	Ref callee = parse_callee(ps);
	parse_call_args(ps);
	Ref dest = get_temp_ref(ps, dest_tok.str_val, ret_ty->qbe_cls);
	record_temp_ty(ps, dest_tok.str_val, ret_ty);
	/* an aggregate result arrives as the address of a copy; QBE's
	 * call carries the type in arg[1] */
	emit_instruction(ps, Ocall, ret_ty->qbe_cls, dest, callee,
		sigil_is_mem(ret_ty) ? TYPE(sigil_qbe_ty(ret_ty)) : R);
	if (rtype(callee) == RTmp)
		curi[-1].sigil_arg_ty[0] = sigil_type_ptr(NULL);
	/* calls make the function non-leaf: the amd64 emitter only
	 * pushes rbp and pads the frame for non-leaf functions, and
	 * without that padding the stack is misaligned at the call
	 * (SysV requires rsp ≡ 0 mod 16 before a call), which breaks
	 * any callee that uses aligned moves (e.g. glibc backtrace). */
	ps->cur_fn->leaf = 0;
}

static void
ps_asgn_vaarg(Parser *ps, Token dest_tok, Token op_tok)
{
	/* `%v = vaarg T, ptr(U) %ap`: the next variadic argument, of
	 * type T (an integer of 32 or 64 bits, a pointer, f32 or f64) */
	uint bits;
	int sign;
	(void)op_tok;
	SigilType *ty = parse_sigil_type(ps);
	int k = sigil_unalias(ty)->kind;
	if (!(k == STY_PTR || k == STY_F32 || k == STY_F64
	|| (sigil_int_info(ty, &bits, &sign) && !packed_size(ty)
	    && (bits == 32 || bits == 64))))
		parse_err(ps, "vaarg of a %s value is not supported", type_name(ty));
	expect_token(ps, TOK_COMMA);
	SigilType *ap_ty = parse_sigil_type(ps);
	if (sigil_unalias(ap_ty)->kind != STY_PTR)
		parse_err(ps, "vaarg needs a pointer to a va_list");
	Ref ap = parse_operand(ps, ap_ty);
	Ref dest = get_temp_ref(ps, dest_tok.str_val, ty->qbe_cls);
	record_temp_ty(ps, dest_tok.str_val, ty);
	emit_instruction(ps, Ovaarg, ty->qbe_cls, dest, ap, R);
	if (sigil_type_is_address(ty))
		curi[-1].sigil_ty = ty;
}

static void
ps_asgn_syscall(Parser *ps, Token dest_tok, Token op_tok)
{
	Ref dest = get_temp_ref(ps, dest_tok.str_val, Kl);
	(void)op_tok;
	record_temp_ty(ps, dest_tok.str_val, ps->unit->types.i64);
	parse_syscall(ps, dest);
}

static void
ps_asgn_atomic(Parser *ps, Token dest_tok, Token op_tok)
{
	/* %old = atomic compare_exchange [T] %p, %expected, %desired
	 * (book 29.10): store %desired at %p iff it holds %expected;
	 * the result is the value that was there. T is a 32- or 64-bit
	 * integer or a pointer (default i64). */
	Token what = expect_token(ps, TOK_IDENT);
	SigilType *ty = ps->unit->types.i64;
	uint bits;
	int sign;
	Ref p, e, d;
	(void)op_tok;
	if (strcmp(what.str_val, "compare_exchange") != 0)
		parse_err(ps, "unknown atomic operation '%s'", what.str_val);
	if (peek_token(ps).kind == TOK_INTTY || peek_token(ps).kind == TOK_INTKW)
		ty = parse_sigil_type(ps);
	if (sigil_unalias(ty)->kind == STY_PTR)
		ty = ps->unit->types.u64;
	if (!sigil_int_info(ty, &bits, &sign) || (bits != 32 && bits != 64))
		parse_err(ps, "atomic compare_exchange needs a 32- or 64-bit integer");
	if (peek_token(ps).kind == TOK_PTR)
		parse_sigil_type(ps);
	p = parse_operand(ps, ps->unit->types.i64);
	expect_token(ps, TOK_COMMA);
	e = parse_operand(ps, ty);
	expect_token(ps, TOK_COMMA);
	d = parse_operand(ps, ty);
	Ref dest = get_temp_ref(ps, dest_tok.str_val, ty->qbe_cls);
	record_temp_ty(ps, dest_tok.str_val, ty);
	emit_instruction(ps, Oarg, Kl, R, p, R);
	emit_instruction(ps, Oarg, ty->qbe_cls, R, e, R);
	emit_instruction(ps, Oarg, ty->qbe_cls, R, d, R);
	emit_instruction(ps, Ocall, ty->qbe_cls, dest,
		make_sym_con(ps, bits == 32 ? "__sigil_cas32" : "__sigil_cas64"), R);
	ps->cur_fn->leaf = 0;
	sigil_cas_used |= bits == 32 ? 1 : 2;
}

static void
ps_asgn_phi(Parser *ps, Token dest_tok, Token op_tok)
{
	SigilType *ty = NULL;
	(void)op_tok;
	if (peek_token(ps).kind != TOK_GLOBAL) {
		ty = parse_sigil_type(ps);
	}
	if (ty && (sigil_is_wide(ty) || sigil_is_vec(ty) || sigil_is_mask(ty))) {
		/* a wide (or vector) phi copies each incoming value into its own slot
		 * on the edge (lower_wide_phis), not merging addresses */
		WidePhi *wp = emalloc(sizeof *wp);
		wp->dest = wide_def(ps, dest_tok.str_val, ty);
		wp->ty = ty;
		wp->home = ps->fb->cur;
		wp->narg = 0;
		wp->blk = NULL;
		wp->arg = NULL;
		while (peek_token(ps).kind == TOK_GLOBAL) {
			Token btok = get_token(ps);
			Blk *pb = split_target(ps, get_or_create_blk(ps, btok.str_val));
			Ref val = parse_operand(ps, ty);
			Blk **nb = emalloc((wp->narg + 1) * sizeof *nb);
			Ref *na = emalloc((wp->narg + 1) * sizeof *na);
			if (wp->narg) {
				memcpy(nb, wp->blk, wp->narg * sizeof *nb);
				memcpy(na, wp->arg, wp->narg * sizeof *na);
			}
			nb[wp->narg] = pb;
			na[wp->narg] = val;
			wp->blk = nb;
			wp->arg = na;
			wp->narg++;
			if (peek_token(ps).kind == TOK_COMMA)
				get_token(ps);
			else
				break;
		}
		wp->next = ps->fb->wide_phis;
		ps->fb->wide_phis = wp;
		return;
	}
	Ref dest = get_temp_ref(ps, dest_tok.str_val, ty ? ty->qbe_cls : Kw);
	Phi *phi = alloc(sizeof *phi);
	phi->to = dest;
	phi->cls = ty ? ty->qbe_cls : Kw;
	phi->sigil_ty = ty;
	record_temp_ty(ps, dest_tok.str_val, ty ? ty : ps->unit->types.i64);
	phi->narg = 0;
	phi->arg = vnew(2, sizeof(Ref), PFn);
	phi->blk = vnew(2, sizeof(Blk *), PFn);

	while (peek_token(ps).kind == TOK_GLOBAL) {
		Token btok = get_token(ps);
		Blk *pb = split_target(ps, get_or_create_blk(ps, btok.str_val));
		Ref val = parse_operand(ps, ty);
		vgrow(&phi->arg, phi->narg + 1);
		vgrow(&phi->blk, phi->narg + 1);
		phi->blk[phi->narg] = pb;
		phi->arg[phi->narg] = val;
		phi->narg++;
		if (peek_token(ps).kind == TOK_COMMA)
			get_token(ps);
		else
			break;
	}
	phi->link = ps->fb->cur->phi;
	ps->fb->cur->phi = phi;
}

/* FEXT and FTRUNC are the only forms left that need their own wrapper:
 * their QBE op is fixed, so they go through ps_fpconv */
static void
ps_asgn_fext(Parser *ps, Token dest_tok, Token op_tok)
{
	ps_fpconv(ps, dest_tok, "fext", Oexts, Kd, op_tok);
}

static void
ps_asgn_ftrunc(Parser *ps, Token dest_tok, Token op_tok)
{
	ps_fpconv(ps, dest_tok, "ftrunc", Otruncd, Ks, op_tok);
}

/* the %dest = <op> handler for each op token */
typedef void (*AsgnFn)(Parser *ps, Token dest_tok, Token op_tok);

static const struct {
	TokenKind tok;
	AsgnFn fn;
} asgn_forms[] = {
	{TOK_ADD,      ps_asgn_binop},
	{TOK_SUB,      ps_asgn_binop},
	{TOK_MUL,      ps_asgn_binop},
	{TOK_UMULH,    ps_asgn_binop},
	{TOK_SMULH,    ps_asgn_binop},
	{TOK_DIV,      ps_asgn_binop},
	{TOK_UDIV,     ps_asgn_binop},
	{TOK_REM,      ps_asgn_binop},
	{TOK_UREM,     ps_asgn_binop},
	{TOK_AND,      ps_asgn_binop},
	{TOK_OR,       ps_asgn_binop},
	{TOK_XOR,      ps_asgn_binop},
	{TOK_SHL,      ps_asgn_binop},
	{TOK_SHR,      ps_asgn_binop},
	{TOK_SAR,      ps_asgn_binop},
	{TOK_NEG,      ps_asgn_neg},
	{TOK_NOT,      ps_asgn_not},
	{TOK_CLZ,      ps_asgn_clz_ctz},
	{TOK_CTZ,      ps_asgn_clz_ctz},
	{TOK_POPCNT,   ps_asgn_popcnt},
	{TOK_CEQ,      ps_asgn_cmp},
	{TOK_CNE,      ps_asgn_cmp},
	{TOK_CSLT,     ps_asgn_cmp},
	{TOK_CSLE,     ps_asgn_cmp},
	{TOK_CSGT,     ps_asgn_cmp},
	{TOK_CSGE,     ps_asgn_cmp},
	{TOK_CULT,     ps_asgn_cmp},
	{TOK_CULE,     ps_asgn_cmp},
	{TOK_CUGT,     ps_asgn_cmp},
	{TOK_CUGE,     ps_asgn_cmp},
	{TOK_LOAD,     ps_asgn_load},
	{TOK_ALLOCA,   ps_asgn_alloca},
	{TOK_ADDR,     ps_asgn_addr},
	{TOK_OFFSET,   ps_asgn_offset},
	{TOK_FIELD,    ps_asgn_field},
	{TOK_ELEM,     ps_asgn_elem},
	{TOK_BITCAST,  ps_asgn_bitcast},
	{TOK_ZEXT,     ps_asgn_ext},
	{TOK_SEXT,     ps_asgn_ext},
	{TOK_TRUNC,    ps_asgn_trunc},
	{TOK_FPTOSI,   ps_asgn_fcvt},
	{TOK_FPTOUI,   ps_asgn_fcvt},
	{TOK_SITOFP,   ps_asgn_fcvt},
	{TOK_UITOFP,   ps_asgn_fcvt},
	{TOK_COPY,     ps_asgn_copy},
	{TOK_PROV,     ps_asgn_prov},
	{TOK_CALL,     ps_asgn_call},
	{TOK_VAARG,    ps_asgn_vaarg},
	{TOK_SYSCALL,  ps_asgn_syscall},
	{TOK_ATOMIC,   ps_asgn_atomic},
	{TOK_FEXT,     ps_asgn_fext},
	{TOK_FTRUNC,   ps_asgn_ftrunc},
};

/* the ops whose operand may be a vector: the lanewise forms take them
 * when the operand type is a vector (parse_vec_lanewise) */
static int
is_lanewise_op(int tok)
{
	switch (tok) {
	case TOK_ADD: case TOK_SUB: case TOK_MUL: case TOK_DIV: case TOK_UDIV:
	case TOK_REM: case TOK_UREM: case TOK_AND: case TOK_OR: case TOK_XOR:
	case TOK_SHL: case TOK_SHR: case TOK_SAR: case TOK_NEG: case TOK_NOT:
	case TOK_CEQ: case TOK_CNE: case TOK_CSLT: case TOK_CSLE: case TOK_CSGT:
	case TOK_CSGE: case TOK_CULT: case TOK_CULE: case TOK_CUGT: case TOK_CUGE:
		return 1;
	default:
		return 0;
	}
}

static void
ps_assign(Parser *ps)
{
	/* Assignment: %dest = op ... */
	Token dest_tok = expect_token(ps, TOK_TEMP);
	expect_token(ps, TOK_EQ);
	Token op_tok = get_token(ps);
	size_t i;

	/* %r = sqrt f64 %x */
	if (op_tok.kind == TOK_IDENT && op_tok.str_val
	&& strcmp(op_tok.str_val, "sqrt") == 0) {
		SigilType *ty = parse_sigil_type(ps);
		Ref a = parse_operand(ps, ty);
		Ref d;

		if (ty->qbe_cls != Ks && ty->qbe_cls != Kd)
			parse_err(ps, "sqrt needs f32 or f64");
		if (strncmp(T.name, "arm32", 5) == 0)
			parse_err(ps, "sqrt is not supported on arm32");
		d = get_temp_ref(ps, dest_tok.str_val, ty->qbe_cls);
		record_temp_ty(ps, dest_tok.str_val, ty);
		emit_instruction(ps, Osqrt, ty->qbe_cls, d, a, R);
		return;
	}
	/* vector forms (book 29.15) */
	if (op_tok.kind == TOK_IDENT && op_tok.str_val
	&& parse_vec_special(ps, dest_tok, op_tok.str_val))
		return;
	if (is_lanewise_op(op_tok.kind) && peek_vec_type(ps)) {
		parse_vec_lanewise(ps, dest_tok, op_tok);
		return;
	}
	/* the one form that names blocks */
	if (op_tok.kind == TOK_PHI) {
		ps_asgn_phi(ps, dest_tok, op_tok);
		return;
	}
	for (i = 0; i < sizeof asgn_forms / sizeof asgn_forms[0]; i++) {
		if (asgn_forms[i].tok == op_tok.kind) {
			asgn_forms[i].fn(ps, dest_tok, op_tok);
			return;
		}
	}
	parse_err(ps, "unknown instruction '%s'", op_tok.str_val ? op_tok.str_val : "symbol");
}

/* statement forms, keyed by their first token (`loc` is an identifier
 * and is matched by name before this table) */
typedef void (*StmtFn)(Parser *);

static const struct {
	TokenKind tok;
	StmtFn fn;
} stmt_forms[] = {
	{TOK_GLOBAL,  ps_stmt_label},
	{TOK_RET,     ps_stmt_ret},
	{TOK_JMP,     ps_stmt_jmp},
	{TOK_JNZ,     ps_stmt_jnz},
	{TOK_SWITCH,  ps_stmt_switch},
	{TOK_HLT,     ps_stmt_hlt},
	{TOK_TRAP,    ps_stmt_trap},
	{TOK_BARRIER, ps_stmt_barrier},
	{TOK_PREFETCH, ps_stmt_prefetch},
	{TOK_SYSCALL, ps_stmt_syscall},
	{TOK_STORE,   ps_stmt_store},
	{TOK_VASTART, ps_stmt_vastart},
	{TOK_CALL,    ps_stmt_call},
	{TOK_CHK,     ps_stmt_chk},
};

/* `loc <file> <line> <col>`: no instruction, only where the following
 * ones came from (29.3.1) */
static void
ps_stmt_loc(Parser *ps)
{
	Token id, ln, cl;
	get_token(ps);
	id = expect_token(ps, TOK_INT);
	ln = expect_token(ps, TOK_INT);
	cl = expect_token(ps, TOK_INT);
	switch (srcpos_loc(id.int_val, ln.int_val, cl.int_val)) {
	case SP_OK:
		break;
	case SP_NO_FILE:
		parse_err(ps, "loc names file %" PRId64 ", which no `file` declaration declares", id.int_val);
	default:
		parse_err(ps, "loc %" PRId64 " %" PRId64 " %" PRId64 ": the line must be 1 or more and the column 0 or more",
			id.int_val, ln.int_val, cl.int_val);
	}
}

/* Parse Instruction / Block / Function Body */
static void
parse_sigil_instruction(Parser *ps)
{
	Token t = peek_token(ps);
	size_t i;
	ps->stmt_line = t.line;
	ps->stmt_col = t.col;
	ps->cur_anyalias = 0;
	if (t.kind == TOK_IDENT && strcmp(t.str_val, "loc") == 0) {
		ps_stmt_loc(ps);
		return;
	}
	for (i = 0; i < sizeof stmt_forms / sizeof stmt_forms[0]; i++) {
		if (stmt_forms[i].tok == t.kind) {
			stmt_forms[i].fn(ps);
			return;
		}
	}
	ps_assign(ps);
}

/* Move the instructions emitted since insb to the end of block b's
 * body (ahead of its jump). */
static void
blk_take_emitted(Blk *b)
{
	uint n = curi - insb;
	Ins *ni;

	if (!n)
		return;
	ni = vnew(b->nins + n, sizeof *ni, PFn);
	if (b->nins)
		memcpy(ni, b->ins, b->nins * sizeof *ni);
	memcpy(ni + b->nins, insb, n * sizeof *ni);
	b->ins = ni;
	b->nins += n;
	curi = insb;
}

/* Wide phis become copies on each incoming edge (into the phi's own
 * slot). An edge out of a two-way branch is split first, so the copy
 * runs only when that edge is taken; several phis on one edge copy
 * through staging slots, since one phi's source may be another's
 * destination (a swap). */
static void
lower_wide_phis(Parser *ps)
{
	WidePhi *wp, *q;
	Blk *home, *pred, *e;
	Phi *ph;
	uint n, k, cnt;

	for (wp = ps->fb->wide_phis; wp; wp = wp->next) {
		home = wp->home;
		for (n = 0; n < wp->narg; n++) {
			pred = wp->blk[n];
			if (!pred)
				continue;
			/* handle every wide phi of `home` on the edge pred->home
			 * at once, then mark those args done */
			cnt = 0;
			for (q = ps->fb->wide_phis; q; q = q->next)
				if (q->home == home)
					for (k = 0; k < q->narg; k++)
						if (q->blk[k] == pred)
							cnt++;
			e = pred;
			if (pred->jmp.type == Jjnz) {
				e = newblk();
				e->id = ps->fb->n++;
				e->name = strf(PFn, "__wphi_edge_%d", e->id);
				e->jmp.type = Jjmp;
				e->s1 = home;
				e->link = pred->link;
				pred->link = e;
				if (pred->s1 == home)
					pred->s1 = e;
				if (pred->s2 == home)
					pred->s2 = e;
				for (ph = home->phi; ph; ph = ph->link)
					for (k = 0; k < ph->narg; k++)
						if (ph->blk[k] == pred)
							ph->blk[k] = e;
			}
			curi = insb;
			if (cnt == 1) {
				mem_value_copy(ps, wp->dest, wp->arg[n], wp->ty);
			} else {
				Ref *stage = emalloc(cnt * sizeof *stage);
				uint si = 0;
				for (q = ps->fb->wide_phis; q; q = q->next)
					if (q->home == home)
						for (k = 0; k < q->narg; k++)
							if (q->blk[k] == pred) {
								stage[si] = wide_slot(ps, q->ty);
								mem_value_copy(ps, stage[si], q->arg[k], q->ty);
								si++;
							}
				si = 0;
				for (q = ps->fb->wide_phis; q; q = q->next)
					if (q->home == home)
						for (k = 0; k < q->narg; k++)
							if (q->blk[k] == pred) {
								mem_value_copy(ps, q->dest, stage[si], q->ty);
								si++;
							}
			}
			blk_take_emitted(e);
			for (q = ps->fb->wide_phis; q; q = q->next)
				if (q->home == home)
					for (k = 0; k < q->narg; k++)
						if (q->blk[k] == pred)
							q->blk[k] = NULL;
		}
	}
}

/* Allocate every wide slot in the start block, right after its pars. */
static void
lower_wide_slots(Parser *ps)
{
	Blk *s = ps->cur_fn->start;
	WideSlot *w;
	Ins *ni;
	uint npar = 0, nslot = 0, j;

	if (!ps->wide_slots || !s)
		return;
	while (npar < s->nins && ispar(s->ins[npar].op))
		npar++;
	for (w = ps->wide_slots; w; w = w->next)
		nslot++;
	ni = vnew(s->nins + nslot, sizeof *ni, PFn);
	memcpy(ni, s->ins, npar * sizeof *ni);
	j = npar;
	for (w = ps->wide_slots; w; w = w->next) {
		ni[j] = (Ins){ .op = w->align >= 16 ? Oalloc16 : Oalloc8,
			.cls = PCLS, .to = w->r,
			.arg = {make_int_con(ps, (int64_t)w->size), R} };
		/* a named slot is the value it holds (a by-value argument
		 * checks it against the parameter type) */
		if (ps->cur_fn->tmp[w->r.val].name)
			ni[j].sigil_ty = lookup_temp_ty(ps, ps->cur_fn->tmp[w->r.val].name);
		j++;
	}
	memcpy(ni + j, s->ins + npar, (s->nins - npar) * sizeof *ni);
	s->ins = ni;
	s->nins += nslot;
}

/* Parse Function */
static void
parse_sigil_func(Parser *ps, int is_pub)
{
	SigilType *ret_ty = parse_sigil_type(ps);
	Token fn_name = expect_token(ps, TOK_GLOBAL);
	ps->stmt_line = fn_name.line;
	ps->stmt_col = fn_name.col;
	ps->last_dbg_line = -1;
	ps->last_dbg_col = -1;
	srcpos_fn_begin();
	sigil_parsing = 1;

	/* S079: no duplicate top-level function definitions; another
	 * module's (--avail) is not defined here: it stays an outside call */
	if (ps->pmode == PM_Normal) {
		if (top_symbol_defined(ps->unit, fn_name.str_val))
			verr(SDupSymbol,
				"function @%s is defined more than once",
				fn_name.str_val);
		top_symbol_add(ps->unit, fn_name.str_val);
		top_function_add(ps->unit, fn_name.str_val);
	}

	/* this function's blocks, labels (S077) and return type (S078) */
	FnBlocks fbs = {0};
	ps->fb = &fbs;
	ps->fb->decl_ret = ret_ty;

	ps->cur_fn = alloc(sizeof *ps->cur_fn);
	memset(ps->cur_fn, 0, sizeof *ps->cur_fn);
	ps->cur_fn->name = strf(PFn, "%s", fn_name.str_val);
	ps->parsing_fn = ps->cur_fn->name;
	ps->cur_fn->srcline = fn_name.line;
	ps->cur_fn->pmode = ps->pmode;
	/* errors while it is parsed name it too (Z10) */
	sigil_curfn = ps->cur_fn->name;
	sigil_curfn_line = fn_name.line;
	ps->cur_fn->lnk.export = (is_pub || strcmp(fn_name.str_val, "main") == 0) ? 1 : 0;
	ps->cur_fn->lnk.weak = is_pub == 2;
	ps->cur_fn->lnk.align = 16;
	if (ps->pmode == PM_Normal || ps->pmode == PM_Replay)
		sym_attr_apply(ps, ps->cur_fn->name, &ps->cur_fn->lnk, 1);
	ps->cur_fn->retty = sigil_is_mem(ret_ty) ? sigil_qbe_ty(ret_ty) : -1;
	ps->cur_fn->leaf = 1;
	if (gflag)
		ps->cur_fn->dbg = dwarf_fn_new(ps->cur_fn->name, fn_name.line);

	ps->cur_fn->ntmp = 0;
	ps->cur_fn->ncon = 2;
	ps->cur_fn->tmp = vnew(ps->cur_fn->ntmp, sizeof ps->cur_fn->tmp[0], PFn);
	ps->cur_fn->con = vnew(ps->cur_fn->ncon, sizeof ps->cur_fn->con[0], PFn);
	/* Per-function source-type map (S075). Large generated functions can
	 * contain far more than 1024 named temporaries; silently dropping later
	 * entries makes pointer metadata disappear from otherwise valid IR. */
	if (ps->temp_ty_tab)
		vfree(ps->temp_ty_tab);
	ps->temp_ty_tab = vnew(0, sizeof ps->temp_ty_tab[0], PHeap);
	ps->ntemp_ty = 0;
	sm_reset(&ps->temp_ty_idx);
	sm_reset(&ps->tmp_idx);
	ps->tmp_idx_upto = Tmp0;
	ps->wide_slots = NULL;
	/* per-function caches of the vector lowering (parse_vec.inc): an
	 * Fn's address is reused by the next function's */
	ps->splat_srcs = NULL;
	ps->mchunks = NULL;
	for (int i = 0; i < Tmp0; ++i) {
		if (T.fpr0 <= i && i < T.fpr0 + T.nfpr)
			newtmp(0, Kd, ps->cur_fn);
		else
			newtmp(0, Kl, ps->cur_fn);
	}
	ps->cur_fn->con[0].type = CBits;
	ps->cur_fn->con[0].bits.i = 0xdeaddead;  /* UNDEF */
	ps->cur_fn->con[1].type = CBits;

	curi = insb;

	ps->cur_fn->start = NULL;
	ps->fb->link = &ps->cur_fn->start;

	/* Parse parameters */
	expect_token(ps, TOK_LPAREN);
	if (peek_token(ps).kind == TOK_ENV) {
		/* closure environment (book 29.9): a hidden first parameter in
		 * the target's env register */
		get_token(ps);
		SigilType *ety = parse_sigil_type(ps);
		if (sigil_unalias(ety)->kind != STY_PTR)
			parse_err(ps, "env parameter must be a pointer");
		Token etok = expect_token(ps, TOK_TEMP);
		Ref eref = get_temp_ref(ps, etok.str_val, PCLS);
		record_temp_ty(ps, etok.str_val, ety);
		emit_instruction(ps, Opare, PCLS, eref, R, R);
		if (peek_token(ps).kind == TOK_COMMA)
			get_token(ps);
	}
	while (peek_token(ps).kind != TOK_RPAREN) {
		if (peek_token(ps).kind == TOK_ELLIPSIS) {
			/* a variadic function: `vastart` reads the rest */
			get_token(ps);
			ps->cur_fn->vararg = 1;
			if (peek_token(ps).kind != TOK_RPAREN)
				parse_err(ps, "'...' must be the last parameter");
			break;
		}
		SigilType *pty = parse_sigil_type(ps);
		Token ptok = expect_token(ps, TOK_TEMP);
		Ref pref = get_temp_ref(ps, ptok.str_val, pty->qbe_cls);
		record_temp_ty(ps, ptok.str_val, pty);
		if (gflag)
			dwarf_fn_var(ps->cur_fn->dbg, ptok.str_val, 1,
				ptr_ty_id(pty));
		if (sigil_is_mem(pty)) {
			emit_instruction(ps, Oparc, PCLS, pref, TYPE(sigil_qbe_ty(pty)), R);
		} else {
			emit_instruction(ps, Opar, pty->qbe_cls, pref, R, R);
		}
		if (peek_token(ps).kind == TOK_COMMA)
			get_token(ps);
	}
	expect_token(ps, TOK_RPAREN);
	expect_token(ps, TOK_LBRACE);

	while (peek_token(ps).kind != TOK_RBRACE && peek_token(ps).kind != TOK_EOF) {
		skip_newlines(ps);
		if (peek_token(ps).kind == TOK_RBRACE)
			break;
		parse_sigil_instruction(ps);
		skip_newlines(ps);
	}
	expect_token(ps, TOK_RBRACE);

	close_current_blk(ps);
	if (gflag && ps->cur_fn->dbg) {
		/* prologue and epilogue .loc (D3): with `loc`, the function's
		 * first and last Sigma statements */
		int dl, dc;
		dbg_position(ps, &dl, &dc);
		ps->cur_fn->dbg->lastline = dl;
		ps->cur_fn->dbg->lastfile = (uint)dc >> DBG_FILE_SHIFT;
		ps->cur_fn->dbg->file = ps->cur_fn->dbg->lastfile;
		if (srcpos_line(1) > 0) {
			ps->cur_fn->dbg->line = (int)srcpos_line(1);
			ps->cur_fn->dbg->file = srcpos_gasfile(ps, srcpos_file_id(1));
		}
	}
	lower_wide_phis(ps);
	lower_wide_slots(ps);

	ps->cur_fn->mem = vnew(0, sizeof ps->cur_fn->mem[0], PFn);
	ps->cur_fn->nmem = 0;
	ps->cur_fn->nblk = ps->fb->n;
	ps->cur_fn->rpo = vnew(ps->fb->n, sizeof ps->cur_fn->rpo[0], PFn);
	for (Blk *b = ps->cur_fn->start; b; b = b->link)
		b->dlink = 0;

	ns_clear(&ps->fb->labels);
	ps->fb = 0; /* fbs ends with this call */
	sigil_parsing = 0;
	ps->parsing_fn = 0;
	ps->sink->func(ps->sink, ps->cur_fn);
	/* top-level items after it have no Sigma position */
	srcpos_fn_begin();
	emit_wide_consts(ps);
}

static void parse_sigil_file(Parser *ps, FILE *f, char *path);

/* Main sigIL Parser Entry Point */
SigilUnit *
sigil_unit_new(void)
{
	SigilUnit *unit = emalloc(sizeof *unit);

	memset(unit, 0, sizeof *unit);
	return unit;
}

void
parse_sigil(SigilUnit *unit, FILE *f, char *path, Sink *sink, ParseMode mode)
{
	Parser p = {0}, *ps = &p;

	ps->unit = unit;
	ps->pmode = mode;
	ps->sink = sink;
	parse_sigil_file(ps, f, path);
	free(ps->src_buf);
	sm_reset(&ps->temp_ty_idx);
	sm_reset(&ps->tmp_idx);
	if (ps->temp_ty_tab)
		vfree(ps->temp_ty_tab);
}

static void
parse_sigil_file(Parser *ps, FILE *f, char *path)
{
	srcpos_reset();
	memset(ps->src_gasfile, 0, sizeof ps->src_gasfile);
	if (gflag) {
		ps->sink->dbgfile(ps->sink, path);
		ps->sigil_gasfile = emitdbgcur();
	}
	ps->src_file = f;
	{
		size_t cap = 1 << 16, n = 0, r;
		struct stat sb;
		char *took;

		free(ps->src_buf);
		ps->src_buf = 0;
		/* inl_reorder's text: taken over, not copied */
		if ((took = inl_reorder_take(f, &n))) {
			ps->src_buf = (unsigned char *)took;
			ps->src_p = ps->src_buf;
			ps->src_end = ps->src_buf + n;
			goto read;
		}
		/* a file: its size, so the buffer is not doubled past it */
		if (fstat(fileno(f), &sb) == 0 && S_ISREG(sb.st_mode)
		&& sb.st_size > 0 && (uint64_t)sb.st_size < SIZE_MAX / 2)
			cap = (size_t)sb.st_size + 1;
		ps->src_buf = emalloc(cap);
		while ((r = fread(ps->src_buf + n, 1, cap - n, f)) > 0) {
			n += r;
			if (n == cap) {
				unsigned char *nb = emalloc(cap * 2);
				memcpy(nb, ps->src_buf, n);
				free(ps->src_buf);
				ps->src_buf = nb;
				cap *= 2;
			}
		}
		ps->src_p = ps->src_buf;
		ps->src_end = ps->src_buf + n;
	}
read:
	ps->src_path = path;
	sigil_input = path;
	ps->src_line = 1;
	ps->src_rawline = 1;
	ps->src_col = 0;
	ps->src_peek_char = EOF;
	ps->has_peek = false;
	ps->last_dbg_line = -1;
	ps->last_dbg_col = -1;

	if (!typ) {
		ntyp = 0;
		typ = vnew(0, sizeof typ[0], PHeap);
	}

	sigil_init_types(&ps->unit->types);
	ps->sigil_consts = NULL;

	for (;;) {
		skip_newlines(ps);
		Token t = get_token(ps);
		if (t.kind == TOK_EOF)
			break;

		switch (t.kind) {
		case TOK_TYPE:
			parse_sigil_type_def(ps);
			break;
		case TOK_CONST:
			parse_sigil_const(ps);
			break;
		case TOK_DATA:
			parse_sigil_data(ps, 0);
			break;
		case TOK_IDENT: {
			if (strcmp(t.str_val, "avail") == 0 && ps->pmode == PM_Avail) {
				/* --avail input: `avail type|const ...`, `avail pub func ...` */
				Token next = get_token(ps);
				if (next.kind == TOK_TYPE)
					parse_sigil_type_def(ps);
				else if (next.kind == TOK_CONST)
					parse_sigil_const(ps);
				else if (next.kind == TOK_PUB && get_token(ps).kind == TOK_FUNC)
					parse_sigil_func(ps, true);
				else
					parse_err(ps, "expected type, const or pub func after 'avail'");
				break;
			}
			if (strcmp(t.str_val, "section") == 0) {
				parse_sym_attr(ps, "section");
				break;
			}
			if (strcmp(t.str_val, "file") == 0) {
				/* `file <id> "<path>"`: a Sigma source file for `loc` */
				Token id = expect_token(ps, TOK_INT);
				Token pathtok = expect_token(ps, TOK_STR);
				switch (srcpos_file(id.int_val, (int64_t)(intptr_t)pathtok.str_val)) {
				case SP_OK:
					break;
				case SP_BAD_ID:
					parse_err(ps, "file id %" PRId64 " is out of range (1 to %d)", id.int_val, SRCPOS_MAXFILE - 1);
				case SP_REDECLARED:
					parse_err(ps, "file %" PRId64 " is already declared with another path", id.int_val);
				case SP_FULL:
					parse_err(ps, "too many source file paths (64 KiB of them)");
				case SP_BAD_ESCAPE:
					parse_err(ps, "file paths allow only the escapes \\\\ and \\\"");
				default:
					parse_err(ps, "file %" PRId64 " needs a non-empty quoted path", id.int_val);
				}
				break;
			}
			/* data modifiers: `thread` (thread-local), `static` (local
			 * to the object: not exported), `common` (a C tentative
			 * definition), in any order; `thread @x` alone declares a
			 * thread-local defined elsewhere */
			int flags = 0;
			Token next = t;
			for (;;) {
				if (next.kind == TOK_IDENT && next.str_val
				&& strcmp(next.str_val, "thread") == 0)
					flags |= 1;
				else if (next.kind == TOK_IDENT && next.str_val
				&& strcmp(next.str_val, "static") == 0)
					flags |= 2;
				else if (next.kind == TOK_IDENT && next.str_val
				&& strcmp(next.str_val, "common") == 0)
					flags |= 4;
				else
					break;
				next = get_token(ps);
			}
			if (!flags)
				parse_err(ps, "unexpected top-level item '%s'", t.str_val);
			if (next.kind == TOK_DATA)
				parse_sigil_data(ps, flags);
			else if (next.kind == TOK_GLOBAL && flags == 1)
				tls_sym_add(ps, next.str_val);
			else
				parse_err(ps, "expected 'data'%s after a data modifier",
					flags == 1 ? " or a @symbol" : "");
			break;
		}
		case TOK_PUB: {
			Token next = get_token(ps);
			if (next.kind == TOK_FUNC)
				parse_sigil_func(ps, true);
			else
				parse_err(ps, "expected 'func' after 'pub'");
			break;
		}
		case TOK_WEAK: {
			/* weak func: one definition per object that uses it; the
			 * linker keeps one (generic instances, book 18.12.3) */
			if (peek_token(ps).kind == TOK_GLOBAL) {
				parse_sym_attr(ps, "weak");
				break;
			}
			Token next = get_token(ps);
			if (next.kind == TOK_FUNC)
				parse_sigil_func(ps, 2);
			else
				parse_err(ps, "expected 'func' after 'weak'");
			break;
		}
		case TOK_ALIGN:
			parse_sym_attr(ps, "align");
			break;
		case TOK_FUNC:
			parse_sigil_func(ps, false);
			break;
		case TOK_NOINLINE: {
			/* noinline [pub|weak] func: never copied into a caller
			 * (inline.c), for code whose calls are the point */
			Token next = get_token(ps);
			int how = next.kind == TOK_PUB ? 1 : next.kind == TOK_WEAK ? 2 : 0;
			if (how)
				next = get_token(ps);
			if (next.kind != TOK_FUNC)
				parse_err(ps, "expected 'func' after 'noinline'");
			inl_noinline = 1;
			parse_sigil_func(ps, how);
			inl_noinline = 0;
			break;
		}
		default:
			parse_err(ps, "unexpected top-level item '%s'", t.str_val ? t.str_val : "symbol");
			break;
		}
	}
}

/* End of compilation: if any sigIL input lowered a wide op, compile the
 * helper prelude (sigil_wide.c) once into the same output. */
void
sigil_finish(SigilUnit *unit, Sink *sink)
{
	FILE *f;

	if (!unit->wide_used || unit->in_prelude)
		return;
	unit->in_prelude = 1;
	f = fmemopen((void *)sigil_wide_prelude, strlen(sigil_wide_prelude), "r");
	if (!f)
		die("cannot open the wide-integer helper prelude");
	parse_sigil(unit, f, "<sigil-wide-helpers>", sink, PM_Normal);
	fclose(f);
}
