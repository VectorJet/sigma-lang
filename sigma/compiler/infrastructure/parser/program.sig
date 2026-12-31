// infrastructure/parser/program — the parser's dispatcher: a program is a list of
// items, an item or statement is routed by its leading keyword to the feature that
// parses it (declarations, functions, bindings, control flow ...).

use[
    at_profile,
    at_profile_decl,
    parse_profile_clause,
    parse_profile_decl,
    profile_attach,
    from sigma::compiler::features::profiles::parse
];
use[
    F_COMPTIME,
    F_CONTRACT_OFF,
    F_ERR,
    F_EXPORT,
    F_IFACE,
    F_INTERNAL,
    F_ISOLATED,
    F_NOALIAS,
    F_NOSEMI,
    F_PLACEHOLDER,
    F_PRIVATE,
    F_PUBLIC,
    F_PURE,
    F_READONLY,
    F_UNSAFE,
    F_ZORK,
    RAW_ASM,
    RAW_C,
    RAW_DECL,
    RAW_SIGIL,
    TOK_SIZE,
    T_ARROW,
    T_ASSIGN_OFS,
    T_ATNAME,
    T_COMMA,
    T_DCOLON,
    T_DOT,
    T_EOF,
    T_EQ,
    T_HASH,
    T_IDENT,
    T_INT,
    T_LBRACE,
    T_LBRACK,
    T_LPAREN,
    T_RAWBLOCK,
    T_RBRACE,
    T_RBRACK,
    T_RPAREN,
    T_SEMI,
    T_STR,
    from defs
];
use[
    KW_BREAK,
    KW_COMPTIME,
    KW_CONST,
    KW_CONTINUE,
    KW_EFFECT,
    KW_ERRSET,
    KW_EXPORT,
    KW_EXPR,
    KW_FOREIGN,
    KW_FUNC,
    KW_GUARD,
    KW_HALT,
    KW_IF,
    KW_ISOLATED,
    KW_LIMIT,
    KW_MATCH,
    KW_MUT,
    KW_OP,
    KW_OVER,
    KW_PRIVATE,
    KW_PUBLIC,
    KW_PURE,
    KW_READONLY,
    KW_RETURN,
    KW_SET,
    KW_STORE,
    KW_TYPE,
    KW_UNSAFE,
    KW_USE,
    N_ATNAME,
    N_ATTR,
    N_BASE,
    N_BLOCK,
    N_BLOCKEXPR,
    N_BREAK,
    N_COMPTIME,
    N_CONSTRAINT,
    N_CONTINUE,
    N_DEFER,
    N_EXPRSTMT,
    N_FUNC,
    N_HALT,
    N_IDENT,
    N_IF,
    N_MATCH,
    N_MODE,
    N_OPAQUE,
    N_OPDECL,
    N_PROGRAM,
    N_RAWBLOCK,
    N_RETURN,
    N_SET,
    N_STORE,
    N_TIMELINE,
    N_USE,
    W_BASE,
    W_BENCH,
    W_CONSTRAINT,
    W_DEFAULTS,
    W_DERIVE,
    W_EVAL,
    W_INTERFACE,
    W_MODE,
    W_NUM,
    W_PRED,
    W_PREDICATE,
    W_SHOULD_FAIL,
    W_SKIP,
    W_SYNTAX,
    W_TARGETS,
    W_TEST,
    W_TIMELINE,
    W_TIMEOUT,
    from syntax
];
use[
    buf_cstr,
    buf_cstr_copy,
    buf_data,
    buf_int,
    buf_len,
    buf_mem,
    buf_new,
    cstr_addr,
    cstr_at,
    cstr_len,
    fe_alloc,
    fe_perm_begin,
    fe_perm_end,
    range_is,
    str_of,
    from rt
];
use[
    node_con_at,
    node_e,
    node_flags,
    node_kind,
    node_next,
    node_set_a,
    node_set_b,
    node_set_c,
    node_set_d,
    node_set_e,
    node_set_flags,
    node_set_next,
    node_set_span0,
    node_set_span1,
    node_set_spant,
    node_src,
    node_toki,
    node_tokn,
    node_toks,
    from node
];
use[as_tok, tok_txt from records];
use[zork_fix, zork_reason, zork_ref, zork_try, zork_why from sigma::zork::context];
use[
    apply_defaults,
    at_effect_decl,
    at_resume,
    effect_attach,
    effect_modifier,
    effect_take,
    parse_defaults,
    parse_effect_decl,
    parse_resume,
    from sigma::compiler::features::effects::parse
];
use[ext_find, ext_import, ext_reset, parse_ext_use, parse_syntax_decl from sigma::compiler::features::comptime::parse];
use[
    accept,
    advance,
    at_id,
    cur_kind,
    cur_load,
    cur_tok,
    expect,
    expect_ident,
    fix_remove,
    fix_replace,
    gget_G_ntoks,
    gget_G_pos,
    gget_G_toks,
    gset_G_psrc,
    ident_list,
    inside,
    keyword_typo,
    list_append,
    list_first,
    list_push,
    node_at,
    node_text,
    parse_error,
    peek_id,
    peek_kind,
    skip_balanced,
    sync_stmt,
    tok_at,
    tok_quote,
    word_n,
    word_p,
    from sigma::compiler::infrastructure::parser::cursor
];
use[parse_foreign from sigma::compiler::features::interop::parse];
use[at_hook_name, parse_hook_clause from sigma::compiler::features::timeline::parse];
use[
    attach_contracts,
    contracts_pending,
    contracts_reset,
    is_contract_word,
    on_new_line,
    parse_contract,
    parse_pred,
    from sigma::compiler::features::contracts::parse
];
use[
    decl_attach,
    decl_attr,
    decl_block,
    decl_finish,
    decl_reset,
    decl_tests,
    from sigma::compiler::features::decl::english
];
use[parse_args, parse_expr from sigma::compiler::features::expressions::parse];
use[parse_limit, parse_over from sigma::compiler::features::loops::parse];
use[parse_block, parse_guard, parse_if from sigma::compiler::features::controlflow::parse];
use[parse_bind from sigma::compiler::features::bindings::parse];
use[parse_func from sigma::compiler::features::functions::parse];
use[
    item_word,
    script_at_caps,
    script_at_stmt,
    script_parse_caps,
    script_take,
    from sigma::compiler::features::script::script
];
use[host_target, parse_const, parse_store, parse_typedef from sigma::compiler::core::hooks];
use[parse_errset from sigma::compiler::features::enums::parse];
use[local_uses_take, parse_use, parse_use_local from sigma::compiler::features::use::parse];
use[use_classify_header from sigma::compiler::core::hooks];
use[ctx_arch_matches from sigma::compiler::infrastructure::context::ctx];
use[ctx_leave from sigma::compiler::infrastructure::context::scope];
use[rawblock_set_asmsigil, rawblock_set_raw, rawblock_set_raw_len from sigma::compiler::features::asm::ast];
use[set_place, set_set_operator, set_set_place, set_set_value from sigma::compiler::features::bindings::ast];
use[
    opaque_body,
    opaque_set_body,
    opaque_set_count,
    program_set_items,
    program_set_local_uses,
    from sigma::compiler::features::declarations::ast
];
use[effect_clause from sigma::compiler::features::effects::ast];
use[node_clone from node];

mut G_last_err: i64   = 0 -% 1; // token index of the last error (avoids cascades)
mut G_frag: i64       = 0;
mut G_attr_flags: i64 = 0;      // #[...] flags waiting for the next function

export func parse_program[toks: i64, ntoks: i64, src: i64, fragment: i64] return[i64] {
    cur_load[toks, ntoks, 0];
    gset_G_psrc[src];
    set G_frag     = fragment;
    set G_last_err = 0 -% 1;
    if[fragment == 0] {
        // syntax extensions are the module's own (book 22.17)
        ext_reset[];
    };
    // pending attributes and derives never carry over from another source
    set G_attr_flags = 0;
    contracts_reset[];
    decl_reset[];
    ctx_leave[0];
    local_uses_take[];
    expr prog     = node_at[N_PROGRAM, toks];
    expr head     = fe_alloc[8];
    expr pending  = fe_alloc[8];
    mut tail: i64 = 0;
    limit[cur_kind[] != T_EOF] {
        expr before = gget_G_pos[];
        if[fragment == 0 && script_at_caps[] == 1] {
            // caps[...]; (features/script)
            script_parse_caps[];
            continue;
        };
        if[fragment == 0 && script_at_stmt[] == 1] {
            // a .sigs top-level statement: the script's body (features/script)
            expr st = parse_stmt[];
            script_take[st, before, gget_G_pos[]];
            if[gget_G_pos[] == before] {
                parse_error["expected a statement or a declaration"];
                advance[];
            };
            continue;
        };
        expr item = parse_item[];
        if[item != 0] {
            /*
             * A grouped use expands to consecutive N_USE siblings. Stamp
             * each import so .sigi keeps every written path. Other node
             * kinds may own node_next lists internally (e.g. @decl), so
             * preserve their original single-node provenance behavior.
             */
            mut part: i64 = item;
            if[node_kind[item] == N_USE] {
                limit[part != 0 && node_kind[part] == N_USE] {
                    node_set_spant[part, gget_G_toks[]];
                    node_set_span0[part, before];
                    node_set_span1[part, gget_G_pos[]];
                    set part = node_next[part];
                };
            } else {
                node_set_spant[item, gget_G_toks[]];
                node_set_span0[item, before];
                node_set_span1[item, gget_G_pos[]];
            };
        };
        attach_contracts[pending, item];
        decl_attach[item];
        set tail = list_push[head, tail, item];
        if[gget_G_pos[] == before] {
            // no progress: report and skip a token
            parse_error["expected a declaration"];
            advance[];
        };
    };
    if[G_attr_flags != 0 || contracts_pending[] == 1] {
        fix_remove["the attribute"];
        parse_error["an attribute or derive[...] with no declaration after it"];
        set G_attr_flags = 0;
        contracts_reset[];
    };
    program_set_items[prog, list_first[head]];
    program_set_local_uses[prog, local_uses_take[]];
    decl_finish[list_first[head]];
    apply_defaults[prog];
    return prog;
}

// modifiers before a declaration -> F_* flags
export func parse_modifiers[] return[i64] {
    mut f: i64 = 0;
    limit {
        expr k = cur_kind[];
        if[k == KW_PUBLIC] {
            set f = f | F_PUBLIC;
        } elif[k == KW_PRIVATE] {
            set f = f | F_PRIVATE;
        } elif[k == KW_EXPORT] {
            set f = f | F_EXPORT;
        } elif[k == KW_PURE] {
            set f = f | F_PURE;
        } elif[k == KW_ISOLATED] {
            set f = f | F_ISOLATED;
        } elif[k == KW_UNSAFE] {
            set f = f | F_UNSAFE;
        } elif[k == T_IDENT && range_is[tok_txt[cur_tok[]], as_tok[cur_tok[]].len, "internal"] == 1 && (peek_kind[1] == KW_FUNC || peek_kind[1] == KW_OP || peek_kind[1] == KW_UNSAFE || peek_kind[1] == KW_ISOLATED || peek_kind[1] == KW_EFFECT || peek_kind[1] == KW_PURE || peek_kind[1] == KW_READONLY || peek_kind[1] == KW_STORE || peek_kind[1] == KW_MUT)] {
            // internal: visible inside the declaring package only (book 18.7)
            set f = f | F_INTERNAL;
        } elif[k == T_IDENT && range_is[tok_txt[cur_tok[]], as_tok[cur_tok[]].len, "noalias"] == 1 && (peek_kind[1] == KW_FUNC || peek_kind[1] == KW_OP || peek_kind[1] == KW_UNSAFE || peek_kind[1] == KW_ISOLATED || peek_kind[1] == KW_EFFECT || peek_kind[1] == KW_PURE || peek_kind[1] == KW_EXPORT || peek_kind[1] == KW_PUBLIC || peek_kind[1] == KW_PRIVATE)] {
            // noalias: the function's pointer result is a fresh object
            set f = f | F_NOALIAS;
        } elif[k == T_IDENT && (f & F_UNSAFE) != 0 && range_is[tok_txt[cur_tok[]], as_tok[cur_tok[]].len, "contract_off"] == 1] {
            // unsafe contract_off: no contract checks (book 17.4)
            set f = f | F_CONTRACT_OFF;
        } elif[k == KW_READONLY] {
            set f = f | F_READONLY;
        } elif[k == KW_COMPTIME && peek_kind[1] == KW_FUNC] {
            set f = f | F_COMPTIME;
        } elif[k == KW_EFFECT && peek_kind[1] == T_LBRACK] {
            // effect[net, m::config]: the declared effect set (book 17.9.4)
            return f | effect_modifier[] | parse_modifiers[];
        } else {
            return f;
        };
        advance[];
    };
    return f;
}

// an opaque declaration: keyword, then tokens up to a balanced body and an
// optional ';' (or a plain ';')
export func parse_opaque[] return[i64] {
    expr t = cur_tok[];
    expr n = node_text[N_OPAQUE, t];
    opaque_set_body[n, gget_G_pos[]];
    limit {
        expr k = cur_kind[];
        if[k == T_EOF] {
            break;
        };
        if[k == T_SEMI] {
            advance[];
            break;
        };
        if[k == T_LBRACE] {
            skip_balanced[];
            accept[T_SEMI];
            break;
        };
        if[k == T_LBRACK || k == T_LPAREN] {
            skip_balanced[];
        } else {
            advance[];
        };
    };
    opaque_set_count[n, gget_G_pos[] -% opaque_body[n]];
    return n;
}

// is s a word that starts an opaque declaration (constraint, interface ...)?
func is_opaque_word[s: str] return[i64] {
    return match s {
        "constraint" => 1,
        "interface" => 1,
        "timeline" => 1,
        "predicate" => 1,
        "defaults" => 1,
        "pred" => 1,
        "derive" => 1,
        _ => 0,
    };
}

export func parse_item[] return[i64] {
    @unsafe {
        expr start = cur_tok[];
        expr k0    = cur_kind[];
        if[k0 == T_ATNAME && range_is[tok_txt[start], as_tok[start].len, "@placeholder"] == 1] {
            // @placeholder func f[...] return[T]; (book 22.16): declared
            // now, its body made by an on[checked] listener
            advance[];
            expr ph = parse_item[];
            if[ph != 0 && node_kind[ph] == N_FUNC && node_e[ph] == 0] {
                node_set_flags[ph, node_flags[ph] | F_PLACEHOLDER];
            } else {
                parse_error["@placeholder declares a function without a body: @placeholder func f[...] return[T];"];
            };
            return ph;
        };
        if[k0 == T_ATNAME && range_is[tok_txt[start], as_tok[start].len, "@decl"] == 1] {
            // @decl { English } / @decl "English" (book 23.22)
            if[peek_kind[1] == T_STR] {
                return decl_attr[];
            };
            if[peek_kind[1] == T_IDENT && peek_kind[2] == T_RAWBLOCK] {
                // @decl test { Scenario: ... Given ... When ... Then ... }
                return decl_tests[];
            };
            return decl_block[];
        };
        if[is_contract_word[] == 1] {
            // pre[...] / post[...] / inv[...] (book ch. 17)
            return parse_contract[];
        };
        if[k0 == T_IDENT && range_is[tok_txt[start], as_tok[start].len, "zork"] == 1 && peek_kind[1] == T_IDENT && peek_kind[2] == T_IDENT && peek_kind[3] == T_LBRACE] {
            // zork handler Name { op handle[self: Name, e: Error] { ... } }
            // (book 23.9): a store whose handle op receives every runtime
            // panic; `handler` stands where `store` would
            advance[];
            expr zt = cur_tok[];
            if[range_is[tok_txt[zt], as_tok[zt].len, "handler"] == 0] {
                parse_error["expected 'zork handler Name { ... }'"];
            };
            expr zs = parse_store[];
            node_set_flags[zs, node_flags[zs] | F_ZORK];
            return zs;
        };
        if[k0 == T_IDENT && range_is[tok_txt[start], as_tok[start].len, "build"] == 1 && peek_kind[1] == T_IDENT && peek_kind[2] == T_LBRACE] {
            // the old declarative build file: one clear error, then skip the block
            parse_error["'build NAME { ... }' is not Sigma: a build file is a program, func main declaring targets with std::build::plan (book 24.3)"];
            advance[];
            advance[];
            mut depth: i64 = 0;
            limit[cur_kind[] != T_EOF] {
                expr bk = cur_kind[];
                advance[];
                if[bk == T_LBRACE] {
                    set depth += 1;
                } elif[bk == T_RBRACE] {
                    set depth -= 1;
                    if[depth == 0] {
                        break;
                    };
                };
            };
            accept[T_SEMI];
            return node_at[N_EXPRSTMT, start];
        };
        if[k0 == T_IDENT && range_is[tok_txt[start], as_tok[start].len, "internc"] == 1 && peek_kind[1] == T_RAWBLOCK] {
            // internc { C source } (book 26.6)
            advance[];
            expr raw_ = advance[];
            expr rn   = node_at[N_RAWBLOCK, start];
            rawblock_set_asmsigil[rn, node_text[N_ATNAME, start]];
            rawblock_set_raw[rn, tok_txt[raw_]];
            rawblock_set_raw_len[rn, as_tok[raw_].len];
            accept[T_SEMI];
            return rn;
        };
        if[k0 == T_HASH] {
            // #[attribute]: its name in (a, b)
            expr n = node_at[N_ATTR, start];
            advance[];
            mut attr_name: i64 = 0;
            mut attr_len: i64  = 0;
            if[cur_kind[] == T_LBRACK && peek_kind[1] == T_IDENT] {
                expr an = tok_at[gget_G_pos[] +% 1];
                node_set_a[n, cstr_at[tok_txt[an]]];
                node_set_b[n, cstr_at[as_tok[an].len]];
                set attr_name = tok_txt[an];
                set attr_len  = as_tok[an].len;
            };
            if[cur_kind[] == T_LBRACK && range_is[attr_name, attr_len, "zork"] == 1] {
                // #[zork misuse[case, why, fix, try, section]] is structured
                // library metadata. Keep its expression tree on the attribute
                // so the declaration and its .sigi interface carry the data.
                advance[];
                advance[];
                node_set_c[n, parse_expr[0]];
                expect[T_RBRACK, "']' after the zork hint"];
                accept[T_SEMI];
            } else {
                skip_balanced[];
            };
            return n;
        };
        if[k0 == T_ATNAME && peek_kind[1] == T_IDENT && range_is[tok_txt[cur_tok[]], as_tok[cur_tok[]].len, "@nit"] == 1] {
            // @nit allow[lint, ..., "reason"] (book 27.13): sigc nit leaves
            // those lints alone in the next function. Like #[zork ...], an
            // attribute node that attaches to it.
            expr n = node_at[N_ATTR, start];
            node_set_a[n, cstr_at[tok_txt[cur_tok[]] +% 1]];
            node_set_b[n, cstr_at[3]];
            advance[];
            node_set_c[n, parse_expr[0]];
            accept[T_SEMI];
            return n;
        };
        if[k0 == T_ATNAME && peek_kind[1] == T_IDENT && range_is[tok_txt[cur_tok[]], as_tok[cur_tok[]].len, "@zork"] == 1] {
            /*
             * @zork misuse[...] / deprecated[...] / code[...] / explain[...]
             * (book 23.21): the language form of #[zork ...]. The same
             * attribute node, so it attaches to the next declaration and its
             * .sigi carries it.
             */
            expr n = node_at[N_ATTR, start];
            node_set_a[n, cstr_at[tok_txt[cur_tok[]] +% 1]];
            node_set_b[n, cstr_at[4]];
            advance[];
            node_set_c[n, parse_expr[0]];
            accept[T_SEMI];
            return n;
        };
        if[at_profile[] == 1] {
            // @profile[no_alloc, ...] func f[...] (book 17.9.3)
            expr pc = parse_profile_clause[];
            expr pf = parse_item[];
            profile_attach[pc, pf];
            return pf;
        };
        if[at_hook_name[] == 1] {
            // @before[main] func setup[] { ... } (book 18.3)
            expr hooks = fe_alloc[8];
            limit[at_hook_name[] == 1] {
                list_append[hooks, parse_hook_clause[]];
            };
            expr hit = parse_item[];
            if[hit != 0 && node_kind[hit] == N_FUNC] {
                mut hc: i64 = list_first[hooks];
                limit[hc != 0] {
                    expr hnext = node_next[hc];
                    node_set_next[hc, 0];
                    list_append[node_con_at[hit], hc];
                    set hc = hnext;
                };
            } else {
                parse_error["an execution hook attaches to a function"];
            };
            return hit;
        };
        if[k0 == T_ATNAME && peek_kind[1] == T_LBRACK && range_is[tok_txt[cur_tok[]], as_tok[cur_tok[]].len, "@build"] == 1] {
            // @build[key = value, ...]: the file's build settings, which the
            // driver reads (book 24.19); nothing for the program itself
            advance[];
            skip_balanced[];
            accept[T_SEMI];
            return 0;
        };
        if[k0 == T_ATNAME && peek_kind[1] == T_LBRACK && (at_tok_text["@test"] == 1 || at_tok_text["@bench"] == 1)] {
            return parse_test_item[];
        };
        if[k0 == T_ATNAME && peek_kind[1] == T_LBRACK] {
            return parse_opaque[];
        };
        if[k0 == T_IDENT && peek_kind[1] == T_STR && peek_kind[2] == T_LBRACE && (at_id[W_TEST] == 1 || at_id[W_BENCH] == 1)] {
            // the old item form: one error, the body skipped
            if[at_id[W_BENCH] == 1] {
                parse_error["`bench \"name\" { }` is now written `@bench[\"name\"] { }`"];
            } else {
                parse_error["`test \"name\" { }` is now written `@test[\"name\"] { }`"];
            };
            advance[];
            advance[];
            skip_balanced[];
            accept[T_SEMI];
            return 0;
        };
        expr flags = parse_modifiers[];
        expr eff   = effect_take[];
        expr k     = cur_kind[];
        mut n: i64 = 0;
        if[flags != 0 && is_contract_word[] == 1] {
            // unsafe contract_off / pure ... before pre[...]: for the function
            set G_attr_flags = G_attr_flags | flags;
            return parse_contract[];
        };
        if[k == KW_FUNC] {
            set n = parse_func[N_FUNC];
        } elif[at_effect_decl[] == 1] {
            // effect NAME = [...]; / effect NAME { ... } (book 17.9.4)
            set n = parse_effect_decl[];
        } elif[k == KW_OP && G_frag == 0 && (peek_kind[1] != T_IDENT || peek_kind[2] == T_LBRACK)] {
            set n = parse_func[N_OPDECL];
        } elif[G_frag == 0 && (k == KW_OP || k == KW_SET || k == KW_IF || k == KW_LIMIT || k == KW_OVER || k == KW_MATCH || (k == T_IDENT && (peek_kind[1] == T_DCOLON || peek_kind[1] == T_DOT || (peek_kind[1] == T_LBRACK && item_word[] == 0))))] {
            // a top-level statement: module initialization in mixed mode (18.2.2)
            set n = parse_stmt[];
        } elif[k == KW_OP && (peek_kind[2] == T_LBRACK) && peek_kind[1] == T_IDENT && looks_like_decl[] == 1] {
            set n = parse_func[N_OPDECL];
        } elif[k == KW_STORE] {
            set n = parse_store[];
        } elif[k == KW_CONST] {
            set n = parse_const[];
        } elif[k == KW_TYPE] {
            set n = parse_typedef[];
        } elif[k == KW_USE] {
            set n = parse_use[];
        } elif[at_id[W_MODE] == 1 && peek_kind[1] == T_LBRACK] {
            expr mt = advance[];
            set n   = node_at[N_MODE, mt];
            expect[T_LBRACK, "'['"];
            expr nm = expect_ident["a mode name"];
            if[nm != 0] {
                node_set_a[n, cstr_at[tok_txt[nm]]];
                node_set_b[n, cstr_at[as_tok[nm].len]];
            };
            expect[T_RBRACK, "']'"];
            accept[T_SEMI];
        } elif[k == KW_ERRSET] {
            set n = parse_errset[];
        } elif[k == KW_FOREIGN] {
            set n = parse_foreign[];
        } elif[(k == KW_EXPR || k == KW_MUT) && G_frag == 0] {
            set n = parse_bind[];
        } elif[at_id[W_TIMELINE] == 1 && peek_kind[1] == T_LBRACE && G_frag == 0] {
            // timeline { entries } (book 18.3)
            expr tlt = advance[];
            set n    = node_at[N_TIMELINE, tlt];
            node_set_a[n, cstr_at[parse_block[]]];
            accept[T_SEMI];
        } elif[at_id[W_DERIVE] == 1 && peek_kind[1] == T_LBRACK && G_frag == 0] {
            // derive[G, ...] (book 22.8): generators for the next store
            expr dt = advance[];
            set n   = node_text[N_ATTR, dt];
            expect[T_LBRACK, "'['"];
            // G or m::G, as a generator is named where it is called
            node_set_d[n, parse_args[T_RBRACK]];
        } elif[(at_id[W_PRED] == 1 || at_id[W_PREDICATE] == 1) && peek_kind[1] == T_IDENT && G_frag == 0] {
            set n = parse_pred[];
        } elif[(at_id[W_CONSTRAINT] == 1 || at_id[W_INTERFACE] == 1) && peek_kind[1] == T_IDENT && G_frag == 0] {
            // a constraint / interface (book 16.2.2, 17.13): a store body of
            // body-less ops, never a type of its own
            // which keyword it was, before parse_store moves past it
            expr is_iface                      = at_id[W_INTERFACE];
            set n                              = parse_store[];
            set deref[bitcast[n, rawptr], i64] = N_CONSTRAINT;
            if[is_iface == 1] {
                node_set_flags[n, node_flags[n] | F_IFACE];
            };
        } elif[at_profile_decl[] == 1] {
            // profile NAME = [...]; (book 17.9.3)
            set n = parse_profile_decl[];
        } elif[at_id[W_DEFAULTS] == 1 && peek_kind[1] == T_LBRACK && G_frag == 0] {
            set n = parse_defaults[];
        } elif[is_opaque_word[str_of[word_p[], word_n[]]] == 1] {
            set n = parse_opaque[];
        } elif[k == T_IDENT && at_id[W_SYNTAX] == 1 && (peek_kind[1] == T_IDENT || peek_kind[1] == KW_EXPR) && peek_kind[2] == T_IDENT] {
            // syntax CAT word pattern => G; (book 22.17)
            set n = parse_syntax_decl[];
        } elif[k == T_IDENT && ext_find[cur_tok[], 3] != 0] {
            // an item extension: its generator's declarations, spliced as a
            // top-level comptime block splices them
            expr ix        = ext_find[cur_tok[], 3];
            expr it0       = cur_tok[];
            expr ist: cstr = cstr_at[node_at[N_EXPRSTMT, it0]];
            node_set_a[cstr_addr[ist], parse_ext_use[ix]];
            expr iblk: cstr = cstr_at[node_at[N_BLOCK, it0]];
            node_set_a[cstr_addr[iblk], ist];
            set n = node_at[N_COMPTIME, it0];
            node_set_a[n, iblk];
            accept[T_SEMI];
        } elif[k == KW_COMPTIME && peek_kind[1] == T_IDENT && peek_kind[2] == T_LBRACK && peek_is_word[1, "on"] == 1] {
            // comptime on[event] G; (book 22.16): a listener
            set n = parse_listener[];
        } elif[k == KW_COMPTIME && G_frag == 0] {
            expr ct = advance[];
            set n   = node_at[N_COMPTIME, ct];
            node_set_a[n, cstr_at[parse_block[]]];
            accept[T_SEMI];
        } elif[G_frag == 1] {
            set n = parse_stmt[];
        } else {
            parse_error["expected a declaration"];
            sync_stmt[];
            return 0;
        };
        effect_attach[eff, n];
        mut expanded: i64 = n;
        limit[expanded != 0] {
            node_set_flags[expanded, node_flags[expanded] | flags];
            if[node_kind[expanded] == N_USE && G_frag == 0] {
                // Header classification belongs to the resolver, but runs
                // here before syntax extensions inspect the import.
                use_classify_header[expanded];
                // Every member of a grouped use is a normal import: its
                // syntax extensions are available after this declaration.
                ext_import[expanded];
            };
            set expanded = node_next[expanded];
        };
        return n;
    };
}

// `op name[...] ... {` at the top level of a fragment: a declaration when
// a '{' follows the parameter group(s) and return clause
export func looks_like_decl[] return[i64] {
    mut i: i64     = gget_G_pos[] +% 2;
    mut depth: i64 = 0;
    limit[i < gget_G_ntoks[]][i +%= 1] {
        expr k = as_tok[tok_at[i]].kind;
        if[k == T_LBRACK || k == T_LPAREN] {
            set depth += 1;
        } elif[k == T_RBRACK || k == T_RPAREN] {
            set depth -= 1;
        } elif[depth == 0] {
            if[k == T_LBRACE] {
                return 1;
            };
            if[k == T_EQ && as_tok[tok_at[i +% 1]].kind == T_ATNAME] {
                return 1;
            };
            if[k != KW_RETURN] {
                return 0;
            };
        };
    };
    return 0;
}

// prefix, then the source line from skip bytes into token t to its end:
// the corrected line a `= try:` row shows
func line_from[t: i64, skip: i64, prefix_text: cstr] return[cstr] {
    @unsafe {
        expr p     = tok_txt[t] +% skip;
        mut n: i64 = 0;
        limit[deref[bitcast[p +% n, rawptr], u8] != 0 && deref[bitcast[p +% n, rawptr], u8] != 10][n +%= 1] {};
        expr b = buf_new[96];
        buf_cstr[b, prefix_text];
        buf_mem[b, p, n];
        return cstr_at[buf_cstr_copy[b]];
    };
}

// a statement written the way another language spells it; reported with
// the Sigma spelling, then skipped
func foreign_stmt[t: i64] return[i64] {
    expr bad = node_at[N_EXPRSTMT, t];
    set_set_place[bad, node_text[N_IDENT, t]];
    sync_stmt[];
    return bad;
}

// `op` before a call: a parse error that says to drop the word
export func op_call_removed[] {
    zork_why["'op' no longer marks a call: a store operation is called like any function."];
    zork_fix["Drop 'op': write p.move[5, 3]; instead of op p.move[5, 3];."];
    zork_ref["10.12"];
    parse_error["'op' before a call was removed"];
}

export func parse_stmt[] return[i64] {
    @unsafe {
        expr t = cur_tok[];
        expr k = as_tok[t].kind;
        /*
         * A C-style loop is one invalid statement, not a series of unrelated
         * expression errors. Diagnose it at the keyword (where the idiom
         * registry can explain the rewrite), then recover over its header and
         * body as a unit.
         */
        if[k == T_IDENT && peek_kind[1] == T_LPAREN && (range_is[tok_txt[t], as_tok[t].len, "for"] == 1 || range_is[tok_txt[t], as_tok[t].len, "while"] == 1 || range_is[tok_txt[t], as_tok[t].len, "foreach"] == 1)] {
            parse_error["a loop statement uses Sigma's bracket syntax"];
            return foreign_stmt[t];
        };
        if[k == T_IDENT && ext_find[t, 2] != 0] {
            // a statement extension (book 22.17): its generator's call
            expr est = node_at[N_EXPRSTMT, t];
            node_set_a[est, parse_ext_use[ext_find[t, 2]]];
            accept[T_SEMI];
            return est;
        };
        if[k == T_LBRACE] {
            expr b = parse_block[];
            accept[T_SEMI];
            return b;
        };
        if[k == T_IDENT && at_resume[] == 1] {
            // resume v; in a handler's arm (book 17.9.5)
            return parse_resume[];
        };
        if[k == KW_UNSAFE && peek_kind[1] == T_LBRACE] {
            // @unsafe { ... }: a lexically scoped unsafe boundary (book 5.15)
            advance[];
            expr ub = parse_block[];
            node_set_flags[ub, node_flags[ub] | F_UNSAFE];
            accept[T_SEMI];
            return ub;
        };
        if[k == KW_EXPR || (k == KW_MUT && (peek_kind[1] == KW_EXPR || peek_kind[1] == T_IDENT))] {
            return parse_bind[];
        };
        if[k == KW_USE] {
            // a block-scoped use (book 18.5.7)
            return parse_use_local[];
        };
        if[k == KW_CONST] {
            return parse_const[];
        };
        if[k == KW_SET] {
            advance[];
            expr n = node_at[N_SET, t];
            set_set_place[n, parse_expr[0]];
            expr ok = cur_kind[];
            if[ok == T_EQ || (ok > T_ASSIGN_OFS && ok < T_ASSIGN_OFS +% 80)] {
                advance[];
                set_set_operator[n, ok];
                set_set_value[n, parse_expr[0]];
            } else {
                // the parser state accepts any assignment operator, so report
                // the whole set rather than only the plain '='
                expect[T_EQ, "'=' or a compound assignment"];
            };
            if[expect[T_SEMI, "';' after the assignment"] == 0] {
                sync_stmt[];
            };
            return n;
        };
        if[k == KW_RETURN] {
            advance[];
            expr n = node_at[N_RETURN, t];
            if[cur_kind[] != T_SEMI && cur_kind[] != T_RBRACE] {
                set_set_place[n, parse_expr[0]];
            };
            if[expect[T_SEMI, "';' after return"] == 0] {
                sync_stmt[];
            };
            return n;
        };
        if[k == KW_BREAK] {
            advance[];
            expect[T_SEMI, "';' after break"];
            return node_at[N_BREAK, t];
        };
        if[k == KW_CONTINUE] {
            advance[];
            expect[T_SEMI, "';' after continue"];
            return node_at[N_CONTINUE, t];
        };
        if[k == KW_GUARD] {
            return parse_guard[];
        };
        if[k == KW_HALT] {
            advance[];
            expect[T_SEMI, "';' after halt"];
            return node_at[N_HALT, t];
        };
        if[k == KW_IF] {
            expr n = parse_if[];
            accept[T_SEMI];
            return n;
        };
        if[k == T_IDENT && at_id[W_EVAL] == 1 && (peek_kind[1] == T_IDENT || peek_kind[1] == T_ATNAME)] {
            // the removed statement keyword: `eval f[x];` is now `f[x];`,
            // `eval num g[x = 2]` is now `@eval[g, x = 2]` (book 10.11)
            if[peek_id[1, W_NUM] == 1] {
                zork_why["'eval num' is no longer Sigma: a formula is evaluated with the @eval intrinsic."];
                zork_fix["Write @eval[g, x = 2] instead of eval num g[x = 2]."];
                zork_ref["21.4"];
                parse_error["'eval num' is now written @eval[g, x = v]"];
                advance[];
            } else {
                zork_why["'eval' is no longer a Sigma keyword: a call is a statement on its own."];
                zork_fix["Drop 'eval': write f[x]; instead of eval f[x];."];
                zork_ref["10.11"];
                parse_error["the 'eval' statement keyword was removed"];
            };
            advance[];
            return parse_stmt[];
        };
        if[k == KW_LIMIT] {
            return parse_limit[];
        };
        if[k == KW_OVER] {
            return parse_over[];
        };
        if[k == KW_OP] {
            if[G_frag == 1 && peek_kind[1] == T_IDENT && peek_kind[2] == T_LBRACK && looks_like_decl[] == 1] {
                return parse_func[N_OPDECL];
            };
            // the removed call-site keyword: `p.move[5, 3];` is now
            // `p.move[5, 3];`; op stays in declarations (book 10.12)
            op_call_removed[];
            advance[];
            return parse_stmt[];
        };
        if[at_id[W_BASE] == 1 && peek_kind[1] == T_LBRACK] {
            // base[n -> 0] { ... };
            advance[];
            expr n = node_at[N_BASE, t];
            advance[];
            set_set_place[n, parse_expr[0]];
            expect[T_ARROW, "'->'"];
            set_set_value[n, parse_expr[0]];
            expect[T_RBRACK, "']'"];
            set_set_operator[n, parse_block[]];
            accept[T_SEMI];
            return n;
        };
        if[k == KW_COMPTIME && peek_kind[1] == T_LBRACE] {
            advance[];
            expr n = node_at[N_COMPTIME, t];
            set_set_place[n, parse_block[]];
            accept[T_SEMI];
            return n;
        };
        if[k == T_IDENT && range_is[tok_txt[t], as_tok[t].len, "onerror"] == 1 && peek_kind[1] == T_LBRACK] {
            // onerror[e] { body } (book 23.7.3): an errdefer that sees the
            // error; node a the body, c the binding
            advance[];
            advance[];
            expr n = node_at[N_DEFER, t];
            node_set_flags[n, F_ERR];
            if[cur_kind[] == T_IDENT] {
                node_set_c[n, node_text[N_IDENT, advance[]]];
            };
            expect[T_RBRACK, "']' after the onerror binding"];
            set_set_place[n, parse_block[]];
            accept[T_SEMI];
            return n;
        };
        if[k == T_IDENT && (range_is[tok_txt[t], as_tok[t].len, "defer"] == 1 || range_is[tok_txt[t], as_tok[t].len, "errdefer"] == 1)] {
            advance[];
            expr n = node_at[N_DEFER, t];
            if[as_tok[t].len == 8] {
                node_set_flags[n, F_ERR];
            };
            set_set_place[n, parse_stmt[]];
            return n;
        };
        // store[p, i, v] (book 2.2.3a) is a call statement, not a store declaration
        if[k == KW_FUNC || (k == KW_STORE && peek_kind[1] != T_LBRACK) || k == KW_USE || k == KW_TYPE || k == KW_ERRSET || k == KW_FOREIGN || k == KW_PUBLIC || k == KW_PRIVATE || k == KW_EXPORT || k == KW_PURE || k == KW_ISOLATED || k == KW_EFFECT || k == T_HASH || ((at_id[W_CONSTRAINT] == 1 || at_id[W_INTERFACE] == 1) && peek_kind[1] == T_IDENT) || (at_id[W_TIMELINE] == 1 && peek_kind[1] == T_LBRACE) || (at_id[W_MODE] == 1 && peek_kind[1] == T_LBRACK && G_frag == 1)] {
            // a nested declaration (fragments, local helpers)
            return parse_item[];
        };
        // let / var / val / auto declarations are handled by the idiom registry:
        // std/zork/idioms.sig turns the foreign spelling into Sigma advice
        // on the parser error path, without a hand-written branch here.
        if[k == T_IDENT && G_frag == 0 && (peek_kind[1] == T_EQ || (peek_kind[1] > T_ASSIGN_OFS && peek_kind[1] < T_ASSIGN_OFS +% 80))] {
            // `x = 1;`: an assignment needs set; a new name needs expr
            zork_reason["assign-without-set"];
            expr tb = buf_new[128];
            buf_cstr[tb, line_from[t, 0, "set "]];
            buf_cstr[tb, "\n"];
            buf_cstr[tb, line_from[t, 0, "mut "]];
            zork_try[buf_cstr_copy[tb]];
            zork_ref["9.5"];
            parse_error["an assignment starts with 'set'"];
            return foreign_stmt[t];
        };
        if[k == T_IDENT && (peek_kind[1] == T_IDENT || peek_kind[1] == T_INT || peek_kind[1] == T_STR)] {
            // two words in a row: `retrun value;` is a misspelled keyword
            expr kw: cstr = cstr_at[keyword_typo[tok_txt[t], as_tok[t].len]];
            if[kw != null] {
                expr b = buf_new[64];
                buf_cstr[b, "expected a statement (did you mean '"];
                buf_cstr[b, kw];
                buf_cstr[b, "'?)"];
                expr kq = buf_new[16];
                buf_cstr[kq, "'"];
                buf_cstr[kq, kw];
                buf_cstr[kq, "'"];
                fix_replace[tok_quote[t], cstr_at[buf_cstr_copy[kq]]];
                parse_error[cstr_at[buf_cstr_copy[b]]];
                expr bad = node_at[N_EXPRSTMT, t];
                set_set_place[bad, node_text[N_IDENT, t]];
                sync_stmt[];
                return bad;
            };
        };
        // expression statement; without ';' before '}' it is the implicit return
        expr n = node_at[N_EXPRSTMT, t];
        set_set_place[n, parse_expr[0]];
        if[accept[T_SEMI] == 0] {
            expr ek = deref[bitcast[set_place[n], rawptr], i64];
            if[cur_kind[] == T_RBRACE || cur_kind[] == T_EOF] {
                node_set_flags[n, F_NOSEMI];
            } elif[ek == N_MATCH || ek == N_IF || ek == N_BLOCK || ek == N_COMPTIME || ek == N_RAWBLOCK || ek == N_BLOCKEXPR] {
                // block-like expressions need no ';'
            } elif[G_frag == 1 && on_new_line[] == 1] {
                // book listings: one expression per line, no ';'
            } else {
                expect[T_SEMI, "';'"];
                sync_stmt[];
            };
        };
        return n;
    };
}

// reparse_decl(decl) -> a fresh AST of the same func/op/store declaration
// (generic instantiation, book 16.2.3: each instance is its own clone)
export func reparse_decl[d: i64] return[i64] {
    @unsafe {
        cur_load[node_toks[d], node_tokn[d], node_toki[d]];
        gset_G_psrc[node_src[d]];
        set G_frag     = 0;
        set G_last_err = 0 -% 1;
        mut n: i64     = 0;
        if[node_kind[d] == N_STORE] {
            set n = parse_store[];
        } else {
            set n = parse_func[deref[bitcast[d, rawptr], i64]];
        };
        node_set_flags[n, node_flags[d]];
        if[node_kind[d] != N_STORE && effect_clause[d] != 0] {
            // written before the keyword, where the copy does not start
            expr c = node_clone[effect_clause[d]];
            node_set_next[c, 0];
            effect_attach[c, n];
        };
        return n;
    };
}

// a token that starts a declaration inside @ast { ... }
export func is_decl_kw[k: i64] return[i64] {
    if[k == KW_FUNC || k == KW_STORE || k == KW_CONST || k == KW_TYPE || k == KW_PURE || k == KW_PUBLIC || k == KW_PRIVATE || k == KW_EXPORT || k == KW_READONLY] {
        return 1;
    };
    return 0;
}

// shared state: reads of G_attr_flags from other modules
export func gget_G_attr_flags[] return[i64] {
    return G_attr_flags;
}

export func gset_G_attr_flags[v: i64] {
    set G_attr_flags = v;
}

// shared state: reads of G_frag from other modules
export func gget_G_frag[] return[i64] {
    return G_frag;
}

export func gset_G_frag[v: i64] {
    set G_frag = v;
}

// shared state: reads of G_last_err from other modules
export func gget_G_last_err[] return[i64] {
    return G_last_err;
}

export func gset_G_last_err[v: i64] {
    set G_last_err = v;
}

/*
 * Q_PARSE_RAW_BODY, asked by the lexer before any parsing (context/ask):
 * the raw body the parser reads after the token of kind spelled (p, n), as
 * unlexed text, or 0. The grammar of @asm / @sigil (expressions and
 * functions) and internc (top level) is the parser's; the lexer asks it
 * instead of keeping its own list.
 */
export func parse_raw_body[kind: i64, p: i64, n: i64] return[i64] {
    if[kind == T_ATNAME && range_is[p, n, "@asm"] == 1] {
        return RAW_ASM;
    };
    if[kind == T_ATNAME && range_is[p, n, "@sigil"] == 1] {
        return RAW_SIGIL;
    };
    if[kind == T_IDENT && range_is[p, n, "internc"] == 1] {
        return RAW_C;
    };
    if[kind == T_ATNAME && range_is[p, n, "@decl"] == 1] {
        return RAW_DECL;
    };
    return 0;
}

/*
 * @test["name", opts] { body } / @bench["name", opts] { body } (std::test):
 * in a test build a private function __sigma_test_N plus a line of the
 * generated main (test::item); otherwise nothing. Options:
 *   skip = "why"          reported as SKIP, not run
 *   should_fail           passes only when a check in the body fails
 *   timeout = MS          run in its own process, killed after MS ms
 *   targets = [a, b]      built only for these targets (others: SKIP)
 */
mut G_testmode: i64 = 0;
mut G_ntests: i64   = 0;
mut G_testglue: i64 = 0; // the generated main's case lines

export func parse_set_testmode[on: i64] {
    set G_testmode = on;
}

// the case lines collected so far (a buf), or 0 when there are no tests
export func parse_test_glue[] return[i64] {
    return G_testglue;
}

// a fresh case list, for the next module of a test batch
export func parse_reset_test_glue[] {
    set G_testglue = 0;
}

// the current token's text is exactly s
export func at_tok_text[s_text: cstr] return[i64] {
    expr t = cur_tok[];
    return range_is[tok_txt[t], as_tok[t].len, s_text];
}

// the text of token t, appended to b
export func buf_tok[b: i64, t: i64] {
    buf_mem[b, tok_txt[t], as_tok[t].len];
}

// skip to the next ',' or ']' of an option list (after a bad option)
export func skip_test_opt[] {
    limit[cur_kind[] != T_COMMA && inside[T_RBRACK] == 1 && cur_kind[] != T_LBRACE] {
        if[cur_kind[] == T_LBRACK || cur_kind[] == T_LPAREN] {
            skip_balanced[];
        } else {
            advance[];
        };
    };
}

export func parse_test_item[] return[i64] {
    expr isbench = at_tok_text["@bench"];
    expr kt      = advance[];
    advance[]; // [
    if[cur_kind[] != T_STR] {
        parse_error["expected the name as a string: @test[\"name\"] { }"];
        skip_test_opt[];
        sync_stmt[];
        return 0;
    };
    expr st         = advance[];
    mut skipt: i64  = 0;           // skip = "why": the string token
    mut sfail: i64  = 0;
    mut tmot: i64   = 0;           // timeout = MS: the int token
    mut tgt_ok: i64 = 1;
    expr tgts       = buf_new[32]; // the targets' names, for the skip reason
    limit[accept[T_COMMA] == 1] {
        if[cur_kind[] == T_RBRACK] {
            break; // a trailing comma
        };
        if[at_id[W_SKIP] == 1] {
            advance[];
            expect[T_EQ, "'='"];
            if[cur_kind[] == T_STR] {
                set skipt = advance[];
            } else {
                parse_error["skip takes the reason as a string: skip = \"why\""];
                skip_test_opt[];
            };
        } elif[at_id[W_SHOULD_FAIL] == 1] {
            advance[];
            set sfail = 1;
            if[accept[T_EQ] == 1] {
                if[at_tok_text["false"] == 1] {
                    set sfail = 0;
                } elif[at_tok_text["true"] != 1] {
                    parse_error["should_fail takes true or false"];
                };
                advance[];
            };
        } elif[at_id[W_TIMEOUT] == 1] {
            advance[];
            expect[T_EQ, "'='"];
            if[cur_kind[] == T_INT] {
                set tmot = advance[];
            } else {
                parse_error["timeout takes milliseconds as an integer: timeout = 500"];
                skip_test_opt[];
            };
        } elif[at_id[W_TARGETS] == 1] {
            advance[];
            expect[T_EQ, "'='"];
            set tgt_ok = 0;
            if[expect[T_LBRACK, "'[' and the target names"] == 1] {
                limit[cur_kind[] == T_IDENT] {
                    expr tt = advance[];
                    if[ctx_arch_matches[tok_txt[tt], as_tok[tt].len] == 1] {
                        set tgt_ok = 1;
                    } elif[range_is[tok_txt[tt], as_tok[tt].len, "host"] == 1] {
                        // host: the machine's own target (heavy cases that
                        // run natively, not under an emulator)
                        expr ht: cstr = host_target[];
                        if[ctx_arch_matches[cstr_addr[ht], cstr_len[ht]] == 1] {
                            set tgt_ok = 1;
                        };
                    };
                    if[buf_len[tgts] > 0] {
                        buf_cstr[tgts, ", "];
                    };
                    buf_tok[tgts, tt];
                    if[accept[T_COMMA] == 0] {
                        break;
                    };
                };
                expect[T_RBRACK, "']' after the target names"];
            };
        } else {
            parse_error["unknown test option: expected skip, should_fail, timeout or targets"];
            skip_test_opt[];
        };
    };
    expect[T_RBRACK, "']' after the test's name and options"];
    if[cur_kind[] != T_LBRACE] {
        parse_error["expected '{' and the body after @test[...] / @bench[...]"];
        sync_stmt[];
        return 0;
    };
    if[G_testmode == 0] {
        // not a test build: the test is not compiled at all
        skip_balanced[];
        accept[T_SEMI];
        return 0;
    };
    if[G_testglue == 0] {
        fe_perm_begin[];
        set G_testglue = buf_new[256];
        fe_perm_end[];
    };
    buf_cstr[G_testglue, "    test::item["];
    buf_tok[G_testglue, st];
    if[tgt_ok == 0] {
        // not built for this target: reported as skipped, the body never compiled
        skip_balanced[];
        accept[T_SEMI];
        buf_cstr[G_testglue, ", test::nop, "];
        buf_int[G_testglue, isbench];
        buf_cstr[G_testglue, ", \"targets: "];
        buf_mem[G_testglue, buf_data[tgts], buf_len[tgts]];
        buf_cstr[G_testglue, "\", 0, 0];\n"];
        return 0;
    };
    expr nb = buf_new[32];
    buf_cstr[nb, "__sigma_test_"];
    buf_int[nb, G_ntests];
    set G_ntests += 1;
    expr n = node_at[N_FUNC, kt];
    node_set_a[n, cstr_at[buf_data[nb]]];
    node_set_b[n, cstr_at[buf_len[nb]]];
    node_set_e[n, parse_block[]];
    accept[T_SEMI];
    buf_cstr[G_testglue, ", "];
    buf_mem[G_testglue, buf_data[nb], buf_len[nb]];
    buf_cstr[G_testglue, ", "];
    buf_int[G_testglue, isbench];
    buf_cstr[G_testglue, ", "];
    if[skipt != 0] {
        buf_tok[G_testglue, skipt];
    } else {
        buf_cstr[G_testglue, "\"\""];
    };
    buf_cstr[G_testglue, ", "];
    buf_int[G_testglue, sfail];
    buf_cstr[G_testglue, ", "];
    if[tmot != 0] {
        buf_tok[G_testglue, tmot];
    } else {
        buf_cstr[G_testglue, "0"];
    };
    buf_cstr[G_testglue, "];\n"];
    return n;
}

// is the token i ahead the word w?
export func peek_is_word[i: i64, w_text: cstr] return[i64] {
    expr t = gget_G_toks[] +% (gget_G_pos[] +% i) *% TOK_SIZE;
    return range_is[tok_txt[t], as_tok[t].len, w_text];
}

mut G_listeners: bool = false; // some module read so far has a `comptime on[...]`

// can any module have an event listener? Most programs have none, and asking
// every module about every module it uses is then wasted
export func listeners_parsed[] return[bool] {
    return G_listeners;
}

/*
 * comptime on[event] G; (book 22.16): run generator G for each event of
 * this module and of the modules that use it. An N_ATTR named "on"
 * (F_COMPTIME): c the event word (an N_IDENT: store, func, done), d the
 * generator (an expression naming it)
 */
export func parse_listener[] return[i64] {
    advance[];
    expr on = advance[];
    expr n  = node_text[N_ATTR, on];
    node_set_flags[n, F_COMPTIME];
    set G_listeners = true;
    advance[];
    if[cur_kind[] == T_RBRACK || cur_kind[] == T_EOF] {
        parse_error["comptime on[...] names an event: store, func or done"];
    } else {
        node_set_c[n, node_text[N_IDENT, advance[]]];
    };
    expect[T_RBRACK, "']'"];
    node_set_d[n, parse_expr[0]];
    accept[T_SEMI];
    return n;
}
