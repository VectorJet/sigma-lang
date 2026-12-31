/*
 * compiler/infrastructure/iface.sig — module interfaces (book 18.12).
 *
 * A module compiled on its own writes <module>.sigi: its declarations as
 * canonical Sigma text, re-emitted from their tokens (comments and layout
 * dropped), which the importer parses like any module. What an importer
 * cannot use is left out: function and op bodies (kept only for generics,
 * pure and comptime functions, and functions whose signature their body
 * decides: T!_ and return[num]), top-level statements, the timeline, and
 * declarations generated at compile time (the importer regenerates them).
 * Its use declarations are rewritten to canonical module paths with an
 * explicit binding, and a selective import names the declaration it
 * resolved to, so re-exports are already flattened.
 */

// tokens [i, j) of toks: a newline where the source had one, else a space
use[tok_pos from sigma::compiler::infrastructure::lexer::scanner];
use[
    F_COMPTIME,
    F_MACRO,
    F_PRIVATE,
    F_PURE,
    TOK_SIZE,
    TY_FUNC,
    TY_META,
    T_COMMA,
    T_EOF,
    T_EQ,
    T_LBRACE,
    T_LBRACK,
    T_LPAREN,
    T_MINUS,
    T_RAWBLOCK,
    T_RBRACE,
    T_RBRACK,
    T_RPAREN,
    T_SEMI,
    T_STR,
    from defs
];
use[
    N_ATTR,
    N_BIND,
    N_BOOL,
    N_CONST,
    N_FLOAT,
    N_FUNC,
    N_INT,
    N_MODE,
    N_OPDECL,
    N_STORE,
    N_STR,
    N_TIMELINE,
    N_TYPEDEF,
    N_UNARY,
    N_USE,
    from syntax
];
use[
    buf_byte,
    buf_cstr,
    buf_data,
    buf_int,
    buf_len,
    buf_mem,
    buf_new,
    byte_at,
    cstr_addr,
    cstr_at,
    fe_alloc,
    fe_cstr_of,
    range_is,
    from rt
];
use[
    node_a,
    node_b,
    node_con,
    node_d,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_span0,
    node_span1,
    node_spant,
    node_src,
    node_symbol,
    node_toki,
    node_toks,
    from node
];
use[as_tok, as_ty, sym_some, tok_txt, ty_h from records];
use[iface_use from sigma::compiler::core::hooks];
use[sema_module_mode from sigma::compiler::infrastructure::sema::modules];
use[is_top_stmt from sigma::compiler::core::hooks];
use[is_generic_decl from sigma::compiler::core::hooks];
use[zl_is_form from sigma::compiler::features::zork::check];
use[result_infer_set from sigma::compiler::core::hooks];
use[cat2, smap_get, smap_new, smap_put, vec_at, vec_len, vec_new, vec_push from util];
use[store_members from sigma::compiler::features::declarations::ast];
use[unary_operand from sigma::compiler::features::expressions::ast];
use[effect_canon_to from sigma::compiler::features::effects::sets];
use[effect_to_write from sigma::compiler::features::effects::infer];

// 1 while an item is written as laid out in its source: the line breaks and
// columns are kept, so a diagnostic in it has a place (zork_iface_pos)
mut G_if_exact: i64 = 0;

/*
 * an item whose whole body the interface keeps and the importer checks (a
 * generator, a generic declaration): laid out as written, below a `//#N`
 * line naming its first source line
 */
func iface_item_exact[b: i64, it: i64] {
    buf_cstr[b, "//#"];
    buf_int[b, tok_pos[node_spant[it] +% node_span0[it] *% TOK_SIZE] >> 24];
    buf_byte[b, 10];
    set G_if_exact = 1;
    iface_item[b, it, 0];
    set G_if_exact = 0;
    buf_cstr[b, "//#0\n"];
}

export func iface_toks[b: i64, toks: i64, i: i64, j: i64] {
    mut k: i64    = i;
    mut prev: i64 = 0 -% 1;
    limit[k < j][k +%= 1] {
        expr t = toks +% k *% TOK_SIZE;
        if[as_tok[t].kind == T_EOF] {
            break;
        };
        expr line = tok_pos[t] >> 24;
        if[G_if_exact == 1] {
            // to the token's own line and column, from where the last one ended
            mut col: i64 = 1;
            if[prev >= 0] {
                expr pt     = t -% TOK_SIZE;
                mut pl: i64 = prev;
                mut pe: i64 = (tok_pos[pt] & 16777215) +% as_tok[pt].len;
                if[as_tok[pt].kind == T_RAWBLOCK] {
                    set pe = 0;
                };
                mut m: i64 = 0;
                limit[m < as_tok[pt].len][m +%= 1] {
                    if[byte_at[tok_txt[pt], m] == 10] {
                        set pl +%= 1;
                        set pe = as_tok[pt].len -% m;
                    };
                };
                if[line > pl] {
                    limit[pl < line][pl +%= 1] {
                        buf_byte[b, 10];
                    };
                } else {
                    set col = pe;
                    if[col < 1] {
                        set col = 1;
                    };
                };
            };
            limit[col < (tok_pos[t] & 16777215)][col +%= 1] {
                buf_byte[b, 32];
            };
        } elif[prev >= 0] {
            expr pt = t -% TOK_SIZE;
            if[line != prev] {
                buf_byte[b, 10];
            } elif[tok_txt[pt] +% as_tok[pt].len != tok_txt[t]] {
                // tokens that touched in the source still touch:
                // get_(f) stays one name hole (book 22.15)
                buf_byte[b, 32];
            };
        };
        if[as_tok[t].kind == T_RAWBLOCK] {
            // a raw body (@decl { English }) is its text inside braces:
            // the importer lowers it again, every item it makes
            buf_byte[b, 123];
            buf_mem[b, tok_txt[t], as_tok[t].len];
            buf_byte[b, 125];
        } elif[fstr_piece_tok[t]] {
            // a text piece of an f"..." (book 4.6.1) spans its delimiters,
            // `"..{` or `}.."`: write it as the plain string it stands for
            expr body   = tok_txt[t] +% 1;
            expr n      = as_tok[t].len -% 2;
            mut nl      = false;
            mut k2: i64 = 0;
            limit[k2 < n][k2 +%= 1] {
                if[byte_at[body, k2] == 10] {
                    set nl = true;
                };
            };
            if[nl] {
                buf_byte[b, 34];
                buf_byte[b, 34];
                buf_byte[b, 34];
                buf_mem[b, body, n];
                buf_byte[b, 34];
                buf_byte[b, 34];
                buf_byte[b, 34];
            } else {
                buf_byte[b, 34];
                buf_mem[b, body, n];
                buf_byte[b, 34];
            };
        } elif[as_tok[t].kind == T_COMMA && byte_at[tok_txt[t], 0] != 44] {
            // the comma an f"..." puts between its items points at a delimiter
            buf_byte[b, 44];
        } else {
            buf_mem[b, tok_txt[t], as_tok[t].len];
        };
        set prev = line;
    };
}

// a text piece of an expanded f"...": a string token whose delimiters are
// not both quotes (a brace at either end; a plain string has quotes at both)
func fstr_piece_tok[t: i64] return[bool] {
    if[as_tok[t].kind != T_STR || as_tok[t].len < 2] {
        return false;
    };
    expr first = byte_at[tok_txt[t], 0];
    expr last  = byte_at[tok_txt[t], as_tok[t].len -% 1];
    return first == 123 || first == 125 || last == 123 || last == 125;
}

export func tok_kind[toks: i64, k: i64] return[i64] {
    return as_tok[toks +% k *% TOK_SIZE].kind;
}

// does the interface keep this function's body? (book 18.12.1)
export func iface_keeps_body[fn: i64] return[i64] {
    if[(node_flags[fn] & (F_PURE | F_COMPTIME | F_MACRO)) != 0] {
        return 1;
    };
    if[node_f[fn] != 0] {
        // its own generic parameters: instantiated by importers
        return 1;
    };
    expr s = node_symbol[fn];
    if[sym_some[s] && ty_h[s.ty] != 0 && s.ty.kind == TY_FUNC] {
        expr rt = s.ty.c;
        if[rt != 0 && (as_ty[rt].kind == TY_META || result_infer_set[rt] != 0)] {
            // its signature is decided by its body
            return 1;
        };
    };
    return 0;
}

// a function's body as a token range [a, b), or a = -1 for none: from the
// first '{' or '=' after its signature (outside brackets) to the end of
// the body, its trailing ';' included
export func body_range[fn: i64, lim: i64, out: i64] {
    @unsafe {
        set deref[bitcast[out, rawptr], i64] = 0 -% 1;
        expr toks                            = node_toks[fn];
        mut k: i64                           = node_toki[fn];
        mut depth: i64                       = 0;
        limit[k < lim][k +%= 1] {
            expr tk = tok_kind[toks, k];
            if[tk == T_LBRACK || tk == T_LPAREN] {
                set depth += 1;
            } elif[tk == T_RBRACK || tk == T_RPAREN] {
                set depth -= 1;
            } elif[depth == 0 && tk == T_SEMI] {
                return;
            } elif[depth == 0 && (tk == T_LBRACE || tk == T_EQ)] {
                break;
            };
        };
        if[k >= lim] {
            return;
        };
        set deref[bitcast[out, rawptr], i64] = k;
        mut e: i64                           = k;
        if[tok_kind[toks, k] == T_LBRACE] {
            mut bd: i64 = 0;
            limit[e < lim][e +%= 1] {
                expr tk2 = tok_kind[toks, e];
                if[tk2 == T_LBRACE] {
                    set bd += 1;
                } elif[tk2 == T_RBRACE] {
                    set bd -= 1;
                    if[bd == 0] {
                        set e += 1;
                        break;
                    };
                };
            };
        } else {
            // = expression; or = @sigil { ... };
            mut d2: i64 = 0;
            limit[e < lim][e +%= 1] {
                expr tk3 = tok_kind[toks, e];
                if[tk3 == T_LBRACE || tk3 == T_LBRACK || tk3 == T_LPAREN] {
                    set d2 += 1;
                } elif[tk3 == T_RBRACE || tk3 == T_RBRACK || tk3 == T_RPAREN] {
                    set d2 -= 1;
                } elif[tk3 == T_SEMI && d2 == 0] {
                    break;
                };
            };
        };
        if[e < lim && tok_kind[toks, e] == T_SEMI] {
            set e += 1;
        };
        set deref[bitcast[out +% 8, rawptr], i64] = e;
    };
}

// an item's tokens with the bodies of `fns` (a list of functions in it)
// that the interface drops replaced by ';'
export func iface_item[b: i64, it: i64, fns: i64] {
    @unsafe {
        expr toks  = node_spant[it];
        mut k: i64 = node_span0[it];
        expr lim   = node_span1[it];
        expr r     = fe_alloc[16];
        mut f: i64 = fns;
        limit[f != 0] {
            expr fn = deref[bitcast[f, rawptr], i64];
            if[node_toks[fn] == toks && node_toki[fn] >= k && node_toki[fn] < lim] {
                expr ef = effect_to_write[fn];
                if[ef != 0] {
                    // its inferred effects (book 17.9.4), before the keyword
                    iface_toks[b, toks, k, node_toki[fn]];
                    buf_cstr[b, " effect[_:"];
                    expr es = buf_new[64];
                    effect_canon_to[es, ef];
                    buf_mem[b, buf_data[es] +% 1, buf_len[es] -% 1];
                    buf_cstr[b, "] "];
                    set k = node_toki[fn];
                };
            };
            if[(node_kind[fn] == N_FUNC || node_kind[fn] == N_OPDECL) && node_e[fn] != 0 && node_toks[fn] == toks && iface_keeps_body[fn] == 0] {
                body_range[fn, lim, r];
                if[deref[bitcast[r, rawptr], i64] >= k] {
                    iface_toks[b, toks, k, deref[bitcast[r, rawptr], i64]];
                    buf_byte[b, 59];
                    set k = deref[bitcast[r +% 8, rawptr], i64];
                };
            };
            set f = deref[bitcast[f +% 8, rawptr], i64];
        };
        if[k < lim] {
            if[k > node_span0[it]] {
                buf_byte[b, 10];
            };
            iface_toks[b, toks, k, lim];
        };
        buf_byte[b, 10];
    };
}

// a constant's folded value as literal text (book 21.3: the importer reads
// the value and never re-runs the evaluation), or 0
export func const_literal[v: i64] return[i64] {
    expr k = node_kind[v];
    if[k == N_FLOAT && cstr_has_byte[fe_cstr_of[node_a[v], node_b[v]], 112] == 1] {
        // an exact hexadecimal float has no Sigma spelling: the importer
        // folds the initializer again
        return 0;
    };
    if[k == N_INT || k == N_FLOAT || k == N_STR] {
        return fe_cstr_of[node_a[v], node_b[v]];
    };
    if[k == N_BOOL] {
        if[node_a[v] != 0] {
            return cstr_addr["true"];
        };
        return cstr_addr["false"];
    };
    if[k == N_UNARY && node_a[v] == T_MINUS && node_kind[node_b[v]] == N_INT] {
        expr ib = unary_operand[v];
        return cstr_addr[cat2["-", cstr_at[fe_cstr_of[node_a[ib], node_b[ib]]]]];
    };
    return 0;
}

export func cstr_has_byte[t: i64, c: i64] return[i64] {
    mut i: i64 = 0;
    limit[byte_at[t, i] != 0][i +%= 1] {
        if[byte_at[t, i] == c] {
            return 1;
        };
    };
    return 0;
}

// const NAME: T = <value>; with the value already computed
export func iface_const[b: i64, it: i64] {
    mut lit: i64 = 0;
    if[node_d[it] != 0] {
        set lit = const_literal[node_d[it]];
    };
    if[lit == 0] {
        iface_item[b, it, 0];
        return;
    };
    expr toks      = node_spant[it];
    expr k0        = node_span0[it];
    expr lim       = node_span1[it];
    mut k: i64     = k0;
    mut depth: i64 = 0;
    limit[k < lim][k +%= 1] {
        expr tk = tok_kind[toks, k];
        if[tk == T_LBRACK || tk == T_LPAREN] {
            set depth += 1;
        } elif[tk == T_RBRACK || tk == T_RPAREN] {
            set depth -= 1;
        } elif[tk == T_EQ && depth == 0] {
            break;
        };
    };
    if[k >= lim] {
        iface_item[b, it, 0];
        return;
    };
    iface_toks[b, toks, k0, k];
    buf_cstr[b, " = "];
    buf_cstr[b, cstr_at[lit]];
    buf_cstr[b, ";\n"];
}

// a canonical module name a.b.c as a module path a::b::c
export func iface_path[b: i64, nm: i64] {
    mut i: i64 = 0;
    limit[byte_at[nm, i] != 0][i +%= 1] {
        if[byte_at[nm, i] == '.' as i64] {
            buf_cstr[b, "::"];
        } else {
            buf_byte[b, byte_at[nm, i]];
        };
    };
}

// [function, next] cells for an item's functions: itself, or a store's ops
export func item_fns[it: i64] return[i64] {
    @unsafe {
        if[node_kind[it] == N_FUNC] {
            expr c                             = fe_alloc[16];
            set deref[bitcast[c, rawptr], i64] = it;
            return c;
        };
        mut head: i64 = 0;
        mut tail: i64 = 0;
        if[node_kind[it] == N_STORE] {
            mut m: i64 = store_members[it];
            limit[m != 0] {
                if[node_kind[m] == N_OPDECL || node_kind[m] == N_FUNC] {
                    expr c2                             = fe_alloc[16];
                    set deref[bitcast[c2, rawptr], i64] = m;
                    if[tail == 0] {
                        set head = c2;
                    } else {
                        set deref[bitcast[tail +% 8, rawptr], i64] = c2;
                    };
                    set tail = c2;
                };
                set m = node_next[m];
            };
        };
        return head;
    };
}

/*
 * Zork metadata is attached to the declaration's clause list by the parser.
 * Emit it from there rather than relying on the standalone N_ATTR program
 * item: that node is not itself part of a public module surface, while the
 * declaration carrying its hint is. The original token span remains on the
 * copied attribute, so the interface contains the exact source expression.
 */
export func iface_zork_attrs[b: i64, fn: i64] {
    mut at: i64 = node_con[fn];
    limit[at != 0] {
        if[zl_is_form[at, "misuse"] == 1 || zl_is_form[at, "deprecated"] == 1 || zl_is_form[at, "frame"] == 1] {
            // the function's own hints; table forms are written on their own
            iface_item[b, at, 0];
        };
        set at = node_next[at];
    };
}

// a top-level function or a store's operations can carry declaration hints
export func iface_item_zork_attrs[b: i64, it: i64] {
    if[node_kind[it] == N_FUNC || node_kind[it] == N_OPDECL] {
        iface_zork_attrs[b, it];
        return;
    };
    if[node_kind[it] == N_STORE] {
        mut m: i64 = store_members[it];
        limit[m != 0] {
            if[node_kind[m] == N_FUNC || node_kind[m] == N_OPDECL] {
                iface_zork_attrs[b, m];
            };
            set m = node_next[m];
        };
    };
}

// ── the symbol index (book 18.12.6) ────────────────────────────────────

mut G_ifents: i64 = 0; // iface_write_body: vec of [name, len, start, end] entries

// a declaration an importer may load only when it names it
func iface_lazy_kind[k: i64] return[i64] {
    return (k == N_FUNC || k == N_CONST || k == N_STORE || k == N_TYPEDEF || k == N_BIND) as i64;
}

// the attribute word at p[i, e) (after its '@') is one a declaration may
// carry and still be left unread: an intrinsic inside a body or a hint on
// the declaration itself, nothing that joins the importer's compile
func iface_attr_quiet[p: i64, i: i64, e: i64] return[i64] {
    mut j: i64 = i;
    limit[j < e && ix_char[byte_at[p, j]] == 1][j +%= 1] {};
    expr n = j -% i;
    if[n == 0] {
        return 0;
    };
    expr w = p +% i;
    if[range_is[w, n, "zork"] == 1] {
        // @zork misuse[...] / deprecated[...] go with their declaration;
        // a frame or a module-wide form does not
        mut k: i64 = j;
        limit[k < e && byte_at[p, k] == 32][k +%= 1] {};
        mut m: i64 = k;
        limit[m < e && ix_char[byte_at[p, m]] == 1][m +%= 1] {};
        return (range_is[p +% k, m -% k, "misuse"] == 1 || range_is[p +% k, m -% k, "deprecated"] == 1) as i64;
    };
    return (range_is[
        w,
        n,
        "unsafe",
    ] == 1 || range_is[
        w,
        n,
        "hasOp",
    ] == 1 || range_is[
        w,
        n,
        "tagName",
    ] == 1 || range_is[
        w,
        n,
        "typeName",
    ] == 1 || range_is[
        w,
        n,
        "fieldNames",
    ] == 1 || range_is[
        w,
        n,
        "minVal",
    ] == 1 || range_is[
        w,
        n,
        "maxVal",
    ] == 1 || range_is[w, n, "profile"] == 1 || range_is[w, n, "callee"] == 1 || range_is[w, n, "actual"] == 1) as i64;
}

// b[a, e) holds no hook clause and no attribute but the quiet ones
// (iface_attr_quiet), outside string literals: a hook or a generator joins
// the execution graph or the importer's compile whether or not it is named
func iface_text_plain[b: i64, a: i64, e: i64] return[i64] {
    expr p     = buf_data[b];
    mut i: i64 = a;
    mut q      = false;
    limit[i < e][i +%= 1] {
        expr c = byte_at[p, i];
        if[q] {
            if[c == 92] {
                set i += 1;
            } elif[c == 34] {
                set q = false;
            };
        } elif[c == 34] {
            set q = true;
        } elif[c == '@' as i64 && iface_attr_quiet[p, i +% 1, e] == 0] {
            return 0;
        } elif[c == '-' as i64 && i +% 1 < e && byte_at[p, i +% 1] == '>' as i64] {
            return 0;
        };
    };
    return 1;
}

func ix_start[c: i64] return[i64] {
    return ((c >= 'a' as i64 && c <= 'z' as i64) || (c >= 'A' as i64 && c <= 'Z' as i64) || c == '_' as i64) as i64;
}

func ix_char[c: i64] return[i64] {
    return (ix_start[c] == 1 || (c >= '0' as i64 && c <= '9' as i64)) as i64;
}

// every identifier in p[a, e) that univ maps, appended to out once (seen
// holds the names already appended)
export func iface_idents_in[p: i64, a: i64, e: i64, univ: i64, seen: i64, out: i64] {
    mut i: i64 = a;
    limit[i < e] {
        expr c = byte_at[p, i];
        if[ix_start[c] == 1 && (i == 0 || ix_char[byte_at[p, i -% 1]] == 0)] {
            mut j: i64 = i;
            limit[j < e && ix_char[byte_at[p, j]] == 1][j +%= 1] {};
            expr w = fe_cstr_of[p +% i, j -% i];
            if[smap_get[univ, w] != 0 && smap_get[seen, w] == 0] {
                smap_put[seen, w, 1];
                vec_push[out, cstr_at[w]];
            };
            set i = j;
        } else {
            set i += 1;
        };
    };
}

// the entries' names into univ (the names an index's dependencies range over)
export func iface_ents_names[ents: i64, univ: i64] {
    mut i: i64 = 0;
    limit[i < vec_len[ents]][i +%= 1] {
        @unsafe {
            expr en = vec_at[ents, i];
            smap_put[univ, fe_cstr_of[deref[bitcast[en, rawptr], i64], deref[bitcast[en +% 8, rawptr], i64]], 1];
        };
    };
}

/*
 * the index of interface text b (iface_write_body's entries ents): each
 * on-demand declaration's byte range and the on-demand names it refers
 * to, the names the always-loaded text refers to, and where the index
 * starts. univ is the set of on-demand names (a directory package's spans
 * every member).
 *   //@lazy <start> <end> <name> <dep>...
 *   //@private <name>...   (left out: infrastructure/iface iface_drop_private)
 *   //@keep <name>...
 *   //@index <offset of the first index line>
 */
export func iface_index[b: i64, ents: i64, univ: i64, privs: i64] {
    @unsafe {
        expr n = vec_len[ents];
        if[n == 0 && (privs == 0 || vec_len[privs] == 0)] {
            return;
        };
        expr at    = buf_len[b];
        mut i: i64 = 0;
        limit[i < n][i +%= 1] {
            expr en   = vec_at[ents, i];
            expr nm   = deref[bitcast[en, rawptr], i64];
            expr nl   = deref[bitcast[en +% 8, rawptr], i64];
            expr a    = deref[bitcast[en +% 16, rawptr], i64];
            expr e    = deref[bitcast[en +% 24, rawptr], i64];
            expr seen = smap_new[];
            smap_put[seen, fe_cstr_of[nm, nl], 1];
            expr deps = vec_new[];
            iface_idents_in[buf_data[b], a, e, univ, seen, deps];
            buf_cstr[b, "//@lazy "];
            buf_int[b, a];
            buf_byte[b, 32];
            buf_int[b, e];
            buf_byte[b, 32];
            buf_mem[b, nm, nl];
            mut d: i64 = 0;
            limit[d < vec_len[deps]][d +%= 1] {
                buf_byte[b, 32];
                buf_cstr[b, cstr_at[vec_at[deps, d]]];
            };
            buf_byte[b, 10];
        };
        // the text outside every entry
        expr kseen     = smap_new[];
        expr keeps     = vec_new[];
        mut from0: i64 = 0;
        set i          = 0;
        limit[i < n][i +%= 1] {
            expr en = vec_at[ents, i];
            iface_idents_in[buf_data[b], from0, deref[bitcast[en +% 16, rawptr], i64], univ, kseen, keeps];
            set from0 = deref[bitcast[en +% 24, rawptr], i64];
        };
        iface_idents_in[buf_data[b], from0, at, univ, kseen, keeps];
        if[privs != 0 && vec_len[privs] > 0] {
            buf_cstr[b, "//@private"];
            set i = 0;
            limit[i < vec_len[privs]][i +%= 1] {
                buf_byte[b, 32];
                buf_cstr[b, cstr_at[vec_at[privs, i]]];
            };
            buf_byte[b, 10];
        };
        buf_cstr[b, "//@keep"];
        set i = 0;
        limit[i < vec_len[keeps]][i +%= 1] {
            buf_byte[b, 32];
            buf_cstr[b, cstr_at[vec_at[keeps, i]]];
        };
        buf_byte[b, 10];
        buf_cstr[b, "//@index "];
        buf_int[b, at];
        buf_byte[b, 10];
    };
}

// iface_write(module program) -> its interface text, with its symbol index
export func iface_write[prog: i64] return[i64] {
    expr b    = iface_write_body[prog];
    expr univ = smap_new[];
    iface_ents_names[G_ifents, univ];
    iface_index[b, G_ifents, univ, G_ifprivs];
    return b;
}

// the entries the last iface_write_body recorded
export func iface_last_ents[] return[i64] {
    return G_ifents;
}

// the interface text of a module's program, without its index; its
// on-demand declarations are left in G_ifents
export func iface_write_body[prog: i64] return[i64] {
    expr b = buf_new[4096];
    buf_cstr[b, "// sigma module interface (book 18.12)\nmode["];
    expr md = sema_module_mode[node_src[prog]];
    if[md == 0] {
        buf_cstr[b, "mixed"];
    } elif[md == 2] {
        buf_cstr[b, "functional"];
    } else {
        buf_cstr[b, "classic"];
    };
    buf_cstr[b, "];\n"];
    // the module's own tokens: items made from other tokens were generated
    // at compile time, and the importer regenerates them
    mut ref: i64 = 0;
    mut it: i64  = node_a[prog];
    limit[it != 0 && ref == 0] {
        set ref = node_spant[it];
        set it  = node_next[it];
    };
    set G_ifents     = vec_new[];
    set it           = node_a[prog];
    mut attr_at: i64 = 0 -% 1; // where the #[...] items before this one start
    limit[it != 0] {
        expr k         = node_kind[it];
        mut start: i64 = buf_len[b];
        if[attr_at >= 0] {
            // a declaration's #[...] attributes go and come with it
            set start = attr_at;
        };
        if[node_spant[it] != ref || ref == 0] {
            // generated or synthesized
        } elif[k == N_MODE || k == N_TIMELINE || is_top_stmt[it] == 1] {
            // the mode is above; the rest runs only in this module
        } elif[k == N_ATTR && range_is[node_a[it], node_b[it], "zork"] == 1] {
            // domain / code / explain / idiom describe the module: written
            // here; misuse / deprecated / frame go with their declaration below
            if[zl_is_form[it, "misuse"] == 0 && zl_is_form[it, "deprecated"] == 0 && zl_is_form[it, "frame"] == 0] {
                iface_item[b, it, 0];
            };
        } elif[k == N_USE] {
            iface_use[b, it];
        } elif[k == N_CONST] {
            iface_const[b, it];
        } elif[is_generic_decl[it] == 1] {
            iface_item_zork_attrs[b, it];
            iface_item_exact[b, it];
        } elif[k == N_FUNC && (node_flags[it] & (F_COMPTIME | F_MACRO)) != 0 && effect_to_write[it] == 0] {
            iface_item_zork_attrs[b, it];
            iface_item_exact[b, it];
        } else {
            iface_item_zork_attrs[b, it];
            iface_item[b, it, item_fns[it]];
        };
        if[iface_lazy_kind[k] == 1 && buf_len[b] > start && node_spant[it] == ref && iface_text_plain[b, start, buf_len[b]] == 1] {
            @unsafe {
                expr en                                   = fe_alloc[40];
                set deref[bitcast[en, rawptr], i64]       = node_a[it];
                set deref[bitcast[en +% 8, rawptr], i64]  = node_b[it];
                set deref[bitcast[en +% 16, rawptr], i64] = start;
                set deref[bitcast[en +% 24, rawptr], i64] = buf_len[b];
                set deref[bitcast[en +% 32, rawptr], i64] = ((node_flags[it] & F_PRIVATE) != 0) as i64;
                vec_push[G_ifents, cstr_at[en]];
            };
        };
        if[k == N_ATTR && range_is[node_a[it], node_b[it], "zork"] == 0] {
            if[attr_at < 0] {
                set attr_at = start;
            };
        } else {
            set attr_at = 0 -% 1;
        };
        set it = node_next[it];
    };
    return iface_drop_private[b];
}

mut G_ifprivs: i64 = 0; // iface_write_body: the private names it left out

// the private names the last iface_write_body left out
export func iface_last_privs[] return[i64] {
    return G_ifprivs;
}

/*
 * b without the private declarations nothing else in it refers to: an
 * importer cannot use them, and they would only change the interface's
 * hash. Their names stay, in the index's //@private line, so that an
 * importer naming one is told "not public" (C040). G_ifents is rebased.
 */
func iface_drop_private[b: i64] return[i64] {
    set G_ifprivs = vec_new[];
    expr ents     = G_ifents;
    expr n        = vec_len[ents];
    mut np: i64   = 0;
    mut i: i64    = 0;
    @unsafe {
        limit[i < n][i +%= 1] {
            set np +%= deref[bitcast[vec_at[ents, i] +% 32, rawptr], i64];
        };
        if[np == 0] {
            return b;
        };
        expr p    = buf_data[b];
        expr univ = smap_new[];
        iface_ents_names[ents, univ];
        // reached: the names the text outside every private entry spells,
        // then what the reached private entries spell, until nothing is new
        expr seen      = smap_new[];
        expr names     = vec_new[];
        mut from0: i64 = 0;
        set i          = 0;
        limit[i < n][i +%= 1] {
            expr en = vec_at[ents, i];
            if[deref[bitcast[en +% 32, rawptr], i64] == 1] {
                iface_idents_in[p, from0, deref[bitcast[en +% 16, rawptr], i64], univ, seen, names];
                set from0 = deref[bitcast[en +% 24, rawptr], i64];
            };
        };
        iface_idents_in[p, from0, buf_len[b], univ, seen, names];
        expr done = fe_alloc[n *% 8]; // 1: a reached private entry, its text scanned
        set i     = 0;
        limit[i < n][i +%= 1] {
            set deref[bitcast[done +% i *% 8, rawptr], i64] = 0;
        };
        mut more = true;
        limit[more] {
            set more = false;
            set i    = 0;
            limit[i < n][i +%= 1] {
                expr en = vec_at[ents, i];
                if[deref[bitcast[en +% 32, rawptr], i64] == 1 && deref[bitcast[done +% i *% 8, rawptr], i64] == 0 && smap_get[seen, fe_cstr_of[deref[bitcast[en, rawptr], i64], deref[bitcast[en +% 8, rawptr], i64]]] != 0] {
                    set deref[bitcast[done +% i *% 8, rawptr], i64] = 1;
                    iface_idents_in[
                        p,
                        deref[
                            bitcast[en +% 16, rawptr],
                            i64,
                        ],
                        deref[bitcast[en +% 24, rawptr], i64],
                        univ,
                        seen,
                        names,
                    ];
                    set more = true;
                };
            };
        };
        // the text again, without the private entries nothing reached
        expr nb      = buf_new[buf_len[b] +% 1];
        expr kept    = vec_new[];
        expr pseen   = smap_new[];
        mut pos: i64 = 0;
        mut cut: i64 = 0; // bytes left out so far
        set i        = 0;
        limit[i < n][i +%= 1] {
            expr en = vec_at[ents, i];
            expr a  = deref[bitcast[en +% 16, rawptr], i64];
            expr e  = deref[bitcast[en +% 24, rawptr], i64];
            if[deref[bitcast[en +% 32, rawptr], i64] == 1 && deref[bitcast[done +% i *% 8, rawptr], i64] == 0] {
                buf_mem[nb, p +% pos, a -% pos];
                set pos = e;
                set cut +%= e -% a;
                expr nm = fe_cstr_of[deref[bitcast[en, rawptr], i64], deref[bitcast[en +% 8, rawptr], i64]];
                if[smap_get[pseen, nm] == 0] {
                    smap_put[pseen, nm, 1];
                    vec_push[G_ifprivs, cstr_at[nm]];
                };
            } else {
                set deref[bitcast[en +% 16, rawptr], i64] = a -% cut;
                set deref[bitcast[en +% 24, rawptr], i64] = e -% cut;
                vec_push[kept, cstr_at[en]];
            };
        };
        buf_mem[nb, p +% pos, buf_len[b] -% pos];
        set G_ifents = kept;
        return nb;
    };
}
