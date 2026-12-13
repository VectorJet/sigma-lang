/* ═══════════════════════════════════════════════════════════════════════════
 * zork_error_handlers.c — Consolidated Zork Protocol diagnostic module
 *
 *  Single C module holding EVERYTHING the Zork Protocol does: source
 *  registry + snippet/caret diagnostics, EOF/unclosed/context reporters,
 *  the const-fold evaluator, and the semantic + codegen error/warning
 *  reporters. Replaces the three old modules (zork.c, zork_context.c,
 *  zork_semantic.c) with identical behavior and an identical exported
 *  symbol set, so the assembly link is unaffected.
 *
 *  API + phase/kind enums live in zork_error_handlers.h (single source
 *  of truth; tools/gen_zork_ids.c emits sigc/zork_ids.inc from it at
 *  build time).
 * ═══════════════════════════════════════════════════════════════════════════ */
#include "zork_helpers.h"
#include "zork_error_handlers.h"
/* ═══ Section 1 — Parser-side error reporter (formerly zork.c) ═════════════ */

/* ── Forward declarations from zork_context.c ────────────────────────── */
void zork_ctx_set_source(const char *src, long len);
void zork_report_eof_context(int eof_line, int eof_col);
/* expected-enum → text (defined after zork_emit_parse) */
static const char *zk_exp_text(int exp);

/* ── Token layout (must match lexer.s Token struc — 24 bytes) ─────────────
 *   +0  int32  type
 *   +4  int32  line
 *   +8  int32  col
 *   +12 int32  len
 *   +16 int64  val  (pointer to raw text for identifiers/strings; integer value otherwise)
 */
typedef struct {
    int32_t  type;
    int32_t  line;
    int32_t  col;
    int32_t  len;
    uint64_t val;
} Token;

/* ── Token type constants (mirror lexer.s) ─────────────────────────────── */
#define TT_EOF         0
#define TT_INT         1
#define TT_FLOAT       2
#define TT_STRING      3
#define TT_IDENTIFIER  4
#define TT_DECLARE    10
#define TT_FUNC       11
#define TT_STORE      12
#define TT_EXPR       13
#define TT_OP         14
#define TT_EVAL       15
#define TT_PRED       16
#define TT_LIMIT      17
#define TT_BASE       18
#define TT_USE        19
#define TT_CONST      20
#define TT_MUT        21
#define TT_VAR        22
#define TT_RETURN     23
#define TT_HALT       24
#define TT_SET        25
#define TT_OF         26
#define TT_SIZE       27
#define TT_OVER       28
#define TT_WRT        29
#define TT_TO         30
#define TT_AS         31
#define TT_TRUE       32
#define TT_FALSE      33
#define TT_NULL       34
#define TT_VOID       35
#define TT_SYM        36
#define TT_NUM        37
#define TT_ANY        38
#define TT_BOOL_KW    39
#define TT_INT_KW     40
#define TT_FLOAT_KW   41
#define TT_STR_KW     42
#define TT_COMPLEX_KW 43
#define TT_VEC_KW     44
#define TT_MATRIX_KW  45
#define TT_TENSOR_KW  46
#define TT_UNKNOWN    47
#define TT_INFTY      48
#define TT_LBRACKET   50
#define TT_RBRACKET   51
#define TT_LBRACE     52
#define TT_RBRACE     53
#define TT_LPAREN     54
#define TT_RPAREN     55
#define TT_SEMI       56
#define TT_DOT        57
#define TT_COMMA      58
#define TT_ARROW      59
#define TT_AT         60
#define TT_PLUS       70
#define TT_MINUS      71
#define TT_STAR       72
#define TT_SLASH      73
#define TT_PERCENT    74
#define TT_CARET      75
#define TT_EQ         76
#define TT_EQEQ       77
#define TT_NEQ        78
#define TT_LT         79
#define TT_GT         80
#define TT_LTE        81
#define TT_GTE        82
#define TT_PLUS_EQ    83
#define TT_MINUS_EQ   84
#define TT_BANG       85
#define TT_AMP        86
#define TT_PIPE       87
#define TT_OR         88
#define TT_AND        89
#define TT_SHL        103
#define TT_SHR        104
#define TT_TILDE      105
#define TT_AMP_EQ     106
#define TT_PIPE_EQ    107
#define TT_CARET_EQ   108
#define TT_SHL_EQ     109
#define TT_SHR_EQ     110
#define TT_ADDR       90
#define TT_DEREF      91
#define TT_BYTE_KW    92
#define TT_BREAK      93
#define TT_IF         94
#define TT_ELIF       95
#define TT_ELSE       96
#define TT_PUBLIC     97
#define TT_PRIVATE    98
#define TT_NEWLINE    99
#define TT_PTR_KW    100
#define TT_DOUBLE_COLON 101

/* ── Global state ─────────────────────────────────────────────────────────── */

/* Set by zork_set_source() / zork_use_source() — the ACTIVE source text for
 * snippet extraction. The main file is source 0; spliced modules register
 * their own buffers (zork_register_source) and the parser switches the
 * active source as it consumes TT_MODULE markers, so error snippets always
 * render the file the offending token actually came from. */
/* NOTE: non-static so zork_semantic.c can access them too */
const char *g_source     = (void*)0;
long        g_source_len = 0;

/* ── Source registry (per-file source identity) ──────────────────────────
 *   id 0   = the main file (registered by zork_set_source)
 *   id >=1 = each spliced module file, registered by main.s via
 *            zork_register_source() right after mmap
 * The parser.s TT_MODULE marker handler calls zork_use_source(id) with the
 * marker's .line field, keeping g_source/g_source_len (and the EOF-context
 * reporter's source) pointing at the file the next tokens came from. */
#define MAX_SOURCES 64

typedef struct {
    const char *ptr;
    long        len;
    char        path[256];
} SrcDesc;

static SrcDesc    g_srcs[MAX_SOURCES];
static int        g_src_cnt = 1;          /* slot 0 = main file */
static const char *g_curr_path = (void*)0;

/* Bounded copy of a display path into a registry slot. */
static void _src_set_path(SrcDesc *d, const char *path) {
    int i = 0;
    if (path) {
        while (path[i] && i < 255) { d->path[i] = path[i]; i++; }
    }
    d->path[i] = 0;
}

/* Print the active source's display path, or "<source>" when unknown. */
void zork_print_src_label(void) {
    if (g_curr_path && g_curr_path[0]) zork_puts(2, g_curr_path);
    else zork_puts(2, "<source>");
}

/* Set by parser.s before calling report_parse_error():
 *   g_curr_token_ptr → pointer to the current Token struct
 *   g_err_msg        → null-terminated C string describing what was expected
 *                      (may be NULL for a generic "unexpected token" message)
 */
Token       *g_curr_token_ptr = (void*)0;
const char  *g_err_msg        = (void*)0;   /* legacy — retained for link compat */
int          g_parse_expected = 0;          /* parser "expected ..." enum */

/* parse_error_occurred is defined as a .bss byte in parser.s;
 * we declare it extern so we can set it from C too. */
extern char parse_error_occurred;

/* ── Internal helpers (now provided by zork_helpers.h) ─────────────────────── */

/* Return a human-readable name for a token type */
static const char *token_type_name(int32_t type) {
    switch (type) {
        case TT_EOF:         return "end of file";
        case TT_INT:         return "integer literal";
        case TT_FLOAT:       return "float literal";
        case TT_STRING:      return "string literal";
        case TT_IDENTIFIER:  return "identifier";
        case TT_DECLARE:     return "keyword 'declare'";
        case TT_FUNC:        return "keyword 'func'";
        case TT_STORE:       return "keyword 'store'";
        case TT_EXPR:        return "keyword 'expr'";
        case TT_OP:          return "keyword 'op'";
        case TT_EVAL:        return "keyword 'eval'";
        case TT_PRED:        return "keyword 'pred'";
        case TT_LIMIT:       return "keyword 'limit'";
        case TT_BASE:        return "keyword 'base'";
        case TT_USE:         return "keyword 'use'";
        case TT_CONST:       return "keyword 'const'";
        case TT_MUT:         return "keyword 'mut'";
        case TT_VAR:         return "keyword 'var'";
        case TT_RETURN:      return "keyword 'return'";
        case TT_HALT:        return "keyword 'halt'";
        case TT_SET:         return "keyword 'set'";
        case TT_OF:          return "keyword 'of'";
        case TT_SIZE:        return "keyword 'size'";
        case TT_OVER:        return "keyword 'over'";
        case TT_WRT:         return "keyword 'wrt'";
        case TT_TO:          return "keyword 'to'";
        case TT_AS:          return "keyword 'as'";
        case TT_TRUE:        return "keyword 'true'";
        case TT_FALSE:       return "keyword 'false'";
        case TT_NULL:        return "keyword 'null'";
        case TT_VOID:        return "keyword 'void'";
        case TT_SYM:         return "keyword 'sym'";
        case TT_NUM:         return "keyword 'num'";
        case TT_ANY:         return "keyword 'any'";
        case TT_BOOL_KW:     return "type 'bool'";
        case TT_INT_KW:      return "type 'int'";
        case TT_FLOAT_KW:    return "type 'float'";
        case TT_STR_KW:      return "type 'str'";
        case TT_COMPLEX_KW:  return "type 'complex'";
        case TT_VEC_KW:      return "type 'vec'";
        case TT_MATRIX_KW:   return "type 'matrix'";
        case TT_TENSOR_KW:   return "type 'tensor'";
        case TT_UNKNOWN:     return "keyword 'unknown'";
        case TT_INFTY:       return "keyword 'infty'";
        case TT_ADDR:        return "keyword 'addr'";
        case TT_DEREF:       return "keyword 'deref'";
        case TT_BYTE_KW:     return "type 'byte'";
        case TT_BREAK:       return "keyword 'break'";
        case TT_IF:          return "keyword 'if'";
        case TT_ELIF:        return "keyword 'elif'";
        case TT_ELSE:        return "keyword 'else'";
        case TT_PUBLIC:      return "keyword 'public'";
        case TT_PRIVATE:     return "keyword 'private'";
        case TT_PTR_KW:      return "type 'ptr'";
        case TT_LBRACKET:    return "'['";
        case TT_RBRACKET:    return "']'";
        case TT_LBRACE:      return "'{'";
        case TT_RBRACE:      return "'}'";
        case TT_LPAREN:      return "'('";
        case TT_RPAREN:      return "')'";
        case TT_SEMI:        return "';'";
        case TT_DOT:         return "'.'";
        case TT_COMMA:       return "','";
        case TT_ARROW:       return "'->'";
        case TT_AT:          return "'@'";
        case TT_PLUS:        return "'+'";
        case TT_MINUS:       return "'-'";
        case TT_STAR:        return "'*'";
        case TT_SLASH:       return "'/'";
        case TT_PERCENT:     return "'%'";
        case TT_CARET:       return "'^'";
        case TT_EQ:          return "'='";
        case TT_EQEQ:        return "'=='";
        case TT_NEQ:         return "'!='";
        case TT_LT:          return "'<'";
        case TT_GT:          return "'>'";
        case TT_LTE:         return "'<='";
        case TT_GTE:         return "'>='";
        case TT_PLUS_EQ:     return "'+='";
        case TT_MINUS_EQ:    return "'-='";
        case TT_BANG:        return "'!'";
        case TT_AMP:         return "'&'";
        case TT_PIPE:        return "'|'";
        case TT_OR:          return "'||'";
        case TT_AND:         return "'&&'";
        case TT_SHL:         return "'<<'";
        case TT_SHR:         return "'>>'";
        case TT_TILDE:       return "'~'";
        case TT_AMP_EQ:      return "'&='";
        case TT_PIPE_EQ:     return "'|='";
        case TT_CARET_EQ:    return "'^='";
        case TT_SHL_EQ:      return "'<<='";
        case TT_SHR_EQ:      return "'>>='";
        case TT_NEWLINE:     return "newline";
        default:             return "unknown token";
    }
}

static int zork_startswith(const char *s, const char *prefix) {
    while (*prefix) {
        if (*s++ != *prefix++) return 0;
    }
    return 1;
}

static int token_is_reserved_keyword(int32_t type) {
    return (type >= TT_DECLARE && type <= TT_INFTY) ||
           (type >= TT_ADDR && type <= TT_PRIVATE) ||
           type == TT_PTR_KW;
}

static int token_is_type_keyword(int32_t type) {
    return (type >= TT_VOID && type <= TT_INFTY) ||
           type == TT_BYTE_KW || type == TT_PTR_KW;
}

static int reserved_keyword_is_identifier_misuse(const Token *tok) {
    if (!tok || !token_is_reserved_keyword(tok->type)) return 0;
    if (!token_is_type_keyword(tok->type) || !tok->val) return 1;

    /* A type keyword followed by '[' may be unsupported type-first parameter
     * syntax (for example vec[float][u]), not an attempted identifier. */
    const char *next = (const char *)(uintptr_t)tok->val + tok->len;
    while (*next == ' ' || *next == '\t' || *next == '\r' || *next == '\n')
        next++;
    return *next != '[';
}

/*
 * zork_narrative — maps the error message string to a Zork-style explanation.
 * Returns an additional hint line, or NULL if no hint is available.
 *
 * Message strings from parser.s:
 *   "expected ';'"    "expected '['"   "expected ']'"   "expected '{'"
 *   "expected '}'"   "expected '('"   "expected ')'"   "expected '='"
 *   "expected '->'"  "expected identifier"             "expected ','
 *   "expected type"  "unexpected end of file"
 */
static const char *zork_narrative(const char *msg, int32_t actual_type) {
    if (!msg || msg[0] == '\0') {
        /* Generic unexpected token */
        switch (actual_type) {
            case TT_SEMI:
                return "A semicolon appears at a position where the grammar does\n"
                       "  [Zork] not expect one. In Sigma, semicolons terminate\n"
                       "  [Zork] statements, but not every construct requires one here.\n";
            case TT_EOF:
                return "The source file ended before the parser completed its\n"
                       "  [Zork] analysis. A closing '}', ']', or ';' may be missing.\n";
            case TT_RBRACE:
                return "An unexpected '}' was encountered. The block may contain\n"
                       "  [Zork] an extra closing brace, or a statement may be\n"
                       "  [Zork] missing before this point.\n";
            default:
                return "The parser encountered a token it did not expect at this\n"
                       "  [Zork] position. Review the surrounding syntax in the\n"
                       "  [Zork] specification (§2–§3).\n";
        }
    }

    /* expected ';' */
    if (zork_startswith(msg, "expected ';'")) {
        switch (actual_type) {
            case TT_EOF:
                return "The statement is not terminated; the file ended first.\n"
                       "  [Zork] Add ';' at the very end of the statement.\n";
            case TT_RBRACE:
                return "The block was closed before this statement was terminated.\n"
                       "  [Zork] Every statement inside a block must end with ';'.\n"
                       "  [Zork] Add ';' before the closing '}'.\n";
            default:
                return "Each statement in Sigma must end with a semicolon (';').\n"
                       "  [Zork] Write ';' at this position, before the next token.\n";
        }
    }

    /* expected '[' */
    if (zork_startswith(msg, "expected '['")) {
        return "Sigma uses brackets for argument slots and type parameters.\n"
               "  [Zork] The grammar at this position expects an opening '[':\n"
               "  [Zork]   const[int][name] = value;\n"
               "  [Zork]   declare func[name(params)] return[type] { ... }\n";
    }

    /* expected ']' */
    if (zork_startswith(msg, "expected ']'")) {
        return "A closing ']' is missing. Every '[' must have a matching ']'.\n"
               "  [Zork] Locate the unmatched '[' and close it at this position.\n";
    }

    /* expected '{' */
    if (zork_startswith(msg, "expected '{'")) {
        return "A block body is expected at this position. In Sigma, the body\n"
               "  [Zork] of a function, op, or limit must be wrapped in braces: { ... }.\n";
    }

    /* expected '}' */
    if (zork_startswith(msg, "expected '}'")) {
        return "The block is not closed. Every '{' that opens a body\n"
               "  [Zork] must have a corresponding '}'. Add it at this position.\n";
    }

    /* expected identifier */
    if (zork_startswith(msg, "expected identifier")) {
        return "An identifier is expected at this position.\n"
               "  [Zork] Identifiers begin with a letter or underscore and\n"
               "  [Zork] contain only letters, digits, and underscores.\n"
               "  [Zork] A reserved keyword or punctuation mark was provided instead.\n";
    }

    /* expected '=' */
    if (zork_startswith(msg, "expected '='")) {
        return "An assignment '=' is expected at this position.\n"
               "  [Zork] Sigma uses '=' for binding: const[type][name] = expr;\n"
               "  [Zork] Use '==' for equality comparison within expressions.\n";
    }

    /* expected '->' */
    if (zork_startswith(msg, "expected '->'")) {
        return "A '->' arrow is expected at this position (logical implication).\n"
               "  [Zork] Example: pred[bool][cond] -> { ... }\n"
               "  [Zork] The Unicode arrow '\xe2\x86\x92' (U+2192) is also accepted.\n";
    }

    /* expected type */
    if (zork_startswith(msg, "expected type")) {
        return "A type expression is expected at this position.\n"
               "  [Zork] Built-in scalars: int, float, bool, str, byte, any, void.\n"
               "  [Zork] Compound forms:   vec[int],  int|str  (union type).\n";
    }

    /* namespace path exceeds maximum depth */
    if (zork_startswith(msg, "namespace path exceeds maximum depth")) {
        return "Namespace paths in Sigma are limited to three levels.\n"
               "  [Zork] For example, 'std.io.fmt' is valid, but 'a.b.c.d' is not.\n"
               "  [Zork] Use a 'use' alias to shorten the path: use[a.b.c.d] as d;\n";
    }

    /* unexpected end of file */
    if (zork_startswith(msg, "unexpected end of file")) {
        return "The file ended before the parser could finish.\n"
               "  [Zork] A closing '}', ']', or ';' is likely missing.\n";
    }

    /* expected '(' or ')' */
    if (zork_startswith(msg, "expected '('") || zork_startswith(msg, "expected ')'")) {
        return "A parenthesis is expected at this position.\n"
               "  [Zork] In Sigma, parentheses are used only for parameter lists\n"
               "  [Zork] and expression grouping.\n";
    }

    /* expected ',' */
    if (zork_startswith(msg, "expected ','")) {
        return "A comma separator ',' is expected between items in a list.\n";
    }

    return (void*)0;  /* no special hint */
}

/*
 * Print one line of source + a caret pointing at column `col` (1-based).
 * The line is taken from g_source by scanning to the given line number.
 */
static void print_source_snippet(int line, int col) {
    if (!g_source || g_source_len <= 0) return;

    /* Walk to the target line */
    long pos   = 0;
    int  cur_l = 1;
    while (cur_l < line && pos < g_source_len) {
        if (g_source[pos] == '\n') cur_l++;
        pos++;
    }

    /* Find end of this line */
    long line_start = pos;
    long line_end   = pos;
    while (line_end < g_source_len && g_source[line_end] != '\n') {
        line_end++;
    }

    long line_len = line_end - line_start;
    if (line_len <= 0) return;

    /* Print 4-space indent + the source line */
    zork_write(2, "    ", 4);
    zork_write(2, &g_source[line_start], line_len);
    zork_write(2, "\n", 1);

    /* Print the caret line: 4 spaces + (col-1) spaces + ^ */
    zork_write(2, "    ", 4);
    int caret_pos = (col > 0) ? (col - 1) : 0;
    /* Cap so we don't go past the line */
    if (caret_pos > (int)line_len) caret_pos = (int)line_len;
    for (int i = 0; i < caret_pos; i++) {
        /* Preserve tabs to keep alignment correct */
        char ch = (g_source[line_start + i] == '\t') ? '\t' : ' ';
        zork_write(2, &ch, 1);
    }
    zork_write(2, "^\n", 2);
}

/* ── Forward declarations ──────────────────────────────────────────────── */
void sem_print_ident(const char *ptr);

/* ═══════════════════════════════════════════════════════════════════════════
 * zork_eval_const_expr — constant expression evaluator
 *
 * Called from parser.s after parsing a vec size expression. Recursively
 * evaluates constant AST expressions (integer literals, const references,
 * and binary arithmetic: +, -, *, /, %). Returns the int64_t result.
 *
 * If the expression cannot be evaluated (unknown identifier, unsupported
 * operator, etc.), it sets parse_error_occurred and returns 0.
 * ═══════════════════════════════════════════════════════════════════════════ */

/* AST node type constants (must match sigma/ast.s) */
#define AST_UNARY_EXPR   21
#define AST_INT_LIT      22
#define AST_BINARY_EXPR  20
#define AST_IDENTIFIER   25
#define AST_CONST_BIND   12

/* Operator token constants (must match sigma/parser.s) */
#define TT_PLUS    70
#define TT_MINUS   71
#define TT_STAR    72
#define TT_SLASH   73
#define TT_PERCENT 74

/* Compare two identifiers given as raw source text pointers.
 * Identifiers terminate at the first non-identifier character
 * (letter, digit, or underscore). Walks both simultaneously. */
static int _ident_eq(const char *a, const char *b) {
    if (!a || !b) return 0;
    while (1) {
        int aok = ((*a >= 'a' && *a <= 'z') || (*a >= 'A' && *a <= 'Z') ||
                   (*a >= '0' && *a <= '9') || *a == '_');
        int bok = ((*b >= 'a' && *b <= 'z') || (*b >= 'A' && *b <= 'Z') ||
                   (*b >= '0' && *b <= '9') || *b == '_');
        if (!aok && !bok) return 1;  /* both ended — equal */
        if (aok != bok) return 0;    /* one ended before the other */
        if (*a != *b) return 0;      /* characters differ */
        a++; b++;
    }
}

/* Recursive helper: evaluate a single AST node */
static int64_t _eval_const_node(void *node, void *program_node) {
    if (!node) {
        zork_puts(2, "[Zork][Parse] error[P031]: Null node in a constant expression\n");
        parse_error_occurred = 1;
        return 0;
    }

    int32_t type = *(int32_t *)node;

    /* AST_INT_LIT: +16 = qword value */
    if (type == AST_INT_LIT) {
        return *(int64_t *)((char *)node + 16);
    }

    /* AST_IDENTIFIER: +16 = char* name_ptr — look up const binding in program body */
    if (type == AST_IDENTIFIER) {
        const char *name = *(const char **)((char *)node + 16);
        void *body_ptr  = *(void **)((char *)program_node + 16);
        int64_t body_cnt = *(int64_t *)((char *)program_node + 24);
        int64_t i;
        for (i = 0; i < body_cnt; i++) {
            void *child = ((void **)body_ptr)[i];
            if (!child) continue;
            if (*(int32_t *)child == AST_CONST_BIND) {
                const char *cname = *(const char **)((char *)child + 24);
                if (_ident_eq(name, cname)) {
                    void *val_ptr = *(void **)((char *)child + 32);
                    return _eval_const_node(val_ptr, program_node);
                }
            }
        }
        zork_puts(2, "[Zork][Parse] error[P031]: Undefined constant: ");
        if (name) { sem_print_ident(name); }
        zork_puts(2, "\n");
        parse_error_occurred = 1;
        return 0;
    }

    /* AST_BINARY_EXPR: +4 = dword op_type, +8 = left_ptr, +16 = right_ptr */
    if (type == AST_BINARY_EXPR) {
        int32_t op   = *(int32_t *)((char *)node + 4);
        void   *left  = *(void **)((char *)node + 8);
        void   *right = *(void **)((char *)node + 16);
        int64_t lv = _eval_const_node(left,  program_node);
        if (parse_error_occurred) return 0;
        int64_t rv = _eval_const_node(right, program_node);
        if (parse_error_occurred) return 0;
        switch (op) {
            case TT_PLUS:    return lv + rv;
            case TT_MINUS:   return lv - rv;
            case TT_STAR:    return lv * rv;
            case TT_SLASH:
                if (rv == 0) {
                    zork_puts(2, "[Zork][Parse] error[P031]: Division by zero in a constant expression\n");
                    parse_error_occurred = 1;
                    return 0;
                }
                return lv / rv;
            case TT_PERCENT:
                if (rv == 0) {
                    zork_puts(2, "[Zork][Parse] error[P031]: Modulo by zero in a constant expression\n");
                    parse_error_occurred = 1;
                    return 0;
                }
                return lv % rv;
            case TT_AMP:     return lv & rv;
            case TT_PIPE:    return lv | rv;
            case TT_CARET:   return lv ^ rv;
            case TT_SHL:     return lv << (rv & 63);
            case TT_SHR:     return lv >> (rv & 63);
            default:
                zork_puts(2, "[Zork][Parse] error[P031]: Unsupported operator in a constant expression\n");
                parse_error_occurred = 1;
                return 0;
        }
    }

    /* AST_UNARY_EXPR: +4 = dword op_type, +16 = operand ptr */
    if (type == AST_UNARY_EXPR) {
        int32_t op   = *(int32_t *)((char *)node + 4);
        void   *operand = *(void **)((char *)node + 16);
        int64_t v = _eval_const_node(operand, program_node);
        if (parse_error_occurred) return 0;
        if (op == TT_MINUS) return -v;
        if (op == TT_TILDE) return ~v;
        zork_puts(2, "[Zork][Parse] error[P031]: Unsupported unary operator in a constant expression\n");
        parse_error_occurred = 1;
        return 0;
    }

    zork_puts(2, "[Zork][Parse] error[P031]: Unsupported node type in a constant expression\n");
    parse_error_occurred = 1;
    return 0;
}

/* Public API: evaluate a constant AST expression to an int64 value.
 * node: AST expression node pointer
 * program_node: AST_PROGRAM node pointer (for const table lookups)
 * Returns the evaluated value. On error, sets parse_error_occurred and returns 0.
 * Declared as a global symbol so parser.s can call it. */
int64_t zork_eval_const_expr(void *node, void *program_node) {
    return _eval_const_node(node, program_node);
}

/* ── Public API ──────────────────────────────────────────────────────────── */

/*
 * zork_set_source — must be called once after mmap / before lex_file.
 * Gives the error reporter a window into the raw source text so it can
 * extract source snippets for the caret diagnostics. Registers the main
 * file as source id 0 (the initial active source).
 */
void zork_set_source(const char *src, long len, const char *path) {
    g_srcs[0].ptr = src;
    g_srcs[0].len = len;
    _src_set_path(&g_srcs[0], path);
    g_curr_path    = g_srcs[0].path;
    g_source       = src;
    g_source_len   = len;
    /* Keep the context reporter in sync */
    zork_ctx_set_source(src, len);
}

/*
 * zork_register_source — register a spliced module's source buffer for
 * error-snippet extraction. Returns the new source id (1, 2, ...), or -1
 * if the registry is full. The caller (main.s) surfaces a clear D042
 * "too many sources" diagnostic and aborts — never silently maps an
 * overfull registry back to the main file.
 */
int zork_register_source(const char *src, long len, const char *path) {
    if (g_src_cnt >= MAX_SOURCES) return -1;
    int id = g_src_cnt++;
    g_srcs[id].ptr = src;
    g_srcs[id].len = len;
    _src_set_path(&g_srcs[id], path);
    return id;
}

/*
 * zork_use_source — switch the active source (g_source / g_source_len and
 * the EOF-context reporter's source) to a registered source id. Called by
 * parser.s when it consumes a TT_MODULE marker; id 0 is the main file.
 * G4 hardening: an out-of-range id is reported loudly and falls back to
 * source 0 (the main file) instead of silently pretending the id was valid.
 */
void zork_use_source(int id) {
    if (id < 0 || id >= g_src_cnt) {
        zork_puts(2, "\n[Zork][Driver] error[D042]: invalid source id (");
        zork_write_int(2, (long)id);
        zork_puts(2, ") — falling back to the main file\n");
        id = 0;
    }
    g_curr_path    = g_srcs[id].path;
    g_source       = g_srcs[id].ptr;
    g_source_len   = g_srcs[id].len;
    zork_ctx_set_source(g_source, g_source_len);
}

/* ── Node→source epoch map (G-step: module diagnostics fix) ──────────────
 * The AST arena is a monotonic bump allocator (parser.s ast_alloc), so a
 * node pointer falls between two consecutive ast_alloc_ptr snapshots.
 * parser.s calls zork_note_epoch() once at parse start (main file, id 0)
 * and again at every TT_MODULE marker switch; zork_source_of_node()
 * binary-searches the table to recover which file a semantic/codegen node
 * was parsed from, so diagnostics in spliced modules render the right
 * path + snippet instead of the stale main-file source. */
extern void *ast_alloc_ptr;   /* parser.s .bss — exported for C */

#define ZK_MAX_EPOCHS 512

typedef struct {
    void *top;          /* ast_alloc_ptr snapshot (end of this file's span) */
    int   source_id;
} ZkEpoch;

static ZkEpoch g_epochs[ZK_MAX_EPOCHS];
static int     g_epoch_cnt = 0;

void zork_note_epoch(int source_id) {
    /* parse_tokens() may be re-entered (the test harness compiles many files
     * in one process); parser_init rewinds ast_alloc_ptr to the pool base,
     * so a new top below the last recorded one means a fresh arena. Clear the
     * table then to keep the binary search's monotonicity invariant. */
    if (g_epoch_cnt > 0 &&
        (uintptr_t)ast_alloc_ptr < (uintptr_t)g_epochs[g_epoch_cnt - 1].top) {
        g_epoch_cnt = 0;
    }
    if (g_epoch_cnt >= ZK_MAX_EPOCHS) return;
    g_epochs[g_epoch_cnt].top       = ast_alloc_ptr;
    g_epochs[g_epoch_cnt].source_id = source_id;
    g_epoch_cnt++;
}

int zork_source_of_node(void *node) {
    if (!node || g_epoch_cnt == 0) return 0;
    uintptr_t n   = (uintptr_t)node;
    int lo = 0, hi = g_epoch_cnt - 1, ans = 0;
    while (lo <= hi) {
        int mid = (lo + hi) / 2;
        if ((uintptr_t)g_epochs[mid].top <= n) { ans = mid; lo = mid + 1; }
        else hi = mid - 1;
    }
    return g_epochs[ans].source_id;
}

/* ── F.6: AST slot extractors ──────────────────────────────────────────────
 * Only a handful of node kinds carry a parser-threaded source position
 * (dword line/col). Offsets mirror sigma/ast.s:
 *   AST_OP_SET_STMT (36) / AST_ASSIGN_EXPR (37)  → +32 line, +36 col
 *   AST_MATCH_STMT (45)                          → +56 line, +60 col
 * Every other kind returns 0 — the emitter then falls back to path-only
 * attribution ("0:0 → path only") for node-threaded sites. */
#define AST_OP_SET_STMT 36
#define AST_ASSIGN_EXPR  37
#define AST_MATCH_STMT   45

static int64_t node_pos_slot(const void *node, int is_col) {
    if (!node) return 0;
    int kind = *(const int32_t *)node;
    switch (kind) {
        case AST_OP_SET_STMT:
        case AST_ASSIGN_EXPR:
            return is_col ? *(const int32_t *)((const char *)node + 36)
                          : *(const int32_t *)((const char *)node + 32);
        case AST_MATCH_STMT:
            return is_col ? *(const int32_t *)((const char *)node + 60)
                          : *(const int32_t *)((const char *)node + 56);
        default:
            return 0;
    }
}

static int64_t zork_node_line(const void *node) { return node_pos_slot(node, 0); }
static int64_t zork_node_col (const void *node) { return node_pos_slot(node, 1); }

/* Print a path-only location line (" --> <file>", no line:col) — used when a
 * node resolves a source but its kind carries no parser-threaded position. */
static void print_path_only_c(void) {
    zork_puts(2, " --> ");
    zork_print_src_label();
    zork_puts(2, "\n");
}

/*
 * print_string_stderr — write a null-terminated string to fd 2.
 * Called from parser.s and semantic.s in place of the old NASM version.
 */
void print_string_stderr(const char *s) {
    zork_puts(2, s);
}

/*
 * sem_print_cstr — alias; semantic.s calls this name.
 */
void sem_print_cstr(const char *s) {
    zork_puts(2, s);
}

/*
 * write_int_stderr — write a signed integer to fd 2.
 * Called from parser.s in place of the old NASM version.
 */
void write_int_stderr(long n) {
    zork_write_int(2, n);
}

/*
 * sem_print_uint — write an unsigned int to fd 2.
 * Called from semantic.s.
 */
void sem_print_uint(unsigned int n) {
    zork_putuint(2, (unsigned long)n);
}

/*
 * sem_print_pos — print " (line N, col M)\n" to stderr.
 * Called from semantic.s.
 */
void sem_print_pos(int line, int col) {
    zork_puts(2, " (line ");
    zork_write_int(2, (long)line);
    zork_puts(2, ", col ");
    zork_write_int(2, (long)col);
    zork_puts(2, ")\n");
}

/*
 * sem_print_ident — print a raw identifier (walks until non-ident char).
 * Replaces the NASM sem_print_ident in semantic.s.
 */
void sem_print_ident(const char *ptr) {
    if (!ptr) return;
    long len = 0;
    while (ptr[len] &&
           ((ptr[len] >= 'a' && ptr[len] <= 'z') ||
            (ptr[len] >= 'A' && ptr[len] <= 'Z') ||
            (ptr[len] >= '0' && ptr[len] <= '9') ||
             ptr[len] == '_')) {
        len++;
    }
    if (len > 0) zork_write(2, ptr, len);
}

/*
 * report_parse_error — THE ZORK PROTOCOL.
 *
 * Called from parser.s wherever an error is detected. By then:
 *   - g_curr_token_ptr points to the offending token (set by NASM via rbx
 *     before the call — we receive rbx via a thin wrapper in parser.s)
 *   - g_parse_expected is the expected-token enum (zork_expected), or
 *     ZK_EXP_NONE for a generic "unexpected token" message
 *
 * Emits a multi-line, human-readable diagnostic:
 *
 *   [Zork][Parse] error[P001]: Syntax error
 *    --> <file>:<line>:<col>
 *     |
 *  31 |     expr result = x + y
 *     |                        ^
 *     = expected ';' after this statement
 *
 *   [Zork] The statement must be terminated with a semicolon.
 *          Every statement must end with ';'.
 *          ...
 */
static void zork_emit_parse(const zork_ctx *ctx) {
    (void)ctx;
    parse_error_occurred = 1;

    /* Consume + clear the expected enum up front: this runs on every path
     * (including the EOF delegation below), so the asm bridge no longer
     * needs to re-clear it after the call. */
    int exp = g_parse_expected;
    g_parse_expected = 0;

    Token *tok = g_curr_token_ptr;
    int line   = tok ? tok->line : 0;
    int col    = tok ? tok->col  : 0;
    int tt     = tok ? tok->type : TT_EOF;
    const char *msg = zk_exp_text(exp);
    int reserved_identifier = msg &&
        zork_startswith(msg, "expected identifier") &&
        reserved_keyword_is_identifier_misuse(tok);

    /* ── Delegate EOF errors to the context reporter for richer output ── */
    if (tt == TT_EOF) {
        zork_report_eof_context(line > 0 ? line : 1, col > 0 ? col : 1);
        return;
    }

    /* ── Header line ─────────────────────────────────────────────────── */
    zork_write(2, "\n", 1);
    if (reserved_identifier)
        zork_puts(2, "[Zork][Parse] error[P036]: Reserved keyword used as identifier\n");
    else
        zork_puts(2, "[Zork][Parse] error[P001]: Syntax error\n");

    /* ── Location ────────────────────────────────────────────────────── */
    zork_puts(2, " --> ");
    zork_print_src_label();
    zork_puts(2, ":");
    zork_write_int(2, (long)line);
    zork_putc(2, ':');
    zork_write_int(2, (long)col);
    zork_puts(2, "\n");

    /* ── Source snippet with caret ───────────────────────────────────── */
    zork_puts(2, "  |\n");

    /* line number column */
    {
        char lbuf[12];
        int i = 10;
        lbuf[11] = ' ';
        lbuf[10] = '|';
        int ln = line;
        if (ln <= 0) ln = 0;
        if (ln == 0) {
            lbuf[--i] = '0';
        } else {
            while (ln > 0) { lbuf[--i] = '0' + (ln % 10); ln /= 10; }
        }
        /* right-align to 3 digits */
        while (i > 8) lbuf[--i] = ' ';
        zork_write(2, &lbuf[i], 12 - i);
        zork_write(2, " ", 1);
    }

    print_source_snippet(line, col);
    zork_puts(2, "  |\n");

    /* ── Expected / got line ─────────────────────────────────────────── */
    if (msg && msg[0] != '\0') {
        zork_puts(2, "  = ");
        zork_puts(2, msg);
        zork_puts(2, "\n");
    } else {
        zork_puts(2, "  = unexpected ");
        zork_puts(2, token_type_name(tt));
        zork_puts(2, " here\n");
    }

    /* ── Zork-style narrative ─────────────────────────────────────────── */
    const char *hint;
    if (reserved_identifier) {
        hint = "This word has a fixed meaning in Sigma and cannot be used\n"
               "  [Zork] as a name. Select a different identifier for the binding\n"
               "  [Zork] or parameter; renaming the value leaves the keyword\n"
               "  [Zork] available to the grammar.\n";
    } else {
        hint = zork_narrative(msg, tt);
    }
    if (hint) {
        zork_puts(2, "\n  [Zork] ");
        zork_puts(2, hint);
    }

    /* ── "got" line ──────────────────────────────────────────────────── */
    zork_puts(2, "\n  note: found ");
    zork_puts(2, token_type_name(tt));
    if ((tt == TT_IDENTIFIER || tt == TT_STRING) && tok && tok->val) {
        zork_puts(2, " '");
        /* print up to tok->len bytes from the val pointer */
        const char *tv = (const char *)(uintptr_t)tok->val;
        int tl = tok->len;
        if (tl > 64) tl = 64;  /* cap for safety */
        if (tl > 0) zork_write(2, tv, tl);
        zork_putc(2, '\'');
    } else if (tt == TT_INT && tok) {
        zork_puts(2, " (");
        zork_write_int(2, (long)tok->val);
        zork_putc(2, ')');
    }
    zork_puts(2, "\n\n");
}

/* ── Expected-enum → rendered text (single source of truth; the narrative
 *    matcher in zork_narrative() keys off these exact strings) ─────────── */
static const char *zk_exp_text(int exp) {
    switch (exp) {
        case ZK_EXP_NONE:           return (void*)0;
        case ZK_EXP_SEMI:           return "expected ';'";
        case ZK_EXP_LBRACK:         return "expected '['";
        case ZK_EXP_RBRACK:         return "expected ']'";
        case ZK_EXP_LBRACE:         return "expected '{'";
        case ZK_EXP_RBRACE:         return "expected '}'";
        case ZK_EXP_LPAREN:         return "expected '('";
        case ZK_EXP_RPAREN:         return "expected ')'";
        case ZK_EXP_EQ:             return "expected '='";
        case ZK_EXP_ARROW:          return "expected '->'";
        case ZK_EXP_IDENT:          return "expected identifier";
        case ZK_EXP_EXPR:           return "expected expression";
        case ZK_EXP_COMMA:          return "expected ','";
        case ZK_EXP_SET:            return "expected 'set'";
        case ZK_EXP_SIZE:           return "expected 'size'";
        case ZK_EXP_RETURN:         return "expected 'return'";
        case ZK_EXP_AS:             return "expected 'as'";
        case ZK_EXP_TYPE:           return "expected type";
        case ZK_EXP_EOF:            return "unexpected end of file";
        case ZK_EXP_NS_DEPTH:       return "namespace path exceeds maximum depth of 3 (spec §2)";
        case ZK_EXP_PTR_NO_TYPE:    return "'ptr' takes no type argument (function types use 'func[args...] return[type]')";
        case ZK_EXP_MATCH_LAST:     return "'[]' default arm must be the last arm in match";
        case ZK_EXP_PROGRAM_FULL:   return "program exceeds maximum of 400 top-level declarations";
        case ZK_EXP_VARIADIC_EVEN:  return "variadic call requires an even number of arguments (type, value pairs)";
        case ZK_EXP_TOO_MANY_ARGS:  return "call exceeds the 50-argument limit";
        default:                    return (void*)0;
    }
}

/* ── Phase display names for the [Zork][Phase] banner ────────────────────── */
static const char *zk_phase_name(zork_phase phase) {
    switch (phase) {
        case ZK_PHASE_PARSE:   return "Parse";
        case ZK_PHASE_SEM:     return "Semantic";
        case ZK_PHASE_CODEGEN: return "Codegen";
        case ZK_PHASE_DRIVER:  return "Driver";
        case ZK_PHASE_LEXER:   return "Lexer";
        case ZK_PHASE_WARN:    return "Warning";
        default:               return "?";
    }
}

/* ═══════════════════════════════════════════════════════════════════════════
 * zork_emit — THE single Zork entry point.
 *
 * Every diagnostic in the compiler routes through this function. The parse
 * phase is token-driven (reads g_curr_token_ptr / g_parse_expected set by
 * parser.s); semantic/codegen/driver phases are merged here in later steps
 * of the consolidation plan (the legacy report_*_c entry points remain
 * exported so the assembly link keeps working until then).
 * ═══════════════════════════════════════════════════════════════════════════ */
/* The emitters live in Section 3 — forward-declared here for dispatch. */
static void zork_emit_sem(int64_t kind);
static void zork_emit_cg(int64_t kind);
static void zork_emit_warn(int64_t kind);
static void zork_emit_drv(int64_t kind);
static void zork_emit_lex(int64_t kind);

void zork_emit(zork_phase phase, int kind, const zork_ctx *ctx) {
    switch (phase) {
        case ZK_PHASE_PARSE:
            zork_emit_parse(ctx);
            return;
        case ZK_PHASE_SEM:
            zork_emit_sem(kind);
            return;
        case ZK_PHASE_CODEGEN:
            zork_emit_cg(kind);
            return;
        case ZK_PHASE_WARN:
            zork_emit_warn(kind);
            return;
        case ZK_PHASE_DRIVER:
            zork_emit_drv(kind);
            return;
        case ZK_PHASE_LEXER:
            zork_emit_lex(kind);
            return;
        default:
            /* Unknown phase — still route through the banner for consistency. */
            zork_puts(2, "\n[Zork][");
            zork_puts(2, zk_phase_name(phase));
            zork_puts(2, "] error[");
            zork_write_int(2, (long)kind);
            zork_puts(2, "]\n");
            return;
    }
}

/* Legacy parse bridge — kept exported so old callers (and the frozen symbol
 * list) stay satisfied; routes through the single entry point. */
void report_parse_error_c(void) {
    zork_emit(ZK_PHASE_PARSE, ZK_P001, (const zork_ctx*)0);
}


/* ═══ Section 2 — EOF / unclosed / surrounding-context reporters
 *      (formerly zork_context.c) ═══════════════════════════════════════ */

/* Provided by zork.c — prints the active source's display path. */
extern void zork_print_src_label(void);

/* ── Module state ─────────────────────────────────────────────────────────── */
static const char *g_zctx_src     = (void*)0;
static long        g_zctx_src_len = 0;

/* Keep in sync with zork.c's g_source */
void zork_ctx_set_source(const char *src, long len) {
    g_zctx_src     = src;
    g_zctx_src_len = len;
}

/* ── Source navigation helpers ───────────────────────────────────────────── */

/* Find byte offset of the start of `line` (1-based) in g_zctx_src. */
static long _line_start(int line) {
    if (!g_zctx_src || line <= 0) return 0;
    long pos = 0;
    int  cur = 1;
    while (cur < line && pos < g_zctx_src_len) {
        if (g_zctx_src[pos] == '\n') cur++;
        pos++;
    }
    return pos;
}

/* Find byte offset of the end (exclusive) of `line` (1-based). */
static long _line_end(long start) {
    long pos = start;
    while (pos < g_zctx_src_len && g_zctx_src[pos] != '\n') pos++;
    return pos;
}

/* Count total lines in source. */
static int _total_lines(void) {
    int lines = 1;
    for (long i = 0; i < g_zctx_src_len; i++)
        if (g_zctx_src[i] == '\n') lines++;
    return lines;
}

/* Print line number column (right-aligned to 4 chars) + " | " */
static void _print_lineno(int fd, int lineno, int highlight) {
    /* Build: "NNNN | " into a small buffer (no NUL in output) */
    char buf[10];
    /* slots: [0..3]=digits/spaces, [4]=' ', [5]='|', [6]=' ' — 7 bytes total */
    buf[4] = ' '; buf[5] = '|'; buf[6] = ' ';
    /* fill digits right-justified in [0..3] */
    int n = lineno;
    int d = 3;
    if (n <= 0) { buf[d--] = '0'; }
    else { while (n && d >= 0) { buf[d--] = '0' + (n % 10); n /= 10; } }
    while (d >= 0) buf[d--] = ' ';
    zork_write(fd, buf, 7);
    (void)highlight;
}

/* Print one source line with line number prefix. */
static void _print_source_line(int fd, int lineno) {
    if (!g_zctx_src) return;
    long start = _line_start(lineno);
    long end   = _line_end(start);
    _print_lineno(fd, lineno, 0);
    if (end > start)
        zork_write(fd, &g_zctx_src[start], end - start);
    zork_write(fd, "\n", 1);
}

/* Print a caret line pointing at `col` (1-based) under lineno. */
static void _print_caret_line(int fd, int lineno, int col) {
    long start = _line_start(lineno);
    long end   = _line_end(start);
    long line_len = end - start;

    /* blank line number column */
    zork_puts(fd, "     | ");
    int caret_pos = (col > 0) ? (col - 1) : 0;
    if (caret_pos > (int)line_len) caret_pos = (int)line_len;
    for (int i = 0; i < caret_pos; i++) {
        char ch = (start + i < g_zctx_src_len && g_zctx_src[start + i] == '\t') ? '\t' : ' ';
        zork_write(fd, &ch, 1);
    }
    zork_puts(fd, "^\n");
}

/* ── Walk source backwards from `from_pos` to find the last unclosed '{' ── */
static int _find_last_open_brace_line(long from_pos) {
    int depth = 0;
    for (long i = from_pos; i >= 0; i--) {
        char c = g_zctx_src[i];
        if (c == '}') depth++;
        else if (c == '{') {
            if (depth == 0) {
                /* count newlines before position i to get line number */
                int line = 1;
                for (long j = 0; j < i; j++)
                    if (g_zctx_src[j] == '\n') line++;
                return line;
            }
            depth--;
        }
    }
    return -1;  /* not found */
}

/* ═══════════════════════════════════════════════════════════════════════════
 * zork_report_eof_context
 *
 * Called when the parser hits unexpected EOF. Shows the last N lines of
 * source so the user can see where the unclosed construct opened.
 *
 * Also tries to find the deepest unclosed '{' and point at it.
 * ═══════════════════════════════════════════════════════════════════════════ */
void zork_report_eof_context(int eof_line, int eof_col) {
    if (!g_zctx_src) return;

    /* Deduplicate: the parser may invoke this multiple times on the same EOF.
     * Only report the first occurrence. */
    static int eof_reported = 0;
    if (eof_reported) return;
    eof_reported = 1;

    int total = _total_lines();
    if (total <= 0) return;

    /* Try to find the unclosed opening brace */
    long eof_pos = g_zctx_src_len > 0 ? g_zctx_src_len - 1 : 0;
    int open_line = _find_last_open_brace_line(eof_pos);

    zork_puts(2, "\n");
    zork_puts(2, "[Zork][Parse] error[P002]: Unexpected end of file\n");
    zork_puts(2, " --> ");
    zork_print_src_label();
    zork_puts(2, ":");
    zork_putuint(2, (unsigned long)eof_line);
    zork_putc(2, ':');
    zork_putuint(2, (unsigned long)eof_col);
    zork_puts(2, "\n");

    /* Show up to 5 lines of context ending at the last line */
    int ctx_start = total - 4;
    if (open_line > 0 && open_line < ctx_start) ctx_start = open_line;
    if (ctx_start < 1) ctx_start = 1;

    zork_puts(2, "  |\n");
    for (int ln = ctx_start; ln <= total; ln++) {
        _print_source_line(2, ln);
    }
    zork_puts(2, "  |\n");

    /* Point at the unclosed '{' if found */
    if (open_line > 0) {
        zork_puts(2, "\n");
        zork_puts(2, "  [Zork] The file ended without closing a block.\n");
        zork_puts(2, "  [Zork] The '{' at line ");
        zork_putuint(2, (unsigned long)open_line);
        zork_puts(2, " was never matched by a '}'.\n");
        zork_puts(2, "  [Zork] A closing '}' or a ';' before it may be missing.\n");
    } else {
        zork_puts(2, "\n");
        zork_puts(2, "  [Zork] The file ended before the parser completed its analysis.\n");
        zork_puts(2, "  [Zork] A closing '}', ']', or ';' is likely missing.\n");
    }
    zork_puts(2, "\n");
}

/* ═══════════════════════════════════════════════════════════════════════════
 * zork_report_unclosed
 *
 * Called for mismatched or unclosed delimiters. Shows both the line where
 * the opening delimiter appeared and the line where the mismatch was found.
 * ═══════════════════════════════════════════════════════════════════════════ */
void zork_report_unclosed(int open_line, int open_col,
                           const char *open_tok,
                           int close_line, int close_col) {
    zork_puts(2, "\n");
    zork_puts(2, "[Zork][Parse] error[P003]: Unclosed delimiter\n");
    zork_puts(2, " --> ");
    zork_print_src_label();
    zork_puts(2, ":");
    zork_putuint(2, (unsigned long)close_line);
    zork_putc(2, ':');
    zork_putuint(2, (unsigned long)close_col);
    zork_puts(2, "\n");
    zork_puts(2, "  |\n");

    /* Show opening line */
    if (open_line > 0) {
        _print_source_line(2, open_line);
        _print_caret_line(2, open_line, open_col);
        zork_puts(2, "  | ... (opening ");
        if (open_tok) zork_puts(2, open_tok);
        zork_puts(2, " here)\n");
    }

    /* Show closing / mismatch line */
    if (close_line != open_line) {
        _print_source_line(2, close_line);
        _print_caret_line(2, close_line, close_col);
    }
    zork_puts(2, "  |\n");

    zork_puts(2, "\n");
    zork_puts(2, "  [Zork] Every '");
    if (open_tok) zork_puts(2, open_tok);
    zork_puts(2, "' that opens a block must be matched by a closing delimiter.\n");
    zork_puts(2, "  [Zork] A '}', ']', or ';' may be missing.\n");
    zork_puts(2, "\n");
}

/* ═══════════════════════════════════════════════════════════════════════════
 * zork_report_with_context
 *
 * Generic: show ctx_lines of surrounding context around err_line.
 * The error message `msg` is printed as the "= ..." annotation.
 * ═══════════════════════════════════════════════════════════════════════════ */
void zork_report_with_context(const char *msg,
                               int err_line, int err_col,
                               int ctx_lines) {
    if (!g_zctx_src) return;

    zork_puts(2, "\n");
    zork_puts(2, "[Zork][Parse] error[P001]: Syntax error\n");
    zork_puts(2, " --> ");
    zork_print_src_label();
    zork_puts(2, ":");
    zork_putuint(2, (unsigned long)err_line);
    zork_putc(2, ':');
    zork_putuint(2, (unsigned long)err_col);
    zork_puts(2, "\n");
    zork_puts(2, "  |\n");

    int half   = ctx_lines / 2;
    int start  = err_line - half;
    int total  = _total_lines();
    int end    = err_line + (ctx_lines - half - 1);
    if (start < 1)     start = 1;
    if (end > total)   end   = total;

    for (int ln = start; ln <= end; ln++) {
        _print_source_line(2, ln);
        if (ln == err_line)
            _print_caret_line(2, ln, err_col);
    }
    zork_puts(2, "  |\n");

    if (msg && *msg) {
        zork_puts(2, "  = ");
        zork_puts(2, msg);
        zork_puts(2, "\n");
    }
    zork_puts(2, "\n");
}


/* ═══ Section 3 — Semantic + codegen reporters (formerly zork_semantic.c) ══ */

/* ── Type graph constants (must match semantic.s) ───────────────────────── */

#define KIND_PRIMITIVE 0
#define KIND_UNION     1
#define KIND_VEC       2
#define KIND_STORE     3
#define KIND_NULL      4
#define KIND_FUNC      5   /* 32-byte node: kind, return type, params array, count */

/* ── Semantic error kind constants ──────────────────────────────────────── */

/* ── Globals set by semantic.s before calling zork_emit(ZK_PHASE_SEM) ──── */

extern int64_t g_zork_line;
extern int64_t g_zork_col;
extern const char *g_zork_name1;
extern const char *g_zork_name2;
extern void *g_zork_type1;       /* TypeNode pointer */
extern void *g_zork_type2;       /* TypeNode pointer */
extern int64_t g_zork_count1;
extern int64_t g_zork_count2;
/* F.6 AST-context globals (semantic.s .bss, exported like the rest):
 *   g_zork_node  — pointer to the offending AST node, threaded at sites that
 *                  lack a statement-level position (decl validation, member
 *                  access errors). The node resolves a source via the
 *                  parse-epoch map and may carry a line/col slot. */
extern int64_t g_zork_node;
extern int64_t g_zork_scope;     /* scope/owner ptr at the offending site */

/* sem_error_flag is defined in semantic.s — we set it before returning */
extern int64_t sem_error_flag;

/* Source text for snippet extraction (non-static in zork.c) */
extern const char *g_source;
extern long        g_source_len;

/* Provided by zork.c — prints the active source's display path. */
extern void zork_print_src_label(void);

/* ── Type graph node layout (matches semantic.s) ─────────────────────────
 *   +0: int64 kind
 *   +8: void* base   (name_ptr for primitives; left type for unions; elem type for vecs)
 *   +16: void* sub   (0 for primitives; right type for unions; size for vecs)
 */

/* ── Print a type name by walking the type graph ─────────────────────────── */

static void sem_print_typename_c(const void *type_ptr) {
    if (!type_ptr) { zork_puts(2, "(unknown)"); return; }

    const int64_t *fields = (const int64_t *)type_ptr;
    int64_t kind = fields[0];
    const void *base = (const void *)fields[1];
    const void *sub  = (const void *)fields[2];

    switch (kind) {
        case KIND_PRIMITIVE: {
            const char *name = (const char *)base;
            if (!name || name[0] == '\0')
                zork_puts(2, "any");
            else
                zork_puts(2, name);
            break;
        }
        case KIND_UNION:
            sem_print_typename_c(base);
            zork_puts(2, "|");
            sem_print_typename_c(sub);
            break;
        case KIND_VEC:
            zork_puts(2, "vec[");
            sem_print_typename_c(base);
            zork_puts(2, "]");
            break;
        case KIND_STORE: {
            const char *name = (const char *)base;
            if (name) zork_puts(2, name);
            else      zork_puts(2, "store");
            break;
        }
        case KIND_NULL:
            zork_puts(2, "null");
            break;
        case KIND_FUNC: {
            const void **params = (const void **)fields[2];
            int64_t n = fields[3];
            zork_puts(2, "func[");
            for (int64_t i = 0; i < n; i++) {
                if (i) zork_puts(2, ", ");
                sem_print_typename_c(params ? params[i] : NULL);
            }
            zork_puts(2, "] return[");
            sem_print_typename_c(base);
            zork_puts(2, "]");
            break;
        }
        default:
            zork_puts(2, "(unknown)");
            break;
    }
}

/* ── Print an identifier (character loop until non-ident char) ───────────── */

static void sem_print_ident_c(const char *ptr) {
    if (!ptr) return;
    long len = 0;
    while (ptr[len] &&
           ((ptr[len] >= 'a' && ptr[len] <= 'z') ||
            (ptr[len] >= 'A' && ptr[len] <= 'Z') ||
            (ptr[len] >= '0' && ptr[len] <= '9') ||
             ptr[len] == '_'))
        len++;
    if (len > 0) zork_write(2, ptr, len);
}

/* ── Source snippet with caret ───────────────────────────────────────────── */

static void print_source_snippet_c(int line, int col) {
    if (!g_source || g_source_len <= 0 || line <= 0) return;

    long pos   = 0;
    int  cur_l = 1;
    while (cur_l < line && pos < g_source_len) {
        if (g_source[pos] == '\n') cur_l++;
        pos++;
    }

    long line_start = pos;
    long line_end   = pos;
    while (line_end < g_source_len && g_source[line_end] != '\n')
        line_end++;

    long line_len = line_end - line_start;
    if (line_len <= 0) return;

    zork_write(2, "  |\n", 4);

    /* Print line number column (right-aligned to 4 digits) */
    {
        char lbuf[12];
        int li = 10;
        lbuf[11] = ' ';
        lbuf[10] = '|';
        int ln = line;
        if (ln <= 0) ln = 0;
        if (ln == 0) { lbuf[--li] = '0'; }
        else { while (ln > 0) { lbuf[--li] = '0' + (ln % 10); ln /= 10; } }
        while (li > 8) lbuf[--li] = ' ';
        zork_write(2, &lbuf[li], 12 - li);
        zork_write(2, " ", 1);
    }

    /* Source line */
    zork_write(2, &g_source[line_start], line_len);
    zork_puts(2, "\n");

    /* Caret line: 4 spaces + (col-1) spaces + ^ */
    zork_write(2, "     | ", 6);
    int caret_pos = (col > 0) ? (col - 1) : 0;
    if (caret_pos > (int)line_len) caret_pos = (int)line_len;
    for (int i = 0; i < caret_pos; i++) {
        char ch = (line_start + i < g_source_len && g_source[line_start + i] == '\t') ? '\t' : ' ';
        zork_write(2, &ch, 1);
    }
    zork_puts(2, "^\n");
    zork_puts(2, "  |\n");
}

/* ── Print location line: " --> <source>:LINE:COL\n" ─────────────────────── */

static void print_location_c(int line, int col) {
    zork_puts(2, " --> ");
    zork_print_src_label();
    zork_puts(2, ":");
    zork_putuint(2, (unsigned long)line);
    zork_putc(2, ':');
    zork_putuint(2, (unsigned long)col);
    zork_puts(2, "\n");
}

/* ── Zork-style narratives per error kind ────────────────────────────────── */

static const char *sem_narrative(int64_t kind) {
    switch (kind) {
        case ZK_S004:
            return "In Sigma, binary operators (+, -, *, /, etc.) require\n"
                   "  [Zork] both operands to have compatible types. Mixing types\n"
                   "  [Zork] such as 'int' and 'str' is not permitted; use an explicit\n"
                   "  [Zork] conversion or verify the operands.\n";
        case ZK_S005:
            return "The declared type of a 'const' binding must match the type of\n"
                   "  [Zork] its initializer value. For example: const[int][x] = 42;\n";
        case ZK_S006:
            return "A function's declared return type must match the type of the\n"
                   "  [Zork] value it actually returns. If the function says it returns 'int',\n"
                   "  [Zork] every return path must produce an 'int' value.\n";
        case ZK_S007:
            return "Each argument passed to a function must match the\n"
                   "  [Zork] corresponding parameter's declared type. Review the\n"
                   "  [Zork] function signature.\n";
        case ZK_S008:
            return "The number of arguments in a function call must equal the\n"
                   "  [Zork] number of parameters declared in the function definition.\n";
        case ZK_S009:
            return "Only 'mut' variables can be reassigned. Constants and function\n"
                   "  [Zork] parameters are immutable by default in Sigma.\n";
        case ZK_S010:
            return "The 'break' keyword can only appear inside a loop body.\n"
                   "  [Zork] In Sigma, loops are written with 'limit[slots] { body }'.\n";
        case ZK_S011:
            return "When assigning to a store field, the value's type must match\n"
                   "  [Zork] the field's declared type in the store definition.\n";
        case ZK_S012:
        case ZK_S013:
        case ZK_S014:
        case ZK_S015:
            return "The address (addr) of a local variable cannot escape the\n"
                   "  [Zork] function's stack frame. Local variables are destroyed when\n"
                   "  [Zork] the function returns, so holding a pointer to them is unsafe.\n";
        case ZK_S016:
            return "A 'match' statement requires at least one case or a default\n"
                   "  [Zork] ('[]') arm to dispatch to; an empty match has nothing\n"
                   "  [Zork] to execute.\n";
        case ZK_S037:
            return "A typed 'expr' binding (expr[type][name]) declares the variable's\n"
                   "  [Zork] type explicitly — the initializer value must match it.\n"
                   "  [Zork] Example: expr[func[int, int] return[int]][fp] = addr[add];\n";
        case ZK_S038:
            return "Only function-typed fields can be called with brackets;\n"
                   "  [Zork] an int or byte field (p.x[args]) is a plain value slot.\n"
                   "  [Zork] Declare the field as func[...] return[...] to make it\n"
                   "  [Zork] callable.\n";

        default:
            return (void*)0;
    }
}

/* ── Short error code header string ──────────────────────────────────────── */

static const char *error_header(int64_t kind) {
    switch (kind) {
        case ZK_S004:       return "[Zork][Semantic] error[S004]: Type mismatch";
        case ZK_S005:     return "[Zork][Semantic] error[S005]: Const binding type mismatch";
        case ZK_S006:       return "[Zork][Semantic] error[S006]: Return type mismatch";
        case ZK_S007:  return "[Zork][Semantic] error[S007]: Argument type mismatch";
        case ZK_S008:   return "[Zork][Semantic] error[S008]: Argument count mismatch";
        case ZK_S009:      return "[Zork][Semantic] error[S009]: Cannot mutate an immutable binding";
        case ZK_S010:          return "[Zork][Semantic] error[S010]: Break used outside a loop";
        case ZK_S011:    return "[Zork][Semantic] error[S011]: Store field type mismatch";
        case ZK_S012:    return "[Zork][Semantic] error[S012]: Dangling pointer (return)";
        case ZK_S013:     return "[Zork][Semantic] error[S013]: Dangling pointer (store into a global)";
        case ZK_S014:     return "[Zork][Semantic] error[S014]: Dangling pointer (through dereference)";
        case ZK_S015:      return "[Zork][Semantic] error[S015]: Dangling pointer (eval argument)";
        case ZK_S016:    return "[Zork][Semantic] error[S016]: Empty match statement";
        case ZK_S037: return "[Zork][Semantic] error[S037]: Expr binding type mismatch";
        case ZK_S038:  return "[Zork][Semantic] error[S038]: Cannot call a non-function field";
        default:                     return "[Zork][Semantic] error[S099]: Semantic error";

    }
}

/* ═══════════════════════════════════════════════════════════════════════════
 * zork_emit_sem — SEMANTIC ZORK PROTOCOL.
 *
 * Called from semantic.s wherever a type/semantic error is detected.
 * Reads the globals set up by the ASM code and emits a structured diagnostic:
 *
 *   error[S0XX]: <short description>
 *    --> <source>:<line>:<col>
 *     |
 *   NN |   <source line>
 *     |         ^
 *     |
 *     = <detailed error message>
 *
 *   [Zork] <narrative explanation>
 *
 * When line/col is 0 (unavailable), the location and snippet are omitted.
 * ═══════════════════════════════════════════════════════════════════════════ */

static void zork_emit_sem(int64_t kind) {
    /* Read all globals once to avoid stale values from future calls */
    int         line  = (int)g_zork_line;
    int         col   = (int)g_zork_col;
    const char *n1    = g_zork_name1;
    const char *n2    = g_zork_name2;
    void       *t1    = g_zork_type1;
    void       *t2    = g_zork_type2;
    int64_t     cnt1  = g_zork_count1;
    int64_t     cnt2  = g_zork_count2;

    /* Set the error flag so semantic_run knows to abort */
    sem_error_flag = 1;

    /* ── Header with error code ────────────────────────────────────────── */
    zork_puts(2, "\n");
    const char *hdr = error_header(kind);
    if (hdr) zork_puts(2, hdr);
    zork_puts(2, "\n");

    /* ── Location + source snippet (only if line > 0) ──────────────────── */
    if (line > 0) {
        print_location_c(line, col);
        print_source_snippet_c(line, col);
    }

    /* ── Detailed error message ─────────────────────────────────────────── */
    zork_puts(2, "  = ");

    switch (kind) {
        case ZK_S004:
            zork_puts(2, "Cannot combine ");
            sem_print_typename_c(t1);
            zork_puts(2, " with ");
            sem_print_typename_c(t2);
            break;

        case ZK_S005:
        case ZK_S037:
            zork_puts(2, "Expected ");
            sem_print_typename_c(t1);
            zork_puts(2, ", but the value is ");
            sem_print_typename_c(t2);
            break;

        case ZK_S006:
            zork_puts(2, "Type mismatch in the function: expected ");
            sem_print_typename_c(t1);
            zork_puts(2, " but ");
            if (cnt1)  /* flag: 1 = implicit return, 0 = explicit return */
                zork_puts(2, "implicit return is ");
            else
                zork_puts(2, "returned value is ");
            sem_print_typename_c(t2);
            break;

        case ZK_S007:
            zork_puts(2, "Type mismatch in call to '");
            sem_print_ident_c(n1);
            zork_puts(2, "': argument ");
            zork_putuint(2, (unsigned long)cnt1);
            zork_puts(2, " expected ");
            sem_print_typename_c(t1);
            zork_puts(2, ", but got ");
            sem_print_typename_c(t2);
            break;

        case ZK_S008:
            zork_puts(2, "Argument count mismatch in call to '");
            sem_print_ident_c(n1);
            zork_puts(2, "': expected ");
            zork_putuint(2, (unsigned long)cnt1);
            zork_puts(2, " argument(s), but got ");
            zork_putuint(2, (unsigned long)cnt2);
            break;

        case ZK_S009:
            zork_puts(2, "Cannot mutate an immutable binding: ");
            sem_print_ident_c(n1);
            break;

        case ZK_S010:
            zork_puts(2, "'break' must appear within a loop");
            break;

        case ZK_S016:
            zork_puts(2, "The match statement has no cases and no default '[]' arm");
            break;

        case ZK_S038:
            zork_puts(2, "Cannot call a non-function field of type ");
            sem_print_typename_c(t1);
            break;

        case ZK_S011:
            zork_puts(2, "Type mismatch in assignment to store field '");
            sem_print_ident_c(n1);
            zork_puts(2, ".");
            sem_print_ident_c(n2);
            zork_puts(2, "': expected ");
            sem_print_typename_c(t1);
            zork_puts(2, ", but got ");
            sem_print_typename_c(t2);
            break;

        case ZK_S012:
            zork_puts(2, "Cannot return the address of a local variable '");
            sem_print_ident_c(n1);
            zork_puts(2, "' (dangling pointer)");
            break;

        case ZK_S013:
            zork_puts(2, "Cannot store the address of a local variable '");
            sem_print_ident_c(n1);
            zork_puts(2, "' into the global '");
            sem_print_ident_c(n2);
            zork_puts(2, "'");
            break;

        case ZK_S014:
            zork_puts(2, "Cannot store the address of a local variable '");
            sem_print_ident_c(n1);
            zork_puts(2, "' through a dereference (dangling pointer)");
            break;

        case ZK_S015:
            zork_puts(2, "Cannot pass the address of a local variable '");
            sem_print_ident_c(n1);
            zork_puts(2, "' to the function '");
            sem_print_ident_c(n2);
            zork_puts(2, "'");
            break;    default:
        zork_puts(2, "Unspecified semantic error");
        break;
    }

    zork_puts(2, "\n");

    /* ── Zork-style narrative ───────────────────────────────────────────── */
    const char *narrative = sem_narrative(kind);
    if (narrative) {
        zork_puts(2, "\n  [Zork] ");
        zork_puts(2, narrative);
    }

    zork_puts(2, "\n");
}

/* ═══════════════════════════════════════════════════════════════════════════
 * Codegen error kinds (passed as the kind arg to zork_emit(ZK_PHASE_CODEGEN, …))
 * ═══════════════════════════════════════════════════════════════════════════ */

static const char *cg_error_header(int64_t kind) {
    switch (kind) {
        case ZK_C016:         return "[Zork][Codegen] error[C016]: Internal: null statement in a function body";
        case ZK_C017:               return "[Zork][Codegen] error[C017]: Use of an undeclared namespace";
        case ZK_C018:     return "[Zork][Codegen] error[C018]: Unresolved operation";
        case ZK_C020:         return "[Zork][Codegen] error[C020]: Undefined variable";
        case ZK_C021:           return "[Zork][Codegen] error[C021]: No main function found";
        case ZK_C022:          return "[Zork][Codegen] error[C022]: Program contains no functions";
        case ZK_C023:          return "[Zork][Codegen] error[C023]: Duplicate function";
        case ZK_C024:            return "[Zork][Codegen] error[C024]: Duplicate namespace";
        case ZK_C025:       return "[Zork][Codegen] error[C025]: Member access base must be an identifier";
        case ZK_C026:   return "[Zork][Codegen] error[C026]: Function calls support at most 6 arguments";
        case ZK_C027:      return "[Zork][Codegen] error[C027]: Array indexing requires exactly one argument";
        case ZK_C028:   return "[Zork][Codegen] error[C028]: Dot field access on a non-store variable";
        case ZK_C029:   return "[Zork][Codegen] error[C029]: Field not found in store";
        case ZK_C031:       return "[Zork][Codegen] error[C031]: Division by zero";
        case ZK_C032: return "[Zork][Codegen] error[C032]: Unknown type in variadic io.out";
        case ZK_C033: return "[Zork][Codegen] error[C033]: 'len' requires a preceding 'str' entry";
        case ZK_C034: return "[Zork][Codegen] error[C034]: io.in requires a target argument";
        case ZK_C035: return "[Zork][Codegen] error[C035]: 'str' in io.in requires a following 'len' entry";
        case ZK_C036: return "[Zork][Codegen] error[C036]: Store field is not public";
        case ZK_C040:       return "[Zork][Codegen] error[C040]: Module member is not public";
        case ZK_C041:       return "[Zork][Codegen] error[C041]: Failed to open the output file for writing";
        default:                       return "[Zork][Codegen] error[C099]: Codegen error";
    }
}

static const char *cg_narrative(int64_t kind) {
    switch (kind) {
        case ZK_C020:
            return "Every variable must be declared before it is used.\n"
                   "  [Zork] Verify that the identifier is declared and spelled\n"
                   "  [Zork] correctly.\n";
        case ZK_C021:
            return "Every Sigma program needs a 'main' function as its entry point.\n"
                   "  [Zork] Declare: declare func[main]() { ... }\n";
        case ZK_C022:
            return "The program contains no runnable functions.\n"
                   "  [Zork] Declare at least one function with 'declare func[..]() { ... }'\n";
        case ZK_C023:
            return "Function names must be unique within a program.\n"
                   "  [Zork] Rename or remove the duplicate definition.\n";
        case ZK_C024:
            return "Namespace aliases must be unique. Each 'use' path\n"
                   "  [Zork] must resolve to a distinct namespace alias.\n";
        case ZK_C028:
            return "Dot field access (p.x) is allowed only on store instances.\n"
                   "  [Zork] The variable being accessed must be declared with\n"
                   "  [Zork] a 'store' type.\n";
        case ZK_C029:
            return "The field name in a dot access (p.x / store.var) must exist\n"
                   "  [Zork] in the store's field or global-var definitions.\n";
        case ZK_C036:
            return "Double-colon access (store::field) is only allowed on\n"
                   "  [Zork] fields declared with the 'public' keyword.\n"
                   "  [Zork] Mark the field as 'public var[field]' in the store definition.\n";
        case ZK_C040:
            return "Qualified access (module.member) is only allowed on members\n"
                   "  [Zork] that are public. Declared 'private' members are visible\n"
                   "  [Zork] only inside their own module (plain-name references).\n";
        case ZK_C031:
            return "Division or modulo by zero is undefined at runtime.\n"
                   "  [Zork] If the divisor is a compile-time constant, use a non-zero value.\n"
                   "  [Zork] For variable divisors, add a guard check before dividing.\n";
        case ZK_C032:
            return "Variadic io.out requires alternating (type_name, expr) pairs.\n"
                   "  [Zork] The type_name must be one of: int, byte, bool, str (lowercase).\n"
                   "  [Zork] Example: op io.out[str, \"x=\", int, 42];\n";
        case ZK_C033:
            return "The 'len' type in variadic io.in must be preceded by 'str, addr[buf]'.\n"
                   "  [Zork] Expected: op io.in[str, addr[buf], len, maxlen];\n"
                   "  [Zork] The 'len' entry specifies the max number of bytes to read.\n";
        case ZK_C034:
            return "io.in requires a target variable in which to store the\n"
                   "  [Zork] read value. Example: op io.in[int, addr[x]]; or the\n"
                   "  [Zork] two-bracket form: op io.in[int][addr[x]]; Without a\n"
                   "  [Zork] target, the read input has no destination.\n";
        case ZK_C035:
            return "When using 'str' type in variadic io.in, you must follow it\n"
                   "  [Zork] with a 'len, maxlen' pair that sets the max read size.\n"
                   "  [Zork] Example: op io.in[str, addr[buf], len, 256];\n";
        default:
            return (void*)0;
    }
}

/* ═══════════════════════════════════════════════════════════════════════════
 * Codegen warning kinds (passed as the kind arg to zork_emit(ZK_PHASE_WARN, …))
 * ═══════════════════════════════════════════════════════════════════════════ */

static const char *cg_warning_header(int64_t kind) {
    switch (kind) {
        case ZK_W001: return "[Zork][Warning] warning[W001]: Single-slot limit treated as unbounded";
        case ZK_W002: return "[Zork][Warning] warning[W002]: `op halt[...]` is deprecated; use standalone `halt;`";
        case ZK_W003:  return "[Zork][Warning] warning[W003]: Duplicate value in a match case arm";
        case ZK_W004: return "[Zork][Warning] warning[W004]: '::' is deprecated — use '.' (dot) for all access";
        default:                      return "[Zork][Warning] warning[W099]: Codegen warning";
    }
}

static const char *cg_warning_narrative(int64_t kind) {
    switch (kind) {
        case ZK_W001:
            return "When a 'limit' loop has only one slot, it runs without an upper\n"
                   "  [Zork] bound — the condition is evaluated fresh each iteration.\n"
                   "  [Zork] Add more slots to impose a limit.\n";
        case ZK_W002:
            return "The old syntax 'op halt[...]' has been replaced by the\n"
                   "  [Zork] standalone 'halt;' form, which does not require op\n"
                   "  [Zork] syntax. Update the code accordingly.\n";
        case ZK_W003:
            return "A match case value is identical to an earlier case value\n"
                   "  [Zork] in the same match statement — this arm value is unreachable.\n";
        case ZK_W004:
            return "Phase 4 unified all access on the dot operator: module members\n"
                   "  [Zork] (math.abs), store ops (io.out), store globals\n"
                   "  [Zork] (malloc.heap_start) and instances (p.x) all use '.'\n"
                   "  [Zork] '::' still works as an alias but is deprecated.\n";
        default:
            return (void*)0;
    }
}

/* ═══════════════════════════════════════════════════════════════════════════
 * zork_emit_warn — CODEGEN ZORK WARNING PROTOCOL.
 *
 * Called from codegen.s wherever a compile-time warning is detected.
 * Prints a structured warning with warning code, message, and optional
 * Zork-style narrative. Unlike errors, warnings do NOT set the error flag
 * or abort compilation — execution continues normally.
 * ═══════════════════════════════════════════════════════════════════════════ */

static void zork_emit_warn(int64_t kind) {

    /* ── Header with warning code ──────────────────────────────────────── */
    zork_puts(2, "\n");
    const char *hdr = cg_warning_header(kind);
    if (hdr) zork_puts(2, hdr);
    zork_puts(2, "\n");

    /* ── Specific message ───────────────────────────────────────────────── */
    zork_puts(2, "  = ");

    switch (kind) {
        case ZK_W001:
            zork_puts(2, "A single-slot limit loop is treated as unbounded per the specification");
            break;
        case ZK_W002:
            zork_puts(2, "`op halt[...]` is deprecated; use the standalone `halt;` form instead");
            break;
        case ZK_W003:
            zork_puts(2, "Duplicate match case value — the subsequent arm is unreachable");
            break;
        case ZK_W004:
            zork_puts(2, "'::' is deprecated; the dot operator '.' now resolves modules,\n");
            zork_puts(2, "  [Zork] stores, store globals and instances uniformly (io.out,\n");
            zork_puts(2, "  [Zork] math.abs, malloc.heap_start). Use '.' in new code.\n");
            break;
        default:
            break;
    }

    zork_puts(2, "\n");

    /* ── Zork-style narrative ───────────────────────────────────────────── */
    const char *narr = cg_warning_narrative(kind);
    if (narr) {
        zork_puts(2, "\n  [Zork] ");
        zork_puts(2, narr);
    }

    zork_puts(2, "\n");
}

/* ═══════════════════════════════════════════════════════════════════════════
 * zork_emit_cg — CODEGEN ZORK PROTOCOL.
 *
 * Called from codegen.s wherever a compile-time error is detected.
 * Prints a structured diagnostic with error code, message, and optional
 * Zork-style narrative. Returns without exiting — the caller handles
 * flow control (exit, error flag, etc.).
 * ═══════════════════════════════════════════════════════════════════════════ */

static void zork_emit_cg(int64_t kind) {
    const char *n1   = g_zork_name1;
    const char *n2   = g_zork_name2;

    /* ── Header with error code ────────────────────────────────────────── */
    zork_puts(2, "\n");
    const char *hdr = cg_error_header(kind);
    if (hdr) zork_puts(2, hdr);
    zork_puts(2, "\n");

    /* ── Location + source snippet ─────────────────────────────────────── */
    /* codegen.s sets g_zork_line/g_zork_col per statement in .block_loop and
     * switches the active source per decl (use_decl_src), so errors inside
     * spliced module files report the correct module path + snippet.
     * F.6 node-threaded sites (C023/C028/C029/C036/C040...) set g_zork_node:
     * the node resolves its source via the parse-epoch map and supplies
     * line/col when its kind carries a parser-threaded position; otherwise
     * the site falls back to a path-only " --> file" line (0:0 → path only). */
    /* NOTE: codegen aborts on the first error (every emit site sets
     * codegen_error_flag), so g_zork_node can never go stale between calls. */
    int64_t line = g_zork_line;
    int64_t col  = g_zork_col;
    int     node_src = -1;
    if (g_zork_node) {
        node_src = zork_source_of_node((void *)g_zork_node);
        if (line <= 0) {
            line = zork_node_line((void *)g_zork_node);
            col  = zork_node_col ((void *)g_zork_node);
        }
    }
    if (line > 0) {
        /* A threaded node wins the source: id 0 (main) is always valid, so
         * aligning unconditionally keeps the path consistent with the node
         * even if the active source was left on a module. */
        if (node_src >= 0) zork_use_source(node_src);
        print_location_c((int)line, (int)col);
        print_source_snippet_c((int)line, (int)col);
    } else if (node_src >= 0) {
        /* Node resolved a file but carries no position. Source 0 is the main
         * file — force it so decl-level errors (e.g. C023 duplicate func)
         * still name their file even when a module was the active source. */
        zork_use_source(node_src);
        print_path_only_c();
    }

    /* ── Detailed error message ─────────────────────────────────────────── */
    zork_puts(2, "  = ");

    switch (kind) {
        case ZK_C017:
            zork_puts(2, "Use of namespace `");
            sem_print_ident_c(n1);
            zork_puts(2, "` without a matching `use` declaration");
            break;

        case ZK_C018:
            zork_puts(2, "Unresolved op ");
            if (n1) { sem_print_ident_c(n1); zork_puts(2, "."); }
            sem_print_ident_c(n2);
            zork_puts(2, " — no matching store definition was found");
            break;

        case ZK_C020:
            zork_puts(2, "Undefined variable: ");
            sem_print_ident_c(n1);
            break;

        case ZK_C021:
            zork_puts(2, "No `main` function was found — the program entry point is missing");
            break;

        case ZK_C022:
            zork_puts(2, "The program contains no functions — nothing to compile");
            break;

        case ZK_C023:
            zork_puts(2, "Duplicate function `");
            sem_print_ident_c(n1);
            zork_puts(2, "` — function names must be unique");
            break;

        case ZK_C024:
            zork_puts(2, "Duplicate namespace `");
            sem_print_ident_c(n1);
            zork_puts(2, "` — the namespace is already declared via `use`");
            break;

        case ZK_C016:
            zork_puts(2, "Internal: null statement in a function body");
            break;

        case ZK_C028:
            zork_puts(2, "Dot field access on a non-store variable");
            break;

        case ZK_C029:
            zork_puts(2, "Field not found in store");
            break;

        case ZK_C036:
            zork_puts(2, "The field is private — only 'public' fields may be accessed via store::field syntax");
            break;

        case ZK_C025:
            zork_puts(2, "The member access base must be an identifier");
            break;

        case ZK_C026:
            zork_puts(2, "Function calls support at most 6 arguments");
            break;

        case ZK_C027:
            zork_puts(2, "Array indexing requires exactly one argument");
            break;

        case ZK_C031:
            zork_puts(2, "Division by zero at compile time — the right operand of / or % is a constant zero");
            break;

        case ZK_C032:
            zork_puts(2, "Unknown type name in variadic io.out: `");
            sem_print_ident_c(n1);
            zork_puts(2, "` — valid types are: int, byte, bool, str");
            break;

        case ZK_C033:
            zork_puts(2, "'len' used without a preceding 'str' entry in variadic io.in — ");
            sem_print_ident_c(n1);
            zork_puts(2, " must follow 'str, addr[buf]'");
            break;

        case ZK_C034:
            zork_puts(2, "io.in requires at least one argument (the target variable in which to store input)");
            break;

        case ZK_C035:
            zork_puts(2, "The 'str' entry in variadic io.in must be followed by 'len' — ");
            zork_puts(2, "expected pattern: str, addr[buf], len, maxlen");
            break;

        case ZK_C041:
            zork_puts(2, "Failed to open the output file for writing (check the -o path and permissions)");
            break;

        default:
            break;
    }

    zork_puts(2, "\n");

    /* ── Zork-style narrative (for user-facing errors) ──────────────────── */
    const char *narr = cg_narrative(kind);
    if (narr) {
        zork_puts(2, "\n  [Zork] ");
        zork_puts(2, narr);
    }

    zork_puts(2, "\n");
}

/* ═══════════════════════════════════════════════════════════════════════════
 * zork_emit_drv — DRIVER ZORK PROTOCOL.
 *
 * Called from main.s for driver/splicer-level diagnostics: namespace depth
 * (D001), duplicate namespace (D024), module-not-found (D039), and
 * file/usage I/O failures (D041). Lexer errors moved to the L### phase
 * (zork_emit_lex, below). Prints a structured
 * diagnostic with the D### code; returns without exiting — main.s handles
 * the exit. The module name and the joined tried-search-path list for D039
 * travel via g_zork_name1 / g_zork_name2.
 * ═══════════════════════════════════════════════════════════════════════════ */

static const char *drv_error_header(int64_t kind) {
    switch (kind) {
        case ZK_D001:  return "[Zork][Driver] error[D001]: Namespace path exceeds maximum depth of 3 (spec §2)";
        case ZK_D024:  return "[Zork][Driver] error[D024]: Duplicate namespace";
        case ZK_D039:  return "[Zork][Driver] error[D039]: Module not found: ";
        case ZK_D041:  return "[Zork][Driver] error[D041]: Failed to load or write the file";
        case ZK_D042:  return "[Zork][Driver] error[D042]: Source registry exhausted (too many spliced module files)";
        default:       return NULL;
    }
}

static void zork_emit_drv(int64_t kind) {
    const char *n1 = g_zork_name1;
    const char *n2 = g_zork_name2;

    zork_puts(2, "\n");
    const char *hdr = drv_error_header(kind);
    if (hdr) zork_puts(2, hdr);
    if (kind == ZK_D039) {
        if (n1) zork_puts(2, n1);
        zork_puts(2, " (tried: ");
        if (n2) zork_puts(2, n2);
        zork_puts(2, ")");
    }
    zork_puts(2, "\n");
}

/* ═══════════════════════════════════════════════════════════════════════════
 * zork_emit_lex — LEXER ZORK PROTOCOL.
 *
 * Called from main.s when lex_file() flagged an error (lex_err_kind != 0)
 * or the token/string buffers overflowed (L001). Reads the globals the
 * lexer left behind — lex_err_kind, lex_err_line, lex_err_col — and
 * renders a structured diagnostic with the L### code. The position is
 * only printed when the lexer recorded one (line > 0). main.s selects the
 * active source (the main file, or the spliced module being lexed) before
 * calling zork_emit, so the path + snippet come from the right file.
 * ═══════════════════════════════════════════════════════════════════════════ */

/* Set by lexer.s (qwords in its .bss) — zero means "unset". */
extern int64_t lex_err_kind;
extern int64_t lex_err_line;
extern int64_t lex_err_col;

static const char *lex_error_header(int64_t kind) {
    switch (kind) {
        case ZK_L001: return "[Zork][Lexer] error[L001]: Lexer buffer overflow — source file too large";
        case ZK_L002: return "[Zork][Lexer] error[L002]: Unterminated string literal";
        case ZK_L003: return "[Zork][Lexer] error[L003]: Unterminated block comment";
        case ZK_L004: return "[Zork][Lexer] error[L004]: Invalid character in source";
        case ZK_L005: return "[Zork][Lexer] error[L005]: Unknown escape sequence";
        case ZK_L006: return "[Zork][Lexer] error[L006]: Malformed hex escape";
        default:      return "[Zork][Lexer] error[L099]: Lexer error";
    }
}

static const char *lex_narrative(int64_t kind) {
    switch (kind) {
        case ZK_L001:
            return "The lexer exhausted one of its fixed-size buffers. The token\n"
                   "  [Zork] stream is capped at 32,768 tokens and the decoded-string\n"
                   "  [Zork] pool at 64 KiB (shared across the main file and every\n"
                   "  [Zork] spliced module). Split the source into modules or\n"
                   "  [Zork] shorten long string literals.\n";
        case ZK_L002:
            return "Every string literal must be closed with a double quote ('\"')\n"
                   "  [Zork] before the end of the file. Add the missing closing quote.\n";
        case ZK_L003:
            return "Every block comment opened with '/*' must be closed with '*/'\n"
                   "  [Zork] before the end of the file. Add the missing terminator.\n";
        case ZK_L004:
            return "Sigma source accepts letters, digits, the underscore, and the\n"
                   "  [Zork] documented punctuation. The offending byte has no token\n"
                   "  [Zork] meaning; remove it or replace it with valid source text.\n";
        case ZK_L005:
            return "String escapes in Sigma are \\n, \\t, \\r, \\0, \\\\, \\\" and \\xNN.\n"
                   "  [Zork] The sequence at this position is not one of them; either\n"
                   "  [Zork] correct it or escape the character literally.\n";
        case ZK_L006:
            return "A hex escape must be written \\xNN with exactly two hex digits\n"
                   "  [Zork] (0-9, a-f, A-F). The digits at this position are missing\n"
                   "  [Zork] or not valid hexadecimal.\n";
        default:
            return (void*)0;
    }
}

static void zork_emit_lex(int64_t kind) {
    int line = (int)lex_err_line;
    int col  = (int)lex_err_col;

    /* ── Header with error code ────────────────────────────────────────── */
    zork_puts(2, "\n");
    const char *hdr = lex_error_header(kind);
    if (hdr) zork_puts(2, hdr);
    zork_puts(2, "\n");

    /* ── Location + source snippet (only when the lexer recorded one) ──── */
    if (line > 0) {
        print_location_c(line, col);
        print_source_snippet_c(line, col);
    }

    /* ── Detailed message ──────────────────────────────────────────────── */
    zork_puts(2, "  = ");
    switch (kind) {
        case ZK_L001:
            zork_puts(2, "The token stream or decoded-string pool exceeded its fixed capacity");
            break;
        case ZK_L002:
            zork_puts(2, "The string literal was not closed before the end of the file");
            break;
        case ZK_L003:
            zork_puts(2, "The block comment was not closed before the end of the file");
            break;
        case ZK_L004:
            zork_puts(2, "The character has no meaning in Sigma source text");
            break;
        case ZK_L005:
            zork_puts(2, "The escape sequence is not one of the supported forms");
            break;
        case ZK_L006:
            zork_puts(2, "A hex escape must contain exactly two valid hex digits");
            break;
        default:
            break;
    }
    zork_puts(2, "\n");

    /* ── Narrative ─────────────────────────────────────────────────────── */
    const char *narr = lex_narrative(kind);
    if (narr) {
        zork_puts(2, "\n  [Zork] ");
        zork_puts(2, narr);
    }
    zork_puts(2, "\n");
}
