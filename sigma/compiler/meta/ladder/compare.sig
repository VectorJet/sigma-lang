/*
 * meta/ladder/compare — `typeof x == family` folded at compile time (book 13.13).
 *
 * type_matches is the one relation the ladder uses everywhere (==, !=, and match
 * arms): a meta-type pattern accepts its members and sub-families, a concrete
 * pattern needs the same type.
 */

// does family / type a satisfy pattern b? A meta-type pattern accepts its
// members and sub-families; a concrete pattern needs the same type.

use[TN_BOOL, TY_META, T_NE from defs];
use[N_BOOL from syntax];
use[node_c, node_next, node_set_e, node_set_f, node_set_next from node];
use[as_ty from records];
use[ty_error, ty_named from sigma::compiler::infrastructure::types::database];
use[meta_member, meta_within from sigma::compiler::meta::types::family];
use[sem_err from sigma::compiler::infrastructure::sema::report];
use[is_typeof_node, type_operand from sigma::compiler::meta::ladder::typeof];
use[set_ty from sigma::compiler::core::hooks];
use[binary_set_lhs, binary_set_operator, binary_set_rhs from sigma::compiler::features::expressions::ast];

export func type_matches[a: i64, orig: i64, b: i64] return[i64] {
    if[a == 0 || b == 0] {
        return 0;
    };
    if[as_ty[b].kind == TY_META] {
        if[orig != 0 && as_ty[orig].kind != TY_META && meta_member[orig, b] == 1] {
            return 1;
        };
        if[as_ty[a].kind == TY_META && meta_within[as_ty[a].a, as_ty[b].a] == 1] {
            return 1;
        };
        return 0;
    };
    if[orig != 0 && orig == b] {
        return 1;
    };
    return 0;
}

// typeof x == callable: folded during checking (book 13.13)
export func fold_type_compare[n: i64, o: i64, l: i64, r: i64] return[i64] {
    @unsafe {
        mut res: i64 = 0;
        if[is_typeof_node[l] == 1] {
            expr lt = type_operand[l];
            expr rt = type_operand[r];
            if[lt == 0 || rt == 0] {
                sem_err["S004", n, "typeof compares with a type or a meta-type"];
                return set_ty[n, ty_error[]];
            };
            set res = type_matches[lt, node_c[l], rt];
        } else {
            expr lt2 = type_operand[l];
            expr rt2 = type_operand[r];
            if[lt2 == 0 || rt2 == 0] {
                sem_err["S004", n, "typeof compares with a type or a meta-type"];
                return set_ty[n, ty_error[]];
            };
            // T == f64, T == num, num == T: the concrete side is its own orig
            if[as_ty[rt2].kind == TY_META && as_ty[lt2].kind != TY_META] {
                set res = type_matches[lt2, lt2, rt2];
            } elif[is_typeof_node[r] == 1] {
                set res = type_matches[rt2, node_c[r], lt2];
            } else {
                set res = type_matches[rt2, rt2, lt2];
            };
        };
        if[o == T_NE] {
            set res = 1 -% res;
        };
        expr nxt                           = node_next[n];
        set deref[bitcast[n, rawptr], i64] = N_BOOL;
        binary_set_operator[n, res];
        binary_set_lhs[n, 0];
        binary_set_rhs[n, 0];
        node_set_e[n, 0];
        node_set_f[n, 0];
        node_set_next[n, nxt];
        return set_ty[n, ty_named[TN_BOOL]];
    };
}
