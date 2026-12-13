// features/enums/parse — enum and error-set syntax, including variant payloads and
// explicit discriminants. Shared store parsing dispatches variant syntax here.
// errset Name { A; B; }
use[PH_PARSE, T_COLON, T_COMMA, T_EQ, T_IDENT, T_LBRACE, T_LBRACK, T_RBRACE, T_RBRACK, T_SEMI from defs];
use[N_ERRSET, N_PARAM, N_VARIANT from syntax];
use[fe_alloc from rt];
use[node_set_c, node_set_d from node];
use[as_tok, tok_txt from records];
use[zork_ref from sigma::zork::context];
use[
    accept,
    advance,
    cur_kind,
    expect,
    expect_ident,
    expect_type_name,
    fix_add,
    inside,
    list_append,
    list_first,
    node_at,
    node_text,
    parse_error,
    peek_kind,
    skip_balanced,
    sync_stmt,
    from sigma::compiler::infrastructure::parser::cursor
];
use[parse_type from sigma::compiler::features::types::parse];
use[parse_expr from sigma::compiler::features::expressions::parse];
use[ctx_enter, ctx_enter_part, ctx_leave from sigma::compiler::infrastructure::context::scope];
use[errset_set_name, errset_set_name_len, errset_set_variants from sigma::compiler::features::declarations::ast];
use[param_set_type from sigma::compiler::features::functions::ast];

// parse_errset: the construct is on the parser context stack while it is parsed
export func parse_errset[] return[i64] {
    expr pd = ctx_enter[PH_PARSE, "the error set"];
    expr r  = parse_errset_in[];
    ctx_leave[pd];
    return r;
}

func parse_errset_in[] return[i64] {
    expr kt = advance[];
    expr n  = node_at[N_ERRSET, kt];
    expr nm = expect_type_name["an error set name"];
    if[nm != 0] {
        errset_set_name[n, tok_txt[nm]];
        errset_set_name_len[n, as_tok[nm].len];
    };
    if[accept[T_EQ] == 1] {
        // errset All = A + B + { C, D }; (book 23.2)
        limit[inside[T_SEMI] == 1] {
            if[cur_kind[] == T_LBRACE] {
                skip_balanced[];
            } else {
                advance[];
            };
        };
        accept[T_SEMI];
        return n;
    };
    if[expect[T_LBRACE, "'{'"] == 0] {
        sync_stmt[];
        return n;
    };
    expr head = fe_alloc[8];
    limit[inside[T_RBRACE] == 1] {
        expr vn = expect_ident["an error name"];
        if[vn == 0] {
            sync_stmt[];
        } else {
            list_append[head, node_text[N_VARIANT, vn]];
            if[cur_kind[] == T_LBRACK] {
                // Name[payload]: errset variants are tags (book 23.4.1)
                zork_ref["23.4.1"];
                parse_error["errset variants carry no payload; for an error with context use a store[enum] as the error type, expected ';'"];
                skip_balanced[];
            };
            if[accept[T_SEMI] == 0 && accept[T_COMMA] == 0 && inside[T_RBRACE] == 1] {
                fix_add[T_SEMI];
                parse_error["expected ';' after the error variant"];
            };
        };
    };
    expect[T_RBRACE, "'}'"];
    accept[T_SEMI];
    errset_set_variants[n, list_first[head]];
    return n;
}

// A store variant: Name; Name[T, ...]; or Name = discriminant.
// parse_enum_variant: the construct is on the parser context stack while it is parsed
export func parse_enum_variant[] return[i64] {
    expr pd = ctx_enter_part[PH_PARSE, "a variant"];
    expr r  = parse_enum_variant_in[];
    ctx_leave[pd];
    return r;
}

func parse_enum_variant_in[] return[i64] {
    expr nm = advance[];
    expr n  = node_text[N_VARIANT, nm];
    if[accept[T_LBRACK] == 1] {
        expr head = fe_alloc[8];
        limit[inside[T_RBRACK] == 1] {
            if[cur_kind[] == T_IDENT && peek_kind[1] == T_COLON] {
                // a named payload field: Name[at: str, n: i64]
                expr fnm = advance[];
                advance[];
                expr fp = node_text[N_PARAM, fnm];
                param_set_type[fp, parse_type[1]];
                list_append[head, fp];
            } else {
                list_append[head, parse_type[1]];
            };
            if[accept[T_COMMA] == 0] {
                break;
            };
        };
        expect[T_RBRACK, "']'"];
        node_set_c[n, list_first[head]];
    };
    if[accept[T_EQ] == 1] {
        node_set_d[n, parse_expr[0]];
    };
    // variants are separated by ';' (or ','); the last may omit it
    if[accept[T_SEMI] == 0 && accept[T_COMMA] == 0 && inside[T_RBRACE] == 1] {
        fix_add[T_SEMI];
        parse_error["expected ';' after the variant"];
    };
    return n;
}
