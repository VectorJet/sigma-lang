// features/errors/lower — `?` and `catch` in sigIL; an error exit runs errdefers.

use[AK_VARIANT, TY_NULL, TY_UNION from defs];
use[N_APPLY, N_ARM, N_BREAK, N_CONTINUE, N_HALT, N_IDENT, N_RETURN from syntax];
use[range_is from rt];
use[node_e, node_f, node_kind, node_next, node_ty, node_variant from node];
use[as_ty, as_variant from records];
use[ty_null from sigma::compiler::infrastructure::types::database];
use[ty_is_result, union_find_type, union_tag_type from sigma::compiler::infrastructure::types::unions];
use[gen_stmt from sigma::compiler::infrastructure::sigil::statements];
use[
    call_void0,
    e,
    ety,
    ev,
    gget_G_term,
    gset_G_term,
    i2,
    imm,
    jmp,
    jnz,
    label,
    ln,
    nl,
    place_label,
    slot,
    trace_frame,
    from sigma::compiler::infrastructure::sigil::emit
];
use[
    bind_snapshot,
    payload_value,
    store_payload,
    union_convert,
    union_payload_ptr,
    union_set_tag,
    union_store_payload,
    union_tag,
    from sigma::compiler::features::unions::lower
];
use[coerce, gen_expr from sigma::compiler::features::expressions::lower];
use[run_defers, set_onerror_value from sigma::compiler::features::defer::lower];
use[gen_value_block from sigma::compiler::features::controlflow::lower];
use[gen_copy from sigma::compiler::features::bindings::lower];
use[fresh_payload, gget_G_gret from sigma::compiler::features::functions::lower];
use[catch_binding, catch_handler, catch_operand, try_operand from sigma::compiler::features::errors::ast];
use[arm_body, arm_pattern from sigma::compiler::features::match::ast];

// e? : the Ok payload; on Err (or null) return it from this function
export func gen_try[n: i64] return[i64] {
    expr inner     = try_operand[n];
    expr it        = node_ty[inner];
    expr uv        = gen_expr[inner];
    expr tag       = union_tag[uv, it];
    expr itt       = union_tag_type[it];
    mut failv: i64 = 0;
    if[ty_is_result[it] == 1] {
        set failv = as_variant[as_ty[it].a].next;
    } else {
        set failv = union_find_type[it, ty_null[]];
    };
    expr lfail = label[];
    expr lok   = label[];
    jnz[i2["ceq", itt, tag, imm[itt, as_variant[failv].discriminant]], lfail, lok];
    place_label[lfail];
    if[ty_is_result[it] == 1] {
        trace_frame[n, 0];
    };
    // build the function's own failure value and return it
    expr rt = gget_G_gret[];
    expr rs = slot[rt];
    if[ty_is_result[it] == 1] {
        expr rerr = as_variant[as_ty[rt].a].next;
        union_set_tag[rs, rt, as_variant[rerr].discriminant];
        expr ep = as_variant[failv].payload;
        expr dp = as_variant[rerr].payload;
        union_store_payload[rs, rt, coerce[payload_value[union_payload_ptr[uv, it], ep], ep, dp], dp];
    } else {
        union_set_tag[rs, rt, as_variant[union_find_type[rt, ty_null[]]].discriminant];
    };
    // the defers run with the failure value built (onerror sees it)
    if[ty_is_result[rt] == 1] {
        set_onerror_value[rs, rt];
    };
    run_defers[0, 1];
    set_onerror_value[0, 0];
    ln[];
    e["ret "];
    ety[rt];
    e[" "];
    ev[rs];
    nl[];
    gset_G_term[1];
    place_label[lok];
    expr t = node_ty[n];
    if[ty_is_result[it] == 1] {
        return fresh_payload[
            inner,
            union_payload_ptr[uv, it],
            as_variant[as_ty[it].a].payload,
        ];
    };
    // T | null minus null: the remaining variant(s)
    if[as_ty[t].kind == TY_UNION] {
        return union_convert[uv, it, t];
    };
    return payload_value[union_payload_ptr[uv, it], t];
}

// e catch[...]: the Ok payload, else the recovery value
export func gen_catch[n: i64] return[i64] {
    expr inner     = catch_operand[n];
    expr it        = node_e[n];
    expr okt       = node_ty[n];
    expr uv        = gen_expr[inner];
    expr tag       = union_tag[uv, it];
    expr itt       = union_tag_type[it];
    mut failv: i64 = 0;
    mut okv: i64   = 0;
    if[ty_is_result[it] == 1] {
        set okv   = as_ty[it].a;
        set failv = as_variant[okv].next;
    } else {
        set failv = union_find_type[it, ty_null[]];
    };
    expr res   = slot[okt];
    expr lfail = label[];
    expr lok   = label[];
    expr lx    = label[];
    jnz[i2["ceq", itt, tag, imm[itt, as_variant[failv].discriminant]], lfail, lok];
    place_label[lok];
    if[okv != 0] {
        store_payload[res, fresh_payload[inner, union_payload_ptr[uv, it], okt], okt];
    } elif[as_ty[okt].kind == TY_UNION] {
        gen_copy[res, union_convert[uv, it, okt], okt];
    } else {
        store_payload[res, payload_value[union_payload_ptr[uv, it], okt], okt];
    };
    jmp[lx];
    place_label[lfail];
    expr ep = as_variant[failv].payload;
    if[catch_handler[n] != 0] {
        // catch[e] { handler }
        expr args = catch_binding[n];
        if[args != 0 && node_kind[args] == N_IDENT && node_e[args] != 0 && ep != 0 && as_ty[ep].kind != TY_NULL] {
            bind_snapshot[node_e[args], union_payload_ptr[uv, it]];
        };
        gen_value_block[catch_handler[n], res, okt];
    } else {
        mut a: i64 = catch_binding[n];
        limit[a != 0] {
            if[node_kind[a] == N_ARM] {
                expr pat  = arm_pattern[a];
                expr pv   = node_variant[pat];
                expr lyes = label[];
                expr lno  = label[];
                if[pv != 0 && ep != 0 && as_ty[ep].kind == TY_UNION] {
                    expr etag = union_tag[payload_value[union_payload_ptr[uv, it], ep], ep];
                    expr ett  = union_tag_type[ep];
                    jnz[
                        i2["ceq", ett, etag, imm[ett, as_variant[pv].discriminant]],
                        lyes,
                        lno,
                    ];
                } else {
                    jmp[lyes];
                };
                place_label[lyes];
                expr body = arm_body[a];
                expr bk   = node_kind[body];
                if[bk == N_RETURN || bk == N_HALT || bk == N_BREAK || bk == N_CONTINUE] {
                    gen_stmt[body];
                } else {
                    store_payload[res, coerce[gen_expr[body], node_ty[body], okt], okt];
                };
                jmp[lx];
                place_label[lno];
            } else {
                store_payload[res, coerce[gen_expr[a], node_ty[a], okt], okt];
                jmp[lx];
            };
            set a = node_next[a];
        };
        // no arm matched: the error is not handled here
        if[gget_G_term[] == 0] {
            call_void0["__sigma_halt"];
            ln[];
            e["halt\n"];
            gset_G_term[1];
        };
    };
    jmp[lx];
    place_label[lx];
    return payload_value[res, okt];
}

// return Err[...] is an error exit (errdefer runs)
export func is_err_return[v: i64] return[i64] {
    if[node_kind[v] == N_APPLY && node_f[v] == AK_VARIANT] {
        expr var0 = node_e[v];
        if[var0 != 0 && range_is[as_variant[var0].name, as_variant[var0].len, "Err"] == 1] {
            return 1;
        };
    };
    return 0;
}
