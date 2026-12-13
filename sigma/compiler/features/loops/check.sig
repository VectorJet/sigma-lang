/*
 * features/loops/check — loop variables and the facts a counted loop proves.
 *
 * The loop variable of `over`, and the range facts (`over[i = c until b.len]`)
 * that let an index into b be proven in bounds.
 */

use[F_RAW, F_REVERSE, F_UNTIL, SK_LOCAL, T_EQ, T_MINUS from defs];
use[N_ASSIGN, N_BINARY, N_IDENT from syntax];
use[cstr_at from rt];
use[node_a, node_b, node_c, node_flags, node_kind, node_set_binding, node_set_e, node_set_flags, node_set_ty from node];
use[sym_some from records];
use[lookup from sigma::compiler::infrastructure::types::scope];
use[check_stmt from sigma::compiler::core::hooks];
use[length_of_sym, safe_push from sigma::compiler::features::contracts::check];
use[eval_const, gget_G_cv from sigma::compiler::features::comptime::check];
use[check_value, gget_G_fn_mark from sigma::compiler::features::expressions::check];
use[new_local from sigma::compiler::features::bindings::check];
use[assign_value from sigma::compiler::features::bindings::ast];
use[binary_lhs from sigma::compiler::features::expressions::ast];
use[over_from, over_set_name_len, over_step, over_to from sigma::compiler::features::loops::ast];

// the loop variable of an over statement: after checking, the N_OVER
// node's b slot (the name length) holds the variable's symbol
export func over_set_sym[s: i64, vs: i64] {
    over_set_name_len[s, vs];
}

// limit[i = 0]: assigns an existing mutable variable or declares i
export func check_limit_init[a: i64] {
    if[node_kind[a] == N_ASSIGN && node_kind[node_a[a]] == N_IDENT && node_c[a] == T_EQ] {
        expr id = node_a[a];
        expr s  = lookup[node_a[id], node_b[id], gget_G_fn_mark[]];
        if[!sym_some[s]] {
            expr t  = check_value[assign_value[a], 0];
            expr ls = new_local[SK_LOCAL, cstr_at[node_a[id]], node_b[id], t, a, 1];
            node_set_binding[id, ls];
            node_set_ty[id, t];
            node_set_flags[a, F_RAW]; // declares the variable
            return;
        };
    };
    check_stmt[a];
}

// over[i = c until b.len] / over[i = c to b.len - 1] / constant bounds
export func over_range_fact[s: i64, vs: i64] {
    if[(node_flags[s] & F_REVERSE) != 0 || over_step[s] != 0] {
        return;
    };
    if[eval_const[over_from[s]] == 0 || gget_G_cv[] < 0] {
        return;
    };
    expr hi = over_to[s];
    if[(node_flags[s] & F_UNTIL) != 0] {
        expr bs = length_of_sym[hi];
        if[bs != 0] {
            safe_push[vs, bs, 0];
        } elif[eval_const[hi] == 1] {
            safe_push[vs, 0, gget_G_cv[]];
        };
        return;
    };
    if[node_kind[hi] == N_BINARY && node_a[hi] == T_MINUS && eval_const[node_c[hi]] == 1 && gget_G_cv[] == 1] {
        expr bs2 = length_of_sym[binary_lhs[hi]];
        if[bs2 != 0] {
            safe_push[vs, bs2, 0];
            return;
        };
    };
    if[eval_const[hi] == 1] {
        safe_push[vs, 0, gget_G_cv[] +% 1];
    };
}
