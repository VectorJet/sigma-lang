/*
 * meta/ladder/typeof — the typeof ladder (book 1.2.1).
 *
 * typeof maps a type to its family, one rung at a time: typeof i64 is num, typeof
 * num is meta, typeof (typeof i64) is meta. check_typeof folds it during semantic
 * analysis, so the ladder erases before codegen; type_operand reads any operand
 * that denotes a type or a family.
 */

use[AK_TYPEAPP, TN_TYPE, TY_ERROR from defs];
use[N_APPLY, N_IDENT from syntax];
use[node_a, node_b, node_e, node_kind, node_set_c, node_set_e, node_set_f from node];
use[as_ty, sym_some from records];
use[zork_reason, zork_ref from sigma::zork::context];
use[ty_default, ty_error, ty_named, ty_void from sigma::compiler::infrastructure::types::database];
use[meta_family_named, meta_family_of, ty_meta from sigma::compiler::meta::types::family];
use[lookup from sigma::compiler::infrastructure::types::scope];
use[msg_types, node_name_is, sem_err from sigma::compiler::infrastructure::sema::report];
use[gbind_find from sigma::compiler::features::generics::check];
use[resolve_type from sigma::compiler::features::types::check];
use[check_value, gget_G_fn_mark, is_type_expr, set_ty from sigma::compiler::core::hooks];

export func is_typeof_node[n: i64] return[i64] {
    if[n != 0 && node_kind[n] == N_APPLY && node_kind[node_a[n]] == N_IDENT && node_name_is[node_a[n], "typeof"] == 1] {
        return 1;
    };
    return 0;
}

// typeof T / typeof x (book 1.2.1): the family of a type, or of a value's
// type; NC keeps the type itself, NE the family
export func check_typeof[n: i64, arg: i64] return[i64] {
    mut t: i64 = 0;
    if[is_type_expr[arg] == 1 || (node_kind[arg] == N_IDENT && gbind_find[node_a[arg], node_b[arg]] != 0) || (node_kind[arg] == N_IDENT && meta_family_named[node_a[arg], node_b[arg]] != 0 && !sym_some[lookup[node_a[arg], node_b[arg], gget_G_fn_mark[]]])] {
        set t = resolve_type[arg];
    } elif[is_typeof_node[arg] == 1] {
        check_typeof[arg, node_b[arg]];
        set t = node_e[arg];
    } else {
        set t = ty_default[check_value[arg, 0]];
    };
    if[as_ty[t].kind == TY_ERROR] {
        return set_ty[n, ty_error[]];
    };
    expr fam = meta_family_of[t];
    if[fam == 0] {
        zork_ref["1.3 1.9"];
        zork_reason["meta-family"];
        sem_err[
            "S006",
            arg,
            msg_types["", t, " belongs to no meta-type family", ty_void[], ""],
        ];
        return set_ty[n, ty_error[]];
    };
    node_set_c[n, t];
    node_set_e[n, ty_meta[fam]];
    node_set_f[n, AK_TYPEAPP];
    return set_ty[n, ty_named[TN_TYPE]];
}

// the type a type-valued operand denotes: typeof's family, or a type name
export func type_operand[x: i64] return[i64] {
    if[is_typeof_node[x] == 1] {
        if[node_e[x] == 0] {
            check_typeof[x, node_b[x]];
        };
        return node_e[x];
    };
    if[node_kind[x] == N_IDENT && meta_family_named[node_a[x], node_b[x]] != 0 && !sym_some[lookup[node_a[x], node_b[x], gget_G_fn_mark[]]]] {
        return resolve_type[x];
    };
    if[is_type_expr[x] == 1 || (node_kind[x] == N_IDENT && gbind_find[node_a[x], node_b[x]] != 0)] {
        return resolve_type[x];
    };
    return 0;
}
