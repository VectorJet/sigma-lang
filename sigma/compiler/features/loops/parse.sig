// features/loops/parse — `limit` and `over` (book 10.x).
//
//   limit[init][cond][step] { body }      over[i = a to b step k reverse] { body }

use[F_MUT, F_REVERSE, F_UNTIL, PH_PARSE, T_ASSIGN_OFS, T_COLON, T_EQ, T_LBRACK, T_RBRACK, T_SEMI from defs];
use[KW_EXPR, KW_MUT, N_ASSIGN, N_BIND, N_LIMIT, N_OVER, W_REVERSE, W_STEP, W_TO, W_UNTIL from syntax];
use[node_flags, node_kind, node_set_flags from node];
use[as_tok, tok_txt from records];
use[zork_fix, zork_ref, zork_why from sigma::zork::context];
use[
    accept,
    advance,
    at_id,
    cur_kind,
    cur_tok,
    expect,
    expect_ident,
    node_at,
    parse_error,
    from sigma::compiler::infrastructure::parser::cursor
];
use[parse_loop_invariants from sigma::compiler::features::contracts::parse];
use[parse_type from sigma::compiler::features::types::parse];
use[parse_expr from sigma::compiler::features::expressions::parse];
use[parse_block from sigma::compiler::features::controlflow::parse];
use[bind_mut_expr from sigma::compiler::features::bindings::parse];
use[ctx_enter, ctx_leave from sigma::compiler::infrastructure::context::scope];
use[bind_set_init, bind_set_name, bind_set_name_len, bind_set_type from sigma::compiler::features::bindings::ast];
use[
    limit_set_body,
    limit_set_cond,
    limit_set_init,
    limit_set_step,
    over_set_body,
    over_set_from,
    over_set_name,
    over_set_name_len,
    over_set_step,
    over_set_to,
    from sigma::compiler::features::loops::ast
];

// a limit slot: empty, `name = v`, `name op= v`, or an expression
export func parse_slot[] return[i64] {
    if[cur_kind[] == T_RBRACK] {
        return 0;
    };
    expr t = cur_tok[];
    if[cur_kind[] == KW_MUT || cur_kind[] == KW_EXPR] {
        // limit[mut i = 0][...] / limit[expr i = 0][...]: an explicit binding
        mut f: i64 = 0;
        if[accept[KW_MUT] == 1] {
            set f = F_MUT;
            if[cur_kind[] == KW_EXPR] {
                bind_mut_expr[t];
            };
        } else {
            accept[KW_EXPR];
        };
        expr nm = expect_ident["a loop variable"];
        expr n  = node_at[N_BIND, t];
        node_set_flags[n, f];
        if[nm != 0] {
            bind_set_name[n, tok_txt[nm]];
            bind_set_name_len[n, as_tok[nm].len];
        };
        if[accept[T_COLON] == 1] {
            bind_set_type[n, parse_type[1]];
        };
        if[accept[T_EQ] == 1] {
            bind_set_init[n, parse_expr[0]];
        };
        return n;
    };
    expr lhs = parse_expr[0];
    expr ok  = cur_kind[];
    if[ok == T_EQ || (ok > T_ASSIGN_OFS && ok < T_ASSIGN_OFS +% 80)] {
        advance[];
        expr n = node_at[N_ASSIGN, t];
        bind_set_name[n, lhs];
        bind_set_type[n, ok];
        bind_set_name_len[n, parse_expr[0]];
        return n;
    };
    return lhs;
}

// limit { }, limit[cond], limit[cond][step], limit[init][cond][step]
// parse_limit: the construct is on the parser context stack while it is parsed
export func parse_limit[] return[i64] {
    expr pd = ctx_enter[PH_PARSE, "the limit loop"];
    expr r  = parse_limit_in[];
    ctx_leave[pd];
    return r;
}

/*
 * the bracket count picks the form (book 10.9):
 *   limit { }                     forever
 *   limit[cond] { }               while
 *   limit[cond][step] { }         while, then step after each pass
 *   limit[init][cond][step] { }   the full loop; cond and step may be empty
 */
func parse_limit_in[] return[i64] {
    expr t      = advance[];
    expr n      = node_at[N_LIMIT, t];
    mut g: i64  = 0;
    mut s0: i64 = 0;
    mut s1: i64 = 0;
    mut s2: i64 = 0;
    limit[g < 3 && cur_kind[] == T_LBRACK] {
        advance[];
        expr v = parse_slot[];
        expect[T_RBRACK, "']'"];
        if[g == 0] {
            set s0 = v;
        } elif[g == 1] {
            set s1 = v;
        } else {
            set s2 = v;
        };
        set g += 1;
    };
    if[g == 3 && s0 == 0] {
        // the old spelling: an empty init slot is the short form's job
        zork_why["A limit with an empty init slot is written with fewer bracket groups."];
        zork_fix["Write limit[cond] { }, limit[cond][step] { } or limit { } instead of limit[][cond][step]."];
        zork_ref["10.9"];
        parse_error["limit[][cond][step] is now limit[cond][step]"];
    };
    mut c: i64 = 0;
    if[g == 3] {
        limit_set_init[n, s0];
        set c = s1;
        limit_set_step[n, s2];
    } else {
        set c = s0;
        limit_set_step[n, s1];
    };
    if[c != 0 && (node_kind[c] == N_BIND || node_kind[c] == N_ASSIGN)] {
        zork_why["With one or two bracket groups, the first group of a limit is its condition."];
        zork_fix["Write limit[init][cond][step] { } to give the loop an init."];
        zork_ref["10.9"];
        parse_error["the condition of a limit cannot be a binding or an assignment"];
    };
    limit_set_cond[n, c];
    parse_loop_invariants[n];
    limit_set_body[n, parse_block[]];
    accept[T_SEMI];
    return n;
}

// over[i = a to b step k reverse] { body }
export func parse_over[] return[i64] {
    expr t = advance[];
    expr n = node_at[N_OVER, t];
    expect[T_LBRACK, "'['"];
    expr nm = expect_ident["the loop variable"];
    if[nm != 0] {
        over_set_name[n, tok_txt[nm]];
        over_set_name_len[n, as_tok[nm].len];
    };
    expect[T_EQ, "'='"];
    over_set_from[n, parse_expr[0]];
    if[at_id[W_UNTIL] == 1] {
        // over[i = a until b]: half-open, zero iterations when a = b
        advance[];
        node_set_flags[n, F_UNTIL];
    } else {
        if[at_id[W_TO] == 1] {
            advance[];
        } else {
            parse_error["expected 'to' or 'until'"];
        };
    };
    over_set_to[n, parse_expr[0]];
    if[at_id[W_STEP] == 1] {
        advance[];
        over_set_step[n, parse_expr[0]];
    };
    if[at_id[W_REVERSE] == 1] {
        advance[];
        node_set_flags[n, node_flags[n] | F_REVERSE];
    };
    expect[T_RBRACK, "']'"];
    parse_loop_invariants[n];
    over_set_body[n, parse_block[]];
    accept[T_SEMI];
    return n;
}
