// features/contracts/lower — postconditions, `old` captures and loop invariants in sigIL.

use[AK_OLD, F_CONTRACT_OFF from defs];
use[N_APPLY, N_AS, N_BINARY, N_CLOSURE, N_MEMBER, N_UNARY from syntax];
use[range_is from rt];
use[node_a, node_b, node_c, node_con, node_e, node_f, node_flags, node_kind, node_next, node_ty from node];
use[as_sym, as_ty, as_variant from records];
use[ty_is_result, union_tag_type from sigma::compiler::infrastructure::types::unions];
use[check_contract, i2, imm, jnz, label, place_label from sigma::compiler::infrastructure::sigil::emit];
use[payload_value, store_payload, union_payload_ptr, union_tag from sigma::compiler::features::unions::lower];
use[gen_expr, gen_value_as from sigma::compiler::features::expressions::lower];
use[declare_local from sigma::compiler::features::bindings::lower];
use[gget_G_curfn, gget_G_gret, sym_slot from sigma::compiler::core::hooks];
use[apply_args, binary_lhs, binary_rhs, unary_operand from sigma::compiler::features::expressions::ast];

// postconditions (book 17.3): result is the value being returned; for
// a T!E function it is the Ok payload, and an Err return skips them
export func gen_posts[h: i64] {
    if[gget_G_curfn[] == 0 || node_kind[gget_G_curfn[]] == N_CLOSURE || (node_flags[gget_G_curfn[]] & F_CONTRACT_OFF) != 0] {
        return;
    };
    mut c: i64     = node_con[gget_G_curfn[]];
    mut ldone: i64 = 0;
    limit[c != 0] {
        if[range_is[node_a[c], node_b[c], "post"] == 1] {
            expr rs = node_e[c];
            if[ty_is_result[gget_G_gret[]] == 1 && ldone == 0] {
                expr okv  = as_ty[gget_G_gret[]].a;
                expr itt  = union_tag_type[gget_G_gret[]];
                expr lchk = label[];
                set ldone = label[];
                jnz[
                    i2[
                        "ceq",
                        itt,
                        union_tag[h, gget_G_gret[]],
                        imm[itt, as_variant[okv].discriminant],
                    ],
                    lchk,
                    ldone,
                ];
                place_label[lchk];
            };
            if[rs != 0] {
                declare_local[rs];
                if[ty_is_result[gget_G_gret[]] == 1] {
                    expr okt = as_variant[as_ty[gget_G_gret[]].a].payload;
                    store_payload[sym_slot[as_sym[rs]], payload_value[union_payload_ptr[h, gget_G_gret[]], okt], okt];
                } else {
                    store_payload[sym_slot[as_sym[rs]], h, gget_G_gret[]];
                };
            };
            expr pv = gen_expr[node_c[c]];
            check_contract[pv, c];
        };
        set c = node_next[c];
    };
    if[ldone != 0] {
        place_label[ldone];
    };
}

// store each old[expr] of a postcondition into its capture slot
export func gen_old_captures[n: i64] {
    if[n == 0] {
        return;
    };
    expr k = node_kind[n];
    if[k == N_APPLY && node_f[n] == AK_OLD] {
        expr cs = node_e[n];
        expr ct = node_ty[n];
        declare_local[cs];
        store_payload[sym_slot[as_sym[cs]], gen_value_as[apply_args[n], ct], ct];
        return;
    };
    if[k == N_BINARY] {
        gen_old_captures[binary_lhs[n]];
        gen_old_captures[binary_rhs[n]];
    } elif[k == N_UNARY] {
        gen_old_captures[unary_operand[n]];
    } elif[k == N_AS || k == N_MEMBER] {
        gen_old_captures[node_a[n]];
    } elif[k == N_APPLY] {
        mut a: i64 = apply_args[n];
        limit[a != 0] {
            gen_old_captures[a];
            set a = node_next[a];
        };
    };
}

// loop invariants (book 17.8): at the header, so on entry and after each
// iteration; a failure stops with R011
export func gen_loop_invariants[s: i64] {
    mut c: i64 = node_con[s];
    limit[c != 0] {
        expr pv = gen_expr[node_c[c]];
        check_contract[pv, c];
        set c = node_next[c];
    };
}
