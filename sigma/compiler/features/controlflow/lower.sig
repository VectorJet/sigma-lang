// features/controlflow/lower — conditionals and block values in sigIL.

use[F_RAW from defs];
use[N_EXPRSTMT, N_IF from syntax];
use[node_flags, node_kind, node_next, node_ty from node];
use[gen_block, gen_stmt from sigma::compiler::core::hooks];
use[gset_G_term, jmp, jnz, label, place_label from sigma::compiler::infrastructure::sigil::emit];
use[store_payload from sigma::compiler::features::unions::lower];
use[coerce, gen_expr from sigma::compiler::core::hooks];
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

export func gen_if[s: i64] {
    expr c  = gen_expr[if_cond[s]];
    expr lt = label[];
    expr le = label[];
    expr lx = label[];
    jnz[c, lt, le];
    place_label[lt];
    gen_block[if_then[s]];
    jmp[lx];
    place_label[le];
    expr el = if_else[s];
    if[el != 0] {
        if[node_kind[el] == N_IF] {
            gen_if[el];
        } else {
            gen_block[el];
        };
    };
    jmp[lx];
    place_label[lx];
}

export func gen_guard[s: i64] {
    // The condition is evaluated exactly once. The failure branch must
    // terminate, so only the success label rejoins the enclosing flow.
    expr c       = gen_expr[guard_condition[s]];
    expr success = label[];
    expr failure = label[];
    jnz[c, success, failure];
    place_label[failure];
    gen_block[guard_failure[s]];
    // The failure branch is required to terminate (by return, loop
    // transfer, halt, or divergence). Preserve that fact so placing the
    // success label cannot insert a fallthrough jump from the failure arm.
    gset_G_term[1];
    place_label[success];
}

// a block used as a value: statements, then the last expression into res
export func gen_value_block[b: i64, res: i64, t: i64] {
    mut s2: i64 = block_statements[b];
    limit[s2 != 0] {
        if[node_next[s2] == 0 && node_kind[s2] == N_EXPRSTMT && (node_flags[s2] & F_RAW) != 0] {
            expr vx = exprstmt_expr[s2];
            store_payload[res, coerce[gen_expr[vx], node_ty[vx], t], t];
        } else {
            gen_stmt[s2];
        };
        set s2 = node_next[s2];
    };
}
