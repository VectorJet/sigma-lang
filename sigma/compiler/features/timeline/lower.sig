// features/timeline/lower — module initialization, hooks and the timeline in sigIL.

use[TY_SYM, TY_VOID from defs];
use[N_BIND from syntax];
use[buf_cstr, buf_data, buf_len, buf_mem, buf_new, cstr_at from rt];
use[node_a, node_d, node_kind, node_next, node_symbol, node_ty from node];
use[as_sym, as_ty, ty_h from records];
use[ty_void from sigma::compiler::infrastructure::types::database];
use[
    sema_module_count,
    sema_module_ext,
    sema_module_prog,
    sema_module_sym,
    sema_order_at,
    sema_unit,
    from sigma::compiler::infrastructure::sema::modules
];
use[
    is_top_stmt,
    sema_hook_count,
    sema_hook_fn,
    sema_hook_kind,
    sema_hook_target,
    sema_timeline,
    timeline_pos,
    from sigma::compiler::features::timeline::check
];
use[gen_stmt, gset_G_depth from sigma::compiler::infrastructure::sigil::statements];
use[
    e,
    ev,
    gget_G_fb,
    gget_G_term,
    gset_G_fb,
    gset_G_lbl,
    gset_G_term,
    iaddr,
    ln,
    loc_begin,
    tmp,
    from sigma::compiler::infrastructure::sigil::emit
];
use[gset_G_ndefer from sigma::compiler::features::defer::lower];
use[gset_G_loopd from sigma::compiler::features::loops::lower];
use[gen_init from sigma::compiler::features::bindings::lower];
use[
    func_sym,
    gget_G_ab,
    gget_G_funcs_gen,
    gset_G_ab,
    gset_G_curfn,
    gset_G_gmain,
    gset_G_gret,
    gset_G_tmp,
    param_sig,
    from sigma::compiler::features::functions::lower
];
use[global_is_static, global_sym from sigma::compiler::features::declarations::lower];
use[bind_init from sigma::compiler::features::bindings::ast];

/*
 * every module's initialization, imported modules first (book 18.2.2: a
 * module initializes after the modules it imports, in the import order of
 * book 18.6): globals whose initializers are not constants and top-level
 * statements, in text order
 */
export func gen_module_inits[] {
    if[sema_unit[] != 0] {
        // separate compilation (book 18.12): each imported module's own
        // initializer, in import order, before the root's (only the root's
        // main calls this; a module's __init holds its own part)
        if[sema_unit[] == 2] {
            mut ui: i64 = 0;
            limit[ui < sema_module_count[]][ui +%= 1] {
                expr um = sema_order_at[ui];
                if[um != 0 && sema_module_ext[um] == 1] {
                    ln[];
                    e["call void @"];
                    e[sema_module_sym[um]];
                    e[".__init()\n"];
                };
            };
        };
        gen_inits_of[0];
        return;
    };
    mut oi: i64 = 0;
    limit[oi < sema_module_count[]][oi +%= 1] {
        gen_inits_of[sema_order_at[oi]];
    };
}

// one module's initialization: non-constant global initializers and
// mixed-mode top-level statements, in text order
export func gen_inits_of[gm: i64] {
    mut it: i64 = node_a[sema_module_prog[gm]];
    limit[it != 0] {
        if[node_kind[it] == N_BIND && node_d[it] != 0 && node_symbol[it].ty.kind != TY_SYM && global_is_static[it] == 0] {
            expr gs = node_symbol[it];
            gen_init[iaddr[global_sym[gs]], ty_h[gs.ty], bind_init[it]];
        } elif[is_top_stmt[it] == 1 && gget_G_term[] == 0] {
            gen_stmt[it];
        };
        set it = node_next[it];
    };
}

// a module compiled alone (book 18.12): its initialization as a function
// the root's main calls in import order
export func gen_unit_init[] {
    gen_unit_init_of[0];
    // a unit of several modules: each one's own initialization
    mut mem: i64 = 1;
    limit[mem < sema_module_count[]][mem +%= 1] {
        if[sema_module_ext[mem] == 0] {
            gen_unit_init_of[mem];
        };
    };
}

func gen_unit_init_of[m: i64] {
    gset_G_fb[buf_new[4096]];
    loc_begin[0, 0];
    gset_G_ab[buf_new[512]];
    gset_G_tmp[0];
    gset_G_lbl[0];
    gset_G_term[0];
    gset_G_loopd[0];
    gset_G_gmain[0];
    gset_G_curfn[0];
    gset_G_ndefer[0];
    gset_G_depth[0];
    gset_G_gret[ty_void[]];
    expr h = gget_G_funcs_gen[];
    buf_cstr[h, "pub func void @"];
    buf_cstr[h, sema_module_sym[m]];
    buf_cstr[h, ".__init() {\n@entry:\n"];
    gen_inits_of[m];
    if[gget_G_term[] == 0] {
        ln[];
        e["ret void\n"];
    };
    buf_mem[h, buf_data[gget_G_ab[]], buf_len[gget_G_ab[]]];
    buf_mem[h, buf_data[gget_G_fb[]], buf_len[gget_G_fb[]]];
    buf_cstr[h, "}\n\n"];
}

// call the hooks of one kind (1 before, 2 after) around step `tg` that the
// timeline does not list; each hook is a step with hooks of its own
export func gen_hooks[tg: i64, kind: i64] {
    mut i: i64 = 0;
    limit[i < sema_hook_count[]][i +%= 1] {
        expr hf = sema_hook_fn[i];
        if[sema_hook_kind[i] == kind && sema_hook_target[i] == tg && (sema_timeline[] == 0 || timeline_pos[hf] < 0)] {
            gen_hooks[hf, 1];
            expr hrt = node_ty[hf];
            ln[];
            if[hrt != 0 && as_ty[hrt].kind != TY_VOID] {
                ev[tmp[]];
                e[" = call "];
                e[param_sig[hrt]];
                e[" @"];
            } else {
                e["call void @"];
            };
            e[cstr_at[func_sym[hf, 0]]];
            e["()\n"];
            gen_hooks[hf, 2];
        };
    };
}
