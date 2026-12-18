// features/comptime/parse — `@ast { declarations }` quoted where they are written.

use[tok_pos from sigma::compiler::infrastructure::lexer::scanner];
use[
    F_MUT,
    F_PATH,
    F_QUOTE,
    F_RAW,
    PH_PARSE,
    TOK_SIZE,
    T_COLON,
    T_COMMA,
    T_DOT,
    T_EOF,
    T_FATARROW,
    T_IDENT,
    T_LBRACE,
    T_LBRACK,
    T_LPAREN,
    T_RBRACE,
    T_RBRACK,
    T_RPAREN,
    T_SEMI,
    T_STAR,
    T_STR,
    from defs
];
use[
    KW_CONST,
    KW_EXPORT,
    KW_FUNC,
    KW_STORE,
    KW_TYPE,
    KW_USE,
    N_APPLY,
    N_ARRAYLIT,
    N_IDENT,
    N_MEMBER,
    N_OPAQUE,
    N_PARAM,
    N_STR,
    N_SYNTAX,
    from syntax
];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_data,
    buf_len,
    buf_mem,
    buf_new,
    cstr_addr,
    cstr_at,
    fe_alloc,
    fe_perm_begin,
    fe_perm_end,
    mem_eq,
    mem_find,
    range_is,
    read_file,
    from rt
];
use[
    node_a,
    node_b,
    node_c,
    node_d,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_set_a,
    node_set_b,
    node_set_c,
    node_set_d,
    node_set_e,
    node_set_f,
    node_set_flags,
    node_set_toki,
    node_set_tokn,
    node_set_toks,
    node_src,
    node_toki,
    node_tokn,
    node_toks,
    from node
];
use[as_tok, tok_txt from records];
use[zork_source_path from sigma::zork::sources];
use[zork_ref from sigma::zork::context];
use[zork_report from sigma::zork::zork];
use[lex_count, lex_source from sigma::compiler::infrastructure::lexer::scanner];
use[
    gget_G_attr_flags,
    gget_G_frag,
    gget_G_last_err,
    gset_G_attr_flags,
    gset_G_frag,
    gset_G_last_err,
    parse_item,
    parse_stmt,
    from sigma::compiler::core::hooks
];
use[
    accept,
    advance,
    cur_kind,
    cur_load,
    cur_tok,
    gget_G_ntoks,
    gget_G_pos,
    gget_G_psrc,
    gget_G_toks,
    gset_G_psrc,
    inside,
    list_append,
    list_first,
    node_at,
    node_text,
    parse_error,
    peek_kind,
    tok_copy,
    tok_text,
    from sigma::compiler::infrastructure::parser::cursor
];
use[decl_import_nouns from sigma::compiler::features::decl::english];
use[parse_type from sigma::compiler::features::types::parse];
use[parse_expr from sigma::compiler::features::expressions::parse];
use[parse_block from sigma::compiler::features::controlflow::parse];
use[use_is_header, use_items, use_path from sigma::compiler::features::use::ast];
use[parse_use from sigma::compiler::features::use::parse];
use[use_candidates from sigma::compiler::core::hooks];
use[ctx_depth, ctx_leave from sigma::compiler::infrastructure::context::scope];
use[smap_get, smap_new, smap_put, vec_at, vec_len from util];
use[apply_set_args, apply_set_callee, str_token, str_token_len from sigma::compiler::features::expressions::ast];

/*
 * quote the declarations of an @ast { ... } block (book 22.4, 22.8) once,
 * where it is written: its tokens are parsed as top-level declarations.
 * A name hole is one identifier whose text keeps the parentheses:
 * [prefix](hole)[suffix] with its parts adjacent (get_(f), (name)_all),
 * and a bare (hole) where a name goes (x.(f), const (f)), which
 * quote_clone fills in each instance. Returns the declarations.
 */
export func quote_items[blk: i64] return[cstr] {
    expr toks      = node_toks[blk];
    expr tok_start = node_toki[blk];
    expr tok_end   = node_tokn[blk];
    expr out       = fe_alloc[(tok_end -% tok_start +% 2) *% TOK_SIZE];
    mut o: i64     = 0;
    mut i: i64     = tok_start;
    limit[i < tok_end] {
        expr t = toks +% i *% TOK_SIZE;
        expr k = as_tok[t].kind;
        // [prefix](hole)[suffix], the parts adjacent: one template name.
        // A bare (hole) is a name only where a name goes: after a
        // declaration keyword or a '.'
        mut h: i64 = i;
        if[k == T_IDENT && i +% 1 < tok_end && as_tok[t +% TOK_SIZE].kind == T_LPAREN && quote_adjacent[t, t +% TOK_SIZE] == 1] {
            set h = i +% 1;
        };
        expr ht = toks +% h *% TOK_SIZE;
        if[h +% 2 < tok_end && as_tok[ht].kind == T_LPAREN && as_tok[ht +% TOK_SIZE].kind == T_IDENT && as_tok[ht +% 2 *% TOK_SIZE].kind == T_RPAREN] {
            expr rp       = ht +% 2 *% TOK_SIZE;
            mut last: i64 = h +% 2;
            if[last +% 1 < tok_end && as_tok[rp +% TOK_SIZE].kind == T_IDENT && quote_adjacent[rp, rp +% TOK_SIZE] == 1] {
                set last += 1;
            };
            mut pk: i64 = 0;
            if[i > tok_start] {
                set pk = as_tok[t -% TOK_SIZE].kind;
            };
            expr named = h != i || last != h +% 2 || pk == T_DOT || pk == KW_CONST || pk == KW_FUNC || pk == KW_STORE || pk == KW_TYPE;
            if[named] {
                expr lt   = toks +% last *% TOK_SIZE;
                expr tp   = tok_txt[t];
                expr rend = tok_txt[lt] +% as_tok[lt].len;
                tok_text[out +% o *% TOK_SIZE, t, T_IDENT, tp, rend -% tp];
                set o += 1;
                set i = last +% 1;
                continue;
            };
        };
        tok_copy[out +% o *% TOK_SIZE, t];
        set o += 1;
        set i += 1;
    };
    // the end of the copied range
    tok_copy[out +% o *% TOK_SIZE, toks +% tok_end *% TOK_SIZE];
    set as_tok[out +% o *% TOK_SIZE].kind = T_EOF as i16;
    // parse it as top-level declarations, then restore the parser
    expr s_toks  = gget_G_toks[];
    expr s_ntoks = gget_G_ntoks[];
    expr s_pos   = gget_G_pos[];
    expr s_src   = gget_G_psrc[];
    expr s_frag  = gget_G_frag[];
    expr s_err   = gget_G_last_err[];
    expr s_attr  = gget_G_attr_flags[];
    expr s_pctx  = ctx_depth[];
    gset_G_last_err[0 -% 1];
    gset_G_attr_flags[0];
    cur_load[out, o +% 1, 0];
    gset_G_psrc[node_src[blk]];
    gset_G_frag[0];
    expr head = fe_alloc[8];
    limit[cur_kind[] != T_EOF] {
        expr before = gget_G_pos[];
        expr item   = parse_item[];
        if[item != 0] {
            list_append[head, item];
        };
        if[gget_G_pos[] == before] {
            advance[];
        };
    };
    cur_load[s_toks, s_ntoks, s_pos];
    gset_G_psrc[s_src];
    gset_G_frag[s_frag];
    gset_G_last_err[s_err];
    gset_G_attr_flags[s_attr];
    ctx_leave[s_pctx];
    return cstr_at[list_first[head]];
}

// ── syntax extensions (book 22.17) ──────────────────────────────────────

/*
 * The extensions active in the module being parsed: each `syntax`
 * declaration adds its word from the declaration on. A cell is
 * [N_SYNTAX node, next].
 */
mut G_ext: i64 = 0;

export func ext_reset[] {
    set G_ext = 0;
}

export func ext_add[x: i64] {
    @unsafe {
        expr c                                  = fe_alloc[16];
        set deref[bitcast[c, rawptr], i64]      = x;
        set deref[bitcast[c +% 8, rawptr], i64] = G_ext;
        set G_ext                               = c;
    };
}

// the active extension of category cat (1 expr, 2 stmt, 3 item) whose word
// is the token t, or 0
export func ext_find[t: i64, cat: i64] return[i64] {
    @unsafe {
        if[G_ext == 0 || as_tok[t].kind != T_IDENT] {
            return 0;
        };
        expr p: cstr = cstr_at[tok_txt[t]];
        expr n       = as_tok[t].len;
        mut c: i64   = G_ext;
        limit[c != 0] {
            expr x = deref[bitcast[c, rawptr], i64];
            if[node_d[x] == cat && mem_eq[node_a[x], node_b[x], p, n] == 1] {
                return x;
            };
            set c = deref[bitcast[c +% 8, rawptr], i64];
        };
        return 0;
    };
}

// does token t spell text (p, n)?
func tok_is[t: i64, p: i64, n: i64] return[i64] {
    return mem_eq[tok_txt[t], as_tok[t].len, cstr_at[p], n];
}

// P037 at the current token: extension x expected what
func ext_mismatch[x: i64, what_text: cstr, wl: i64] {
    expr what = cstr_addr[what_text];
    expr t    = cur_tok[];
    expr b    = buf_new[96];
    buf_cstr[b, "The '"];
    buf_mem[b, node_a[x], node_b[x]];
    buf_cstr[b, "' form expects "];
    buf_mem[b, what, wl];
    buf_cstr[b, " here"];
    zork_ref["22.17"];
    zork_report[PH_PARSE, "P037", cstr_at[buf_cstr_copy[b]], gget_G_psrc[], tok_pos[t]];
    gset_G_last_err[gget_G_pos[]];
}

/*
 * syntax CAT word pattern => G; (book 22.17): CAT is expr, stmt or item;
 * the pattern is "literal" tokens and name: kind captures (kind expr,
 * block, ident, type, stmt; name: kind,* a comma-separated repetition).
 * The form is active from here on.
 */
mut G_ext_quiet: i64 = 0; // 1 while an import's forms are read

// an error in a syntax declaration: reported, unless the declaration is
// being read from an import (its own module reports it, at its own text)
func ext_decl_err[msg_text: cstr] return[i64] {
    if[G_ext_quiet == 0] {
        parse_error[msg_text];
    };
    return 0;
}

export func parse_syntax_decl[] return[i64] {
    expr t  = advance[];
    expr n  = node_at[N_SYNTAX, t];
    expr ct = cur_tok[];
    if[tok_is[ct, cstr_addr["expr"], 4] == 1] {
        node_set_d[n, 1];
    } elif[tok_is[ct, cstr_addr["stmt"], 4] == 1] {
        node_set_d[n, 2];
    } elif[tok_is[ct, cstr_addr["item"], 4] == 1] {
        node_set_d[n, 3];
    } else {
        return ext_decl_err["syntax names its category first: expr, stmt or item"];
    };
    advance[];
    expr wt = cur_tok[];
    if[cur_kind[] != T_IDENT && G_ext_quiet == 1] {
        return 0;
    };
    if[cur_kind[] != T_IDENT] {
        zork_ref["22.17"];
        zork_report[
            PH_PARSE,
            "P037",
            "An extension is introduced by a new word: this one is already a keyword",
            gget_G_psrc[],
            tok_pos[wt],
        ];
        gset_G_last_err[gget_G_pos[]];
        return 0;
    };
    node_set_a[n, cstr_at[tok_txt[wt]]];
    node_set_b[n, cstr_at[as_tok[wt].len]];
    advance[];
    if[cur_kind[] == T_FATARROW] {
        // syntax CAT word => parse_fn; a procedural form (22.17.1): the
        // form's extent is kept, and parse_fn reads it at check time
        node_set_flags[n, node_flags[n] | F_RAW];
    };
    expr head = fe_alloc[8];
    limit[inside[T_FATARROW] == 1 && cur_kind[] != T_SEMI] {
        expr pt = cur_tok[];
        if[cur_kind[] == T_STR] {
            list_append[head, node_text[N_STR, advance[]]];
        } elif[cur_kind[] == T_IDENT && peek_kind[1] == T_COLON] {
            expr cap = node_text[N_PARAM, advance[]];
            advance[];
            node_set_c[cap, node_text[N_IDENT, advance[]]];
            if[cur_kind[] == T_COMMA && peek_kind[1] == T_STAR] {
                // name: kind,* — any number, separated by commas
                advance[];
                advance[];
                node_set_flags[cap, F_MUT];
            };
            list_append[head, cap];
        } else {
            return ext_decl_err["a syntax pattern holds \"literal\" tokens and name: kind captures"];
        };
        if[gget_G_pos[] == 0 || pt == cur_tok[]] {
            advance[];
        };
    };
    node_set_c[n, list_first[head]];
    if[cur_kind[] != T_FATARROW] {
        return ext_decl_err["expected '=>' and the generator that expands the form"];
    };
    advance[];
    if[cur_kind[] != T_IDENT] {
        return ext_decl_err["syntax ... => names the generator that expands the form"];
    };
    node_set_e[n, node_text[N_IDENT, advance[]]];
    accept[T_SEMI];
    ext_add[n];
    return n;
}

// one capture of kind k (expr, block, ident, type, stmt) by the real
// parser; 0 when the input is not one
func ext_capture[x: i64, k: i64] return[i64] {
    if[range_is[node_a[k], node_b[k], "block"] == 1] {
        if[cur_kind[] != T_LBRACE] {
            ext_mismatch[x, "a block { ... }", 15];
            return 0;
        };
        return parse_block[];
    };
    if[range_is[node_a[k], node_b[k], "ident"] == 1] {
        if[cur_kind[] != T_IDENT] {
            ext_mismatch[x, "a name", 6];
            return 0;
        };
        return node_text[N_IDENT, advance[]];
    };
    if[range_is[node_a[k], node_b[k], "type"] == 1] {
        return parse_type[0];
    };
    if[range_is[node_a[k], node_b[k], "stmt"] == 1] {
        return parse_stmt[];
    };
    return parse_expr[0];
}

/*
 * a use of extension x, its word the current token: the real parser reads
 * its pattern, and the form becomes a call of its generator with the
 * captures as arguments (each a code value; a repetition an array of
 * them), expanded when it is checked (book 22.17)
 */
export func parse_ext_use[x: i64] return[cstr] {
    expr t          = advance[];
    expr call: cstr = cstr_at[node_at[N_APPLY, t]];
    mut cal: i64    = node_text[N_IDENT, t];
    node_set_a[cal, cstr_at[node_a[node_e[x]]]];
    node_set_b[cal, cstr_at[node_b[node_e[x]]]];
    if[node_f[x] != 0] {
        // an imported form: its generator, through the import (m::G). node_f
        // is the namespace the form is reached by, which may be a re-export
        // of a re-export (a::b::G)
        expr mb = node_at[N_MEMBER, t];
        node_set_a[mb, cstr_at[node_f[x]]];
        node_set_b[mb, cstr_at[node_a[node_e[x]]]];
        node_set_c[mb, node_b[node_e[x]]];
        node_set_flags[mb, F_PATH];
        set cal = mb;
    };
    apply_set_callee[cstr_addr[call], cal];
    if[(node_flags[x] & F_RAW) != 0] {
        /*
         * a procedural form: its tokens, for its parse function. A
         * statement runs to its ';'; an item ends after its first
         * balanced { ... } (or at a ';'); an expression at a ';', a
         * ',' or a closing bracket that is not its own
         */
        expr opq = node_at[N_OPAQUE, t];
        node_set_a[opq, cstr_at[node_a[x]]];
        node_set_b[opq, cstr_at[node_b[x]]];
        node_set_toks[opq, gget_G_toks[]];
        expr first     = gget_G_pos[];
        mut depth: i64 = 0;
        mut fin: i64   = 0;
        limit[fin == 0 && cur_kind[] != T_EOF] {
            expr ck     = cur_kind[];
            expr cat    = node_d[x];
            expr closes = ck == T_RBRACE || ck == T_RBRACK || ck == T_RPAREN;
            if[depth == 0 && (ck == T_SEMI || (cat == 1 && (ck == T_COMMA || closes)))] {
                set fin = 1;
            } else {
                if[ck == T_LBRACE || ck == T_LBRACK || ck == T_LPAREN] {
                    set depth += 1;
                } elif[closes] {
                    set depth -= 1;
                    if[depth == 0 && ck == T_RBRACE && cat == 3] {
                        set fin = 1;
                    };
                };
                advance[];
            };
        };
        node_set_toki[opq, first];
        node_set_tokn[opq, gget_G_pos[]];
        apply_set_args[cstr_addr[call], opq];
        return call;
    };
    expr head   = fe_alloc[8];
    mut el: i64 = node_c[x];
    limit[el != 0] {
        if[node_kind[el] == N_STR] {
            expr lp = str_token[el] +% 1;
            expr ll = str_token_len[el] -% 2;
            if[tok_is[cur_tok[], lp, ll] == 0] {
                expr q = buf_new[32];
                buf_byte[q, 39];
                buf_mem[q, lp, ll];
                buf_byte[q, 39];
                ext_mismatch[x, cstr_at[buf_cstr_copy[q]], buf_len[q]];
                return call;
            };
            advance[];
        } elif[(node_flags[el] & F_MUT) != 0] {
            // a repetition: an array of captures
            expr al = node_at[N_ARRAYLIT, t];
            node_set_flags[al, F_QUOTE];
            expr ah       = fe_alloc[8];
            expr nx       = node_next[el];
            mut more: i64 = 1;
            if[nx != 0 && node_kind[nx] == N_STR && tok_is[cur_tok[], str_token[nx] +% 1, str_token_len[nx] -% 2] == 1] {
                set more = 0;
            };
            limit[more == 1] {
                expr c1 = ext_capture[x, node_c[el]];
                if[c1 == 0] {
                    return call;
                };
                list_append[ah, c1];
                if[accept[T_COMMA] == 1] {
                } else {
                    set more = 0;
                };
            };
            node_set_a[al, cstr_at[list_first[ah]]];
            list_append[head, al];
        } else {
            expr c2 = ext_capture[x, node_c[el]];
            if[c2 == 0] {
                return call;
            };
            list_append[head, c2];
        };
        set el = node_next[el];
    };
    apply_set_args[cstr_addr[call], list_first[head]];
    return call;
}

// do tokens a and b touch (no space between them)?
export func quote_adjacent[a: i64, b: i64] return[i64] {
    if[tok_txt[a] +% as_tok[a].len == tok_txt[b]] {
        return 1;
    };
    return 0;
}

/*
 * use u at the top of a module (book 22.17): the `export syntax` forms of
 * the module it imports become active here. The parser reads them from
 * that module's source, found as the import itself will be, since it
 * reaches the use before any import is loaded; nothing else in that file
 * is parsed now. Each form expands to a call through the import, m::G.
 */
export func ext_import[u: i64] {
    ext_import_at[u, 0, 0];
}

// the namespace expression ns, extended by one imported name: ns::name
func ext_ns[ns: i64, alias: i64, t: i64] return[i64] {
    if[ns == 0] {
        return alias;
    };
    expr mb = node_at[N_MEMBER, t];
    node_set_a[mb, cstr_at[ns]];
    node_set_b[mb, cstr_at[node_a[alias]]];
    node_set_c[mb, node_b[alias]];
    node_set_flags[mb, F_PATH];
    return mb;
}

/*
 * re-exports of re-exports: a module may import a form through another
 * module's `export use` (book 20.5, 22.17). ns is the namespace of the
 * importing module (0 at the root), base the file whose imports are read
 * (0: the source being parsed), so relative imports resolve from the module
 * that writes them, not from the root importer.
 */
mut G_ext_depth: i64 = 0;

func ext_import_at[u: i64, ns: i64, frompath: i64] {
    if[use_is_header[u] == 1 || use_path[u] == 0] {
        return;
    };
    if[G_ext_depth > 32] {
        return;
    };
    mut ppath: i64 = frompath;
    if[ppath == 0] {
        set ppath = zork_source_path[gget_G_psrc[]];
    };
    if[ppath == 0] {
        return;
    };
    expr cands    = use_candidates[u, ppath];
    mut src: i64  = 0;
    mut path: i64 = 0;
    mut ci: i64   = 0;
    mut fl: i64   = 0;
    limit[src == 0 && ci < vec_len[cands]][ci +%= 1] {
        set path = vec_at[cands, ci];
        // most imports have neither nouns nor forms: their answer is
        // kept per path, so a module imported from many places is read
        // and scanned once
        set fl = ext_scan_flags[path];
        if[(fl & 22) == 0] {
            // a plain module (no nouns or frames 2, syntax 4, re-exports
            // 16): nothing to scan, and later candidates do not take
            // precedence over it
            if[(fl & 1) != 0] {
                return;
            };
        } else {
            // read once per path: a module imported from many places
            if[G_ext_src == 0] {
                set G_ext_src = smap_new[];
            };
            set src = smap_get[G_ext_src, path];
            if[src == 0] {
                set src = read_file[path];
                if[src != 0] {
                    smap_put[G_ext_src, path, src];
                };
            };
        };
    };
    // the name the importer calls it by: its alias, else the last part
    mut alias: i64 = node_c[u];
    if[alias == 0] {
        set alias = use_path[u];
        limit[node_next[alias] != 0] {
            set alias = node_next[alias];
        };
    };
    if[src != 0 && alias != 0] {
        // @decl reads the nouns a library gives its types (book 23.22)
        decl_import_nouns[buf_data[src], buf_len[src], node_a[alias], node_b[alias]];
    };
    if[src == 0 || alias == 0] {
        return;
    };
    expr nsp = ext_ns[ns, alias, cur_tok[]];
    // lexed under the importer's source id: a new source would shift
    // the source ids that stand for module ids. The module reports its
    // own errors when it is compiled; here only its forms are read
    expr sid  = gget_G_psrc[];
    expr toks = lex_source[sid, buf_data[src], buf_len[src]];
    expr nt   = lex_count[];
    // the parser's place in the importer, kept
    expr s_toks    = gget_G_toks[];
    expr s_ntoks   = gget_G_ntoks[];
    expr s_pos     = gget_G_pos[];
    expr s_src     = gget_G_psrc[];
    expr s_err     = gget_G_last_err[];
    mut depth: i64 = 0;
    mut i: i64     = 0;
    limit[i < nt] {
        expr t = toks +% i *% TOK_SIZE;
        expr k = as_tok[t].kind;
        if[k == T_LBRACE || k == T_LBRACK || k == T_LPAREN] {
            set depth += 1;
        } elif[k == T_RBRACE || k == T_RBRACK || k == T_RPAREN] {
            set depth -= 1;
        } elif[depth == 0 && i > 0 && k == KW_USE && as_tok[t -% TOK_SIZE].kind == KW_EXPORT] {
            // a re-export carries the forms of the module it names, through
            // this module: their generator is namespace::G
            cur_load[toks, nt, i];
            gset_G_psrc[sid];
            set G_ext_quiet = 1;
            expr ru         = parse_use[];
            set G_ext_quiet = 0;
            expr np         = gget_G_pos[];
            set G_ext_depth += 1;
            mut r: i64 = ru;
            limit[r != 0] {
                if[use_is_header[r] == 0 && use_path[r] != 0 && use_items[r] == 0] {
                    ext_import_at[r, nsp, path];
                };
                set r = node_next[r];
            };
            set G_ext_depth -= 1;
            set i = np;
            cur_load[s_toks, s_ntoks, s_pos];
            gset_G_psrc[s_src];
            gset_G_last_err[s_err];
            continue;
        } elif[depth == 0 && i > 0 && k == T_IDENT && as_tok[t -% TOK_SIZE].kind == KW_EXPORT && tok_is[t, cstr_addr["syntax"], 6] == 1] {
            cur_load[toks, nt, i];
            gset_G_psrc[sid];
            // quiet: a broken declaration is skipped here and reported
            // where it is written, when its module is compiled
            set G_ext_quiet = 1;
            expr x          = parse_syntax_decl[];
            set G_ext_quiet = 0;
            if[x != 0] {
                node_set_f[x, nsp];
                // the import is used: its forms expand through it
                node_set_flags[u, node_flags[u] | F_QUOTE];
            };
            set i = gget_G_pos[];
            cur_load[s_toks, s_ntoks, s_pos];
            gset_G_psrc[s_src];
            gset_G_last_err[s_err];
            continue;
        };
        set i += 1;
    };
}

// per source path: 0 not there, else 1 | 2 (@zork nouns or frames) | 4
// (`export syntax`) | 16 (`export use`)
mut G_ext_src: i64 = 0; // ext_import: an imported path -> its text
mut G_xs: i64      = 0; // path -> its flags | 8 (8: smap values must be nonzero)

func ext_scan_flags[path: i64] return[i64] {
    if[G_xs == 0] {
        fe_perm_begin[];
        set G_xs = smap_new[];
        fe_perm_end[];
    };
    expr seen = smap_get[G_xs, path];
    if[seen != 0] {
        return seen & 23;
    };
    expr src   = read_file[path];
    mut f: i64 = 0;
    if[src != 0] {
        set f  = 1;
        expr p = buf_data[src];
        expr n = buf_len[src];
        if[mem_find[p, n, "@zork noun", 10] >= 0 || mem_find[p, n, "@zork fram", 10] >= 0] {
            set f = f | 2;
        };
        if[ext_mentions_syntax[p, n] == 1] {
            set f = f | 4;
        };
        if[mem_find[p, n, "export use", 10] >= 0] {
            set f = f | 16;
        };
    };
    smap_put[G_xs, path, f | 8];
    return f;
}

// does source text (p, n) contain `export syntax` at all? (most imports
// do not: they are not lexed again)
export func ext_mentions_syntax[p: i64, n: i64] return[i64] {
    if[mem_find[p, n, "export syntax", 13] >= 0] {
        return 1;
    };
    return 0;
}
