// features/ownership/lower — `take` and `swap` in sigIL.

use[AK_SWAP, TY_UNION from defs];
use[node_next, node_ty from node];
use[as_ty, as_variant from records];
use[ty_is_agg, ty_null from sigma::compiler::infrastructure::types::database];
use[union_find_type from sigma::compiler::infrastructure::types::unions];
use[iload, imm, istore, slot from sigma::compiler::infrastructure::sigil::emit];
use[store_payload, union_set_tag from sigma::compiler::features::unions::lower];
use[gen_addr, gen_value_as from sigma::compiler::features::expressions::lower];
use[gen_copy, gen_zero from sigma::compiler::features::bindings::lower];
use[apply_args from sigma::compiler::features::expressions::ast];

// take[place]: the old value, null left behind; swap[place, v]: the old
// value, v stored (book 5.10)
export func gen_take_swap[n: i64, ak: i64] return[i64] {
    expr place   = apply_args[n];
    expr t       = node_ty[n];
    expr pa      = gen_addr[place];
    mut old: i64 = 0;
    if[ty_is_agg[t] == 1] {
        set old = slot[t];
        gen_copy[old, pa, t];
    } else {
        set old = iload[t, pa];
    };
    if[ak == AK_SWAP] {
        expr nv = gen_value_as[node_next[place], t];
        store_payload[pa, nv, t];
        return old;
    };
    if[as_ty[t].kind == TY_UNION] {
        expr nvar = union_find_type[t, ty_null[]];
        gen_zero[pa, t];
        if[nvar != 0] {
            union_set_tag[pa, t, as_variant[nvar].discriminant];
        };
    } else {
        istore[t, imm[t, 0], pa];
    };
    return old;
}
