/*
 * compiler/infrastructure/lexer/scanner.sig — the Sigma lexer (book ch. 4, 28.7, App. B).
 *
 *   lex_init()                         build the keyword table (once)
 *   lex_source(src_id, data, n) -> token array (Token records, defs.sig),
 *                                      always ending in T_EOF
 *   lex_count()                     -> tokens in the last array
 *
 * lex_source runs small recognizers, one per kind of token, each in its own
 * module, and reports what is wrong with malformed tokens itself, so the
 * parser only ever sees well-formed ones:
 *
 *   source    the file as a whole: UTF-8, byte order mark, line endings
 */
//   comments  // and nested /* */
/*
 *   idents    identifiers (Unicode UAX #31) and stray non-ASCII characters
 *   unicode   UTF-8 decoding, the identifier table, invisible characters
 *   numbers   integer and float literals
 *   quoted    string, character and byte literals, escapes
 *   rawblock  the bodies of @asm { ... }, @sigil { ... } and internc { ... }
 *
 * Number, string, and char tokens keep their source text; the parser and
 * semantic pass decode them (exact integers via arbitrary-precision arithmetic).
 * The lexer reports every error in a source, then stops the compiler before
 * parsing (Appendix A.1 lists the codes).
 */

use[
    CTX_NO_ANSWER,
    PH_LEXER,
    Q_PARSE_RAW_BODY,
    TOK_SIZE,
    T_AMP,
    T_ANDAND,
    T_ARROW,
    T_ASSIGN_OFS,
    T_AT,
    T_ATNAME,
    T_BANG,
    T_BYTE,
    T_CARET,
    T_CHAR,
    T_COLON,
    T_COMMA,
    T_CSTR,
    T_DCOLON,
    T_DOT,
    T_DOTDOT,
    T_EOF,
    T_EQ,
    T_EQEQ,
    T_FATARROW,
    T_FLOAT,
    T_FSTR,
    T_GE,
    T_GT,
    T_HASH,
    T_IDENT,
    T_INT,
    T_LBRACE,
    T_LBRACK,
    T_LE,
    T_LPAREN,
    T_LT,
    T_MINUS,
    T_MINUSS,
    T_MINUSW,
    T_NE,
    T_OROR,
    T_PERCENT,
    T_PIPE,
    T_PLUS,
    T_PLUSPLUS,
    T_PLUSS,
    T_PLUSW,
    T_QUESTION,
    T_RAWBLOCK,
    T_RBRACE,
    T_RBRACK,
    T_ROTL,
    T_ROTR,
    T_RPAREN,
    T_RSTR,
    T_SEMI,
    T_SHL,
    T_SHR,
    T_SLASH,
    T_STAR,
    T_STARS,
    T_STARSTAR,
    T_STARW,
    T_STR,
    T_TILDE,
    T_XOR,
    from defs
];
use[
    KW_COMPTIME,
    KW_FUNC,
    KW_ISOLATED,
    KW_OP,
    KW_PURE,
    KW_UNSAFE,
    W_ABORT,
    W_ADDRESS,
    W_BASE,
    W_BENCH,
    W_CAPS,
    W_COMPTIME,
    W_CONSTRAINT,
    W_DEFAULTS,
    W_DEFER,
    W_DERIVE,
    W_ENV,
    W_ERRDEFER,
    W_EVAL,
    W_FROM,
    W_FUNC,
    W_HANDLE,
    W_INTERFACE,
    W_INTERNC,
    W_INV,
    W_INVARIANT,
    W_LAST,
    W_LINK,
    W_MODE,
    W_NUM,
    W_ON,
    W_ONERROR,
    W_PACKED,
    W_POST,
    W_PRE,
    W_PRED,
    W_PREDICATE,
    W_RESUME,
    W_REVERSE,
    W_SECTION,
    W_SHOULD_FAIL,
    W_SKIP,
    W_STEP,
    W_SWAP,
    W_SYNTAX,
    W_TAKE,
    W_TARGETS,
    W_TEST,
    W_TIMELINE,
    W_TIMEOUT,
    W_TO,
    W_UNSAFE,
    W_UNTIL,
    W_VOID,
    W_W,
    W_WHERE,
    W_WITH,
    W_WRT,
    W_X,
    W_ZORK,
    from syntax
];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_mem,
    buf_new,
    byte_at,
    byte_of,
    cstr_addr,
    cstr_at,
    err_cstr,
    fe_alloc,
    fe_copy,
    fe_exit,
    fe_map,
    fe_perm_begin,
    fe_perm_end,
    fe_scratch,
    fe_scratch_done,
    fe_unmap,
    mem_eq,
    range_is,
    from rt
];
use[as_tok, tok_rec_add, tok_synth_pos, tok_txt, token from records];
use[ctx_diag_where, zork_fix, zork_ref, zork_symbol, zork_where from sigma::zork::context];
use[zork_finish, zork_report from sigma::zork::zork];
use[lex_unicode_init from sigma::compiler::infrastructure::lexer::unicode];
use[lex_check_source from sigma::compiler::core::hooks];
use[lex_block_comment, lex_line_comment from sigma::compiler::core::hooks];
use[
    lex_ident,
    lex_ident_start_at,
    lex_ident_unicode,
    lex_non_ascii,
    from sigma::compiler::core::hooks
];
use[lex_number, lex_number_is_float from sigma::compiler::core::hooks];
use[lex_char, lex_string from sigma::compiler::core::hooks];
use[lex_raw_body from sigma::compiler::infrastructure::lexer::rawblock];
use[ctx_ask from sigma::compiler::infrastructure::context::ask];
use[bindings_keywords from sigma::compiler::features::bindings::token];
use[closures_keywords from sigma::compiler::features::closures::token];
use[comptime_keywords from sigma::compiler::features::comptime::token];
use[contracts_keywords from sigma::compiler::features::contracts::token];
use[controlflow_keywords from sigma::compiler::features::controlflow::token];
use[declarations_keywords from sigma::compiler::features::declarations::token];
use[effects_keywords from sigma::compiler::features::effects::token];
use[expressions_keywords from sigma::compiler::features::expressions::token];
use[functions_keywords from sigma::compiler::features::functions::token];
use[generics_keywords from sigma::compiler::features::generics::token];
use[interop_keywords from sigma::compiler::features::interop::token];
use[loops_keywords from sigma::compiler::features::loops::token];
use[match_keywords from sigma::compiler::features::match::token];
use[math_keywords from sigma::compiler::features::math::token];
use[ownership_keywords from sigma::compiler::features::ownership::token];
use[timeline_keywords from sigma::compiler::features::timeline::token];
use[types_keywords from sigma::compiler::features::types::token];
use[unions_keywords from sigma::compiler::features::unions::token];
use[use_keywords from sigma::compiler::features::use::token];

/*
 * ── the intern table ────────────────────────────────────────────────────
 *
 * Every keyword and identifier spelled in any source, once. A token's id names
 * its entry, so the parser tests a contextual word (W_* in core/syntax.sig) by
 * comparing integers, and a keyword costs no lookup of its own. Open
 * addressing with linear probing over a power-of-two table, at most half full.
 */
store sym_entry {
    mut text: i64; // 0: an empty slot
    mut len:  i32;
    mut hash: i32;
    mut kind: i32; // T_IDENT or the keyword's KW_*
    mut id:   i32; // W_* for a contextual word, else above W_LAST
}

const SYM_HASH0: i64 = 2166136261; // FNV-1a, 31 bits
const SYM_PRIME: i64 = 16777619;
const SYM_MASK: i64  = 2147483647;

const SYME: i64     = 24; // sizeof[sym_entry]
mut G_sym_tab: i64  = 0;
mut G_sym_cap: i64  = 0;
mut G_sym_n: i64    = 0;
mut G_sym_next: i64 = W_LAST +% 1;
mut G_tok_id: i64   = 0; // the id of the identifier lex_token just read
mut G_ntok: i64     = 0;
mut G_src: i64      = 0; // source id of the current lex
mut G_oplen: i64    = 0; // length matched by lex_op

/*
 * ── byte classes ────────────────────────────────────────────────────────
 *
 * One table lookup answers "can this byte start or continue an identifier,
 * is it a digit, a space" in the hot loops, which read bytes directly: the
 * compiler does not inline calls, and a call per byte is most of a lexer's
 * time. lex_classes[] hands the table to the recognizer modules.
 */

const CL_START: i64 = 1;  // A-Z a-z _
const CL_CHAR: i64  = 2;  // ... and 0-9: continues an identifier
const CL_DIGIT: i64 = 4;  // 0-9
const CL_SPACE: i64 = 8;  // space, tab, CR, form feed (not LF)
const CL_HIGH: i64  = 16; // 128-255: part of a UTF-8 sequence

mut G_classes: i64 = 0; // 256 class bytes
mut G_single: i64  = 0; // 256 token kinds of bytes that are always a
// one-byte token: ( ) [ ] { } , ; ? # ~ (else 0)

export func lex_classes[] return[i64] {
    return G_classes;
}

export func lex_class_put[c: i64, bits: i64] {
    @unsafe {
        set deref[bitcast[G_classes +% c, rawptr], u8] = bits as u8;
    };
}

export func lex_classes_init[] {
    set G_classes = fe_alloc[256];
    mut c: i64    = 0;
    limit[c < 256][c +%= 1] {
        mut bits: i64 = 0;
        if[(c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95] {
            set bits = CL_START | CL_CHAR;
        };
        if[c >= 48 && c <= 57] {
            set bits = CL_CHAR | CL_DIGIT;
        };
        if[c == 32 || c == 9 || c == 13 || c == 12] {
            set bits = CL_SPACE;
        };
        if[c >= 128] {
            set bits = CL_HIGH;
        };
        lex_class_put[c, bits];
    };
    set G_single = fe_alloc[256];
    lex_single_put[40, T_LPAREN];
    lex_single_put[41, T_RPAREN];
    lex_single_put[91, T_LBRACK];
    lex_single_put[93, T_RBRACK];
    lex_single_put[123, T_LBRACE];
    lex_single_put[125, T_RBRACE];
    lex_single_put[44, T_COMMA];
    lex_single_put[59, T_SEMI];
    lex_single_put[63, T_QUESTION];
    lex_single_put[35, T_HASH];
    lex_single_put[126, T_TILDE];
}

export func lex_single_put[c: i64, kind: i64] {
    @unsafe {
        set deref[bitcast[G_single +% c, rawptr], u8] = kind as u8;
    };
}

export func lex_init[] {
    set G_sym_cap = 4096;
    set G_sym_tab = fe_alloc[G_sym_cap *% SYME];
    lex_classes_init[];
    lex_unicode_init[];
    // every feature registers the words of its own constructs
    bindings_keywords[];
    closures_keywords[];
    comptime_keywords[];
    contracts_keywords[];
    controlflow_keywords[];
    declarations_keywords[];
    effects_keywords[];
    expressions_keywords[];
    functions_keywords[];
    generics_keywords[];
    interop_keywords[];
    loops_keywords[];
    match_keywords[];
    math_keywords[];
    ownership_keywords[];
    timeline_keywords[];
    types_keywords[];
    unions_keywords[];
    use_keywords[];
    // the contextual words (book Appendix B) at their fixed ids
    lex_word_put["address", 7, W_ADDRESS];
    lex_word_put["base", 4, W_BASE];
    lex_word_put["bench", 5, W_BENCH];
    lex_word_put["caps", 4, W_CAPS];
    lex_word_put["comptime", 8, W_COMPTIME];
    lex_word_put["constraint", 10, W_CONSTRAINT];
    lex_word_put["defaults", 8, W_DEFAULTS];
    lex_word_put["defer", 5, W_DEFER];
    lex_word_put["derive", 6, W_DERIVE];
    lex_word_put["env", 3, W_ENV];
    lex_word_put["errdefer", 8, W_ERRDEFER];
    lex_word_put["eval", 4, W_EVAL];
    lex_word_put["from", 4, W_FROM];
    lex_word_put["func", 4, W_FUNC];
    lex_word_put["interface", 9, W_INTERFACE];
    lex_word_put["internc", 7, W_INTERNC];
    lex_word_put["inv", 3, W_INV];
    lex_word_put["invariant", 9, W_INVARIANT];
    lex_word_put["link", 4, W_LINK];
    lex_word_put["mode", 4, W_MODE];
    lex_word_put["num", 3, W_NUM];
    lex_word_put["on", 2, W_ON];
    lex_word_put["onerror", 7, W_ONERROR];
    lex_word_put["packed", 6, W_PACKED];
    lex_word_put["post", 4, W_POST];
    lex_word_put["pre", 3, W_PRE];
    lex_word_put["pred", 4, W_PRED];
    lex_word_put["predicate", 9, W_PREDICATE];
    lex_word_put["reverse", 7, W_REVERSE];
    lex_word_put["section", 7, W_SECTION];
    lex_word_put["should_fail", 11, W_SHOULD_FAIL];
    lex_word_put["skip", 4, W_SKIP];
    lex_word_put["step", 4, W_STEP];
    lex_word_put["swap", 4, W_SWAP];
    lex_word_put["syntax", 6, W_SYNTAX];
    lex_word_put["take", 4, W_TAKE];
    lex_word_put["targets", 7, W_TARGETS];
    lex_word_put["test", 4, W_TEST];
    lex_word_put["timeline", 8, W_TIMELINE];
    lex_word_put["timeout", 7, W_TIMEOUT];
    lex_word_put["to", 2, W_TO];
    lex_word_put["unsafe", 6, W_UNSAFE];
    lex_word_put["until", 5, W_UNTIL];
    lex_word_put["void", 4, W_VOID];
    lex_word_put["w", 1, W_W];
    lex_word_put["where", 5, W_WHERE];
    lex_word_put["wrt", 3, W_WRT];
    lex_word_put["x", 1, W_X];
    lex_word_put["zork", 4, W_ZORK];
    lex_word_put["abort", 5, W_ABORT];
    lex_word_put["handle", 6, W_HANDLE];
    lex_word_put["resume", 6, W_RESUME];
    lex_word_put["with", 4, W_WITH];
}

// the 31-bit hash of bytes [p, p + n): the one lex_token computes as it reads
export func sym_hash[p: i64, n: i64] return[i64] {
    mut h: i64 = SYM_HASH0;
    @unsafe {
        mut i: i64 = 0;
        limit[i < n][i +%= 1] {
            set h = ((h ^^ deref[bitcast[p +% i, rawptr], u8] as i64) *% SYM_PRIME) & SYM_MASK;
        };
    };
    return h;
}

// the entry of the name [p, p + n) with hash h, added as an identifier when new
export func sym_intern[p: i64, n: i64, h: i64] return[ptr[sym_entry]] {
    @unsafe {
        mut i: i64 = h & (G_sym_cap -% 1);
        limit {
            expr e = bitcast[G_sym_tab +% i *% SYME, ptr[sym_entry]];
            if[e.text == 0] {
                break;
            };
            if[e.hash == h && e.len == n && mem_eq[e.text, n, cstr_at[p], n] == 1] {
                return e;
            };
            set i = (i +% 1) & (G_sym_cap -% 1);
        };
        if[(G_sym_n +% 1) *% 2 > G_sym_cap] {
            sym_grow[];
            return sym_intern[p, n, h];
        };
        expr e     = bitcast[G_sym_tab +% i *% SYME, ptr[sym_entry]];
        set e.text = p;
        set e.len  = n as i32;
        set e.hash = h as i32;
        set e.kind = T_IDENT as i32;
        set e.id   = G_sym_next as i32;
        set G_sym_next += 1;
        set G_sym_n += 1;
        return e;
    };
}

// twice the slots, every entry moved to its new place
func sym_grow[] {
    expr old      = G_sym_tab;
    expr ocap     = G_sym_cap;
    set G_sym_cap = ocap *% 2;
    set G_sym_tab = fe_alloc[G_sym_cap *% SYME];
    @unsafe {
        mut j: i64 = 0;
        limit[j < ocap][j +%= 1] {
            expr oe = old +% j *% SYME;
            if[bitcast[oe, ptr[sym_entry]].text != 0] {
                mut i: i64 = bitcast[oe, ptr[sym_entry]].hash & (G_sym_cap -% 1);
                limit[bitcast[G_sym_tab +% i *% SYME, ptr[sym_entry]].text != 0] {
                    set i = (i +% 1) & (G_sym_cap -% 1);
                };
                fe_copy[G_sym_tab +% i *% SYME, oe, SYME];
            };
        };
    };
}

// a feature's keyword (its token.sig)
export func lex_kw_put[p_text: cstr, n: i64, kind: i64] {
    expr p     = cstr_addr[p_text];
    expr e     = sym_intern[p, n, sym_hash[p, n]];
    set e.kind = kind as i32;
}

// a contextual word, at its fixed id
func lex_word_put[p_text: cstr, n: i64, id: i64] {
    expr p   = cstr_addr[p_text];
    expr e   = sym_intern[p, n, sym_hash[p, n]];
    set e.id = id as i32;
}

// the id of the name [p, p + n): for tokens made after lexing
export func lex_word_id[p: i64, n: i64] return[i64] {
    return sym_intern[p, n, sym_hash[p, n]].id;
}

// the keyword kind of an identifier range, or T_IDENT
export func lex_kw_find[p: i64, n: i64] return[i64] {
    return sym_intern[p, n, sym_hash[p, n]].kind;
}

export func lex_count[] return[i64] {
    return G_ntok;
}

export func is_ident_start[c: i64] return[i64] {
    if[c >= 97 && c <= 122] {
        return 1;
    };
    if[c >= 65 && c <= 90] {
        return 1;
    };
    if[c == 95 || c >= 128] {
        return 1;
    };
    return 0;
}

export func is_ident_char[c: i64] return[i64] {
    if[is_ident_start[c] == 1] {
        return 1;
    };
    if[c >= 48 && c <= 57] {
        return 1;
    };
    return 0;
}

export func is_digit[c: i64] return[i64] {
    if[c >= 48 && c <= 57] {
        return 1;
    };
    return 0;
}

export func hex_val[c: i64] return[i64] {
    if[c >= 48 && c <= 57] {
        return c -% 48;
    };
    if[c >= 97 && c <= 102] {
        return c -% 87;
    };
    if[c >= 65 && c <= 70] {
        return c -% 55;
    };
    return 0 -% 1;
}

// ── errors ──────────────────────────────────────────────────────────────

// errors reported while lexing the current source: lex_source stops the
// compiler once the whole source is lexed, so the parser never sees a
// broken token stream (and never adds errors that only follow from it)
mut G_lex_errs: i64 = 0;
mut G_data: i64     = 0; // the text of the current source

// the position (line << 24 | column) of byte p of the current source.
// Computed from the start of the text: errors are rare, and this keeps every
// recognizer's positions right, also inside tokens that span lines.
export func lex_pos_at[p: i64] return[i64] {
    mut line: i64  = 1;
    mut start: i64 = G_data;
    mut q: i64     = G_data;
    limit[q < p][q +%= 1] {
        if[byte_of[q] == '\n' as i64] {
            set line += 1;
            set start = q +% 1;
        };
    };
    return (line << 24) | (p -% start +% 1);
}

/*
 * ── lexer context for Zork (book 23.12) ────────────────────────────────
 * The lexer has no tree, but the tokens it already emitted say which
 * declaration the error is in: the last top-level func or store (and an op
 * inside a store), until the brace that closes it.
 */
mut G_lex_toks: i64 = 0; // the token buffer of the current lex

func lex_tok_word[t: i64, w_text: cstr] return[i64] {
    expr k = as_tok[t].kind;
    if[k == T_IDENT || k == T_STR || k == T_RSTR || k == 0] {
        return 0;
    };
    return range_is[tok_txt[t], as_tok[t].len, w_text];
}

// "the function 'f'", "the operation 'get' of the store 'S'", or 0
export func lex_where[p: i64] return[i64] {
    if[G_lex_toks == 0] {
        return 0;
    };
    mut depth: i64 = 0;
    mut dk: i64    = 0; // the declaration's kind text, name token
    mut dn: i64    = 0;
    mut ok: i64    = 0; // an op inside a store: name token
    mut t: i64     = G_lex_toks;
    limit[as_tok[t].kind != 0 && tok_txt[t] < p][t +%= TOK_SIZE] {
        expr k   = as_tok[t].kind;
        expr nx  = t +% TOK_SIZE;
        expr nxk = as_tok[nx].kind;
        if[k == T_LBRACE] {
            set depth += 1;
        } elif[k == T_RBRACE] {
            set depth -= 1;
            if[depth <= 0] {
                set depth = 0;
                set dk    = 0;
                set ok    = 0;
            } elif[depth == 1] {
                set ok = 0;
            };
        } elif[depth == 0 && nxk == T_IDENT && tok_txt[nx] < p] {
            if[lex_tok_word[t, "func"] == 1] {
                set dk = cstr_addr["the function"];
                set dn = nx;
                set ok = 0;
            } elif[lex_tok_word[t, "store"] == 1] {
                set dk = cstr_addr["the store"];
                set dn = nx;
                set ok = 0;
            };
        } elif[depth == 1 && dk != 0 && nxk == T_IDENT && lex_tok_word[t, "op"] == 1 && tok_txt[nx] < p] {
            set ok = nx;
        };
    };
    if[dk == 0] {
        return 0;
    };
    expr b = buf_new[64];
    if[ok != 0] {
        buf_cstr[b, "the operation '"];
        buf_mem[b, tok_txt[ok], as_tok[ok].len];
        buf_cstr[b, "' of "];
    };
    buf_cstr[b, cstr_at[dk]];
    buf_cstr[b, " '"];
    buf_mem[b, tok_txt[dn], as_tok[dn].len];
    buf_cstr[b, "'"];
    return buf_cstr_copy[b];
}

// fill where when the reporter left it empty
func lex_ctx_fill[p: i64] {
    if[ctx_diag_where[] == 0] {
        expr w = lex_where[p];
        if[w != 0] {
            zork_where[w];
        };
    };
}

export func lex_error_at[code_text: cstr, msg_text: cstr, p: i64] {
    set G_lex_errs += 1;
    lex_ctx_fill[p];
    zork_report[PH_LEXER, code_text, msg_text, G_src, lex_pos_at[p]];
}

// a warning: reported, but it does not stop the compiler
export func lex_warn_at[code_text: cstr, msg: i64, p: i64] {
    lex_ctx_fill[p];
    zork_report[PH_LEXER, code_text, cstr_at[msg], G_src, lex_pos_at[p]];
}

// lex_error_at for the malformed text [p, e): "<msg> '<text>'", the text being
// the context symbol (so the diagnostic underlines all of it)
export func lex_error_span[code_text: cstr, msg_text: cstr, p: i64, e: i64] {
    expr b = buf_new[64];
    buf_cstr[b, msg_text];
    buf_cstr[b, " '"];
    buf_mem[b, p, e -% p];
    buf_byte[b, 39];
    zork_symbol[cstr_at[p], e -% p];
    lex_error_at[code_text, cstr_at[buf_cstr_copy[b]], p];
}

// lex_op(p, avail): the operator/punctuation kind at p, its length in
// G_oplen; 0 when the byte starts no operator. Longest match wins.
export func lex_op[p: i64, avail: i64] return[i64] {
    expr c      = byte_of[p];
    mut c1: i64 = 0;
    mut c2: i64 = 0;
    mut c3: i64 = 0;
    if[avail > 1] {
        set c1 = byte_at[p, 1];
    };
    if[avail > 2] {
        set c2 = byte_at[p, 2];
    };
    if[avail > 3] {
        set c3 = byte_at[p, 3];
    };
    set G_oplen = 1;
    // the Unicode spellings of <= and >= (book 6.3): U+2264, U+2265
    if[c == 226 && c1 == 137 && (c2 == 164 || c2 == 165)] {
        set G_oplen = 3;
        if[c2 == 164] {
            return T_LE;
        };
        return T_GE;
    };
    // single structural punctuation
    if[c == 40] { return T_LPAREN; };
    if[c == 41] { return T_RPAREN; };
    if[c == 91] { return T_LBRACK; };
    if[c == 93] { return T_RBRACK; };
    if[c == 123] { return T_LBRACE; };
    if[c == 125] { return T_RBRACE; };
    if[c == 44] { return T_COMMA; };
    if[c == 59] { return T_SEMI; };
    if[c == 63] { return T_QUESTION; };
    if[c == 35] { return T_HASH; };
    if[c == 126] { return T_TILDE; };
    if[c == 58] {
        if[c1 == 58] {
            set G_oplen = 2;
            return T_DCOLON;
        };
        return T_COLON;
    };
    if[c == 46] {
        if[c1 == 46] {
            set G_oplen = 2;
            return T_DOTDOT;
        };
        return T_DOT;
    };
    if[c == 61] {
        if[c1 == 61] {
            set G_oplen = 2;
            return T_EQEQ;
        };
        if[c1 == 62] {
            set G_oplen = 2;
            return T_FATARROW;
        };
        return T_EQ;
    };
    if[c == 33] {
        if[c1 == 61] {
            set G_oplen = 2;
            return T_NE;
        };
        return T_BANG;
    };
    if[c == 60] {
        if[c1 == 60] {
            if[c2 == 124] {
                if[c3 == 61] {
                    set G_oplen = 4;
                    return T_ROTL +% T_ASSIGN_OFS;
                };
                set G_oplen = 3;
                return T_ROTL;
            };
            if[c2 == 61] {
                set G_oplen = 3;
                return T_SHL +% T_ASSIGN_OFS;
            };
            set G_oplen = 2;
            return T_SHL;
        };
        if[c1 == 61] {
            set G_oplen = 2;
            return T_LE;
        };
        return T_LT;
    };
    if[c == 62] {
        if[c1 == 62] {
            if[c2 == 124] {
                if[c3 == 61] {
                    set G_oplen = 4;
                    return T_ROTR +% T_ASSIGN_OFS;
                };
                set G_oplen = 3;
                return T_ROTR;
            };
            if[c2 == 61] {
                set G_oplen = 3;
                return T_SHR +% T_ASSIGN_OFS;
            };
            set G_oplen = 2;
            return T_SHR;
        };
        if[c1 == 61] {
            set G_oplen = 2;
            return T_GE;
        };
        return T_GT;
    };
    if[c == 38] {
        if[c1 == 38] {
            set G_oplen = 2;
            return T_ANDAND;
        };
        if[c1 == 61] {
            set G_oplen = 2;
            return T_AMP +% T_ASSIGN_OFS;
        };
        return T_AMP;
    };
    if[c == 124] {
        if[c1 == 124] {
            set G_oplen = 2;
            return T_OROR;
        };
        if[c1 == 61] {
            set G_oplen = 2;
            return T_PIPE +% T_ASSIGN_OFS;
        };
        return T_PIPE;
    };
    if[c == 94] {
        if[c1 == 94] {
            if[c2 == 61] {
                set G_oplen = 3;
                return T_XOR +% T_ASSIGN_OFS;
            };
            set G_oplen = 2;
            return T_XOR;
        };
        if[c1 == 61] {
            set G_oplen = 2;
            return T_CARET +% T_ASSIGN_OFS;
        };
        return T_CARET;
    };
    if[c == 47] {
        if[c1 == 61] {
            set G_oplen = 2;
            return T_SLASH +% T_ASSIGN_OFS;
        };
        return T_SLASH;
    };
    if[c == 37] {
        if[c1 == 61] {
            set G_oplen = 2;
            return T_PERCENT +% T_ASSIGN_OFS;
        };
        return T_PERCENT;
    };
    if[c == 64] {
        return T_AT;
    };
    // + - * with their wrapping (%), saturating (|), and assigning forms
    mut base_kind: i64 = 0;
    mut w_kind: i64    = 0;
    mut s_kind: i64    = 0;
    if[c == 43] {
        set base_kind = T_PLUS;
        set w_kind    = T_PLUSW;
        set s_kind    = T_PLUSS;
        if[c1 == 43] {
            set G_oplen = 2;
            return T_PLUSPLUS;
        };
    };
    if[c == 45] {
        set base_kind = T_MINUS;
        set w_kind    = T_MINUSW;
        set s_kind    = T_MINUSS;
        if[c1 == 62] {
            set G_oplen = 2;
            return T_ARROW;
        };
    };
    if[c == 42] {
        set base_kind = T_STAR;
        set w_kind    = T_STARW;
        set s_kind    = T_STARS;
        if[c1 == 42] {
            set G_oplen = 2;
            return T_STARSTAR;
        };
    };
    if[base_kind == 0] {
        return 0;
    };
    if[c1 == 37] {
        if[c2 == 61] {
            set G_oplen = 3;
            return w_kind +% T_ASSIGN_OFS;
        };
        set G_oplen = 2;
        return w_kind;
    };
    if[c1 == 124 && c2 != 124] {
        if[c2 == 61] {
            set G_oplen = 3;
            return s_kind +% T_ASSIGN_OFS;
        };
        set G_oplen = 2;
        return s_kind;
    };
    if[c1 == 61] {
        set G_oplen = 2;
        return base_kind +% T_ASSIGN_OFS;
    };
    return base_kind;
}

// ── tokens ──────────────────────────────────────────────────────────────

// write the token record at tp: kind, text p..p+len, its position at (where
// it is, in the text being lexed: a raw block's text starts after it)
export func lex_emit[tp: i64, kind: i64, p: i64, len: i64, at: i64] {
    @unsafe {
        expr t     = bitcast[tp, ptr[token]];
        set t.kind = kind as[truncate, i16];
        set t.rec  = G_lex_ri as[truncate, u16];
        set t.len  = len as i32;
        set t.id   = 0;
        set t.off  = (at -% G_data) as i32;
    };
}

/*
 * ── token positions ─────────────────────────────────────────────────────
 * A token keeps its byte offset in the text it was lexed from (token.off)
 * and that text's record (token.rec, core/records tok_rec_add). Line and
 * column (line << 24 | column, both 1-based) come from the text's line
 * table, built the first time one is asked for. The parser asks for its
 * tokens in order, so the last line found is tried first, then the next
 * one, before a binary search.
 */
store tok_textrec {
    mut data:   i64; // the text
    mut lines:  i64; // the offset where each line starts (i32 each), 0 until asked
    mut nlines: i64;
    mut last:   i64; // the line index the last lookup found
    mut lo:     i64; // ... its first byte's offset
    mut hi:     i64; // ... and the next line's (lo = hi = 0: none yet)
    mut n:      i32; // the text's length
    mut pad:    i32;
}

mut G_lrec: i64    = 0; // tok_textrec pointers, by record index
mut G_caplrec: i64 = 0;
mut G_lex_ri: i64  = 0; // the record index of the current lex_source

func lrec_at[i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[G_lrec +% i *% 8, rawptr], i64];
    };
}

// a new text record for the text at data, n bytes long: its index
func tok_textrec_new[data: i64, n: i64] return[i64] {
    expr ri = tok_rec_add[data];
    if[ri == 0] {
        err_cstr["sigma: more than 65535 source texts in one compilation\n"];
        fe_exit[97];
    };
    fe_perm_begin[];
    if[ri >= G_caplrec] {
        mut nc: i64 = 64;
        if[G_caplrec > 0] {
            set nc = G_caplrec *% 2;
        };
        expr nr = fe_alloc[nc *% 8];
        if[G_caplrec > 0] {
            fe_copy[nr, G_lrec, G_caplrec *% 8];
        };
        set G_lrec    = nr;
        set G_caplrec = nc;
    };
    expr x = fe_alloc[sizeof[tok_textrec] as i64];
    fe_perm_end[];
    @unsafe {
        expr r                                             = bitcast[x, ptr[tok_textrec]];
        set r.data                                         = data;
        set r.n                                            = n as i32;
        set deref[bitcast[G_lrec +% ri *% 8, rawptr], i64] = x;
    };
    return ri;
}

func rec_p[x: i64] return[ptr[tok_textrec]] {
    @unsafe {
        return bitcast[x, ptr[tok_textrec]];
    };
}

func line_start[x: i64, k: i64] return[i64] {
    @unsafe {
        return deref[bitcast[x +% k *% 4, rawptr], i32] as i64;
    };
}

// the line table of r's text: the offset where each line starts (i32 each)
func tok_lines_build[r: ptr[tok_textrec]] {
    expr data   = r.data;
    expr e      = data +% (r.n as i64);
    mut nl: i64 = 1;
    mut k: i64  = data;
    @unsafe {
        limit[k < e][k +%= 1] {
            if[deref[bitcast[k, rawptr], u8] == 10] {
                set nl += 1;
            };
        };
    };
    fe_perm_begin[];
    expr x = fe_alloc[nl *% 4];
    fe_perm_end[];
    mut i: i64 = 1;
    @unsafe {
        set k = data;
        limit[k < e][k +%= 1] {
            if[deref[bitcast[k, rawptr], u8] == 10] {
                set deref[bitcast[x +% i *% 4, rawptr], i32] = (k +% 1 -% data) as i32;
                set i += 1;
            };
        };
    };
    set r.lines  = x;
    set r.nlines = nl;
}

// line << 24 | column of byte offset off of the text of record rec
export func tok_linecol[rec: i64, off: i64] return[i64] {
    expr r = rec_p[rec];
    if[r.lines == 0] {
        tok_lines_build[r];
    };
    expr x     = r.lines;
    expr nl    = r.nlines;
    mut k: i64 = r.last;
    if[line_start[x, k] > off || (k +% 1 < nl && off >= line_start[x, k +% 1])] {
        if[k +% 1 < nl && line_start[x, k +% 1] <= off && (k +% 2 == nl || off < line_start[x, k +% 2])] {
            set k += 1;
        } else {
            // the last line that starts at or before off
            mut a: i64 = 0;
            mut b: i64 = nl;
            limit[b -% a > 1] {
                expr m = (a +% b) >> 1;
                if[line_start[x, m] <= off] {
                    set a = m;
                } else {
                    set b = m;
                };
            };
            set k = a;
        };
        set r.last = k;
    };
    set r.lo = line_start[x, k];
    set r.hi = 9223372036854775807;
    if[k +% 1 < nl] {
        set r.hi = line_start[x, k +% 1];
    };
    return ((k +% 1) << 24) | (off -% r.lo +% 1);
}

// the position (line << 24 | column) of the token at t
export func tok_pos[t: i64] return[i64] {
    @unsafe {
        expr tk = bitcast[t, ptr[token]];
        expr ri = tk.rec as i64;
        expr o  = tk.off as i64;
        if[ri == 0] {
            return tok_synth_pos[o];
        };
        expr x = deref[bitcast[G_lrec +% ri *% 8, rawptr], i64];
        expr r = bitcast[x, ptr[tok_textrec]];
        // most asks fall on the line of the last one
        if[o >= r.lo && o < r.hi] {
            return ((r.last +% 1) << 24) | (o -% r.lo +% 1);
        };
        return tok_linecol[x, o];
    };
}

/*
 * the kind of raw body a token introduces (RAW_*), else 0. Which tokens do is
 * grammar, so the lexer asks the parser ahead of time (Q_PARSE_RAW_BODY)
 * rather than keep its own list. Called only for @names and seven-letter
 * identifiers (lex_source).
 */
export func lex_raw_mode[kind: i64, p: i64, q: i64] return[i64] {
    expr r = ctx_ask[Q_PARSE_RAW_BODY, kind, p, q -% p];
    if[r == CTX_NO_ANSWER] {
        return 0;
    };
    return r;
}

/*
 * the token starting at p (not whitespace): its kind, or 0 for a comment or
 * a character that starts no token (reported); its end in G_tok_end, and in
 * G_tok_lines whether it may span lines (strings, character literals that
 * recover over a line break, block comments). Identifiers come first: they
 * are most of a source's tokens.
 */
mut G_tok_end: i64   = 0;
mut G_tok_lines: i64 = 0;

export func lex_token[p: i64, se: i64] return[i64] {
    mut c: i64      = 0;
    mut c1: i64     = 0;
    mut cls: i64    = 0;
    mut single: i64 = 0;
    @unsafe {
        set c = deref[bitcast[p, rawptr], u8] as i64;
        if[p +% 1 < se] {
            set c1 = deref[bitcast[p +% 1, rawptr], u8] as i64;
        };
        set cls    = deref[bitcast[G_classes +% c, rawptr], u8] as i64;
        set single = deref[bitcast[G_single +% c, rawptr], u8] as i64;
    };
    set G_tok_lines = 0;
    if[(cls & CL_START) != 0] {
        if[(c == 98 && c1 == 39) || (c == 114 && c1 == 34) || (c == 99 && c1 == 34)] {
            return lex_prefixed_literal[p, se, c];
        };
        if[c == 102 && c1 == 34] {
            // f"...": lex_source expands it (lex_fstr)
            set G_tok_end = p +% 1;
            return T_FSTR;
        };
        // ASCII letters, digits and _, hashed as they are read
        mut q: i64 = p;
        mut h: i64 = SYM_HASH0;
        mut b: i64 = 0;
        @unsafe {
            limit[q < se][q +%= 1] {
                set b = deref[bitcast[q, rawptr], u8] as i64;
                if[(deref[bitcast[G_classes +% b, rawptr], u8] as i64 & CL_CHAR) == 0] {
                    break;
                };
                set h = ((h ^^ b) *% SYM_PRIME) & SYM_MASK;
            };
        };
        if[q < se && b >= 128] {
            set q = lex_ident_unicode[q, se];
            set h = sym_hash[p, q -% p];
        };
        set G_tok_end = q;
        expr e        = sym_intern[p, q -% p, h];
        set G_tok_id  = e.id;
        return e.kind;
    };
    if[single != 0] {
        set G_tok_end = p +% 1;
        return single;
    };
    if[(cls & CL_DIGIT) != 0] {
        set G_tok_end = lex_number[p, se];
        if[lex_number_is_float[] == 1] {
            return T_FLOAT;
        };
        return T_INT;
    };
    if[c == 47 && c1 == 47] {
        set G_tok_end = lex_line_comment[p, se];
        return 0;
    };
    if[c == 47 && c1 == 42] {
        set G_tok_lines = 1;
        set G_tok_end   = lex_block_comment[p, se];
        return 0;
    };
    if[c == 34] {
        set G_tok_lines = 1;
        set G_tok_end   = lex_string[p, se, 1];
        return T_STR;
    };
    if[c == 39] {
        set G_tok_lines = 1;
        set G_tok_end   = lex_char[p, se, 0];
        return T_CHAR;
    };
    if[c == 64] {
        return lex_at_name[p, se];
    };
    expr punct = lex_op[p, se -% p];
    if[punct != 0] {
        set G_tok_end = p +% G_oplen;
        return punct;
    };
    if[(cls & CL_HIGH) != 0] {
        if[lex_ident_start_at[p, se] == 1] {
            set G_tok_end = lex_ident[p, se];
            return T_IDENT;
        };
        set G_tok_end = lex_non_ascii[p, se];
        return 0;
    };
    if[c > 32 && c < 127] {
        zork_symbol[cstr_at[p], 1];
    };
    lex_error_at["L004", "Invalid character in source", p];
    set G_tok_end = p +% 1;
    return 0;
}

/*
 * ── interpolated strings (book 4.6.1) ───────────────────────────────────
 * f"a{x}b" is the item list "a", x, "b", spliced where it stands: in a call
 * it is that many arguments (io::print[f"n={n}\n"] is io::print["n=", n,
 * "\n"]), in an array literal that many elements. The lexer writes those
 * tokens and the parser never sees an f-string. A text piece is a T_STR token over
 * the source from the byte before the piece to the byte after it (a quote or
 * a brace), so decode_string, which drops a string token's first and last
 * byte, reads the piece; {{ and }} end a piece after their first brace. An
 * {expr} is lexed in place, with its own positions. G_fstr_keep
 * keeps the literal as one T_STR token instead (std::syntax's parse_source, for
 * a tool that reformats source).
 */
mut G_fstr_keep: i64 = 0;

export func lex_set_fstr_keep[on: i64] {
    set G_fstr_keep = on;
}

mut G_fstr_n: i64 = 0; // tokens written by the current lex_fstr

func fstr_put[tp: i64, kind: i64, p: i64, len: i64] {
    if[G_fstr_keep == 0] {
        lex_emit[tp +% G_fstr_n *% TOK_SIZE, kind, p, len, p];
        set G_fstr_n += 1;
    };
}

// a text piece from delimiter a to delimiter b (both kept, then dropped by
// decode_string); nothing for an empty piece. items counts the list's items.
func fstr_piece[tp: i64, a: i64, b: i64, items: i64] return[i64] {
    if[b -% a < 2] {
        return items;
    };
    if[items > 0] {
        fstr_put[tp, T_COMMA, a, 1];
    };
    fstr_put[tp, T_STR, a, b -% a +% 1];
    return items +% 1;
}

// the end of the {expr} starting at e (the byte after '{'): its '}', or 0
func fstr_expr_end[e: i64, se: i64, long: i64] return[i64] {
    mut depth: i64 = 0;
    mut j: i64     = e;
    if[long == 0] {
        // no '}' left on the line: the brace is unclosed (and a quote after
        // it ends the f-string, not a string inside it)
        mut r: i64 = e;
        limit[r < se && byte_of[r] != 10 && byte_of[r] != 125][r +%= 1] {};
        if[r >= se || byte_of[r] != 125] {
            return 0;
        };
    };
    limit[j < se] {
        expr k = byte_of[j];
        if[k == 34 || (k == 102 && j +% 1 < se && byte_of[j +% 1] == 34)] {
            // a string inside the expression, an f-string too
            mut s0: i64 = j;
            if[k == 102] {
                set s0 = j +% 1;
            };
            set j = lex_string[s0, se, 1];
            continue;
        };
        if[k == 10 && long == 0] {
            return 0;
        };
        if[k == 40 || k == 91 || k == 123] {
            set depth += 1;
        } elif[k == 41 || k == 93] {
            set depth -= 1;
        } elif[k == 125] {
            if[depth == 0] {
                return j;
            };
            set depth -= 1;
        } elif[k == 58 && depth == 0 && byte_of[j +% 1] != 58 && byte_of[j -% 1] != 58] {
            lex_error_at[
                "L018",
                "Format specs in f-strings ({x:spec}) are not supported yet: format the value first",
                j,
            ];
        };
        set j +%= 1;
    };
    return 0;
}

// the tokens of an {expr}, bytes [a, b)
func fstr_lex_expr[tp: i64, a: i64, b: i64] {
    mut q: i64 = a;
    limit[q < b] {
        expr c = byte_of[q];
        if[c == 32 || c == 9 || c == 10 || c == 13] {
            set q +%= 1;
            continue;
        };
        expr kind = lex_token[q, b];
        if[kind == T_FSTR] {
            // a nested f-string: its own list, one item of this one
            expr keep       = G_fstr_keep;
            expr n0         = G_fstr_n;
            set G_fstr_n    = 0;
            expr nn         = lex_fstr[tp +% n0 *% TOK_SIZE, q, b];
            set G_fstr_n    = n0 +% nn;
            set G_fstr_keep = keep;
            set q           = G_tok_end;
            continue;
        };
        expr e = G_tok_end;
        if[kind > 0] {
            fstr_put[tp, kind, q, e -% q];
        };
        set q = e;
    };
}

// f"..." / f"""...""" at p: its tokens at tp, their count returned, its end in
// G_tok_end (one T_STR token in keep mode)
export func lex_fstr[tp: i64, p: i64, se: i64] return[i64] {
    expr n_outer  = G_fstr_n;
    set G_fstr_n  = 0;
    expr q        = p +% 1;
    mut long: i64 = 0;
    if[q +% 2 < se && byte_of[q +% 1] == 34 && byte_of[q +% 2] == 34] {
        set long = 1;
    };
    // the piece's opening delimiter: the (last) opening quote
    mut fs: i64 = q;
    mut i: i64  = q +% 1;
    if[long == 1] {
        set fs = q +% 2;
        set i  = q +% 3;
    };
    mut items: i64 = 0;
    mut fin: i64   = 0;
    limit[i < se] {
        expr c = byte_of[i];
        if[c == 92 && i +% 1 < se] {
            set i +%= 2;
            continue;
        };
        if[c == 10 && long == 0] {
            break;
        };
        if[c == 34 && (long == 0 || (i +% 2 < se && byte_of[i +% 1] == 34 && byte_of[i +% 2] == 34))] {
            set items = fstr_piece[tp, fs, i, items];
            set fin   = i +% 1;
            if[long == 1] {
                set fin = i +% 3;
            };
            break;
        };
        if[(c == 123 || c == 125) && i +% 1 < se && byte_of[i +% 1] == c] {
            // {{ or }}: the piece ends after the first brace
            set items = fstr_piece[tp, fs, i +% 1, items];
            set fs    = i +% 1;
            set i +%= 2;
            continue;
        };
        if[c == 125] {
            lex_error_at["L018", "A single '}' in an f-string: write '}}' for a brace", i];
            set i +%= 1;
            continue;
        };
        if[c == 123] {
            set items = fstr_piece[tp, fs, i, items];
            expr e    = fstr_expr_end[i +% 1, se, long];
            if[e == 0] {
                lex_error_at["L018", "An f-string '{' with no '}' closing it", i];
                // the literal ends at the next quote on the line (or the line)
                mut k: i64 = i +% 1;
                limit[k < se && byte_of[k] != 10 && byte_of[k] != 34][k +%= 1] {};
                set fin = k;
                if[k < se && byte_of[k] == 34] {
                    set fin = k +% 1;
                };
                break;
            };
            if[e == i +% 1] {
                lex_error_at["L018", "An empty {} in an f-string: write '{{}}' for braces", i];
            } else {
                if[items > 0] {
                    fstr_put[tp, T_COMMA, i, 1];
                };
                fstr_lex_expr[tp, i +% 1, e];
                set items += 1;
            };
            set fs = e;
            set i  = e +% 1;
            continue;
        };
        set i +%= 1;
    };
    if[fin == 0] {
        lex_error_at["L002", "Unterminated string literal", p];
        set fin = se;
        if[i < se] {
            set fin = i;
        };
    };
    // f"" is "": the empty piece between the quotes
    if[items == 0 && G_fstr_keep == 0] {
        fstr_put[tp, T_STR, fin -% 2, 2];
    };
    if[G_fstr_keep == 1] {
        lex_emit[tp, T_STR, p, fin -% p, p];
        set G_fstr_n = 1;
    };
    set G_tok_end = fin;
    expr n        = G_fstr_n;
    set G_fstr_n  = n_outer;
    return n;
}

// b'c', r"raw" and c"cstr" (p at the b, r or c)
export func lex_prefixed_literal[p: i64, se: i64, c: i64] return[i64] {
    set G_tok_lines = 1;
    if[c == 98] {
        set G_tok_end = lex_char[p +% 1, se, 1];
        return T_BYTE;
    };
    if[c == 99] {
        set G_tok_end = lex_string[p +% 1, se, 1];
        return T_CSTR;
    };
    set G_tok_end = lex_string[p +% 1, se, 0];
    return T_RSTR;
}

// @name: intrinsics, hooks, and the raw bodies of @asm / @sigil
export func lex_at_name[p: i64, se: i64] return[i64] {
    expr q        = lex_ident_ascii[p +% 1, se];
    set G_tok_end = q;
    if[q -% p == 9 && mem_eq[p +% 1, 8, "comptime", 8] == 1] {
        // @comptime (book 22.1): the compile-time keyword, spelled like
        // the rest of compile-time Sigma
        return KW_COMPTIME;
    };
    if[q -% p == 7 && mem_eq[p +% 1, 6, "unsafe", 6] == 1] {
        // @unsafe (book 5.15): spelled with @, like @comptime
        return KW_UNSAFE;
    };
    if[q > p +% 1] {
        return T_ATNAME;
    };
    return T_AT;
}

// one past the ASCII identifier characters from q
export func lex_ident_ascii[q0: i64, se: i64] return[i64] {
    mut q: i64 = q0;
    limit[q < se && (byte_at[G_classes, byte_of[q]] & CL_CHAR) != 0][q +%= 1] {};
    return q;
}

// the line state of the scan: lex_source advances it over every newline
mut G_line: i64   = 1;
mut G_lstart: i64 = 0;

// the line table of the text being lexed (tok_textrec.lines), built as the
// scan passes each newline
mut G_ltab: i64 = 0;
mut G_lnum: i64 = 0;
mut G_lcap: i64 = 0;

// a line starts at byte s of the text being lexed (s past the last one)
func line_mark[s: i64] {
    expr o = s -% G_data;
    @unsafe {
        if[o <= deref[bitcast[G_ltab +% (G_lnum -% 1) *% 4, rawptr], i32] as i64] {
            return; // seen already (a rescan)
        };
    };
    if[G_lnum == G_lcap] {
        expr nc = G_lcap *% 2;
        fe_perm_begin[];
        expr x = fe_alloc[nc *% 4];
        fe_perm_end[];
        fe_copy[x, G_ltab, G_lnum *% 4];
        set G_ltab = x;
        set G_lcap = nc;
    };
    @unsafe {
        set deref[bitcast[G_ltab +% G_lnum *% 4, rawptr], i32] = o as[truncate, i32];
    };
    set G_lnum += 1;
}

export func lex_lines[p: i64, e: i64] {
    mut k: i64 = p;
    @unsafe {
        limit[k < e][k +%= 1] {
            if[deref[bitcast[k, rawptr], u8] as i64 == 10] {
                set G_line += 1;
                set G_lstart = k +% 1;
                line_mark[k +% 1];
            };
        };
    };
}

// after @asm / @sigil / internc at q: an optional architecture name token,
// then the braced body as one T_RAWBLOCK token. Returns where to go on, and
// the tokens written in G_raw_tokens.
mut G_raw_tokens: i64 = 0;

export func lex_raw_block[tp: i64, q: i64, se: i64, raw_kind: i64] return[i64] {
    set G_raw_tokens = 0;
    mut r: i64       = q;
    mut out: i64     = tp;
    limit[r < se && (byte_of[r] == ' ' as i64 || byte_of[r] == '\t' as i64 || byte_of[r] == '\n' as i64 || byte_of[r] == '\r' as i64)][r +%= 1] {};
    lex_lines[q, r];
    // an architecture name before the body: @sigil x86_64 { ... }
    if[r < se && is_ident_start[byte_of[r]] == 1] {
        expr ae     = lex_ident_ascii[r, se];
        mut af: i64 = ae;
        limit[af < se && (byte_of[af] == ' ' as i64 || byte_of[af] == '\t' as i64)][af +%= 1] {};
        if[af < se && byte_of[af] == '{' as i64] {
            lex_emit[out, T_IDENT, r, ae -% r, r];
            set out +%= TOK_SIZE;
            set G_raw_tokens += 1;
            set r = af;
        };
    };
    if[r >= se || byte_of[r] != '{' as i64] {
        return q;
    };
    mut e: i64 = lex_raw_body[r, se, raw_kind];
    if[e == 0] {
        lex_error_at["P003", "Unclosed delimiter: the @asm/@sigil body has no closing }", r];
        set e = se;
    };
    lex_emit[out, T_RAWBLOCK, r +% 1, e -% r -% 2, r];
    set G_raw_tokens += 1;
    lex_lines[r, e];
    return e;
}

// lex_source(src_id, data, n) -> tokens (see the file comment)
export func lex_source[src_id: i64, data: i64, n: i64] return[i64] {
    set G_src      = src_id;
    set G_lex_errs = 0;
    set G_data     = data;
    // at most a token a byte: lexed into the scratch block, then copied
    // to an array of the tokens there are (lex_keep)
    expr toks      = fe_scratch[(n +% 2) *% TOK_SIZE];
    set G_lex_toks = toks;
    set G_lex_ri   = tok_textrec_new[data, n];
    expr se        = data +% n;
    mut p: i64     = data +% lex_check_source[data, n];
    if[G_lex_errs > 0] {
        // the encoding is wrong: tokens would only repeat it
        zork_finish[];
        fe_exit[1];
    };
    mut tp: i64     = toks;
    mut count: i64  = 0;
    mut old_kw: i64 = 0; // a comptime or unsafe identifier was read
    set G_line      = 1;
    set G_lstart    = data;
    fe_perm_begin[];
    set G_lcap = 1024;
    set G_ltab = fe_alloc[G_lcap *% 4];
    fe_perm_end[];
    set G_lnum = 1; // line 1 starts at 0
    limit[p < se] {
        mut c: i64 = 0;
        @unsafe {
            set c = deref[bitcast[p, rawptr], u8] as i64;
            // a run of spaces and tabs in one go
            if[(deref[bitcast[G_classes +% c, rawptr], u8] as i64 & CL_SPACE) != 0] {
                set p +%= 1;
                // eight spaces at a time (indentation; the scheduling
                // parent's sources are blanked to spaces, resolve.uses_only)
                limit[p +% 8 <= se && deref[bitcast[p, rawptr], i64] == 2314885530818453536][p +%= 8] {};
                limit[p < se && (deref[bitcast[G_classes +% deref[bitcast[p, rawptr], u8] as i64, rawptr], u8] as i64 & CL_SPACE) != 0][p +%= 1] {};
                continue;
            };
        };
        if[c == 10] {
            set G_line += 1;
            set p +%= 1;
            set G_lstart = p;
            line_mark[p];
            continue;
        };
        expr kind = lex_token[p, se];
        if[kind == T_FSTR] {
            expr nf = lex_fstr[tp, p, se];
            set tp +%= nf *% TOK_SIZE;
            set count += nf;
            expr fe = G_tok_end;
            lex_lines[p, fe];
            set p = fe;
            continue;
        };
        mut q: i64 = G_tok_end;
        if[kind > 0] {
            @unsafe {
                // lex_emit, written out: this runs once per token (the
                // values fit: no range checks)
                expr t     = bitcast[tp, ptr[token]];
                set t.kind = kind as[truncate, i16];
                set t.rec  = G_lex_ri as[truncate, u16];
                set t.len  = (q -% p) as[truncate, i32];
                set t.id   = 0;
                set t.off  = (p -% G_data) as[truncate, i32];
                if[kind == T_IDENT] {
                    set t.id = G_tok_id as[truncate, i32];
                    if[G_tok_id == W_COMPTIME || G_tok_id == W_UNSAFE] {
                        set old_kw = 1;
                    };
                };
            };
            set tp +%= TOK_SIZE;
            set count += 1;
        };
        if[G_tok_lines == 1] {
            lex_lines[p, q];
        };
        if[kind == T_ATNAME || (kind == T_IDENT && q -% p == 7)] {
            expr raw_kind = lex_raw_mode[kind, p, q];
            if[raw_kind != 0] {
                set q = lex_raw_block[tp, q, se, raw_kind];
                set tp +%= G_raw_tokens *% TOK_SIZE;
                set count += G_raw_tokens;
            };
        };
        set p = q;
    };
    lex_emit[tp, T_EOF, se, 0, se];
    set G_ntok = count +% 1;
    if[old_kw == 1] {
        lex_old_keywords[toks, count];
    };
    if[G_lex_errs > 0] {
        // every lexer error of this source is out; parsing would only add noise
        zork_finish[];
        fe_exit[1];
    };
    expr r       = rec_p[lrec_at[G_lex_ri]];
    set r.lines  = G_ltab;
    set r.nlines = G_lnum;
    return lex_keep[toks, count +% 1];
}

// the nt tokens lexed into the scratch block, in an array of their own
// with a zero token after the T_EOF (lex_where stops there)
/*
 * lex_tokens_mapped[1] (a program compiled module by module: the parent
 * only reads each module's declarations to schedule the units): the next
 * lex_source's tokens get a mapping of their own, which lex_unmap gives
 * back after the parse (use/resolve try_module)
 */
mut G_tok_mapped: i64 = 0;
mut G_tok_map: i64    = 0; // the mapping of the last lex_source, and its size
mut G_tok_mapn: i64   = 0;

export func lex_tokens_mapped[on: i64] {
    set G_tok_mapped = on;
}

// give back toks when they are the last lex_source's own mapping
export func lex_unmap[toks: i64] {
    if[G_tok_map != 0 && toks == G_tok_map] {
        fe_unmap[G_tok_map, G_tok_mapn];
        set G_tok_map = 0;
    };
}

func lex_keep[scr: i64, nt: i64] return[i64] {
    expr bytes = nt *% TOK_SIZE;
    if[G_tok_mapped == 1] {
        expr mn = (bytes +% TOK_SIZE +% 4095) & (0 -% 4096);
        expr mt = fe_map[mn];
        fe_copy[mt, scr, bytes];
        fe_scratch_done[bytes +% TOK_SIZE];
        set G_lex_toks = mt;
        set G_tok_map  = mt;
        set G_tok_mapn = mn;
        return mt;
    };
    expr toks = fe_alloc[bytes +% TOK_SIZE];
    fe_copy[toks, scr, bytes];
    fe_scratch_done[bytes +% TOK_SIZE];
    set G_lex_toks = toks;
    return toks;
}

/*
 * keywords spelled with @, written without it: comptime (book 22.1, P038)
 * and unsafe (book 5.15, P040). Where the old keyword stood, the token is
 * reported and taken as the keyword, so one stale spelling is one error,
 * not a cascade
 */
export func lex_old_keywords[toks: i64, count: i64] {
    @unsafe {
        mut i: i64 = 0;
        limit[i +% 1 < count][i +%= 1] {
            expr t  = toks +% i *% TOK_SIZE;
            expr tk = bitcast[t, ptr[token]];
            if[tk.kind == T_IDENT] {
                expr nt = t +% TOK_SIZE;
                if[tk.id == W_COMPTIME && old_comptime_before[nt, i +% 2 < count] == 1] {
                    zork_ref["22.1"];
                    zork_fix["Write @comptime: compile-time Sigma is spelled with @, like @ast and @insert."];
                    zork_report[
                        PH_LEXER,
                        "P038",
                        "The comptime keyword is written @comptime",
                        G_src,
                        tok_pos[t],
                    ];
                    set as_tok[t].kind = KW_COMPTIME as i16;
                } elif[tk.id == W_UNSAFE && old_unsafe_before[nt] == 1] {
                    zork_ref["5.15"];
                    zork_fix["Write @unsafe: like @comptime, it is spelled with @."];
                    zork_report[
                        PH_LEXER,
                        "P040",
                        "The unsafe keyword is written @unsafe",
                        G_src,
                        tok_pos[t],
                    ];
                    set as_tok[t].kind = KW_UNSAFE as i16;
                };
            };
        };
    };
}

// the token after `comptime` is where the old keyword stood: func, pure, {, on[
func old_comptime_before[nt: i64, has_next: bool] return[i64] {
    @unsafe {
        expr nk = as_tok[nt].kind;
        if[nk == KW_FUNC || nk == KW_PURE || nk == T_LBRACE] {
            return 1;
        };
        if[nk == T_IDENT && has_next && bitcast[nt, ptr[token]].id == W_ON && as_tok[nt +% TOK_SIZE].kind == T_LBRACK] {
            return 1;
        };
        return 0;
    };
}

// the token after `unsafe` is where the old keyword stood: {, or a declaration
// modifier or func / op
func old_unsafe_before[nt: i64] return[i64] {
    expr nk = as_tok[nt].kind;
    if[nk == T_LBRACE || nk == KW_FUNC || nk == KW_OP || nk == KW_PURE || nk == KW_ISOLATED] {
        return 1;
    };
    expr np = tok_txt[nt];
    expr nn = as_tok[nt].len;
    if[nk == T_IDENT && (range_is[np, nn, "noalias"] == 1 || range_is[np, nn, "contract_off"] == 1)] {
        return 1;
    };
    return 0;
}
