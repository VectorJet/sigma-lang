/*
 * features/controlflow/check — conditionals, blocks as values and termination.
 *
 * `if` as a statement and as a value, block values, and whether a statement list
 * always returns, breaks or halts (so a function needs no trailing return).
 */

use[F_NOSEMI, F_RAW, PH_SEMANTIC, TN_BOOL, TY_BOOL, TY_ERROR from defs];
use[N_BLOCK, N_BREAK, N_CONTINUE, N_EXPRSTMT, N_GUARD, N_HALT, N_IF, N_LIMIT, N_MATCH, N_OVER, N_RETURN from syntax];
use[cstr_at from rt];
use[node_a, node_c, node_copy, node_flags, node_kind, node_next, node_set_a, node_set_flags, node_set_next from node];
use[as_ty from records];
use[assignable, ty_named, ty_void from sigma::compiler::infrastructure::types::database];
use[check_block, check_stmt from sigma::compiler::core::hooks];
use[msg_types, sem_actual, sem_err, sem_types from sigma::compiler::infrastructure::sema::report];
use[ctx_enter_part, ctx_leave from sigma::compiler::infrastructure::context::scope];
use[eval_const, gget_G_cv from sigma::compiler::features::comptime::check];
use[
    hasop_atoms,
    hasop_fold,
    hasop_params,
    hasop_pop_all,
    hasop_push_all,
    hasop_true_params,
    from sigma::compiler::core::hooks
];
use[check_value, has_gparam_compare, set_ty from sigma::compiler::core::hooks];
use[
    block_statements,
    guard_condition,
    guard_failure,
    if_cond,
    if_else,
    if_then,
    from sigma::compiler::features::controlflow::ast
];
use[exprstmt_expr from sigma::compiler::features::expressions::ast];
use[limit_body, limit_cond from sigma::compiler::features::loops::ast];
use[match_arms from sigma::compiler::features::match::ast];

// check_cond: the construct is on the sema context stack for Zork while checked
export func check_cond[c: i64] {
    expr pd = ctx_enter_part[PH_SEMANTIC, "the condition"];
    check_cond_in[c];
    ctx_leave[pd];
}

func check_cond_in[c: i64] {
    expr t = check_value[c, ty_named[TN_BOOL]];
    if[as_ty[t].kind != TY_BOOL && as_ty[t].kind != TY_ERROR] {
        sem_actual[t];
        sem_err[
            "S004",
            c,
            msg_types["A condition must be bool, not ", t, "", ty_void[], ""],
        ];
    };
}

export func check_if_stmt[s: i64] {
    /*
     * a condition over @hasOp[T, "x"] (with !, &&, ||) in a generic
     * instance is a constant: the branch not taken is dropped unchecked,
     * the taken one may use the named parameters' ops (book 21.7). The
     * instance is still checked against the concrete type.
     */
    expr hl    = hasop_params[if_cond[s]];
    expr atoms = hasop_atoms[if_cond[s]];
    // T == f64 in an instance is a constant too (book 1.4)
    expr tc = has_gparam_compare[if_cond[s]];
    check_cond[if_cond[s]];
    mut fold: i64 = 0; // 0 not folded, 1 true, 2 false
    if[hl != 0 || tc == 1] {
        set fold = hasop_fold[if_cond[s]];
    };
    if[hl != 0 && fold == 0 && eval_const[if_cond[s]] == 1] {
        set fold = 2;
        if[gget_G_cv[] != 0] {
            set fold = 1;
        };
    };
    if[fold == 1] {
        // true: the if becomes its then block
        hasop_push_all[hl];
        check_block[if_then[s]];
        hasop_pop_all[hl];
        node_become[s, if_then[s]];
        return;
    };
    if[fold == 2] {
        // false: the if becomes its else (a block or the next if), or
        // an empty block
        expr fe = if_else[s];
        if[fe == 0] {
            node_set_a[if_then[s], cstr_at[0]];
            node_become[s, if_then[s]];
            return;
        };
        hasop_push_all[hl];
        if[node_kind[fe] == N_IF] {
            check_if_stmt[fe];
        } else {
            check_block[fe];
        };
        hasop_pop_all[hl];
        node_become[s, fe];
        return;
    };
    // still a run-time condition: the @hasOp atoms true in this
    // instance grant their ops to both branches (the ops exist)
    expr tl = hasop_true_params[atoms];
    hasop_push_all[tl];
    check_block[if_then[s]];
    expr e = if_else[s];
    if[e != 0] {
        if[node_kind[e] == N_IF] {
            check_if_stmt[e];
        } else {
            check_block[e];
        };
    };
    hasop_pop_all[tl];
}

// node n takes src's place in its statement list: src's contents, n's link
func node_become[n: i64, src: i64] {
    expr nx = node_next[n];
    node_copy[n, src];
    node_set_next[n, nx];
}

export func check_guard_stmt[s: i64] {
    check_cond[guard_condition[s]];
    check_block[guard_failure[s]];
    if[block_terminates[guard_failure[s]] == 0] {
        sem_err["S088", s, "The guard's else block must terminate on every path"];
    };
}

// if used as a value: each branch's last expression is the value
export func check_if_expr[s: i64, want: i64] return[i64] {
    check_if_stmt[s];
    return set_ty[s, ty_void[]];
}

// a block used as a value: its statements, the last expression's value
export func check_value_block[b: i64, want: i64] {
    mut s2: i64 = block_statements[b];
    limit[s2 != 0] {
        if[node_next[s2] == 0 && node_kind[s2] == N_EXPRSTMT && (node_flags[s2] & F_NOSEMI) != 0] {
            expr vt = check_value[exprstmt_expr[s2], want];
            if[assignable[vt, want] == 0] {
                sem_types[want, vt];
                sem_err[
                    "S006",
                    exprstmt_expr[s2],
                    msg_types["Block value of type ", vt, " where ", want, " is expected"],
                ];
            };
            node_set_flags[s2, node_flags[s2] | F_RAW];
        } else {
            check_stmt[s2];
        };
        set s2 = node_next[s2];
    };
}

export func stmt_terminates[s: i64] return[i64] {
    expr k = node_kind[s];
    if[k == N_RETURN || k == N_HALT] {
        return 1;
    };
    if[k == N_BREAK || k == N_CONTINUE] {
        return 1;
    };
    if[k == N_EXPRSTMT && (node_flags[s] & F_RAW) != 0] {
        // an implicit return
        return 1;
    };
    if[k == N_EXPRSTMT && node_a[s] != 0 && node_kind[node_a[s]] == N_MATCH] {
        // a match statement whose arms all return
        return stmt_terminates[exprstmt_expr[s]];
    };
    if[k == N_BLOCK] {
        return block_terminates[s];
    };
    if[k == N_IF] {
        if[if_else[s] == 0] {
            return 0;
        };
        if[block_terminates[if_then[s]] == 0] {
            return 0;
        };
        expr e = if_else[s];
        if[node_kind[e] == N_IF] {
            return stmt_terminates[e];
        };
        return block_terminates[e];
    };
    if[k == N_LIMIT] {
        // limit without a break never falls through
        if[limit_cond[s] == 0 && contains_break[limit_body[s]] == 0] {
            return 1;
        };
        return 0;
    };
    if[k == N_MATCH] {
        mut arm: i64 = match_arms[s];
        if[arm == 0] {
            return 0;
        };
        limit[arm != 0] {
            expr b = node_c[arm];
            if[node_kind[b] == N_BLOCK] {
                if[block_terminates[b] == 0] {
                    return 0;
                };
            } elif[node_kind[b] == N_MATCH] {
                if[stmt_terminates[b] == 0] {
                    return 0;
                };
            } elif[node_kind[b] != N_RETURN && node_kind[b] != N_HALT && node_kind[b] != N_BREAK && node_kind[b] != N_CONTINUE] {
                return 0;
            };
            set arm = node_next[arm];
        };
        return 1;
    };
    return 0;
}

export func block_terminates[b: i64] return[i64] {
    mut s: i64 = block_statements[b];
    if[s == 0] {
        return 0;
    };
    limit[node_next[s] != 0] {
        if[stmt_terminates[s] == 1] {
            return 1;
        };
        set s = node_next[s];
    };
    return stmt_terminates[s];
}

// does the loop body break out of this loop? (nested loops excluded)
export func contains_break[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    expr k = node_kind[n];
    if[k == N_BREAK] {
        return 1;
    };
    if[k == N_EXPRSTMT] {
        return contains_break[exprstmt_expr[n]];
    };
    if[k == N_LIMIT || k == N_OVER] {
        return 0;
    };
    if[k == N_BLOCK] {
        mut s: i64 = block_statements[n];
        limit[s != 0] {
            if[contains_break[s] == 1] {
                return 1;
            };
            set s = node_next[s];
        };
        return 0;
    };
    if[k == N_IF] {
        if[contains_break[if_then[n]] == 1 || contains_break[if_else[n]] == 1] {
            return 1;
        };
        return 0;
    };
    if[k == N_GUARD] {
        return contains_break[guard_failure[n]];
    };
    if[k == N_MATCH] {
        mut arm: i64 = match_arms[n];
        limit[arm != 0] {
            if[contains_break[node_c[arm]] == 1] {
                return 1;
            };
            set arm = node_next[arm];
        };
    };
    return 0;
}
