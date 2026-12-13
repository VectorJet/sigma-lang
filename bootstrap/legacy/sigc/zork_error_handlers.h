/* ═══════════════════════════════════════════════════════════════════════════
 * zork_error_handlers.h — Consolidated Zork Protocol API
 *
 *  Single source of truth for the Zork Protocol's public interface and its
 *  error-kind IDs. tools/gen_zork_ids.c scans the ZK_* enumerators below
 *  and emits sigc/zork_ids.inc (a NASM equ block) at build time, so the
 *  *.s files stop hand-defining error constants.
 *
 *  Phase-namespaced codes (trailing number keeps today's documented E-code
 *  so the spec mapping stays 1:1):
 *    P###  parser          P001 syntax · P002 EOF · P003 unclosed delim
 *                          P031 const-fold · P036 reserved keyword-as-identifier
 *    S###  semantic        S004–S016 · S037 · S038 (E019→S009, E030→S010)
 *    C###  codegen         C017–C029 · C031–C035 · C036 private-store-field
 *                          C040 module-member-not-public · C041 output-open
 *    D###  driver/splicer  D001 ns-depth · D024 dup-ns · D039 module-not-found
 *                          D041 file/usage I/O · D042 source registry
 *    L###  lexer           L001 buffer-overflow · L002 unterminated string
 *                          L003 unterminated block comment · L004 invalid char
 *                          L005 unknown escape · L006 malformed \xNN
 *    W0##  warnings        W001–W004 (severity is separate from phase ns)
 * ═══════════════════════════════════════════════════════════════════════════ */

#ifndef ZORK_ERROR_HANDLERS_H
#define ZORK_ERROR_HANDLERS_H

#include <stdint.h>

/* ── Compilation phases (namespace prefix of every diagnostic code) ──────── */
typedef enum {
    ZK_PHASE_PARSE   = 0,   /* P### */
    ZK_PHASE_SEM     = 1,   /* S### */
    ZK_PHASE_CODEGEN = 2,   /* C### */
    ZK_PHASE_DRIVER  = 3,   /* D### */
    ZK_PHASE_LEXER   = 4,   /* L0## */
    ZK_PHASE_WARN    = 5,   /* W0## */
    ZK_PHASE_COUNT
} zork_phase;

/* ── Error-kind IDs — the zork_ids.inc generator's input ──────────────────
 * The generator matches lines of the form "ZK_<NAME> = <NUMBER>". Every
 * ZK_* constant below is emitted to sigc/zork_ids.inc as:
 *     ZK_<NAME> equ <NUMBER>
 * Keep the names in sync with the registry rows in zork_error_handlers.c. */
typedef enum {
    /* Parser */
    ZK_P001 = 1,      /* E001 syntax error */
    ZK_P002 = 2,      /* E002 unexpected end of file */
    ZK_P003 = 3,      /* E003 unclosed delimiter */
    ZK_P031 = 31,     /* E031 const-fold failure (parser-time fold) */
    ZK_P036 = 36,     /* E036 reserved keyword used as identifier */

    /* Semantic */
    ZK_S004 = 4,      /* E004 binary expr type mismatch */
    ZK_S005 = 5,      /* E005 const binding type mismatch */
    ZK_S006 = 6,      /* E006 return type mismatch */
    ZK_S007 = 7,      /* E007 call argument type mismatch */
    ZK_S008 = 8,      /* E008 call argument count mismatch */
    ZK_S009 = 9,      /* E009/E019 cannot mutate immutable binding */
    ZK_S010 = 10,     /* E010/E030 break outside loop */
    ZK_S011 = 11,     /* E011 store field type mismatch */
    ZK_S012 = 12,     /* E012 addr escape (return) */
    ZK_S013 = 13,     /* E013 addr escape (store into global) */
    ZK_S014 = 14,     /* E014 addr escape (through deref) */
    ZK_S015 = 15,     /* E015 addr escape (eval arg) */
    ZK_S016 = 16,     /* E016 empty match statement */
    ZK_S037 = 37,     /* E037 typed expr binding type mismatch */
    ZK_S038 = 38,     /* E038 cannot call a non-function field */

    /* Codegen */
    ZK_C016 = 16,     /* E016 internal: null statement in function body */
    ZK_C017 = 17,     /* E017 use of undeclared namespace */
    ZK_C018 = 18,     /* E018 unresolved operation */
    /* E019 collapsed into S009 (cannot mutate immutable binding) */
    ZK_C020 = 20,     /* E020 undefined variable */
    ZK_C021 = 21,     /* E021 no main function found */
    ZK_C022 = 22,     /* E022 program contains no functions */
    ZK_C023 = 23,     /* E023 duplicate function */
    ZK_C024 = 24,     /* E024 duplicate namespace */
    ZK_C025 = 25,     /* E025 member access base must be an identifier */
    ZK_C026 = 26,     /* E026 function calls support at most 6 arguments */
    ZK_C027 = 27,     /* E027 array indexing requires exactly one argument */
    ZK_C028 = 28,     /* E028 dot field access on non-store variable */
    ZK_C029 = 29,     /* E029 field not found in store */
    ZK_C031 = 31,     /* E031 division by zero (codegen fold) */
    ZK_C032 = 32,     /* E032 unknown type in variadic io.out */
    ZK_C033 = 33,     /* E033 'len' requires a preceding 'str' entry */
    ZK_C034 = 34,     /* E034 io.in requires a target argument */
    ZK_C035 = 35,     /* E035 'str' in io.in requires a following 'len' entry */
    ZK_C036 = 36,     /* E036 store field is not public */
    ZK_C040 = 40,     /* E036 module member is not public */
    ZK_C041 = 41,     /* failed to open the output file for writing */

    /* Driver / splicer / I/O */
    ZK_D001 = 1,      /* E001 namespace path exceeds maximum depth */
    ZK_D024 = 24,     /* E024 duplicate namespace */
    ZK_D039 = 39,     /* E039 module not found */
    ZK_D041 = 41,     /* file / usage I/O failure */
    ZK_D042 = 42,     /* source registry exhausted (too many spliced modules) */

    /* Lexer (was D040 lexer-overflow → L001; new L-codes added for the
     * silently-swallowed lexer conditions: unterminated string/comment,
     * invalid characters, and malformed escapes) */
    ZK_L001 = 1,      /* lexer buffer overflow (token count or string pool) */
    ZK_L002 = 2,      /* unterminated string literal */
    ZK_L003 = 3,      /* unterminated block comment */
    ZK_L004 = 4,      /* invalid character in source */
    ZK_L005 = 5,      /* unknown escape sequence */
    ZK_L006 = 6,      /* malformed \xNN hex escape */

    /* Warnings */
    ZK_W001 = 1,      /* W001 single-slot limit treated as unbounded */
    ZK_W002 = 2,      /* W002 `op halt[...]` deprecated */
    ZK_W003 = 3,      /* W003 duplicate value in match case arm */
    ZK_W004 = 4,      /* W004 '::' deprecated */
} zork_kind;

/* ── Parser "expected ..." enum (rendered to text by zork_error_handlers.c) ──
 * Parser sites store one of these in g_parse_expected before emitting;
 * ZK_EXP_NONE (0) means a generic "unexpected token" diagnostic. These are
 * also emitted to zork_ids.inc so parser.s can reference them by name. */
typedef enum {
    ZK_EXP_NONE           = 0,   /* generic "unexpected token" */
    ZK_EXP_SEMI           = 1,   /* "expected ';'" */
    ZK_EXP_LBRACK         = 2,   /* "expected '['" */
    ZK_EXP_RBRACK         = 3,   /* "expected ']'" */
    ZK_EXP_LBRACE         = 4,   /* "expected '{'" */
    ZK_EXP_RBRACE         = 5,   /* "expected '}'" */
    ZK_EXP_LPAREN         = 6,   /* "expected '('" */
    ZK_EXP_RPAREN         = 7,   /* "expected ')'" */
    ZK_EXP_EQ             = 8,   /* "expected '='" */
    ZK_EXP_ARROW          = 9,   /* "expected '->'" */
    ZK_EXP_IDENT         = 10,   /* "expected identifier" */
    ZK_EXP_EXPR          = 11,   /* "expected expression" */
    ZK_EXP_COMMA         = 12,   /* "expected ','" */
    ZK_EXP_SET           = 13,   /* "expected 'set'" */
    ZK_EXP_SIZE          = 14,   /* "expected 'size'" */
    ZK_EXP_RETURN        = 15,   /* "expected 'return'" */
    ZK_EXP_AS            = 16,   /* "expected 'as'" */
    ZK_EXP_TYPE          = 17,   /* "expected type" */
    ZK_EXP_EOF           = 18,   /* "unexpected end of file" */
    ZK_EXP_NS_DEPTH      = 19,   /* "namespace path exceeds maximum depth of 3 (spec §2)" */
    ZK_EXP_PTR_NO_TYPE   = 20,   /* "'ptr' takes no type argument ..." */
    ZK_EXP_MATCH_LAST    = 21,   /* "'[]' default arm must be the last arm in match" */
    ZK_EXP_PROGRAM_FULL  = 22,   /* "program exceeds maximum of 400 top-level declarations" */
    ZK_EXP_VARIADIC_EVEN = 23,   /* "variadic call requires an even number of arguments ..." */
    ZK_EXP_TOO_MANY_ARGS = 24,   /* "call exceeds the 50-argument limit" */
} zork_expected;

/* ── Per-error context payload (optional; all-zero fields mean "unset") ────
 * Filled by the emitting site (parser token, semantic/codegen AST node,
 * driver state) before calling zork_emit(). */
typedef struct {
    void        *node;      /* offending AST node (semantic/codegen) */
    void        *scope;     /* innermost func/op/store scope, if any */
    int          src_id;    /* explicit source id (-1 = resolve from node) */
    int          line;      /* 0 = unavailable */
    int          col;       /* 0 = unavailable */
    const char  *name1;     /* first identifier (source-text pointer) */
    const char  *name2;     /* second identifier (source-text pointer) */
    const void  *type1;     /* first type-graph node */
    const void  *type2;     /* second type-graph node */
    int64_t      count1;
    int64_t      count2;
    int          expected;  /* parser "expected ..." enum (0 = generic) */
} zork_ctx;

/* ── Public API (exported to the assembly link) ──────────────────────────── */

/* Source registry / active-source switching */
void   zork_set_source(const char *src, long len, const char *path);
int    zork_register_source(const char *src, long len, const char *path);
void   zork_use_source(int id);
void   zork_print_src_label(void);

/* Parser-side reporters */
void   print_string_stderr(const char *s);
void   write_int_stderr(long n);
void   report_parse_error_c(void);
extern int g_parse_expected;   /* parser "expected ..." enum (zork_expected) */

/* Semantic-side printers */
void   sem_print_cstr(const char *s);
void   sem_print_uint(unsigned int n);
void   sem_print_pos(int line, int col);
void   sem_print_ident(const char *ptr);

/* Const-fold evaluator (parser-time) */
int64_t zork_eval_const_expr(void *node, void *program_node);

/* EOF / unclosed / surrounding-context reporters */
void   zork_ctx_set_source(const char *src, long len);
void   zork_report_eof_context(int eof_line, int eof_col);
void   zork_report_unclosed(int open_line, int open_col,
                            const char *open_tok,
                            int close_line, int close_col);
void   zork_report_with_context(const char *msg,
                                int err_line, int err_col,
                                int ctx_lines);

/* ── The single entry point (all phases route through this) ──────────────── */
void   zork_emit(zork_phase phase, int kind, const zork_ctx *ctx);

/* ── Node→source identity (G-step: module diagnostics fix) ─────────────────
 * parser.s records an epoch (ast_alloc_ptr snapshot) for every source switch;
 * zork_source_of_node() maps a semantic/codegen AST node back to the source
 * file it was parsed from, so errors in spliced modules draw their snippet
 * and `-->` path from the correct file. */
void   zork_note_epoch(int source_id);
int    zork_source_of_node(void *node);

#endif /* ZORK_ERROR_HANDLERS_H */
