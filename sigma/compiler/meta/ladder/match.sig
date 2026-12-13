/*
 * meta/ladder/match — `match typeof[T] { num => a, _ => b }` (book 10.9.3).
 *
 * The arm is chosen during checking and the others never exist, so a type-driven
 * dispatch costs nothing at run time.
 */

// match typeof[T] { num => a, array => b, _ => c } (book 10.9.3): the arm
// is chosen during checking and the others never exist

use[N_BLOCK, N_BREAK, N_CONTINUE, N_EXPRSTMT, N_GUARD, N_HALT, N_RETURN, N_SET, N_WILD from syntax];
use[node_a, node_c, node_copy, node_kind, node_next, node_set_flags, node_set_next from node];
use[ty_error, ty_void from sigma::compiler::infrastructure::types::database];
use[check_stmt from sigma::compiler::infrastructure::sema::statements];
use[msg_types, sem_err from sigma::compiler::infrastructure::sema::report];
use[type_matches from sigma::compiler::meta::ladder::compare];
use[type_operand from sigma::compiler::meta::ladder::typeof];
use[check_expr, set_ty from sigma::compiler::features::expressions::check];
use[match_arms, match_scrutinee, match_set_arms, match_set_scrutinee from sigma::compiler::features::match::ast];

export func fold_type_match[s: i64, want: i64, is_value: i64] return[i64] {
    @unsafe {
        expr sc  = match_scrutinee[s];
        expr fam = type_operand[sc];
        if[fam == 0] {
            return set_ty[s, ty_error[]];
        };
        expr orig       = node_c[sc];
        mut chosen: i64 = 0;
        mut arm: i64    = match_arms[s];
        limit[arm != 0 && chosen == 0] {
            expr pat = node_a[arm];
            if[pat != 0 && node_kind[pat] == N_WILD] {
                set chosen = arm;
            } else {
                expr pt = type_operand[pat];
                if[pt == 0] {
                    sem_err["S041", pat, "A typeof match arm names a type or a meta-type"];
                } elif[type_matches[fam, orig, pt] == 1] {
                    set chosen = arm;
                };
            };
            set arm = node_next[arm];
        };
        if[chosen == 0] {
            sem_err[
                "S041",
                s,
                msg_types["No arm of this typeof match accepts ", orig, "", ty_void[], ""],
            ];
            return set_ty[s, ty_error[]];
        };
        expr body = node_c[chosen];
        expr nxt  = node_next[s];
        expr bk   = node_kind[body];
        if[bk == N_SET || bk == N_RETURN || bk == N_BREAK || bk == N_CONTINUE || bk == N_HALT || bk == N_GUARD] {
            // a statement arm: the match becomes that statement
            node_copy[s, body];
            node_set_next[s, nxt];
            check_stmt[s];
            return set_ty[s, ty_void[]];
        };
        if[is_value == 1] {
            node_copy[s, body];
            node_set_next[s, nxt];
            return check_expr[s, want];
        };
        if[node_kind[body] == N_BLOCK] {
            node_copy[s, body];
            node_set_next[s, nxt];
        } else {
            set deref[bitcast[s, rawptr], i64] = N_EXPRSTMT;
            match_set_scrutinee[s, body];
            match_set_arms[s, 0];
            node_set_flags[s, 0];
            node_set_next[s, nxt];
            if[node_kind[body] == N_SET || node_kind[body] == N_RETURN || node_kind[body] == N_BREAK || node_kind[body] == N_CONTINUE || node_kind[body] == N_HALT] {
                node_copy[s, body];
                node_set_next[s, nxt];
            };
        };
        check_stmt[s];
        return set_ty[s, ty_void[]];
    };
}
