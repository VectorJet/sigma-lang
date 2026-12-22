/*
 * features/types/parse — type expressions (book ch. 3-5).
 *
 * Named types, ptr/slice/array/union types, function types, and the keywords
 * that start a type.
 */

use[
    F_PATH,
    F_RAW,
    KW_BASE,
    KW_LAST,
    PH_PARSE,
    T_ATNAME,
    T_BANG,
    T_COMMA,
    T_DCOLON,
    T_DOT,
    T_IDENT,
    T_INT,
    T_LBRACK,
    T_LPAREN,
    T_MINUS,
    T_PIPE,
    T_QUESTION,
    T_RBRACK,
    T_RPAREN,
    T_STAR,
    from defs
];
use[
    KW_CLOSURE,
    KW_EFFECT,
    KW_EXPR,
    KW_FUNC,
    KW_INOUT,
    KW_INT,
    KW_ISOLATED,
    KW_MUT,
    KW_NOESCAPE,
    KW_NULL,
    KW_OP,
    KW_OWN,
    KW_RAW,
    KW_RETURN,
    KW_STORE,
    KW_TYPE,
    KW_VOID,
    N_APPLY,
    N_ATNAME,
    N_BINARY,
    N_IDENT,
    N_MEMBER,
    N_TRY,
    N_TUPLE,
    N_TYPEFUNC,
    N_TYPEUNION,
    N_UNARY,
    N_WILD,
    from syntax
];
use[cstr_at, fe_alloc, range_is from rt];
use[node_con_at, node_kind, node_set_a, node_set_b, node_set_c, node_set_flags, node_set_next from node];
use[parse_effect_clause from sigma::compiler::features::effects::parse];
use[as_tok, tok_txt from records];
use[
    accept,
    advance,
    cur_kind,
    cur_tok,
    expect,
    inside,
    list_append,
    list_first,
    list_sep,
    node_at,
    node_text,
    parse_error,
    peek_kind,
    from sigma::compiler::infrastructure::parser::cursor
];
use[is_builtin_refinement from sigma::compiler::features::contracts::parse];
use[parse_args, parse_expr from sigma::compiler::features::expressions::parse];
use[ctx_enter, ctx_leave from sigma::compiler::infrastructure::context::scope];
use[try_set_operand from sigma::compiler::features::errors::ast];
use[
    apply_set_args,
    apply_set_callee,
    binary_set_lhs,
    binary_set_operator,
    binary_set_rhs,
    ident_set_name,
    ident_set_name_len,
    member_set_name,
    member_set_name_len,
    member_set_object,
    unary_set_operand,
    unary_set_operator,
    from sigma::compiler::features::expressions::ast
];
use[typefunc_set_ret, typeunion_set_member from sigma::compiler::features::types::ast];
use[zork_ref from sigma::zork::context];

export func is_type_keyword[k: i64] return[i64] {
    if[k >= KW_INT && k <= KW_RAW] {
        return 1;
    };
    if[k == KW_STORE || k == KW_OP] {
        return 1;
    };
    return 0;
}

// func[P...] return[R] as a type
// parse_func_type: the construct is on the parser context stack while it is parsed
export func parse_func_type[] return[i64] {
    expr pd = ctx_enter[PH_PARSE, "the function type"];
    expr r  = parse_func_type_in[];
    ctx_leave[pd];
    return r;
}

func parse_func_type_in[] return[i64] {
    expr t = advance[];
    expr n = node_at[N_TYPEFUNC, t];
    // func[P, ...] return[R]: both parts are required (book 6)
    if[cur_kind[] != T_LBRACK] {
        parse_error["expected '[' and the parameter types of the function type"];
        return n;
    };
    advance[];
    expr head = fe_alloc[8];
    limit[inside[T_RBRACK] == 1] {
        list_append[head, parse_type[0]];
        if[list_sep[T_RBRACK] == 0] {
            break;
        };
    };
    expect[T_RBRACK, "']'"];
    node_set_a[n, cstr_at[list_first[head]]];
    if[cur_kind[] != KW_RETURN || peek_kind[1] != T_LBRACK] {
        parse_error["expected 'return[...]' after the function type's parameters"];
        return n;
    };
    advance[];
    advance[];
    typefunc_set_ret[n, parse_type[1]];
    expect[T_RBRACK, "']'"];
    return n;
}

// parse_type(unions): a type; with unions = 1, `A | B` forms a union
export func parse_type[unions: i64] return[i64] {
    expr t0 = cur_tok[];
    if[cur_kind[] == T_ATNAME && peek_kind[1] == T_LBRACK && (range_is[tok_txt[t0], as_tok[t0].len, "@make_store"] == 1 || range_is[tok_txt[t0], as_tok[t0].len, "@make_enum"] == 1)] {
        // type X = @make_store[...] / @make_enum[...] (book 22.5.1)
        expr ap = node_at[N_APPLY, t0];
        node_set_a[ap, cstr_at[node_text[N_ATNAME, advance[]]]];
        advance[];
        node_set_b[ap, cstr_at[parse_args[T_RBRACK]]];
        return ap;
    };
    mut ty: i64 = parse_type_atom[];
    if[cur_kind[] == T_BANG] {
        expr t = advance[];
        expr b = node_at[N_BINARY, t];
        binary_set_operator[b, T_BANG];
        binary_set_lhs[b, ty];
        binary_set_rhs[b, parse_type_atom[]];
        set ty = b;
    };
    if[unions == 1 && cur_kind[] == T_PIPE] {
        expr u    = node_at[N_TYPEUNION, t0];
        expr head = fe_alloc[8];
        list_append[head, ty];
        limit[accept[T_PIPE] == 1] {
            mut m: i64 = parse_type_atom[];
            if[cur_kind[] == T_BANG] {
                expr t = advance[];
                expr b = node_at[N_BINARY, t];
                binary_set_operator[b, T_BANG];
                binary_set_lhs[b, m];
                binary_set_rhs[b, parse_type_atom[]];
                set m = b;
            };
            list_append[head, m];
        };
        typeunion_set_member[u, list_first[head]];
        return u;
    };
    if[cur_kind[] == T_QUESTION] {
        // T? : optional sugar
        expr t = advance[];
        expr q = node_at[N_TRY, t];
        try_set_operand[q, ty];
        node_set_flags[q, F_RAW];
        set ty = q;
    };
    return ty;
}

export func parse_type_atom[] return[i64] {
    expr t = cur_tok[];
    expr k = as_tok[t].kind;
    if[k == T_IDENT && is_builtin_refinement[tok_txt[t], as_tok[t].len] == 1 && (peek_kind[1] == T_IDENT || (peek_kind[1] >= KW_INT && peek_kind[1] <= KW_RAW))] {
        // prime i32 = prime[i32]: the adjective form (book 2.3.3)
        advance[];
        expr ra = node_at[N_APPLY, t];
        apply_set_callee[ra, node_text[N_IDENT, t]];
        apply_set_args[ra, parse_type_atom[]];
        return ra;
    };
    if[k == T_QUESTION] {
        // ?T = T | null (book 1.8, 12.1)
        advance[];
        expr qu     = node_at[N_TYPEUNION, t];
        expr qinner = parse_type_atom[];
        expr qnull  = node_at[N_IDENT, t];
        ident_set_name[qnull, "null"];
        ident_set_name_len[qnull, 4];
        node_set_next[qinner, qnull];
        typeunion_set_member[qu, qinner];
        return qu;
    };
    if[k == T_STAR] {
        advance[];
        expr n = node_at[N_UNARY, t];
        unary_set_operator[n, T_STAR];
        unary_set_operand[n, parse_type_atom[]];
        return n;
    };
    if[k == KW_OWN || k == KW_MUT || k == KW_NOESCAPE || k == KW_INOUT || k == KW_ISOLATED] {
        advance[];
        expr n = node_at[N_UNARY, t];
        unary_set_operator[n, k];
        unary_set_operand[n, parse_type_atom[]];
        return n;
    };
    if[k == KW_EFFECT && peek_kind[1] == T_LBRACK] {
        // whoever makes a function value has its effects: a call through one
        // adds none, so its type has nothing to say about them
        zork_ref["17.9.4"];
        parse_error["a function type has no effect[...]: it goes on the function itself"];
        parse_effect_clause[];
        return parse_type_atom[];
    };
    if[k == KW_FUNC] {
        return parse_func_type[];
    };
    if[k == KW_CLOSURE && peek_kind[1] == T_LBRACK] {
        // closure[P...] return[R] as a type (book 13.16.1)
        expr ct = parse_func_type[];
        node_set_flags[ct, F_RAW];
        return ct;
    };
    if[k == T_LPAREN] {
        advance[];
        expr n         = node_at[N_TUPLE, t];
        expr head      = fe_alloc[8];
        mut count: i64 = 0;
        mut comma: i64 = 0;
        limit[inside[T_RPAREN] == 1] {
            list_append[head, parse_type[1]];
            set count += 1;
            if[cur_kind[] == T_COMMA] {
                set comma = 1;
            };
            if[list_sep[T_RPAREN] == 0] {
                break;
            };
        };
        expect[T_RPAREN, "')'"];
        if[count == 1 && comma == 0] {
            // (T) groups, as (x) does in an expression; (T,) is the
            // tuple of one. So a name hole (name) works where a type goes
            return list_first[head];
        };
        unary_set_operator[n, list_first[head]];
        return n;
    };
    if[k == T_IDENT || (k >= KW_BASE && k <= KW_LAST && is_type_keyword[k] == 1) || k == KW_NULL || k == KW_VOID || k == KW_EXPR || k == KW_TYPE] {
        advance[];
        mut n: i64 = node_text[N_IDENT, t];
        if[k != T_IDENT] {
            node_set_c[n, k];
        };
        // qualified names: io::File, geo::shape.Kind, IOError.Timeout
        limit[(cur_kind[] == T_DOT || cur_kind[] == T_DCOLON) && peek_kind[1] == T_IDENT] {
            expr sep = advance[];
            expr m   = advance[];
            expr mm  = node_at[N_MEMBER, m];
            if[as_tok[sep].kind == T_DCOLON] {
                node_set_flags[mm, F_PATH];
            };
            member_set_object[mm, n];
            member_set_name[mm, tok_txt[m]];
            member_set_name_len[mm, as_tok[m].len];
            set n = mm;
        };
        // type arguments, possibly several groups: ptr[int][1]
        limit[cur_kind[] == T_LBRACK] {
            expr lb = advance[];
            expr a  = node_at[N_APPLY, lb];
            apply_set_callee[a, n];
            apply_set_args[a, parse_args[T_RBRACK]];
            set n = a;
        };
        return n;
    };
    if[k == T_INT || k == T_MINUS] {
        // a dimension in a type argument
        return parse_expr[0];
    };
    parse_error["expected a type"];
    return node_at[N_WILD, t];
}
