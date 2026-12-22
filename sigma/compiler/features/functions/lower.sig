/*
 * features/functions/lower — functions and calls in sigIL.
 *
 * A function definition with its parameter slots, direct, op and indirect calls,
 * and the program entry that runs initialization, the timeline and main.
 */

use[
    AK_BITCAST,
    AK_CALL,
    AK_DROP,
    AK_FUNCREF,
    AK_IN,
    AK_INDEX,
    AK_INSTANCE,
    AK_LEN,
    AK_MATH,
    AK_MODREF,
    AK_OLD,
    AK_OPCALL,
    AK_OUT,
    AK_PANIC,
    AK_PERFORM,
    AK_PRINT,
    AK_RTCALL,
    AK_SCAN,
    AK_SIZEOF,
    AK_SLICE,
    AK_SWAP,
    AK_TAKE,
    AK_VARIANT,
    AK_VIEW,
    AK_VLOAD,
    AK_VSTORE,
    F_CONTRACT_OFF,
    F_EXPORT,
    F_FOREIGN,
    F_INTERNC,
    F_NOALIAS,
    F_RAW,
    F_RAWBODY,
    F_TRACK_CALLER,
    SF_MUT,
    SK_FUNC,
    SK_LOCAL,
    SK_PARAM,
    TGT_ARM32,
    TY_ARRAY,
    TY_CLOSURE,
    TY_PTR,
    TY_RAWPTR,
    TY_STORE,
    TY_STR,
    TY_ULIT,
    TY_UNION,
    TY_VOID,
    from defs
];
use[N_APPLY, N_BIND, N_BOOL, N_CHAR, N_CONSTRAINT, N_FLOAT, N_IDENT, N_INT, N_MEMBER, N_OPDECL, N_STR from syntax];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_data,
    buf_int,
    buf_len,
    buf_mem,
    buf_new,
    cstr_addr,
    cstr_at,
    fe_alloc,
    fe_fn_begin,
    fe_fn_end,
    range_is,
    from rt
];
use[
    node_a,
    node_b,
    node_binding,
    node_c,
    node_con,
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
use[
    ty_default,
    ty_i64,
    ty_int,
    ty_is_agg,
    ty_psz,
    ty_ptr,
    ty_rawptr,
    ty_sig,
    ty_size,
    ty_str,
    ty_u64,
    from sigma::compiler::infrastructure::types::database
];
use[
    sema_module_prefixed,
    sema_module_script,
    sema_module_sym,
    sema_unit,
    from sigma::compiler::infrastructure::sema::modules
];
use[ctx_target_is from sigma::compiler::infrastructure::context::ctx];
use[call_target_decl, sema_entry_wrap, sema_timeline from sigma::compiler::features::timeline::check];
use[iface_op_index, store_iface_of, store_op_named from sigma::compiler::features::generics::check];
use[count_args, sema_main_decl, sema_zork_entry from sigma::compiler::core::hooks];
use[gen_stmt, gen_stmts, gset_G_depth from sigma::compiler::infrastructure::sigil::statements];
use[gget_G_data, gget_G_ginst, gset_G_uses_c from sigma::compiler::core::hooks];
use[
    call_void0,
    check_contract,
    e,
    ei,
    ety,
    ev,
    gget_G_fb,
    gget_G_term,
    gset_G_fb,
    gset_G_lbl,
    gset_G_term,
    i2,
    iaddr,
    iconv,
    ifield,
    iload,
    imm,
    ioffset,
    istore,
    ivload,
    ivstore,
    ln,
    loc_begin,
    nl,
    panic_msg_at,
    slot,
    tmp,
    trace_frame,
    trap_at,
    trap_path,
    widen_i64,
    from sigma::compiler::infrastructure::sigil::emit
];
use[gen_take_swap from sigma::compiler::features::ownership::lower];
use[asm_body_here, gen_asm_body, gen_raw_body from sigma::compiler::features::asm::lower];
use[gen_hooks, gen_module_inits from sigma::compiler::core::hooks];
use[gen_old_captures, gen_posts from sigma::compiler::features::contracts::lower];
use[gen_variant, payload_value, union_typed_addr from sigma::compiler::features::unions::lower];
use[gen_math_builtin from sigma::compiler::features::math::lower];
use[gen_simd_lane from sigma::compiler::features::simd::lower];
use[gen_in_one, gen_out from sigma::compiler::features::io::lower];
use[
    gen_addr,
    gen_expr,
    gen_index_addr,
    gen_instance,
    gen_slicing,
    gen_value_as,
    from sigma::compiler::features::expressions::lower
];
use[gset_G_ndefer, run_defers, set_onerror_value from sigma::compiler::features::defer::lower];
use[is_err_return from sigma::compiler::core::hooks];
use[gset_G_loopd from sigma::compiler::features::loops::lower];
use[ty_closure_any from sigma::compiler::features::closures::lower];
use[bind_init from sigma::compiler::features::bindings::ast];
use[apply_args, apply_callee, member_object from sigma::compiler::features::expressions::ast];
use[func_name, func_name_len, func_params from sigma::compiler::features::functions::ast];
use[
    effect_params,
    gen_abort_checks,
    gen_effect_args,
    gen_effect_entry,
    gen_effect_params,
    gen_perform,
    gen_perform_check,
    from sigma::compiler::features::effects::lower
];
use[effects_have_ops from sigma::compiler::features::effects::sets];

mut G_curfn: i64     = 0; // the function being generated
mut G_gret: i64      = 0; // return type of the current function
mut G_tmp: i64       = 0;
mut G_ab: i64        = 0; // the current function's entry-block allocas
mut G_funcs_gen: i64 = 0; // function definitions
mut G_gmain: i64     = 0; // the current function is main

const HP: i64 = 2199023255552; // 2 << 40: %p<n> parameters
const HV: i64 = 1099511627776; // 1 << 40: %v<n> local slots

// the sigIL name of a function or op
export func func_sym[fn: i64, owner: i64] return[i64] {
    expr b = buf_new[32];
    if[owner == 0 && node_src[fn] == 0 && range_is[func_name[fn], func_name_len[fn], "main"] == 1 && sema_entry_wrap[] == 1] {
        // the user's main under an entry that runs hooks / the timeline
        return cstr_addr["__sigma_user_main"];
    };
    if[owner == 0 && ((node_flags[fn] & F_FOREIGN) != 0 || ((node_flags[fn] & F_EXPORT) != 0 && sema_module_prefixed[node_src[fn]] == 0 && sema_module_script[node_src[fn]] == 0))] {
        /*
         * foreign functions and the root module's exports keep their C names
         * (book 26.3); an imported module's exports, and a script's, are
         * module API and are prefixed like the rest, so two modules may
         * export the same name
         */
        buf_mem[b, func_name[fn], func_name_len[fn]];
        return buf_cstr_copy[b];
    };
    // a function of another module: <module>.<name> (main stays main)
    if[(sema_module_prefixed[node_src[fn]] == 1) && (owner != 0 || range_is[func_name[fn], func_name_len[fn], "main"] == 0)] {
        buf_cstr[b, sema_module_sym[node_src[fn]]];
        buf_byte[b, 46];
    };
    if[owner != 0] {
        buf_mem[b, node_a[owner], node_b[owner]];
        buf_byte[b, 46];
    };
    buf_mem[b, func_name[fn], func_name_len[fn]];
    return buf_cstr_copy[b];
}

// the sigIL symbol of store sd's interface op table (book 17.13): beside
// its ops, <module>.<store>.__itab
export func itab_sym[sd: i64] return[i64] {
    expr b = buf_new[32];
    if[sema_module_prefixed[node_src[sd]] == 1] {
        buf_cstr[b, sema_module_sym[node_src[sd]]];
        buf_byte[b, 46];
    };
    buf_mem[b, node_a[sd], node_b[sd]];
    buf_cstr[b, ".__itab"];
    return buf_cstr_copy[b];
}

// the data of store sd's op table: one address per interface op, in the
// interface's order
export func gen_itab[sd: i64] {
    expr c = store_iface_of[sd];
    if[c == 0] {
        return;
    };
    expr d = gget_G_data[];
    buf_cstr[d, "data @"];
    buf_cstr[d, cstr_at[itab_sym[sd]]];
    buf_cstr[d, " = { "];
    mut first: i64 = 1;
    mut m: i64     = node_c[c];
    limit[m != 0] {
        if[node_kind[m] == N_OPDECL] {
            expr im = store_op_named[sd, func_name[m], func_name_len[m], count_args[func_params[m]]];
            if[first == 0] {
                buf_cstr[d, ", "];
            };
            set first = 0;
            if[im == 0] {
                buf_cstr[d, "i64 0"];
            } else {
                buf_cstr[d, "addr @"];
                buf_cstr[d, cstr_at[func_sym[im, sd]]];
            };
        };
        set m = node_next[m];
    };
    if[first == 1] {
        buf_cstr[d, "skip 8"];
    };
    buf_cstr[d, " }\n"];
}

// how a value of type t is passed: by address (store, array) or by value
export func param_sig[t: i64] return[cstr] {
    @unsafe {
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_STORE || k == TY_ARRAY] {
            return ty_sig[ty_ptr[t]];
        };
        if[k == TY_ULIT] {
            return "i64";
        };
        return ty_sig[t];
    };
}

// one function's code: what it builds besides its text lives in the
// function arena, emptied when it is done (core/rt fe_fn_begin)
export func gen_function[fn: i64, owner: i64] {
    fe_fn_begin[];
    gen_function_in[fn, owner];
    fe_fn_end[];
}

func gen_function_in[fn: i64, owner: i64] {
    expr asmb = asm_body_here[fn];
    if[asmb != 0] {
        gen_asm_body[fn, owner, asmb];
        return;
    };
    gset_G_fb[buf_new[8192]];
    loc_begin[node_src[fn], node_pos[fn]];
    gset_G_ab[buf_new[1024]];
    gset_G_tmp[0];
    gset_G_lbl[0];
    gset_G_term[0];
    gset_G_loopd[0];
    gset_G_gret[node_ty[fn]];
    set G_gmain = 0;
    if[owner == 0 && range_is[node_a[fn], node_b[fn], "main"] == 1 && sema_entry_wrap[] == 0] {
        set G_gmain = 1;
    };
    // header
    expr h = gget_G_funcs_gen[];
    if[G_gmain == 1] {
        buf_cstr[h, "pub func i64 @main("];
    } else {
        if[gget_G_ginst[] == 1 && sema_unit[] != 0] {
            // every module that uses an instance defines it (book 18.12.3)
            buf_cstr[h, "weak "];
        } elif[(node_flags[fn] & F_EXPORT) != 0 || sema_unit[] != 0] {
            // compiled alone, a module's functions are linked from others
            buf_cstr[h, "pub "];
        };
        buf_cstr[h, "func "];
        expr rt = gget_G_gret[];
        if[as_ty[rt].kind == TY_STORE || as_ty[rt].kind == TY_ARRAY] {
            buf_cstr[h, ty_sig[rt]];
        } else {
            buf_cstr[h, param_sig[rt]];
        };
        buf_cstr[h, " @"];
        buf_cstr[h, cstr_at[func_sym[fn, owner]]];
        buf_cstr[h, "("];
    };
    mut p: i64     = node_c[fn];
    mut first: i64 = 1;
    if[G_gmain == 1 && p == 0] {
        // a main without parameters still receives (argc, argv) from the
        // entry stub; the runtime keeps them for std/process/args
        buf_cstr[h, "i64 %argc, ptr(ptr(u8)) %argv"];
    };
    limit[p != 0] {
        expr ps = node_binding[p];
        expr pt = ty_h[ps.ty];
        if[first == 0] {
            buf_cstr[h, ", "];
        };
        set first = 0;
        buf_cstr[h, param_sig[pt]];
        buf_cstr[h, " %p"];
        buf_int[h, ps.id];
        set p = node_next[p];
    };
    if[G_gmain == 0] {
        gen_effect_params[h, fn, first];
    };
    buf_cstr[h, ") {\n@entry:\n"];
    if[G_gmain == 1] {
        if[node_c[fn] == 0] {
            buf_cstr[h, "    call void @__sigma_args_set(i64 %argc, ptr(ptr(u8)) %argv)\n"];
        } elif[node_next[node_c[fn]] != 0] {
            // main[argc, argv]: record the parameters under their own names
            expr a0 = node_binding[node_c[fn]];
            expr a1 = node_binding[node_next[node_c[fn]]];
            buf_cstr[h, "    call void @__sigma_args_set(i64 %p"];
            buf_int[h, a0.id];
            buf_cstr[h, ", "];
            buf_cstr[h, param_sig[ty_h[a1.ty]]];
            buf_cstr[h, " %p"];
            buf_int[h, a1.id];
            buf_cstr[h, ")\n"];
        };
    };
    // parameter slots: scalars are copied into a slot; aggregates are used
    // through the address they arrive with
    set p = node_c[fn];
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
    gen_effect_entry[fn];
    // globals whose initializers are not constants, and mixed-mode
    // top-level statements, run first in main
    if[G_gmain == 1] {
        gen_module_inits[];
    };
    // preconditions (book 17.2, runtime-checked mode: R011)
    gset_G_curfn[fn];
    gset_G_ndefer[0];
    gset_G_depth[0];
    mut pc: i64 = node_con[fn];
    if[(node_flags[fn] & F_CONTRACT_OFF) != 0] {
        set pc = 0;
    };
    limit[pc != 0] {
        if[range_is[node_a[pc], node_b[pc], "pre"] == 1] {
            expr pv = gen_expr[node_c[pc]];
            check_contract[pv, pc];
        } elif[range_is[node_a[pc], node_b[pc], "post"] == 1] {
            // old[...] values are taken before the body (book 17.7)
            gen_old_captures[node_c[pc]];
        };
        set pc = node_next[pc];
    };
    // the body
    expr body = node_e[fn];
    if[(node_flags[fn] & F_RAWBODY) != 0] {
        gen_raw_body[fn];
        buf_mem[h, buf_data[gget_G_ab[]], buf_len[gget_G_ab[]]];
        buf_mem[h, buf_data[gget_G_fb[]], buf_len[gget_G_fb[]]];
        buf_cstr[h, "}\n\n"];
        return;
    };
    gen_stmts[node_a[body], 1];
    if[gget_G_term[] == 0] {
        if[as_ty[gget_G_gret[]].kind == TY_VOID] {
            gen_posts[0];
        };
        run_defers[0, 0];
        ln[];
        if[G_gmain == 1] {
            e["ret i64 0\n"];
        } elif[as_ty[gget_G_gret[]].kind == TY_VOID] {
            e["ret void\n"];
        } else {
            e["halt\n"];
        };
        gset_G_term[1];
    };
    buf_mem[h, buf_data[gget_G_ab[]], buf_len[gget_G_ab[]]];
    buf_mem[h, buf_data[gget_G_fb[]], buf_len[gget_G_fb[]]];
    buf_cstr[h, "}\n\n"];
}

// the slot handle of a local/param symbol
export func sym_slot[s: ptr[symbol]] return[i64] {
    expr t = ty_h[s.ty];
    if[s.kind == SK_PARAM && ty_is_agg[t] == 1] {
        return HP +% s.id;
    };
    return HV +% s.id;
}

export func gen_return_value[v: i64] {
    expr h = gen_value_as[v, gget_G_gret[]];
    gen_posts[h];
    if[is_err_return[v] == 1] {
        // return Err[...]: a return trace starts here (book 23.5.1)
        trace_frame[v, 1];
    };
    if[is_err_return[v] == 1] {
        set_onerror_value[h, gget_G_gret[]];
    };
    run_defers[0, is_err_return[v]];
    set_onerror_value[0, 0];
    ln[];
    if[G_gmain == 1] {
        expr w = widen_i64[h, gget_G_gret[]];
        e["ret i64 "];
        ev[w];
    } else {
        e["ret "];
        ety[gget_G_gret[]];
        e[" "];
        ev[h];
    };
    nl[];
    gset_G_term[1];
}

export func gen_apply[n: i64] return[i64] {
    expr ak = node_f[n];
    expr t  = node_ty[n];
    if[ak == AK_SLICE] {
        return gen_slicing[n];
    };
    if[ak == AK_TAKE || ak == AK_SWAP] {
        return gen_take_swap[n, ak];
    };
    if[ak == AK_MATH] {
        return gen_math_builtin[n];
    };
    if[ak == AK_VLOAD || ak == AK_VSTORE] {
        expr va    = apply_args[n];
        expr vpt   = ty_default[node_ty[va]];
        expr vet   = as_ty[vpt].a;
        expr vaddr = gen_value_as[va, vpt];
        if[ak == AK_VLOAD] {
            return ivload[vet, vaddr];
        };
        ivstore[vet, gen_value_as[node_next[va], vet], vaddr];
        return 0;
    };
    if[ak == AK_DROP] {
        // drop[c] (book 31.1.1): the environment word back to the runtime heap
        expr da   = apply_args[n];
        expr dt   = ty_default[node_ty[da]];
        expr dv   = gen_expr[da];
        expr denv = iload[ty_rawptr[], ifield[dt, dv, 1]];
        ln[];
        e["call void @__sigma_free(ptr(void) "];
        ev[denv];
        e[")\n"];
        return 0;
    };
    if[ak == AK_BITCAST] {
        // bitcast[v, T] (book 7.9): the same bits as T
        expr ba  = apply_args[n];
        expr bst = ty_default[node_ty[ba]];
        expr bdt = node_e[n];
        if[ty_size[bst] != ty_size[bdt]] {
            // an address between i64 and a narrower pointer (arm32)
            expr w32 = ty_int[32, 0];
            if[ty_size[bst] == 8] {
                expr lo = iconv["trunc", bst, gen_value_as[ba, bst], w32];
                return iconv["bitcast", w32, lo, bdt];
            };
            expr bits = iconv["bitcast", bst, gen_value_as[ba, bst], w32];
            return iconv["zext", w32, bits, bdt];
        };
        return iconv["bitcast", bst, gen_value_as[ba, bst], bdt];
    };
    if[ak == AK_VIEW] {
        // view[p, n] (book 3.3.5): { p, n }
        expr va = apply_args[n];
        expr vp = gen_expr[va];
        expr vn = gen_value_as[node_next[va], ty_i64[]];
        expr vs = slot[ty_str[]];
        istore[ty_rawptr[], vp, ifield[ty_str[], vs, 0]];
        istore[ty_i64[], vn, ifield[ty_str[], vs, 1]];
        return vs;
    };
    if[ak == AK_RTCALL] {
        // a runtime refinement helper: i64 0 / 1
        expr ra = apply_args[n];
        if[node_e[n] == 5] {
            // __sigma_mkstr[p, n] -> { p, n }
            expr mp = gen_value_as[ra, ty_rawptr[]];
            expr ml = gen_value_as[node_next[ra], ty_i64[]];
            expr ms = slot[ty_str[]];
            istore[ty_rawptr[], mp, ifield[ty_str[], ms, 0]];
            istore[ty_i64[], ml, ifield[ty_str[], ms, 1]];
            return ms;
        };
        expr rd = tmp[];
        if[node_e[n] == 1] {
            expr iv = gen_value_as[ra, ty_i64[]];
            ln[];
            ev[rd];
            e[" = call i64 @__sigma_is_prime(i64 "];
            ev[iv];
            e[")\n"];
        } else {
            expr sv  = gen_value_as[ra, ty_str[]];
            expr dp  = iload[ty_rawptr[], ifield[ty_str[], sv, 0]];
            expr dl  = iload[ty_i64[], ifield[ty_str[], sv, 1]];
            expr dp8 = tmp[];
            ln[];
            ev[dp8];
            e[" = bitcast ptr(void) "];
            ev[dp];
            e[" to ptr(u8)\n"];
            ln[];
            ev[rd];
            if[node_e[n] == 2] {
                e[" = call i64 @__sigma_is_ascii(ptr(u8) "];
            } elif[node_e[n] == 3] {
                e[" = call i64 @__sigma_is_utf8(ptr(u8) "];
            } else {
                e[" = call i64 @__sigma_is_printable(ptr(u8) "];
            };
            ev[dp8];
            e[", i64 "];
            ev[dl];
            e[")\n"];
        };
        return i2["cne", ty_i64[], rd, imm[ty_i64[], 0]];
    };
    if[ak == AK_OLD] {
        return payload_value[sym_slot[as_sym[node_e[n]]], t];
    };
    if[ak == AK_LEN] {
        // len[x]
        expr lo  = apply_callee[n];
        expr lot = node_ty[lo];
        if[as_ty[lot].kind == TY_ARRAY] {
            return imm[t, as_ty[lot].b];
        };
        return iload[ty_i64[], ifield[ty_str[], gen_expr[lo], 1]];
    };
    if[ak == AK_INDEX] {
        expr lane = gen_simd_lane[n, apply_callee[n], apply_args[n]];
        if[lane >= 0] {
            return lane;
        };
        expr a = gen_index_addr[n];
        if[ty_is_agg[t] == 1] {
            return a;
        };
        return iload[t, a];
    };
    if[ak == AK_OUT] {
        gen_out[apply_args[n]];
        return 0 -% 1;
    };
    if[ak == AK_PRINT] {
        // io.print[a, b, ...]: io.out for each argument, in order. A run of
        // two or more arguments that cannot exit, panic or call (literals and
        // plain names) is gathered by the runtime and written once.
        mut pa: i64 = apply_args[n];
        limit[pa != 0] {
            if[out_plain[pa] == 1 && node_next[pa] != 0 && out_plain[node_next[pa]] == 1] {
                call_void0["__sigma_out_begin"];
                limit[pa != 0 && out_plain[pa] == 1] {
                    gen_out[pa];
                    set pa = node_next[pa];
                };
                call_void0["__sigma_out_flush"];
            } else {
                gen_out[pa];
                set pa = node_next[pa];
            };
        };
        return 0 -% 1;
    };
    if[ak == AK_IN] {
        return i2["cne", ty_i64[], gen_in_one[apply_args[n]], imm[ty_i64[], 0]];
    };
    if[ak == AK_SCAN] {
        // io.scan[p, q, ...]: io.in for each place; true when every one was read
        mut sa: i64  = apply_args[n];
        mut all: i64 = imm[ty_i64[], 1];
        limit[sa != 0] {
            expr okv = gen_in_one[sa];
            set all  = i2["and", ty_i64[], all, okv];
            set sa   = node_next[sa];
        };
        return i2["cne", ty_i64[], all, imm[ty_i64[], 0]];
    };
    if[ak == AK_PANIC] {
        // panic[msg]: the message on stderr, exit R012
        expr pa = apply_args[n];
        if[pa != 0] {
            expr sv  = gen_expr[pa];
            expr d0  = iload[ty_rawptr[], ifield[ty_str[], sv, 0]];
            expr l0  = iload[ty_i64[], ifield[ty_str[], sv, 1]];
            expr d08 = tmp[];
            ln[];
            ev[d08];
            e[" = bitcast ptr(void) "];
            ev[d0];
            e[" to ptr(u8)\n"];
            trap_at[node_src[n], node_pos[n]];
            if[gget_G_curfn[] != 0 && (node_flags[gget_G_curfn[]] & F_TRACK_CALLER) != 0 && ctx_target_is[TGT_ARM32] == 0] {
                // #[track_caller]: the location its caller recorded
                ln[];
                e["call void @__sigma_panic_msg_caller(ptr(u8) "];
                ev[d08];
                e[", i64 "];
                ev[l0];
                e[", i64 12)\n"];
            } else {
                panic_msg_at[d08, l0, 12];
            };
        } else {
            call_void0["__sigma_panic_explicit"];
        };
        ln[];
        e["halt\n"];
        gset_G_term[1];
        return 0 -% 1;
    };
    if[ak == AK_SIZEOF] {
        return imm[t, ty_size[node_e[n]]];
    };
    if[ak == AK_INSTANCE] {
        return gen_instance[n];
    };
    if[ak == AK_CALL] {
        return gen_call[n];
    };
    if[ak == AK_VARIANT] {
        return gen_variant[n, node_e[n], t, apply_args[n]];
    };
    return imm[ty_i64[], 0];
}

// a call to a #[track_caller] function (book 23.9) records where it is
// made, unless the caller is tracked too: then the outer site stands
func note_caller[n: i64] {
    expr cd = call_decl[n];
    if[cd == 0 || (node_flags[cd] & F_TRACK_CALLER) == 0 || ctx_target_is[TGT_ARM32] == 1] {
        return;
    };
    if[gget_G_curfn[] != 0 && (node_flags[gget_G_curfn[]] & F_TRACK_CALLER) != 0] {
        return;
    };
    expr path = trap_path[node_src[n]];
    if[path == 0] {
        return;
    };
    expr ph = iaddr[path];
    ln[];
    // the cells are thread-local in the runtime: set through it
    e["call void @__sigma_caller_set(ptr(u8) "];
    ev[ph];
    e[", i64 "];
    ei[node_pos[n]];
    e[")\n"];
}

// a direct, op, or indirect call
// the declaration of the function a direct call n names, or 0
export func call_decl[n: i64] return[i64] {
    if[node_kind[n] != N_APPLY || node_f[n] != AK_CALL] {
        return 0;
    };
    expr callee = apply_callee[n];
    if[node_kind[callee] == N_IDENT && node_e[callee] != 0 && node_binding[callee].kind == SK_FUNC] {
        return node_binding[callee].decl;
    };
    if[node_kind[callee] == N_MEMBER && node_f[callee] == AK_MODREF && node_e[callee] != 0 && node_binding[callee].kind == SK_FUNC] {
        return node_binding[callee].decl;
    };
    if[node_kind[callee] == N_APPLY && node_f[callee] == AK_FUNCREF && node_e[callee] != 0] {
        return node_binding[callee].decl;
    };
    if[node_kind[callee] == N_MEMBER && (node_f[callee] == AK_FUNCREF || node_f[callee] == AK_OPCALL) && node_e[callee] != 0] {
        return node_binding[callee].decl;
    };
    return 0;
}

// is n a direct call of a noalias function (a fresh result, book 29.4.5)?
export func call_noalias[n: i64] return[i64] {
    expr d = call_decl[n];
    if[d != 0 && (node_flags[d] & F_NOALIAS) != 0 && (node_flags[d] & F_FOREIGN) == 0] {
        return 1;
    };
    return 0;
}

// v (of pointer type t) tagged with a fresh alias group
export func tag_fresh[v: i64, t: i64, g: i64] return[i64] {
    expr od = tmp[];
    ln[];
    ev[od];
    e[" = prov "];
    e[param_sig[t]];
    e[" "];
    ev[v];
    e[", "];
    if[g > 0] {
        ei[g];
    } else {
        ei[od +% 1];
    };
    nl[];
    return od;
}

// the group of the fresh object a scrutinee holds: 0 when it is not known to
// be one, -1 for a direct noalias call (a group of its own), else the group of
// the immutable local it was bound to, so every unwrap of that local agrees
export func fresh_group[scrut: i64] return[i64] {
    if[call_noalias[scrut] == 1] {
        return 0 -% 1;
    };
    if[node_kind[scrut] == N_IDENT && node_e[scrut] != 0] {
        expr sy = node_binding[scrut];
        if[sy.kind == SK_LOCAL && (sy.flags & SF_MUT) == 0] {
            expr bd = sy.decl;
            if[bd != 0 && node_kind[bd] == N_BIND && bind_init[bd] != 0 && call_noalias[bind_init[bd]] == 1] {
                return 1073741824 +% sy.id;
            };
        };
    };
    return 0;
}

// the Ok payload at pp as a value; fresh when the call that produced it (or
// the immutable local holding it) is a noalias function's result and the
// payload is a pointer
export func fresh_payload[call: i64, pp: i64, pt: i64] return[i64] {
    @unsafe {
        expr v = payload_value[pp, pt];
        expr k = deref[bitcast[pt, rawptr], i64];
        if[k == TY_PTR || k == TY_RAWPTR] {
            expr g = fresh_group[call];
            if[g != 0] {
                if[g < 0] {
                    return tag_fresh[v, pt, 0];
                };
                return tag_fresh[v, pt, g];
            };
        };
        return v;
    };
}

export func gen_call[n: i64] return[i64] {
    @unsafe {
        expr callee = apply_callee[n];
        expr ct     = node_ty[callee];
        expr rt     = as_ty[ct].c;
        expr params = as_ty[ct].a;
        note_caller[n];
        // the arguments first, left to right (book 11.x); each takes at most
        // two slots (a str to C), plus one for an instance
        expr na           = count_args[apply_args[n]] *% 2 +% 1;
        expr hs           = fe_alloc[na *% 8];
        expr ts           = fe_alloc[na *% 8]; // each argument's type
        expr bvt          = fe_alloc[na *% 8]; // ... when passed as a C aggregate
        mut nh: i64       = 0;
        mut p: i64        = params;
        mut target: i64   = 0;
        mut cdecl: i64    = 0; // a foreign callee's declaration
        mut indirect: i64 = 0 -% 1;
        mut clov: i64     = 0 -% 1;
        mut evs: i64      = 0; // the handlers the callee is given (book 17.9.5)
        if[node_kind[callee] == N_MEMBER && node_f[callee] == AK_PERFORM] {
            set clov = gen_perform[callee];
        } elif[node_kind[callee] == N_MEMBER && node_f[callee] == AK_OPCALL && node_kind[node_binding[callee].owner] == N_CONSTRAINT] {
            // iv.op[args] on an interface value { self, table } (book 17.13):
            // the op's address from its table slot, self as the instance
            expr os                             = node_binding[callee];
            expr iv                             = gen_expr[member_object[callee]];
            set deref[bitcast[hs, rawptr], i64] = iload[ty_rawptr[], ifield[ty_closure_any[], iv, 0]];
            set deref[bitcast[ts, rawptr], i64] = ty_rawptr[];
            expr tbl                            = iload[ty_rawptr[], ifield[ty_closure_any[], iv, 1]];
            expr k = iface_op_index[
                os.owner,
                os.decl,
            ];
            set indirect = iload[
                ty_rawptr[],
                union_typed_addr[ioffset[tbl, imm[ty_i64[], k *% ty_psz[]]], ty_rawptr[]],
            ];
            set nh = 1;
            if[p != 0] {
                set p = as_ty[p].b;
            };
        } elif[node_kind[callee] == N_MEMBER && node_f[callee] == AK_OPCALL] {
            // inst.op[args]: the instance is the first argument
            expr os    = node_binding[callee];
            set target = func_sym[os.decl, os.owner];
            expr obj   = member_object[callee];
            expr ot    = node_ty[obj];
            if[as_ty[ot].kind == TY_PTR] {
                set deref[bitcast[hs, rawptr], i64] = gen_expr[obj];
            } else {
                set deref[bitcast[hs, rawptr], i64] = gen_addr[obj];
            };
            set nh = 1;
            if[p != 0] {
                set p = as_ty[p].b;
            };
        } elif[node_kind[callee] == N_IDENT && node_e[callee] != 0 && node_binding[callee].kind == SK_FUNC] {
            set target = func_sym[node_binding[callee].decl, 0];
            if[(node_flags[node_binding[callee].decl] & F_FOREIGN) != 0] {
                set cdecl = node_binding[callee].decl;
                if[(node_flags[cdecl] & F_INTERNC) == 0] {
                    gset_G_uses_c[1];
                };
            };
        } elif[node_kind[callee] == N_MEMBER && node_f[callee] == AK_MODREF && node_binding[callee].kind == SK_FUNC] {
            set target = func_sym[node_binding[callee].decl, 0];
            if[(node_flags[node_binding[callee].decl] & F_FOREIGN) != 0] {
                set cdecl = node_binding[callee].decl;
                gset_G_uses_c[1];
            };
        } elif[node_kind[callee] == N_APPLY && node_f[callee] == AK_FUNCREF] {
            // f[T][args]: the instance
            set target = func_sym[node_binding[callee].decl, 0];
        } elif[node_kind[callee] == N_MEMBER && node_f[callee] == AK_FUNCREF] {
            expr fs    = node_binding[callee];
            set target = func_sym[fs.decl, fs.owner];
            if[(node_flags[n] & F_RAW) != 0] {
                // a namespace store's op: a scratch instance stands in for self
                expr st0                            = fs.owner;
                set deref[bitcast[hs, rawptr], i64] = slot[node_ty[st0]];
                set nh                              = 1;
                if[p != 0] {
                    set p = as_ty[p].b;
                };
            };
        } elif[as_ty[ct].kind == TY_CLOSURE] {
            set clov = gen_expr[callee];
        } else {
            set indirect = gen_expr[callee];
        };
        mut a: i64 = apply_args[n];
        limit[a != 0] {
            mut pt: i64 = node_ty[a];
            if[p != 0] {
                set pt = as_ty[p].a;
                set p  = as_ty[p].b;
            };
            if[cdecl != 0 && as_ty[pt].kind == TY_STR] {
                // a str to C: struct { data, len } in two registers (book 26.2)
                expr sv                                        = gen_value_as[a, pt];
                set deref[bitcast[hs +% nh *% 8, rawptr], i64] = iload[ty_rawptr[], ifield[ty_str[], sv, 0]];
                set deref[bitcast[ts +% nh *% 8, rawptr], i64] = ty_rawptr[];
                set nh += 1;
                expr slen_addr                                 = union_typed_addr[ifield[ty_str[], sv, 1], ty_u64[]];
                set deref[bitcast[hs +% nh *% 8, rawptr], i64] = iload[ty_u64[], slen_addr];
                set deref[bitcast[ts +% nh *% 8, rawptr], i64] = ty_u64[];
            } elif[cdecl != 0 && (as_ty[pt].kind == TY_STORE || (as_ty[pt].kind == TY_UNION && ty_is_agg[pt] == 1))] {
                // a struct by value to C: the aggregate type, its address
                set deref[bitcast[hs +% nh *% 8, rawptr], i64]  = gen_expr[a];
                set deref[bitcast[ts +% nh *% 8, rawptr], i64]  = 0 -% 1;
                set deref[bitcast[bvt +% nh *% 8, rawptr], i64] = pt;
            } elif[as_ty[pt].kind == TY_STORE || as_ty[pt].kind == TY_ARRAY] {
                set deref[bitcast[hs +% nh *% 8, rawptr], i64] = gen_addr[a];
                set deref[bitcast[ts +% nh *% 8, rawptr], i64] = pt;
            } else {
                set deref[bitcast[hs +% nh *% 8, rawptr], i64] = gen_value_as[a, pt];
                set deref[bitcast[ts +% nh *% 8, rawptr], i64] = pt;
            };
            set nh += 1;
            set a = node_next[a];
        };
        // the call
        mut d: i64    = 0 -% 1;
        mut cenv: i64 = 0 -% 1;
        if[clov >= 0] {
            // closure: code and env out of the { code, env } pair
            expr cc      = iload[ty_rawptr[], ifield[ty_closure_any[], clov, 0]];
            set cenv     = iload[ty_rawptr[], ifield[ty_closure_any[], clov, 1]];
            set indirect = cc;
        };
        if[target != 0 && effects_have_ops[]] {
            set evs = effect_params[node_binding[callee].decl];
        };
        ln[];
        if[as_ty[rt].kind != TY_VOID] {
            set d = tmp[];
            ev[d];
            e[" = call "];
            if[as_ty[rt].kind == TY_STORE || as_ty[rt].kind == TY_ARRAY || as_ty[rt].kind == TY_UNION] {
                e[ty_sig[rt]];
            } else {
                e[param_sig[rt]];
            };
        } else {
            e["call void"];
        };
        if[indirect >= 0] {
            e[" ptr(func) "];
            ev[indirect];
        } else {
            e[" @"];
            e[cstr_at[target]];
        };
        e["("];
        if[cenv >= 0] {
            e["env ptr(void) "];
            ev[cenv];
            if[nh > 0] {
                e[", "];
            };
        };
        mut i: i64 = 0;
        limit[i < nh][i +%= 1] {
            if[i > 0] {
                e[", "];
            };
            expr at0 = deref[bitcast[ts +% i *% 8, rawptr], i64];
            if[at0 == 0 -% 1] {
                e[ty_sig[deref[bitcast[bvt +% i *% 8, rawptr], i64]]];
            } elif[at0 != 0] {
                e[param_sig[at0]];
            } elif[i == 0 && params != 0] {
                // the instance of an op call
                e[param_sig[as_ty[params].a]];
            } else {
                e["i64"];
            };
            e[" "];
            ev[deref[bitcast[hs +% i *% 8, rawptr], i64]];
        };
        if[evs != 0] {
            gen_effect_args[evs, nh];
        };
        e[")\n"];
        if[evs != 0] {
            gen_abort_checks[evs];
        } elif[node_kind[callee] == N_MEMBER && node_f[callee] == AK_PERFORM] {
            gen_perform_check[callee];
        };
        // A call of a `noalias` function yields a fresh object: tag the result
        // with a group of its own (the handle is unique in the function) so the
        // optimizer can tell it from every other pointer (book 29.4.5).
        if[d >= 0 && call_noalias[n] == 1 && (as_ty[rt].kind == TY_PTR || as_ty[rt].kind == TY_RAWPTR)] {
            return tag_fresh[d, rt, 0];
        };
        return d;
    };
}

// pub func i64 @main(): initialization, then the timeline, or the before
// hooks, the user's main, and the after hooks; main's i64 is the exit code
export func gen_entry[] {
    gset_G_fb[buf_new[4096]];
    loc_begin[0, 0];
    gset_G_ab[buf_new[512]];
    gset_G_tmp[0];
    gset_G_lbl[0];
    gset_G_term[0];
    gset_G_loopd[0];
    set G_gmain = 1;
    gset_G_curfn[0];
    gset_G_ndefer[0];
    gset_G_depth[0];
    gset_G_gret[ty_i64[]];
    expr h = gget_G_funcs_gen[];
    buf_cstr[h, "pub func i64 @main(i64 %argc, ptr(ptr(u8)) %argv) {\n@entry:\n"];
    buf_cstr[h, "    call void @__sigma_args_set(i64 %argc, ptr(ptr(u8)) %argv)\n"];
    expr zk = sema_zork_entry[];
    if[zk != 0] {
        // a zork handler takes over the runtime's panic path (book 23.9)
        expr zf = tmp[];
        ln[];
        ev[zf];
        e[" = copy ptr(func) @"];
        e[cstr_at[func_sym[zk, 0]]];
        e["\n"];
        ln[];
        e["store ptr(func) "];
        ev[zf];
        e[", ptr(ptr(func)) @__sigma_zork_fn\n"];
    };
    gen_module_inits[];
    mut code: i64 = imm[ty_i64[], 0];
    expr tl       = sema_timeline[];
    expr um       = sema_main_decl[];
    if[tl != 0] {
        mut st: i64 = node_a[node_a[tl]];
        limit[st != 0 && gget_G_term[] == 0] {
            expr sd = call_target_decl[st];
            if[sd != 0] {
                gen_hooks[sd, 1];
            };
            gen_stmt[st];
            if[sd != 0] {
                gen_hooks[sd, 2];
            };
            set st = node_next[st];
        };
    } elif[um != 0 && gget_G_term[] == 0] {
        gen_hooks[um, 1];
        ln[];
        // a user main[argc, argv] gets them from the wrapper
        mut uargs: i64 = buf_new[96];
        if[node_c[um] != 0] {
            expr ua1 = node_binding[node_next[node_c[um]]];
            buf_cstr[uargs, "i64 %argc, "];
            buf_cstr[uargs, param_sig[ty_h[ua1.ty]]];
            buf_cstr[uargs, " %argv"];
        };
        if[as_ty[node_ty[um]].kind == TY_VOID] {
            e["call void @__sigma_user_main("];
            buf_mem[gget_G_fb[], buf_data[uargs], buf_len[uargs]];
            e[")\n"];
        } else {
            set code = tmp[];
            ev[code];
            e[" = call i64 @__sigma_user_main("];
            buf_mem[gget_G_fb[], buf_data[uargs], buf_len[uargs]];
            e[")\n"];
        };
        gen_hooks[um, 2];
    };
    if[gget_G_term[] == 0] {
        ln[];
        e["ret i64 "];
        ev[code];
        e["\n"];
    };
    buf_mem[h, buf_data[gget_G_ab[]], buf_len[gget_G_ab[]]];
    buf_mem[h, buf_data[gget_G_fb[]], buf_len[gget_G_fb[]]];
    buf_cstr[h, "}\n\n"];
}

// shared state: reads of G_curfn from other modules
export func gget_G_curfn[] return[i64] {
    return G_curfn;
}

export func gset_G_curfn[v: i64] {
    set G_curfn = v;
}

// shared state: reads of G_gret from other modules
export func gget_G_gret[] return[i64] {
    return G_gret;
}

export func gset_G_gret[v: i64] {
    set G_gret = v;
}

// shared state: reads of G_tmp from other modules
export func gget_G_tmp[] return[i64] {
    return G_tmp;
}

export func gset_G_tmp[v: i64] {
    set G_tmp = v;
}

// shared state: reads of G_ab from other modules
export func gget_G_ab[] return[i64] {
    return G_ab;
}

export func gset_G_ab[v: i64] {
    set G_ab = v;
}

// shared state: reads of G_funcs_gen from other modules
export func gget_G_funcs_gen[] return[i64] {
    return G_funcs_gen;
}

export func gset_G_funcs_gen[v: i64] {
    set G_funcs_gen = v;
}

// shared state: reads of G_gmain from other modules
export func gget_G_gmain[] return[i64] {
    return G_gmain;
}

export func gset_G_gmain[v: i64] {
    set G_gmain = v;
}

// an io.print argument whose evaluation cannot leave the statement early:
// a literal or a plain name
func out_plain[a: i64] return[i64] {
    expr k = node_kind[a];
    return (k == N_STR || k == N_INT || k == N_FLOAT || k == N_CHAR || k == N_BOOL || k == N_IDENT) as i64;
}
