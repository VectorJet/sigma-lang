// features/closures/lower — closures in sigIL: an environment record and a function.

use[F_STACKENV, TY_ARRAY, TY_STORE, TY_VOID from defs];
use[N_APPLY from syntax];
use[buf_cstr, buf_cstr_copy, buf_data, buf_int, buf_len, buf_mem, buf_new, cstr_at, fe_fn_begin, fe_fn_end from rt];
use[
    node_a,
    node_b,
    node_binding,
    node_closure_id,
    node_d,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_pos,
    node_src,
    node_ty,
    from node
];
use[as_sym, as_ty, symbol, ty_h from records];
use[ty_closure, ty_i64, ty_is_agg, ty_rawptr, ty_sig, ty_void from sigma::compiler::infrastructure::types::database];
use[gen_stmts, gset_G_depth from sigma::compiler::infrastructure::sigil::statements];
use[
    e,
    ei,
    ev,
    gget_G_fb,
    gget_G_term,
    gset_G_fb,
    gset_G_lbl,
    gset_G_term,
    iaddr,
    ifield,
    iload,
    imm,
    ioffset,
    istore,
    ln,
    loc_begin,
    slot,
    tmp,
    from sigma::compiler::infrastructure::sigil::emit
];
use[union_typed_addr from sigma::compiler::features::unions::lower];
use[gen_addr, gen_expr from sigma::compiler::features::expressions::lower];
use[gset_G_ndefer, run_defers from sigma::compiler::features::defer::lower];
use[gset_G_loopd from sigma::compiler::features::loops::lower];
use[gen_copy from sigma::compiler::features::bindings::lower];
use[
    gget_G_ab,
    gget_G_funcs_gen,
    gget_G_gret,
    gset_G_ab,
    gset_G_curfn,
    gset_G_gmain,
    gset_G_gret,
    gset_G_tmp,
    param_sig,
    from sigma::compiler::core::hooks
];
use[closure_captures from sigma::compiler::features::closures::ast];
use[apply_args from sigma::compiler::features::expressions::ast];
use[closure_arm from sigma::compiler::features::effects::handle];
use[
    effect_env_size,
    gen_arm_body,
    gen_effect_env,
    gen_effect_env_entry,
    from sigma::compiler::features::effects::lower
];

mut G_env: i64 = 0 -% 1; // the env handle inside a closure body

const HP: i64 = 2199023255552; // 2 << 40: %p<n> parameters
const HV: i64 = 1099511627776; // 1 << 40: %v<n> local slots

// any closure type: all share the { code, env } layout @clo
export func ty_closure_any[] return[i64] {
    return ty_closure[0, ty_void[]];
}

// the address of a captured binding: its field in the environment, or,
// for borrow, the address stored there
export func capture_addr[s: ptr[symbol]] return[i64] {
    expr ct = ty_h[s.ty];
    expr fa = ioffset[G_env, imm[ty_i64[], s.aux]];
    if[s.id == 0 -% 1] {
        expr stored_addr = iload[ty_rawptr[], union_typed_addr[fa, ty_rawptr[]]];
        return union_typed_addr[stored_addr, ct];
    };
    return union_typed_addr[fa, ct];
}

// the closure symbol name
export func closure_sym[n: i64] return[i64] {
    expr b = buf_new[32];
    buf_cstr[b, "clo."];
    buf_int[b, node_closure_id[n]];
    return buf_cstr_copy[b];
}

// creating a closure value: the environment (heap, so the closure may
// outlive this frame when it only copies) filled with the captures, and
// the { code, env } pair
export func gen_closure_value[n: i64] return[i64] {
    expr esz      = effect_env_size[n];
    mut envp: i64 = 0;
    if[esz > 0] {
        if[((node_flags[n] & F_STACKENV) != 0 || closure_arm[n] != 0)] {
            // passed straight to a noescape parameter: an entry-block slot of
            // this frame (no heap block, nothing to free)
            set envp = tmp[];
            buf_cstr[gget_G_ab[], "    %t"];
            buf_int[gget_G_ab[], envp];
            buf_cstr[gget_G_ab[], " = alloca [i64 x "];
            buf_int[gget_G_ab[], (esz + 7) / 8];
            buf_cstr[gget_G_ab[], "]\n"];
        } else {
            set envp = tmp[];
            ln[];
            ev[envp];
            e[" = call ptr(void) @__sigma_alloc(i64 "];
            ei[esz];
            e[")\n"];
        };
        mut c: i64 = closure_captures[n];
        limit[c != 0] {
            mut src: i64 = c;
            if[node_kind[c] == N_APPLY] {
                set src = apply_args[c];
            };
            expr ct = node_ty[c];
            expr fp = ioffset[envp, imm[ty_i64[], node_f[c]]];
            if[node_d[c] == 1] {
                istore[ty_rawptr[], gen_addr[src], union_typed_addr[fp, ty_rawptr[]]];
            } elif[ty_is_agg[ct] == 1] {
                gen_copy[union_typed_addr[fp, ct], gen_expr[src], ct];
            } else {
                istore[ct, gen_expr[src], union_typed_addr[fp, ct]];
            };
            set c = node_next[c];
        };
        if[esz != node_e[n]] {
            gen_effect_env[n, envp];
        };
    } else {
        set envp = imm[ty_rawptr[], 0];
    };
    expr cv = slot[ty_closure_any[]];
    istore[ty_rawptr[], iaddr[closure_sym[n]], ifield[ty_closure_any[], cv, 0]];
    istore[ty_rawptr[], envp, ifield[ty_closure_any[], cv, 1]];
    return cv;
}

// a closure's body as a function: env first, then its parameters
export func gen_closure_fn[n: i64] {
    fe_fn_begin[];
    gen_closure_fn_in[n];
    fe_fn_end[];
}

func gen_closure_fn_in[n: i64] {
    gset_G_fb[buf_new[4096]];
    loc_begin[node_src[n], node_pos[n]];
    gset_G_ab[buf_new[512]];
    gset_G_tmp[0];
    gset_G_lbl[0];
    gset_G_term[0];
    gset_G_loopd[0];
    gset_G_gmain[0];
    gset_G_curfn[n];
    gset_G_ndefer[0];
    gset_G_depth[0];
    expr cty = node_ty[n];
    gset_G_gret[as_ty[cty].c];
    expr h = gget_G_funcs_gen[];
    buf_cstr[h, "func "];
    expr rt = gget_G_gret[];
    if[as_ty[rt].kind == TY_STORE || as_ty[rt].kind == TY_ARRAY] {
        buf_cstr[h, ty_sig[rt]];
    } else {
        buf_cstr[h, param_sig[rt]];
    };
    buf_cstr[h, " @"];
    buf_cstr[h, cstr_at[closure_sym[n]]];
    buf_cstr[h, "(env ptr(void) %env"];
    mut p: i64 = node_b[n];
    limit[p != 0] {
        expr ps = node_binding[p];
        buf_cstr[h, ", "];
        buf_cstr[h, param_sig[ty_h[ps.ty]]];
        buf_cstr[h, " %p"];
        buf_int[h, ps.id];
        set p = node_next[p];
    };
    buf_cstr[h, ") {\n@entry:\n"];
    // the env handle: the parameter, copied into a temp
    set G_env = tmp[];
    ln[];
    ev[G_env];
    e[" = copy ptr(void) %env\n"];
    gen_effect_env_entry[n, G_env];
    set p = node_b[n];
    limit[p != 0] {
        expr ps = node_binding[p];
        expr pt = ty_h[ps.ty];
        if[ty_is_agg[pt] == 0] {
            buf_cstr[gget_G_ab[], "    %v"];
            buf_int[gget_G_ab[], ps.id];
            buf_cstr[gget_G_ab[], " = alloca "];
            buf_cstr[gget_G_ab[], param_sig[pt]];
            buf_cstr[gget_G_ab[], "\n"];
            istore[
                pt,
                HP +% ps.id,
                HV +% ps.id,
            ];
        };
        set p = node_next[p];
    };
    expr body = node_d[n];
    if[gen_arm_body[n]] {
        // an abort op's arm: done
    } elif[body != 0] {
        gen_stmts[node_a[body], 1];
    };
    if[gget_G_term[] == 0] {
        run_defers[0, 0];
        ln[];
        if[as_ty[gget_G_gret[]].kind == TY_VOID] {
            e["ret void\n"];
        } else {
            e["halt\n"];
        };
    };
    buf_mem[h, buf_data[gget_G_ab[]], buf_len[gget_G_ab[]]];
    buf_mem[h, buf_data[gget_G_fb[]], buf_len[gget_G_fb[]]];
    buf_cstr[h, "}\n\n"];
}
