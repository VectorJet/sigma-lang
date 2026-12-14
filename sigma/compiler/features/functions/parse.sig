/*
 * features/functions/parse — function declarations (book ch. 7).
 *
 *   [pure|isolated|...] func name[a: T, ...] return[R] { ... }
 *
 * Produces N_FUNC nodes with their parameter lists; modifiers are parsed by the
 * shared parser.
 */

use[tok_pos from sigma::compiler::infrastructure::lexer::scanner];
use[
    F_MUT,
    F_NOSEMI,
    F_RAW,
    PH_PARSE,
    T_ARROW,
    T_COLON,
    T_DOT,
    T_DOTDOT,
    T_EOF,
    T_EQ,
    T_IDENT,
    T_LBRACE,
    T_LBRACK,
    T_LPAREN,
    T_PLUS,
    T_RBRACE,
    T_RBRACK,
    T_RPAREN,
    T_SEMI,
    from defs
];
use[
    KW_INOUT,
    KW_MUT,
    KW_NOESCAPE,
    KW_RETURN,
    N_ATTR,
    N_BLOCK,
    N_EXPRSTMT,
    N_FUNC,
    N_PARAM,
    W_FROM,
    from syntax
];
use[cstr_at, fe_alloc from rt];
use[
    node_a,
    node_c,
    node_con_at,
    node_set_a,
    node_set_b,
    node_set_c,
    node_set_d,
    node_set_e,
    node_set_f,
    node_set_flags,
    node_set_pos,
    node_set_toki,
    node_set_tokn,
    node_set_toks,
    from node
];
use[as_tok, tok_txt from records];
use[
    accept,
    advance,
    at_id,
    cur_kind,
    cur_tok,
    expect,
    expect_ident,
    fix_remove,
    fix_replace,
    gget_G_ntoks,
    gget_G_pos,
    gget_G_toks,
    ident_list,
    inside,
    list_append,
    list_first,
    list_sep,
    node_at,
    parse_error,
    peek_kind,
    skip_balanced,
    sync_stmt,
    sync_to_bracket,
    from sigma::compiler::infrastructure::parser::cursor
];
use[at_hook_name, parse_hook_clause from sigma::compiler::features::timeline::parse];
use[is_contract_word, parse_contract from sigma::compiler::features::contracts::parse];
use[implicit_generics from sigma::compiler::features::generics::parse];
use[parse_type from sigma::compiler::features::types::parse];
use[parse_expr from sigma::compiler::features::expressions::parse];
use[parse_block from sigma::compiler::features::controlflow::parse];
use[
    ctx_depth,
    ctx_enter,
    ctx_enter_part,
    ctx_leave,
    ctx_rename_token,
    from sigma::compiler::infrastructure::context::scope
];
use[block_set_statements from sigma::compiler::features::controlflow::ast];
use[exprstmt_set_expr from sigma::compiler::features::expressions::ast];
use[param_set_mode, param_set_name, param_set_name_len, param_set_type from sigma::compiler::features::functions::ast];

// func name[generics]?[params] return[R]? { body }   (also op)
// parse_func: the construct is on the parser context stack while it is parsed
export func parse_func[kind: i64] return[i64] {
    expr pd = ctx_enter[PH_PARSE, "a function"];
    expr r  = parse_func_in[kind];
    ctx_leave[pd];
    return r;
}

func parse_func_in[kind: i64] return[i64] {
    expr k0 = gget_G_pos[];
    expr kt = advance[];
    expr n  = node_at[kind, kt];
    node_set_toks[n, gget_G_toks[]];
    node_set_toki[n, k0];
    node_set_tokn[n, gget_G_ntoks[]];
    expr nm = expect_ident["a function name"];
    if[nm == 0] {
        sync_stmt[];
        return n;
    };
    if[kind == N_FUNC] {
        ctx_rename_token[ctx_depth[] - 1, "the function", nm];
    } else {
        ctx_rename_token[ctx_depth[] - 1, "the operation", nm];
    };
    node_set_a[n, cstr_at[tok_txt[nm]]];
    node_set_b[n, cstr_at[as_tok[nm].len]];
    node_set_pos[n, tok_pos[nm]];
    // a store op may be named with its store (point.move[...])
    limit[cur_kind[] == T_DOT && peek_kind[1] == T_IDENT] {
        advance[];
        expr more = advance[];
        node_set_b[
            n,
            cstr_at[tok_txt[more] +% as_tok[more].len -% node_a[n]],
        ];
    };
    if[cur_kind[] != T_LBRACK] {
        expect[T_LBRACK, "'[' and the parameter list"];
        sync_stmt[];
        return n;
    };
    node_set_c[n, parse_params[]];
    if[cur_kind[] == T_LBRACK] {
        // two groups: the first was the generic list
        node_set_f[n, node_c[n]];
        node_set_c[n, parse_params[]];
    };
    if[kind == N_FUNC] {
        implicit_generics[n];
    };
    if[accept[KW_RETURN] == 1 && expect[T_LBRACK, "'[' after return"] == 1] {
        if[cur_kind[] == T_IDENT && peek_kind[1] == T_COLON] {
            // a named result: return[out: float] (book 17.3)
            advance[];
            advance[];
        };
        node_set_d[n, parse_type[1]];
        if[at_id[W_FROM] == 1] {
            // return[T from a, b]: the parameters the result may
            // borrow from (book 5.9.1); an N_ATTR "from" in the
            // clause list, c = the names (N_IDENT list)
            expr ft = advance[];
            expr fa = node_at[N_ATTR, ft];
            node_set_a[fa, "from"];
            node_set_b[fa, cstr_at[4]];
            expr names = ident_list[];
            if[names == 0] {
                parse_error["expected a parameter name after 'from'"];
            };
            node_set_c[fa, names];
            list_append[node_con_at[n], fa];
        };
        expect[T_RBRACK, "']'"];
    };
    // `-> before[f]` / `-> after[f]` execution hooks (book 18.3): kept in
    // the clause list as an N_ATTR naming the hook, c = the target
    if[cur_kind[] == T_ARROW && peek_kind[1] == T_IDENT && peek_kind[2] == T_LBRACK] {
        advance[];
        list_append[node_con_at[n], parse_hook_clause[]];
    };
    limit[at_hook_name[] == 1] {
        // the @ spelling: func setup[] @before[main] { ... }
        list_append[node_con_at[n], parse_hook_clause[]];
    };
    if[cur_kind[] == T_ARROW] {
        // anything else after '->' is not Sigma (a result is return[T]):
        // diagnose it, then skip to the body
        advance[];
        fix_replace["the '->' clause", "return[T] after the parameters"];
        parse_error["expected 'before[...]' or 'after[...]' after '->' (a result type is written return[T])"];
        limit[cur_kind[] != T_LBRACE && inside[T_SEMI] == 1] {
            if[cur_kind[] == T_LBRACK || cur_kind[] == T_LPAREN] {
                skip_balanced[];
            } else {
                advance[];
            };
        };
    };
    // contracts: pre[...] / post[...] before the body (book ch. 17)
    limit[is_contract_word[] == 1] {
        list_append[node_con_at[n], parse_contract[]];
    };
    if[cur_kind[] == T_SEMI] {
        // body-less signature (foreign / interface member)
        advance[];
        return n;
    };
    if[cur_kind[] == T_EQ] {
        // op name[...] = @asm { ... }; (book 15.8) or = expression;
        expr eqt = advance[];
        expr blk = node_at[N_BLOCK, eqt];
        expr st  = node_at[N_EXPRSTMT, eqt];
        exprstmt_set_expr[st, parse_expr[0]];
        node_set_flags[st, F_NOSEMI];
        block_set_statements[blk, st];
        node_set_e[n, blk];
        accept[T_SEMI];
        return n;
    };
    if[G_skip_bodies == 1] {
        node_set_e[n, skip_body[]];
    } else {
        node_set_e[n, parse_block[]];
    };
    accept[T_SEMI];
    return n;
}

/* A build's planning process (sigc's program mode) reads the imported
 * modules only for their declarations: which modules they use, what they
 * declare. Their function bodies are parsed by the unit that compiles them,
 * so here a body is matched brace for brace and left empty. */
mut G_skip_bodies: i64 = 0;

export func parse_set_skip_bodies[on: i64] {
    set G_skip_bodies = on;
}

func skip_body[] return[i64] {
    expr n = node_at[N_BLOCK, cur_tok[]];
    if[expect[T_LBRACE, "'{'"] == 0] {
        return n;
    };
    mut depth: i64 = 1;
    limit[depth > 0 && cur_kind[] != T_EOF] {
        expr k = cur_kind[];
        if[k == T_LBRACE] {
            set depth += 1;
        } elif[k == T_RBRACE] {
            set depth -= 1;
        };
        advance[];
    };
    return n;
}

// [name: mode? type, ...] or a generic list [T, U: num]
// parse_params: the construct is on the parser context stack while it is parsed
export func parse_params[] return[i64] {
    expr pd = ctx_enter_part[PH_PARSE, "the parameter list"];
    expr r  = parse_params_in[];
    ctx_leave[pd];
    return r;
}

func parse_params_in[] return[i64] {
    expr head = fe_alloc[8];
    expect[T_LBRACK, "'['"];
    mut after_dots: i64 = 0;
    limit[inside[T_RBRACK] == 1] {
        expr t = cur_tok[];
        if[after_dots == 1] {
            // C's `...` ends the parameter list (book 26.4)
            fix_remove["the parameters after '...'"];
            parse_error["the variadic marker '...' must be the last parameter"];
            set after_dots = 2;
        };
        expr p = node_at[N_PARAM, t];
        if[cur_kind[] == T_DOTDOT || (cur_kind[] == T_DOT)] {
            // variadic marker: exactly `...` ('..' '.' or '.' '..' as lexed)
            mut dots: i64 = 0;
            limit[cur_kind[] == T_DOT || cur_kind[] == T_DOTDOT] {
                if[cur_kind[] == T_DOT] {
                    set dots += 1;
                } else {
                    set dots += 2;
                };
                if[dots > 3] {
                    break;
                };
                advance[];
            };
            if[dots != 3] {
                fix_replace["these dots", "'...'"];
                parse_error["expected '...' (exactly three dots) for a variadic parameter"];
                limit[cur_kind[] == T_DOT || cur_kind[] == T_DOTDOT] {
                    advance[];
                };
            };
            node_set_flags[p, F_RAW];
            if[after_dots == 0] {
                set after_dots = 1;
            };
        } else {
            if[accept[KW_MUT] == 1] {
                node_set_flags[p, F_MUT];
            };
            expr nm = expect_ident["a parameter name"];
            if[nm == 0] {
                sync_to_bracket[];
                return list_first[head];
            };
            param_set_name[p, tok_txt[nm]];
            param_set_name_len[p, as_tok[nm].len];
            if[accept[T_COLON] == 1] {
                expr mk = cur_kind[];
                if[mk == KW_NOESCAPE || mk == KW_INOUT] {
                    param_set_mode[p, mk];
                    advance[];
                };
                param_set_type[p, parse_type[1]];
                limit[accept[T_PLUS] == 1] {
                    // generic bounds: T: Comparable + Movable (all checked)
                    list_append[node_con_at[p], parse_type[0]];
                };
            };
        };
        list_append[head, p];
        if[list_sep[T_RBRACK] == 0] {
            break;
        };
    };
    if[cur_kind[] == T_RBRACK || cur_kind[] == T_LBRACE || cur_kind[] == KW_RETURN || cur_kind[] == T_EOF] {
        expect[T_RBRACK, "']' to close the parameter list"];
        return list_first[head];
    };
    // a stray token inside the list (`argv: T as U]`): one error, then skip to
    // the list's own ']' so the rest of the header still parses
    parse_error["expected ',' or ']' after the parameter"];
    skip_param_rest[];
    return list_first[head];
}

// skip to just after the ']' closing the parameter list; stop before a '{'
// or ';' outside nested brackets (the list was never closed)
func skip_param_rest[] {
    mut depth = 0;
    limit {
        expr k = cur_kind[];
        if[k == T_EOF || (depth == 0 && (k == T_LBRACE || k == T_SEMI))] {
            return;
        };
        if[k == T_LBRACK || k == T_LPAREN] {
            set depth = depth + 1;
        } elif[k == T_RBRACK && depth == 0] {
            advance[];
            return;
        } elif[k == T_RBRACK || k == T_RPAREN] {
            set depth = depth - 1;
        };
        advance[];
    };
}
