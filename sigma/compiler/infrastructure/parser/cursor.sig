// infrastructure/parser/cursor — the token cursor and node allocation every parser
// module uses: current/peek/advance/accept/expect, error recovery, node and list helpers.

use[tok_pos from sigma::compiler::infrastructure::lexer::scanner];
use[
    KW_BASE,
    KW_LAST,
    NODE_SIZE,
    PH_PARSE,
    TOK_SIZE,
    T_ARROW,
    T_CHAR,
    T_COLON,
    T_COMMA,
    T_EOF,
    T_EQ,
    T_FATARROW,
    T_FLOAT,
    T_IDENT,
    T_INT,
    T_LBRACE,
    T_LBRACK,
    T_LPAREN,
    T_QUESTION,
    T_RAWBLOCK,
    T_RBRACE,
    T_RBRACK,
    T_RPAREN,
    T_SEMI,
    T_STR,
    from defs
];
use[N_IDENT, W_REVERSE, W_STEP, W_TO from syntax];
use[
    buf_cstr,
    buf_cstr_copy,
    buf_mem,
    buf_new,
    byte_at,
    cstr_addr,
    cstr_at,
    fe_alloc,
    fe_copy,
    mem_eq,
    range_is,
    from rt
];
use[node_next, node_set_a, node_set_b, node_set_next, node_set_pos, node_set_src from node];
use[as_tok, tok_synth_add, tok_txt, token from records];
use[
    ctx_diag_actual,
    ctx_diag_clear,
    ctx_diag_expected,
    ctx_diag_fix,
    ctx_diag_insert,
    ctx_diag_reason,
    ctx_diag_remove,
    ctx_diag_where,
    ctx_diag_why,
    zork_actual,
    zork_expected,
    zork_fix,
    zork_insert,
    zork_reason,
    zork_ref,
    zork_remove,
    zork_symbol,
    zork_where,
    zork_why,
    from sigma::zork::context
];
use[zork_idm_find, zork_idm_fix, zork_idm_why from sigma::zork::tables];
use[zork_source_line from sigma::zork::render];
use[zork_report from sigma::zork::zork];
use[lex_word_id from sigma::compiler::infrastructure::lexer::scanner];
use[gget_G_last_err, gset_G_last_err from sigma::compiler::core::hooks];
use[on_new_line from sigma::compiler::core::hooks];
use[ctx_construct from sigma::compiler::infrastructure::context::scope];

mut G_psrc: i64 = 0;
mut G_pos: i64  = 0;

// the token stream being parsed: a lexer array ending in T_EOF, or a
// declaration's span re-parsed on its own; reads past the end see its last token
mut G_toks: i64  = 0;
mut G_ntoks: i64 = 0;
mut G_last: i64  = 0; // the last token of G_toks
mut G_tok: i64   = 0; // the token at G_pos, always tok_at[G_pos]

// parse ntoks tokens at toks, starting at pos
export func cur_load[toks: i64, ntoks: i64, pos: i64] {
    set G_toks  = toks;
    set G_ntoks = ntoks;
    set G_last  = toks +% (ntoks -% 1) *% TOK_SIZE;
    set G_pos   = pos;
    set G_tok   = tok_at[pos];
}

// the token at address t, typed
export func tok_p[t: i64] return[ptr[token]] {
    @unsafe {
        return bitcast[t, ptr[token]];
    };
}

export func tok_at[i: i64] return[i64] {
    expr t = G_toks +% i *% TOK_SIZE;
    if[i >= G_ntoks] {
        return G_last;
    };
    return t;
}

export func cur_tok[] return[i64] {
    return G_tok;
}

// (a cast here, not as_tok: calls across modules are not inlined, and these
// run once per token or more)
export func cur_kind[] return[i64] {
    @unsafe {
        return bitcast[G_tok, ptr[token]].kind;
    };
}

export func peek_kind[k: i64] return[i64] {
    @unsafe {
        return bitcast[tok_at[G_pos +% k], ptr[token]].kind;
    };
}

export func advance[] return[i64] {
    expr t = G_tok;
    @unsafe {
        if[bitcast[t, ptr[token]].kind == T_EOF] {
            return t;
        };
    };
    set G_pos +%= 1;
    if[t != G_last] {
        set G_tok = t +% TOK_SIZE;
    };
    return t;
}

export func accept[kind: i64] return[i64] {
    if[cur_kind[] == kind] {
        advance[];
        return 1;
    };
    return 0;
}

// the current token is one of over[...]'s range words: to, step, reverse
export func at_range_word[] return[i64] {
    if[at_id[W_TO] == 1 || at_id[W_STEP] == 1 || at_id[W_REVERSE] == 1] {
        return 1;
    };
    return 0;
}

// the current token is an identifier spelled s
// the current token's text (address and length) when it is an identifier,
// else 0 and 0: str_of[word_p[], word_n[]] is what to match on
export func word_p[] return[i64] {
    expr t = cur_tok[];
    if[as_tok[t].kind != T_IDENT] {
        return 0;
    };
    return tok_txt[t];
}

export func word_n[] return[i64] {
    expr t = cur_tok[];
    if[as_tok[t].kind != T_IDENT] {
        return 0;
    };
    return as_tok[t].len;
}

// the id of identifier token t (book Appendix B: contextual words are W_*),
// interned now for a token the lexer did not make
export func tok_id[t: ptr[token]] return[i64] {
    if[t.id == 0] {
        @unsafe {
            set t.id = lex_word_id[tok_txt[bitcast[t, i64]], t.len] as i32;
        };
    };
    return t.id;
}

// the current token is the identifier w (a W_* contextual word)
export func at_id[w: i64] return[i64] {
    mut id: i64 = 0;
    @unsafe {
        expr t = bitcast[G_tok, ptr[token]];
        if[t.kind != T_IDENT] {
            return 0;
        };
        set id = t.id;
    };
    if[id == 0] {
        // not looked up yet
        return at_id_slow[w];
    };
    if[id == w] {
        return 1;
    };
    return 0;
}

func at_id_slow[w: i64] return[i64] {
    if[tok_id[tok_p[G_tok]] == w] {
        return 1;
    };
    return 0;
}

// the token k ahead is the identifier w
export func peek_id[k: i64, w: i64] return[i64] {
    expr t = tok_p[tok_at[G_pos +% k]];
    if[t.kind == T_IDENT && tok_id[t] == w] {
        return 1;
    };
    return 0;
}

export func at_word[s_text: cstr] return[i64] {
    expr t = tok_p[G_tok];
    if[t.kind == T_IDENT && range_is[tok_txt[G_tok], t.len, s_text] == 1] {
        return 1;
    };
    return 0;
}

export func kind_desc[kind: i64] return[cstr] {
    match kind {
        _ where kind == T_EOF => return "end of file",
        _ where kind == T_IDENT => return "an identifier",
        _ where kind == T_LBRACK => return "'['",
        _ where kind == T_RBRACK => return "']'",
        _ where kind == T_LBRACE => return "'{'",
        _ where kind == T_RBRACE => return "'}'",
        _ where kind == T_LPAREN => return "'('",
        _ where kind == T_RPAREN => return "')'",
        _ where kind == T_SEMI => return "';'",
        _ where kind == T_COMMA => return "','",
        _ where kind == T_COLON => return "':'",
        _ where kind == T_EQ => return "'='",
        _ where kind == T_FATARROW => return "'=>'",
        _ where kind == T_ARROW => return "'->'",
        _ => return "a token",
    };
}

/*
 * ── parser context for Zork (book 23.12) ───────────────────────────────
 * Feature parsers enter the construct they are inside on the shared construct
 * stack (infrastructure/context/scope, phase PH_PARSE). parse_error turns it
 * into Zork's `where` field ("the parameter list of the function 'f'"), and
 * fills `expected` from its message and `actual` from the current token.
 */

// the current token, described for a reader: the name 'x', the keyword
// 'expr', the number 2, a string, the end of the file, or the token itself
func tok_describe[t: i64] return[cstr] {
    expr k = as_tok[t].kind;
    if[k == T_EOF] {
        return "the end of the file";
    };
    if[k == T_STR] {
        return "a string";
    };
    expr b = buf_new[64];
    if[k == T_IDENT] {
        buf_cstr[b, "the name '"];
    } elif[k >= KW_BASE && k <= KW_LAST] {
        buf_cstr[b, "the keyword '"];
    } elif[k == T_INT || k == T_FLOAT] {
        buf_cstr[b, "the number "];
        buf_mem[b, tok_txt[t], as_tok[t].len];
        return cstr_at[buf_cstr_copy[b]];
    } else {
        buf_cstr[b, "'"];
    };
    buf_mem[b, tok_txt[t], as_tok[t].len];
    buf_cstr[b, "'"];
    return cstr_at[buf_cstr_copy[b]];
}

// fill the context fields the reporter left empty: what (the construct),
// expected (from an "expected X" message, up to a " (" aside), actual
export func ctx_fill_parse[msg_text: cstr, t: i64] {
    expr msg = cstr_addr[msg_text];
    @unsafe {
        if[ctx_diag_where[] == 0] {
            expr w = ctx_construct[PH_PARSE];
            if[w != 0] {
                zork_where[w];
            };
        };
        if[ctx_diag_actual[] == 0] {
            zork_actual[tok_describe[t]];
        };
        if[ctx_diag_expected[] == 0 && range_is[msg, 9, "expected "] == 1] {
            mut n: i64 = 9;
            limit[deref[bitcast[msg +% n, rawptr], u8] != 0] {
                if[deref[bitcast[msg +% n, rawptr], u8] == 32 && deref[bitcast[msg +% n +% 1, rawptr], u8] == 40] {
                    break;
                };
                set n += 1;
            };
            expr b = buf_new[64];
            buf_mem[b, msg +% 9, n - 9];
            zork_expected[cstr_at[buf_cstr_copy[b]]];
        };
    };
}

// ── fix suggestions for Zork's `= fix:` row ────────────────────────────
// A reporter that knows the repair says it before parse_error: what to add
// (with where), what to delete, or both for a replacement.

// the token's own text in quotes: 'x'
export func tok_quote[t: i64] return[cstr] {
    if[as_tok[t].kind == T_EOF] {
        return "the end of the file";
    };
    expr b = buf_new[32];
    buf_cstr[b, "'"];
    buf_mem[b, tok_txt[t], as_tok[t].len];
    buf_cstr[b, "'"];
    return cstr_at[buf_cstr_copy[b]];
}

// the fix adds the token `kind` before the current token (a ';' that
// belongs on the line above says so)
export func fix_add[kind: i64] {
    if[ctx_diag_insert[] != 0] {
        return;
    };
    expr b = buf_new[64];
    buf_cstr[b, kind_desc[kind]];
    if[kind == T_SEMI && G_pos > 0 && cur_kind[] != T_EOF && on_new_line[] == 1] {
        buf_cstr[b, " at the end of the previous line"];
    } elif[cur_kind[] == T_EOF] {
        buf_cstr[b, " before the end of the file"];
    } else {
        buf_cstr[b, " before "];
        buf_cstr[b, tok_describe[cur_tok[]]];
    };
    zork_insert[cstr_at[buf_cstr_copy[b]]];
}

// the fix deletes `what`
export func fix_remove[what_text: cstr] {
    expr what = cstr_addr[what_text];
    zork_remove[what];
}

// the fix replaces `what` with `with`
export func fix_replace[what_text: cstr, with_text: cstr] {
    expr what = cstr_addr[what_text];
    zork_remove[what];
    zork_insert[with_text];
}

// a token kind a fix can simply add (punctuation the grammar requires)
func fix_addable[k: i64] return[i64] {
    if[k == T_SEMI || k == T_COMMA || k == T_COLON || k == T_EQ || k == T_FATARROW || k == T_LBRACE || k == T_RBRACE || k == T_LBRACK || k == T_RBRACK || k == T_LPAREN || k == T_RPAREN] {
        return 1;
    };
    return 0;
}

// the reason key a parser report uses: which fix the caller supplied. A
// reporter that already named the case keeps its key.
func parse_reason[] {
    if[ctx_diag_reason[] != 0] {
        return;
    };
    expr ins = ctx_diag_insert[];
    expr rem = ctx_diag_remove[];
    if[ins != 0 && rem != 0] {
        zork_reason["fix-replace"];
    } elif[rem != 0] {
        zork_reason["fix-remove"];
    } elif[ins != 0] {
        zork_reason["fix-add"];
    } else {
        zork_reason["general"];
    };
}

// parse_error(msg): report at the current token, once per position
export func parse_error[msg_text: cstr] {
    if[G_pos == gget_G_last_err[]] {
        // one error per position; drop the context the caller set for it
        ctx_diag_clear[];
        return;
    };
    gset_G_last_err[G_pos];
    expr t = cur_tok[];
    ctx_fill_parse[msg_text, t];
    // a token pattern from another language explains this better than the
    // generic syntax error, and says what to write instead. The pattern is
    // data in std/zork/idioms.sig, not prose in the parser.
    if[ctx_diag_why[] == 0 && ctx_diag_fix[] == 0 && ctx_diag_reason[] == 0] {
        expr line = zork_source_line[G_psrc, tok_pos[t] >> 24];
        expr idm  = zork_idm_find[line];
        if[idm >= 0] {
            zork_why[zork_idm_why[idm]];
            zork_fix[zork_idm_fix[idm]];
        };
    };
    expr b = buf_new[128];
    if[as_tok[t].kind == T_EOF] {
        buf_cstr[b, "Unexpected end of file: "];
        buf_cstr[b, msg_text];
        zork_report[PH_PARSE, "P002", cstr_at[buf_cstr_copy[b]], G_psrc, tok_pos[t]];
        return;
    };
    buf_cstr[b, "Syntax error: "];
    parse_reason[];
    buf_cstr[b, msg_text];
    buf_cstr[b, ", found '"];
    buf_mem[b, tok_txt[t], as_tok[t].len];
    buf_cstr[b, "'"];
    zork_report[PH_PARSE, "P001", cstr_at[buf_cstr_copy[b]], G_psrc, tok_pos[t]];
}

// a token on the same line as a finished expression that no ';' could fix:
// the expression ended early (`Point{`, `x.len(`, `"a" "b"`), so the error
// names the stray token instead of asking for a ';' (book 28.7)
func stray_after_expr[k: i64] return[i64] {
    if[on_new_line[] == 1] {
        return 0;
    };
    if[k == T_LBRACE || k == T_LPAREN || k == T_STR || k == T_INT || k == T_FLOAT || k == T_CHAR || k == T_COLON || k == T_QUESTION || k == T_RPAREN] {
        return 1;
    };
    return 0;
}

func report_stray[] {
    expr k = cur_kind[];
    if[idiom_hit[] == 0] {
        if[k == T_LBRACE] {
            zork_reason["expr-complete-brace"];
        } elif[k == T_LPAREN] {
            zork_reason["expr-complete-paren"];
        } elif[k == T_RPAREN] {
            zork_reason["stray-paren"];
        } elif[k == T_COLON] {
            zork_reason["stray-colon"];
        } else {
            zork_reason["adjacent-values"];
        };
    };
    parse_error["the expression is complete, so this token cannot continue it"];
}

export func expect[kind: i64, what_text: cstr] return[i64] {
    if[cur_kind[] == kind] {
        advance[];
        return 1;
    };
    if[kind == T_SEMI && stray_after_expr[cur_kind[]] == 1] {
        report_stray[];
        return 0;
    };
    if[is_closer[kind] == 1 && is_closer[cur_kind[]] == 1] {
        // the wrong closer: replace it
        fix_replace[tok_quote[cur_tok[]], kind_desc[kind]];
    } elif[fix_addable[kind] == 1] {
        fix_add[kind];
    };
    expr b = buf_new[64];
    buf_cstr[b, "expected "];
    buf_cstr[b, what_text];
    if[kind == T_SEMI && G_pos > 0 && cur_kind[] != T_EOF && on_new_line[] == 1] {
        // the ';' belongs at the end of the line above
        buf_cstr[b, " (insert it at the end of the previous line)"];
    };
    parse_error[cstr_at[buf_cstr_copy[b]]];
    return 0;
}

// expect_ident() -> the identifier token, or 0 (P036 for a keyword)
// a word that names a built-in type (book Appendix B.3): free as a value
// name, but no store, alias or error set may take it
export func is_type_word[p: i64, n: i64] return[i64] {
    @unsafe {
        expr words = cstr_addr["int float complex byte bit bool char str cstr ptr array matrix tensor any rawptr voidptr sym num word logical container callable aggregate structype optype tuple variable slice rawslice raw "];
        mut i: i64 = 0;
        limit[deref[bitcast[words +% i, rawptr], u8] != 0] {
            mut j: i64 = i;
            limit[deref[bitcast[words +% j, rawptr], u8] as i64 != 32][j +%= 1] {};
            if[mem_eq[p, n, cstr_at[words +% i], j -% i] == 1] {
                return 1;
            };
            set i = j +% 1;
        };
        return 0;
    };
}

// the name of a store, alias or error set: an identifier that is not a
// built-in type's name
export func expect_type_name[what_text: cstr] return[i64] {
    expr t = cur_tok[];
    if[as_tok[t].kind == T_IDENT && is_type_word[tok_txt[t], as_tok[t].len] == 1] {
        expr b = buf_new[96];
        buf_cstr[b, "'"];
        buf_mem[b, tok_txt[t], as_tok[t].len];
        buf_cstr[
            b,
            "' is a built-in type's name: a type of your own needs another one (book Appendix B.3)",
        ];
        parse_error[cstr_at[buf_cstr_copy[b]]];
    };
    return expect_ident[what_text];
}

export func expect_ident[what_text: cstr] return[i64] {
    @unsafe {
        expr t = G_tok;
        if[bitcast[t, ptr[token]].kind == T_IDENT] {
            advance[];
            return t;
        };
        if[as_tok[t].kind >= KW_BASE && as_tok[t].kind <= KW_LAST] {
            if[G_pos != gget_G_last_err[]] {
                gset_G_last_err[G_pos];
                expr kw: cstr = cstr_at[tok_txt[t]];
                expr wlen     = as_tok[t].len;
                expr b        = buf_new[64];
                buf_cstr[b, "Reserved keyword '"];
                buf_mem[b, cstr_addr[kw], wlen];
                buf_cstr[b, "' used as an identifier"];
                zork_symbol[kw, wlen];
                zork_ref["B"];
                ctx_fill_parse["", t];
                zork_report[PH_PARSE, "P036", cstr_at[buf_cstr_copy[b]], G_psrc, tok_pos[t]];
            };
            advance[];
            return t;
        };
        expr b = buf_new[64];
        buf_cstr[b, "expected "];
        buf_cstr[b, what_text];
        parse_error[cstr_at[buf_cstr_copy[b]]];
        return 0;
    };
}

// a token that can only start a list item (a name or a literal)
func item_start[k: i64] return[i64] {
    if[k == T_IDENT || k == T_INT || k == T_FLOAT || k == T_STR || k == T_CHAR] {
        return 1;
    };
    return 0;
}

// after an item of a comma-separated list closed by `close`: 1 = another item
// follows, 0 = the list ends here. Recovers single-token mistakes as if they
// were fixed: a missing ',' between items, an extra ',', and ';' for ','.
export func list_sep[close: i64] return[i64] {
    if[accept[T_COMMA] == 1] {
        limit[cur_kind[] == T_COMMA] {
            fix_remove["the extra ','"];
            parse_error["unexpected extra ',' (remove it)"];
            advance[];
        };
        return 1;
    };
    expr k = cur_kind[];
    if[k == close || k == T_EOF] {
        return 0;
    };
    if[k == T_SEMI && item_start[peek_kind[1]] == 1 && (peek_kind[2] == T_COMMA || peek_kind[2] == close)] {
        fix_replace["this ';'", "','"];
        parse_error["expected ',' between the items (replace this ';')"];
        advance[];
        return 1;
    };
    if[item_start[k] == 1] {
        // as if the ',' were there: foo[1 2] -> foo[1, 2]
        fix_add[T_COMMA];
        parse_error["expected ',' between the items (insert one before this)"];
        return 1;
    };
    return 0;
}

// is the word (p, n) one edit (change, insert, delete, or swap of two
// neighbors) away from the C string w, but not equal to it?
func one_edit[p: i64, n: i64, w: i64] return[i64] {
    mut m: i64 = 0;
    limit[byte_at[w, m] != 0] {
        set m += 1;
    };
    if[n == m] {
        mut d0: i64    = 0 -% 1;
        mut diffs: i64 = 0;
        mut i: i64     = 0;
        limit[i < n] {
            if[byte_at[p, i] != byte_at[w, i]] {
                if[diffs == 0] {
                    set d0 = i;
                };
                set diffs += 1;
            };
            set i += 1;
        };
        if[diffs == 1] {
            return 1;
        };
        if[diffs == 2 && d0 +% 1 < n && byte_at[p, d0] == byte_at[w, d0 +% 1] && byte_at[p, d0 +% 1] == byte_at[w, d0]] {
            return 1;
        };
        return 0;
    };
    // one extra letter in the longer of the two
    mut lp: i64 = p;
    mut ln: i64 = n;
    mut sp: i64 = w;
    mut sn: i64 = m;
    if[m == n +% 1] {
        set lp = w;
        set ln = m;
        set sp = p;
        set sn = n;
    } elif[n != m +% 1] {
        return 0;
    };
    mut i: i64       = 0;
    mut j: i64       = 0;
    mut skipped: i64 = 0;
    limit[i < ln && j < sn] {
        if[byte_at[lp, i] == byte_at[sp, j]] {
            set i += 1;
            set j += 1;
        } else {
            if[skipped == 1] {
                return 0;
            };
            set skipped = 1;
            set i += 1;
        };
    };
    return 1;
}

// does an idiom pattern in the registry match the current source line?
func idiom_hit[] return[i64] {
    expr t    = cur_tok[];
    expr line = zork_source_line[G_psrc, tok_pos[t] >> 24];
    if[zork_idm_find[line] >= 0] {
        return 1;
    };
    return 0;
}

// the statement keyword the word (p, n) is probably a typo of, or 0
export func keyword_typo[p: i64, n: i64] return[i64] {
    @unsafe {
        if[n < 3 || idiom_hit[] == 1] {
            return 0;
        };
        expr ws                                   = fe_alloc[8 * 16];
        set deref[bitcast[ws, rawptr], i64]       = cstr_addr["return"];
        set deref[bitcast[ws +% 8, rawptr], i64]  = cstr_addr["expr"];
        set deref[bitcast[ws +% 16, rawptr], i64] = cstr_addr["defer"];
        set deref[bitcast[ws +% 24, rawptr], i64] = cstr_addr["set"];
        set deref[bitcast[ws +% 32, rawptr], i64] = cstr_addr["match"];
        set deref[bitcast[ws +% 40, rawptr], i64] = cstr_addr["limit"];
        set deref[bitcast[ws +% 48, rawptr], i64] = cstr_addr["break"];
        set deref[bitcast[ws +% 56, rawptr], i64] = cstr_addr["continue"];
        set deref[bitcast[ws +% 64, rawptr], i64] = cstr_addr["guard"];
        set deref[bitcast[ws +% 72, rawptr], i64] = cstr_addr["const"];
        set deref[bitcast[ws +% 80, rawptr], i64] = cstr_addr["halt"];
        set deref[bitcast[ws +% 88, rawptr], i64] = cstr_addr["func"];
        set deref[bitcast[ws +% 96, rawptr], i64] = cstr_addr["store"];
        mut i: i64                                = 0;
        limit[i < 13] {
            expr w = deref[bitcast[ws +% 8 * i, rawptr], i64];
            if[one_edit[p, n, w] == 1] {
                return w;
            };
            set i += 1;
        };
        return 0;
    };
}

/*
 * ── recovery: a stack of expected closers ──────────────────────────────
 * Each opener pushes the closer it expects, so a closer only ends the group it
 * belongs to: ')' never closes a '[', and a '}' that closes no group skipped
 * here belongs to the caller's block and is left for it.
 */

const SYNC_STMT: i64         = 1;
const SYNC_BRACKET: i64      = 2;
const SYNC_STOP: i64         = 1;
const SYNC_ADVANCE_STOP: i64 = 2;
const SYNC_CLOSE_STMT: i64   = 3;

func dstk_new[] return[i64] {
    @unsafe {
        // [0] = depth, [1] = pushes past the capacity, [2..] = closers
        expr s                                  = fe_alloc[8 * 258];
        set deref[bitcast[s, rawptr], i64]      = 0;
        set deref[bitcast[s +% 8, rawptr], i64] = 0;
        return s;
    };
}

func dstk_depth[s: i64] return[i64] {
    @unsafe {
        return deref[bitcast[s, rawptr], i64] + deref[bitcast[s +% 8, rawptr], i64];
    };
}

// the token is an opener: push its closer and return 1
func dstk_open[s: i64, k: i64] return[i64] {
    @unsafe {
        mut c: i64 = 0;
        if[k == T_LBRACE] {
            set c = T_RBRACE;
        } elif[k == T_LBRACK] {
            set c = T_RBRACK;
        } elif[k == T_LPAREN] {
            set c = T_RPAREN;
        };
        if[c == 0] {
            return 0;
        };
        expr n = deref[bitcast[s, rawptr], i64];
        if[n >= 256] {
            set deref[bitcast[s +% 8, rawptr], i64] = deref[bitcast[s +% 8, rawptr], i64] + 1;
            return 1;
        };
        set deref[bitcast[s +% 16 +% 8 * n, rawptr], i64] = c;
        set deref[bitcast[s, rawptr], i64]                = n + 1;
        return 1;
    };
}

func is_closer[k: i64] return[i64] {
    if[k == T_RBRACE || k == T_RBRACK || k == T_RPAREN] {
        return 1;
    };
    return 0;
}

// the current token is the closer k: pop the group it closes and return 1
// (a mismatched closer is diagnosed and closes the inner groups too), or
// return 0 when k closes no group on the stack (it belongs to the caller)
func dstk_close[s: i64, k: i64] return[i64] {
    @unsafe {
        if[deref[bitcast[s +% 8, rawptr], i64] > 0] {
            set deref[bitcast[s +% 8, rawptr], i64] = deref[bitcast[s +% 8, rawptr], i64] - 1;
            return 1;
        };
        expr n     = deref[bitcast[s, rawptr], i64];
        mut i: i64 = n - 1;
        limit[i >= 0] {
            if[deref[bitcast[s +% 16 +% 8 * i, rawptr], i64] == k] {
                break;
            };
            set i -= 1;
        };
        if[i < 0] {
            return 0;
        };
        if[i != n - 1] {
            expr b = buf_new[64];
            fix_replace[
                tok_quote[cur_tok[]],
                kind_desc[deref[bitcast[s +% 16 +% 8 * (n - 1), rawptr], i64]],
            ];
            buf_cstr[b, "mismatched closing delimiter: expected "];
            buf_cstr[b, kind_desc[deref[bitcast[s +% 16 +% 8 * (n - 1), rawptr], i64]]];
            parse_error[cstr_at[buf_cstr_copy[b]]];
        };
        set deref[bitcast[s, rawptr], i64] = i;
        return 1;
    };
}

// Classify one token while recovering. The action distinguishes an enclosing
// delimiter (leave it), a stray closer (consume it), and a statement-closing
// brace (consume it and an optional semicolon).
func sync_action[s: i64, k: i64, policy: i64] return[i64] {
    if[dstk_open[s, k] == 1] {
        return 0;
    };
    if[is_closer[k] == 1] {
        if[dstk_close[s, k] == 0] {
            if[policy == SYNC_BRACKET && k != T_RBRACE] {
                return SYNC_ADVANCE_STOP;
            };
            return SYNC_STOP;
        };
        if[policy == SYNC_STMT && dstk_depth[s] == 0 && k == T_RBRACE] {
            return SYNC_CLOSE_STMT;
        };
        if[policy == SYNC_BRACKET && dstk_depth[s] == 0] {
            return SYNC_ADVANCE_STOP;
        };
        return 0;
    };
    if[k == T_SEMI && dstk_depth[s] == 0] {
        if[policy == SYNC_STMT] {
            return SYNC_ADVANCE_STOP;
        };
        return SYNC_STOP;
    };
    return 0;
}

func sync_tokens[policy: i64] {
    expr s = dstk_new[];
    limit {
        expr k = cur_kind[];
        if[k == T_EOF] {
            return;
        };
        expr action = sync_action[s, k, policy];
        if[action == SYNC_STOP] {
            return;
        };
        if[action == SYNC_ADVANCE_STOP] {
            advance[];
            return;
        };
        if[action == SYNC_CLOSE_STMT] {
            advance[];
            accept[T_SEMI];
            return;
        };
        advance[];
    };
}

// skip to just after the next ';' outside any group, to just after a '}' that
// closes a group skipped here, or to a closer that belongs to the enclosing
// construct (not consumed), or EOF
export func sync_stmt[] {
    sync_tokens[SYNC_STMT];
}

export func node_at[kind: i64, t: i64] return[i64] {
    expr n = fe_alloc[NODE_SIZE];
    @unsafe {
        set deref[bitcast[n, rawptr], i64] = kind;
    };
    node_set_pos[n, tok_pos[t]];
    node_set_src[n, G_psrc];
    return n;
}

// a node whose (a, b) is the token's text
export func node_text[kind: i64, t: i64] return[i64] {
    expr n  = node_at[kind, t];
    expr tk = as_tok[t];
    node_set_a[n, cstr_at[tok_txt[t]]];
    node_set_b[n, cstr_at[tk.len]];
    return n;
}

// the first node of the list whose head is at the qword hp (0: empty)
export func list_first[hp: i64] return[i64] {
    @unsafe {
        return deref[bitcast[hp, rawptr], i64];
    };
}

// inside a list or block that `close` ends: not at close, not at EOF
export func inside[close: i64] return[i64] {
    expr k = cur_kind[];
    if[k == close || k == T_EOF] {
        return 0;
    };
    return 1;
}

// `a, b, c`: identifiers separated by ',', as a list of N_IDENT nodes; its
// first node, 0 when the current token is no identifier
export func ident_list[] return[i64] {
    expr head = fe_alloc[8];
    limit[cur_kind[] == T_IDENT] {
        list_append[head, node_text[N_IDENT, advance[]]];
        if[accept[T_COMMA] == 0] {
            break;
        };
    };
    return list_first[head];
}

// append n to the list whose head is at the qword hp; tail is tracked by
// walking (lists are short)
export func list_append[hp: i64, n: i64] {
    @unsafe {
        if[n == 0] {
            return;
        };
        if[deref[bitcast[hp, rawptr], i64] == 0] {
            set deref[bitcast[hp, rawptr], i64] = n;
            return;
        };
        mut x: i64 = deref[bitcast[hp, rawptr], i64];
        limit[node_next[x] != 0] {
            set x = node_next[x];
        };
        node_set_next[x, n];
    };
}

// list_append for a loop building one long list: tail is the list's last
// node from the previous push (0 at first), and the new last is returned
export func list_push[hp: i64, tail: i64, n: i64] return[i64] {
    if[n == 0] {
        return tail;
    };
    if[tail == 0] {
        list_append[hp, n];
    } else {
        node_set_next[tail, n];
    };
    mut x: i64 = n;
    limit[node_next[x] != 0] {
        set x = node_next[x];
    };
    return x;
}

// P003 at the opener `ot` whose closer never came (book: Appendix errors);
// the error at EOF it explains is not reported again
export func report_unclosed[ot: i64] {
    if[gget_G_last_err[] == G_pos] {
        return;
    };
    gset_G_last_err[G_pos];
    expr ok = as_tok[ot].kind;
    if[ok == T_LBRACK] {
        zork_insert["the ']' that closes it"];
    } elif[ok == T_LPAREN] {
        zork_insert["the ')' that closes it"];
    } elif[ok == T_LBRACE] {
        zork_insert["the '}' that closes it"];
    };
    ctx_fill_parse["", cur_tok[]];
    expr b = buf_new[64];
    buf_cstr[b, "Unclosed delimiter: this "];
    buf_cstr[b, kind_desc[as_tok[ot].kind]];
    buf_cstr[b, " is never closed"];
    zork_report[PH_PARSE, "P003", cstr_at[buf_cstr_copy[b]], G_psrc, tok_pos[ot]];
}

// close a (...) group: a ']' in its place is diagnosed as a mismatched
// closer and taken as the ')'; a '}' is left for the enclosing block
export func close_paren[] {
    expr k = cur_kind[];
    if[k == T_RPAREN] {
        advance[];
        return;
    };
    if[k == T_RBRACK] {
        fix_replace["this ']'", "')'"];
        parse_error["mismatched closing delimiter: expected ')' to close the '('"];
        advance[];
        return;
    };
    expect[T_RPAREN, "')'"];
}

// skip one balanced [...] / (...) / {...} group starting at the current token;
// a closer that belongs to an enclosing group ends the skip unconsumed
export func skip_balanced[] {
    expr open = cur_kind[];
    expr ot   = cur_tok[];
    expr s    = dstk_new[];
    if[dstk_open[s, open] == 0] {
        return;
    };
    advance[];
    limit {
        expr k = cur_kind[];
        if[k == T_EOF] {
            report_unclosed[ot];
            return;
        };
        if[dstk_open[s, k] == 0 && is_closer[k] == 1] {
            if[dstk_close[s, k] == 0] {
                expr b = buf_new[64];
                buf_cstr[b, "unclosed delimiter: expected the closer of "];
                buf_cstr[b, kind_desc[open]];
                parse_error[cstr_at[buf_cstr_copy[b]]];
                return;
            };
            if[dstk_depth[s] == 0] {
                advance[];
                return;
            };
        };
        advance[];
    };
}

// recover inside a [...] or (...) list whose closer was not found: skip to and
// consume the list's own closer; stop (unconsumed) at a '}' or ';' outside
// every group skipped here, since those belong to the enclosing statement
export func sync_to_bracket[] {
    sync_tokens[SYNC_BRACKET];
}

export func tok_copy[dst: i64, src: i64] {
    fe_copy[dst, src, TOK_SIZE];
}

// a token with new text: an identifier, or a string literal of the value
// (its position stays like's)
export func tok_text[dst: i64, like: i64, kind: i64, p: i64, n: i64] {
    expr same = as_tok[like].rec != 0 && kind != T_RAWBLOCK && as_tok[like].kind != T_RAWBLOCK && p == tok_txt[like];
    expr pos  = tok_pos[like];
    fe_copy[dst, like, TOK_SIZE];
    set as_tok[dst].kind = kind as i16;
    if[!same] {
        // the text is not where like's is: an entry of its own
        set as_tok[dst].rec = 0;
        set as_tok[dst].off = tok_synth_add[p, pos] as i32;
    };
    set as_tok[dst].len = n as i32;
    set as_tok[dst].id  = 0; // new text: its id is looked up when asked
}

// shared state: reads of G_pos from other modules
export func gget_G_pos[] return[i64] {
    return G_pos;
}

export func gget_G_toks[] return[i64] {
    return G_toks;
}

export func gget_G_ntoks[] return[i64] {
    return G_ntoks;
}

// shared state: reads of G_psrc from other modules
export func gget_G_psrc[] return[i64] {
    return G_psrc;
}

export func gset_G_psrc[v: i64] {
    set G_psrc = v;
}
