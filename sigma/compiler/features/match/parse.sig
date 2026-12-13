/*
 * features/match/parse — `match` and its patterns (book ch. 11, 12).
 *
 *   match x { pattern [where guard] => body, ... }
 *
 * Patterns: literals, ranges a..b, _, Variant[bindings], bindings, nested.
 */

use[
    PH_PARSE,
    T_ASSIGN_OFS,
    T_COMMA,
    T_DOTDOT,
    T_EQ,
    T_FATARROW,
    T_IDENT,
    T_LBRACE,
    T_LBRACK,
    T_PIPE,
    T_RBRACE,
    T_RBRACK,
    T_SEMI,
    from defs
];
use[
    KW_BREAK,
    KW_CONTINUE,
    KW_GUARD,
    KW_HALT,
    KW_OP,
    KW_RETURN,
    KW_SET,
    N_ARM,
    N_BREAK,
    N_CONTINUE,
    N_HALT,
    N_IDENT,
    N_MATCH,
    N_RANGE,
    N_RETURN,
    N_SET,
    N_TYPEUNION,
    N_WILD,
    W_WHERE,
    from syntax
];
use[fe_alloc, range_is from rt];
use[as_tok, tok_txt from records];
use[op_call_removed from sigma::compiler::core::hooks];
use[
    accept,
    advance,
    at_id,
    cur_kind,
    cur_tok,
    expect,
    fix_add,
    gget_G_pos,
    inside,
    list_append,
    list_first,
    node_at,
    node_text,
    parse_error,
    sync_stmt,
    tok_at,
    from sigma::compiler::infrastructure::parser::cursor
];
use[parse_binary, parse_expr, parse_expr_nobrace from sigma::compiler::features::expressions::parse];
use[parse_block, parse_guard from sigma::compiler::features::controlflow::parse];
use[ctx_enter, ctx_enter_part, ctx_leave from sigma::compiler::infrastructure::context::scope];
use[set_set_operator, set_set_place, set_set_value from sigma::compiler::features::bindings::ast];
use[range_set_hi, range_set_lo from sigma::compiler::features::expressions::ast];
use[
    arm_set_body,
    arm_set_guard,
    arm_set_pattern,
    match_set_arms,
    match_set_scrutinee,
    from sigma::compiler::features::match::ast
];
use[typeunion_set_member from sigma::compiler::features::types::ast];

// match x { pattern [where guard] => body, ... }
// parse_match: the construct is on the parser context stack while it is parsed
export func parse_match[] return[i64] {
    expr pd = ctx_enter[PH_PARSE, "the match"];
    expr r  = parse_match_in[];
    ctx_leave[pd];
    return r;
}

func parse_match_in[] return[i64] {
    expr t = advance[];
    expr n = node_at[N_MATCH, t];
    if[cur_kind[] == T_LBRACK] {
        // match[x] (the seed's spelling) is accepted too
        advance[];
        match_set_scrutinee[n, parse_expr[0]];
        expect[T_RBRACK, "']'"];
    } else {
        match_set_scrutinee[n, parse_expr_nobrace[]];
    };
    if[expect[T_LBRACE, "'{' and the match arms"] == 0] {
        sync_stmt[];
        return n;
    };
    expr head = fe_alloc[8];
    limit[inside[T_RBRACE] == 1] {
        expr before = gget_G_pos[];
        expr at     = cur_tok[];
        expr arm    = node_at[N_ARM, at];
        arm_set_pattern[arm, parse_pattern[]];
        if[at_id[W_WHERE] == 1] {
            advance[];
            arm_set_guard[arm, parse_expr[0]];
        };
        if[expect[T_FATARROW, "'=>'"] == 1] {
            if[cur_kind[] == T_LBRACE] {
                arm_set_body[arm, parse_block[]];
            } else {
                arm_set_body[arm, parse_arm_body[]];
            };
        } else {
            sync_stmt[];
        };
        list_append[head, arm];
        // arms are separated by ',' (or ';'); one may be left out only
        // after an arm ending in '}' and before the closing '}'
        if[accept[T_COMMA] == 0 && accept[T_SEMI] == 0 && inside[T_RBRACE] == 1 && gget_G_pos[] != before] {
            expr pk = as_tok[tok_at[gget_G_pos[] - 1]].kind;
            if[pk != T_RBRACE] {
                fix_add[T_COMMA];
                parse_error["expected ',' between match arms"];
            };
        };
        if[gget_G_pos[] == before] {
            advance[];
        };
    };
    expect[T_RBRACE, "'}' to close the match"];
    match_set_arms[n, list_first[head]];
    return n;
}

// an arm body: an expression, `return value`, `break`, or `halt`
export func parse_arm_body[] return[i64] {
    expr t = cur_tok[];
    if[accept[KW_SET] == 1] {
        expr n = node_at[N_SET, t];
        set_set_place[n, parse_expr[0]];
        expr ok = cur_kind[];
        if[ok == T_EQ || (ok > T_ASSIGN_OFS && ok < T_ASSIGN_OFS +% 80)] {
            advance[];
            set_set_operator[n, ok];
            set_set_value[n, parse_expr[0]];
        } else {
            expect[T_EQ, "'=' or a compound assignment"];
        };
        return n;
    };
    if[cur_kind[] == KW_OP] {
        op_call_removed[];
        advance[];
    };
    if[accept[KW_RETURN] == 1] {
        expr n = node_at[N_RETURN, t];
        if[cur_kind[] != T_COMMA && cur_kind[] != T_RBRACE && cur_kind[] != T_RBRACK] {
            set_set_place[n, parse_expr[0]];
        };
        return n;
    };
    if[accept[KW_BREAK] == 1] {
        return node_at[N_BREAK, t];
    };
    if[accept[KW_CONTINUE] == 1] {
        return node_at[N_CONTINUE, t];
    };
    if[cur_kind[] == KW_GUARD] {
        return parse_guard[];
    };
    if[accept[KW_HALT] == 1] {
        return node_at[N_HALT, t];
    };
    return parse_expr[0];
}

// patterns: literals, ranges a..b, _, Variant[bindings], bindings,
// tuples (a, b), arrays [a, ..rest], type names
// parse_pattern: the construct is on the parser context stack while it is parsed
export func parse_pattern[] return[i64] {
    expr pd = ctx_enter_part[PH_PARSE, "a pattern"];
    expr r  = parse_pattern_in[];
    ctx_leave[pd];
    return r;
}

func parse_pattern_in[] return[i64] {
    expr t = cur_tok[];
    if[as_tok[t].kind == T_IDENT && range_is[tok_txt[t], as_tok[t].len, "_"] == 1] {
        advance[];
        return node_at[N_WILD, t];
    };
    if[cur_kind[] == T_DOTDOT] {
        // ..rest in an array pattern
        advance[];
        expr r = node_at[N_RANGE, t];
        if[cur_kind[] == T_IDENT] {
            range_set_hi[r, node_text[N_IDENT, advance[]]];
        };
        return r;
    };
    // above `|` (precedence 3): `A | B` is alternatives, not bitwise or
    expr p = parse_binary[4, T_DOTDOT];
    if[accept[T_DOTDOT] == 1] {
        expr r = node_at[N_RANGE, t];
        range_set_lo[r, p];
        if[cur_kind[] != T_FATARROW && cur_kind[] != T_COMMA && cur_kind[] != T_RBRACK] {
            range_set_hi[r, parse_binary[4, T_DOTDOT]];
        };
        return r;
    };
    if[cur_kind[] == T_PIPE] {
        // alternatives: A | B => ...
        expr u    = node_at[N_TYPEUNION, t];
        expr head = fe_alloc[8];
        list_append[head, p];
        limit[accept[T_PIPE] == 1] {
            list_append[head, parse_binary[4, T_DOTDOT]];
        };
        typeunion_set_member[u, list_first[head]];
        return u;
    };
    return p;
}
