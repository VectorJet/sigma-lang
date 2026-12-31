// infrastructure/sema/driver — the passes of semantic analysis and their order:
// collect, resolve, check each item, then pending generic instances.

use[F_ZORK, SF_CHECKED from defs];
use[N_COMPTIME, N_ERRSET, N_FOREIGN, N_FUNC, N_MODE, N_OPDECL, N_RETURN, N_STORE, N_SYNTAX, N_TIMELINE from syntax];
use[range_is from rt];
use[node_a, node_con, node_e, node_flags, node_kind, node_next, node_src, node_symbol from node];
use[as_ty, sym_some, ty_h from records];
use[zork_reason, zork_ref from sigma::zork::context];
use[zork_error_count from sigma::zork::zork];
use[mode_name, mode_name_len from sigma::compiler::features::use::ast];
use[sem_use from sigma::compiler::features::use::check];
use[cur_module, set_cur_module from sigma::compiler::infrastructure::types::scope];
use[
    gget_G_defer,
    gget_G_fn_ret,
    gget_G_loop,
    gset_G_defer,
    gset_G_fn_ret,
    gset_G_loop,
    from sigma::compiler::infrastructure::sema::statements
];
use[
    gget_G_modext,
    gget_G_modmode,
    gget_G_nmod,
    gget_G_unit,
    sema_add_module,
    sema_order_at,
    from sigma::compiler::infrastructure::sema::modules
];
use[sem_err from sigma::compiler::infrastructure::sema::report];
use[drop_other_arch from sigma::compiler::features::asm::check];
use[foreign_pass from sigma::compiler::features::interop::check];
use[check_entry_graph, check_top_stmt, is_top_stmt from sigma::compiler::features::timeline::check];
use[comptime_consts, derives_wait, run_derives from sigma::compiler::features::comptime::check];
use[ext_check_decl from sigma::compiler::features::comptime::generate];
use[
    ev_check_listener,
    ev_checked,
    ev_declared,
    ev_done,
    ev_is_listener,
    from sigma::compiler::features::comptime::events
];
use[check_pending_instances, is_generic_decl from sigma::compiler::features::generics::check];
use[inject_complex from sigma::compiler::features::math::check];
use[gget_G_fn_mark, gset_G_fn_mark from sigma::compiler::features::expressions::check];
use[
    check_function,
    check_main,
    check_zork_handler,
    func_signature,
    gget_G_fn,
    gset_G_fn,
    from sigma::compiler::features::functions::check
];
use[
    check_deferred_defaults,
    enum_check_recursion,
    set_defer_defaults,
    store_layout,
    from sigma::compiler::features::declarations::layout
];
use[enum_finalize, enum_prepare, is_enum_store from sigma::compiler::features::enums::model];
use[sem_collect, sem_resolve from sigma::compiler::features::declarations::resolve];
use[profile_check_cycles from sigma::compiler::features::profiles::check];
use[cte_run_pending from sigma::compiler::core::hooks];
use[func_body, func_params from sigma::compiler::features::functions::ast];
use[effect_handled, effect_set_handled, effects_begin from sigma::compiler::features::effects::infer];
use[effect_grants_reset, effects_check from sigma::compiler::features::effects::check];

mut G_in_post: i64 = 0; // checking a postcondition: old[...] is allowed
mut G_modprog: i64 = 0; // MAX_MODS N_PROGRAM nodes
mut G_nslot: i64   = 0; // local slots allocated in the current function
mut G_prog: i64    = 0;

// Pass 3: lay out one declaration. Generic declarations are deferred until
// an instance exists; enum stores need their variants before ordinary stores.
export func sema_layout_item[it: i64] {
    guard[is_generic_decl[it] == 0] else {
        return;
    };
    if[node_kind[it] == N_STORE && is_enum_store[it] == 1] {
        enum_prepare[it];
        // a variant payload that leads back to the store by value is S094
        enum_check_recursion[it];
        return;
    };
    if[node_kind[it] == N_ERRSET] {
        enum_prepare[it];
        return;
    };
    if[node_kind[it] == N_STORE] {
        store_layout[it];
    };
}

// Dispatch one declaration in a semantic pass. Each early case owns its
// complete behavior, leaving the pass loop itself as a shallow traversal.
export func sema_pass_item[it: i64, which: i64, module: i64] {
    guard[!(which == 1 && node_kind[it] == N_STORE && node_con[it] != 0)] else {
        // derive[G]: collect the store, then splice generated declarations
        sem_collect[it];
        if[derives_wait[it] == 0] {
            run_derives[it, 0];
        };
        return;
    };
    if[which == 4 && node_kind[it] == N_STORE && node_con[it] != 0 && derives_wait[it] == 1] {
        // an imported generator, or imported field types: imports are bound
        run_derives[it, 1];
    };
    guard[!((which == 1 || which == 4) && node_kind[it] == N_COMPTIME)] else {
        comptime_consts[it, which];
        return;
    };
    guard[node_kind[it] != N_FOREIGN] else {
        foreign_pass[it, which];
        return;
    };
    if[which == 1 && ev_is_listener[it] == 1] {
        // comptime on[...] G; (book 22.16): checked here, run at events
        ev_check_listener[it];
        return;
    };
    if[ev_is_listener[it] == 1] {
        return;
    };
    if[node_kind[it] == N_SYNTAX] {
        // syntax ... => G; (book 22.17): G must be a generator
        if[which == 1] {
            ext_check_decl[it];
        };
        return;
    };
    if[which == 1] {
        sem_collect[it];
        if[node_kind[it] == N_STORE || node_kind[it] == N_FUNC] {
            // on[store] / on[func] listeners of the module (22.16)
            ev_declared[it];
        };
    } elif[which == 2] {
        sem_use[it];
    } elif[which == 3] {
        sema_layout_item[it];
    } elif[which == 4] {
        if[is_generic_decl[it] == 0] {
            sem_resolve[it];
        };
    } elif[is_top_stmt[it] == 1 || node_kind[it] == N_TIMELINE] {
        check_top_stmt[it, module];
    } elif[is_generic_decl[it] == 0] {
        sem_check_item[it];
    };
}

/*
 * run one pass (1 collect, 2 use, 3 layout, 4 resolve, 5 check) over
 * every module's declarations, in import order: a module's imports have
 * their export tables before the module resolves against them
 * Apply enum discriminants after pass 4 has resolved module constants.
 */
export func sema_finalize_enums[] {
    @unsafe {
        mut oi: i64 = 0;
        limit[oi < gget_G_nmod[]][oi +%= 1] {
            expr m = sema_order_at[oi];
            set_cur_module[m];
            mut it: i64 = node_a[deref[bitcast[G_modprog +% m *% 8, rawptr], i64]];
            limit[it != 0] {
                if[is_generic_decl[it] == 0 && (node_kind[it] == N_ERRSET || (node_kind[it] == N_STORE && is_enum_store[it] == 1))] {
                    enum_finalize[it];
                };
                set it = node_next[it];
            };
        };
        set_cur_module[0];
    };
}

export func sema_pass[which: i64] {
    @unsafe {
        mut oi: i64 = 0;
        limit[oi < gget_G_nmod[]][oi +%= 1] {
            expr m = sema_order_at[oi];
            set_cur_module[m];
            mut it: i64 = node_a[deref[bitcast[G_modprog +% m *% 8, rawptr], i64]];
            if[which == 5 && deref[bitcast[gget_G_modext[] +% m *% 8, rawptr], i64] == 1] {
                // read from its interface: checked when it was compiled; the
                // bodies it carries are checked on demand (book 18.12)
                set it = 0;
            };
            limit[it != 0] {
                sema_pass_item[it, which, m];
                set it = node_next[it];
            };
        };
        set_cur_module[0];
    };
}

export func sema_mode_item[mm: i64, mi: i64] {
    @unsafe {
        guard[node_kind[mi] == N_MODE] else {
            return;
        };
        guard[range_is[mode_name[mi], mode_name_len[mi], "classic"] != 1] else {
            set deref[bitcast[gget_G_modmode[] +% mm *% 8, rawptr], i64] = 1;
            return;
        };
        guard[range_is[mode_name[mi], mode_name_len[mi], "functional"] != 1] else {
            set deref[bitcast[gget_G_modmode[] +% mm *% 8, rawptr], i64] = 2;
            return;
        };
        guard[range_is[mode_name[mi], mode_name_len[mi], "mixed"] != 1] else {
            set deref[bitcast[gget_G_modmode[] +% mm *% 8, rawptr], i64] = 0;
            return;
        };
        zork_reason["module-mode"];
        sem_err["S006", mi, "A module mode is classic, mixed, or functional"];
    };
}

export func sema_set_module_mode[mm: i64] {
    @unsafe {
        set deref[bitcast[gget_G_modmode[] +% mm *% 8, rawptr], i64] = 1;
        mut mi: i64                                                  = node_a[deref[bitcast[G_modprog +% mm *% 8, rawptr], i64]];
        limit[mi != 0] {
            sema_mode_item[mm, mi];
            set mi = node_next[mi];
        };
    };
}

export func sema_run[prog: i64] return[i64] {
    set G_prog = prog;
    effects_begin[];
    effect_grants_reset[];
    if[gget_G_nmod[] == 0] {
        sema_add_module[prog, "main"];
    };
    // module modes (book 18.2): classic unless the module says otherwise
    mut mm: i64 = 0;
    limit[mm < gget_G_nmod[]][mm +%= 1] {
        sema_set_module_mode[mm];
    };
    inject_complex[];
    drop_other_arch[];
    sema_pass[1];
    sema_pass[2];
    set_defer_defaults[1];
    sema_pass[3];
    set_defer_defaults[0];
    sema_pass[4];
    sema_finalize_enums[];
    check_deferred_defaults[];
    if[zork_error_count[] == 0] {
        // on[done] listeners (book 22.16): every declaration is known;
        // what they add is collected, laid out and resolved too, and
        // checked with every other body in pass 5
        ev_done[];
    };
    if[zork_error_count[] > 0] {
        return 1;
    };
    sema_pass[5];
    // no_recursion (book 17.9.3): the unit's call cycles, every body checked
    profile_check_cycles[];
    if[zork_error_count[] == 0] {
        // on[checked] listeners (book 22.16): every body is checked
        ev_checked[];
    };
    if[gget_G_unit[] != 1] {
        // the execution graph is the program's: its root checks it
        check_entry_graph[];
    };
    check_pending_instances[];
    if[zork_error_count[] == 0] {
        cte_run_pending[];
    };
    check_main[];
    if[zork_error_count[] == 0] {
        // effect sets (book 17.9.4): every body and instance is checked
        effects_check[];
    };
    if[zork_error_count[] > 0] {
        return 1;
    };
    return 0;
}

// one declaration's bodies (pass 5)
export func sem_check_item[it: i64] {
    expr k = node_kind[it];
    if[k == N_RETURN] {
        // a fragment's top-level `return` (book 10.4): module-level code has
        // no function to return from, so it is a diagnostic (S124)
        zork_ref["10.4"];
        sem_err["S124", it, "return used outside a function"];
        return;
    };
    if[k == N_FUNC && func_body[it] != 0] {
        check_function[it, 0];
    };
    if[k == N_STORE] {
        if[(node_flags[it] & F_ZORK) != 0] {
            check_zork_handler[it];
        };
        mut m: i64 = func_params[it];
        limit[m != 0] {
            if[(node_kind[m] == N_OPDECL || node_kind[m] == N_FUNC) && node_e[m] != 0] {
                check_function[m, it];
            };
            set m = node_next[m];
        };
    };
}

// check a function's body now (CTE needs it before pass 5 reaches it);
// the state of whatever is being checked is kept
export func sema_ensure_checked[fn: i64] {
    expr fs = node_symbol[fn];
    if[!sym_some[fs] || func_body[fn] == 0 || (fs.flags & SF_CHECKED) != 0] {
        return;
    };
    if[ty_h[fs.ty] == 0] {
        set fs.ty = as_ty[func_signature[fn, 0]];
    };
    expr s_fn    = gget_G_fn[];
    expr s_ret   = gget_G_fn_ret[];
    expr s_mark  = gget_G_fn_mark[];
    expr s_loop  = gget_G_loop[];
    expr s_nslot = G_nslot;
    expr s_post  = G_in_post;
    expr s_mod   = cur_module[];
    expr s_hand  = effect_handled[];
    expr s_defer = gget_G_defer[];
    effect_set_handled[0];
    gset_G_defer[0];
    set_cur_module[node_src[fn]];
    mut owner: i64 = 0;
    if[fs.owner != 0] {
        set owner = fs.owner;
    };
    check_function[fn, owner];
    set_cur_module[s_mod];
    gset_G_fn[s_fn];
    gset_G_fn_ret[s_ret];
    gset_G_fn_mark[s_mark];
    gset_G_loop[s_loop];
    effect_set_handled[s_hand];
    gset_G_defer[s_defer];
    set G_nslot   = s_nslot;
    set G_in_post = s_post;
}

// shared state: reads of G_nslot from other modules
export func gget_G_nslot[] return[i64] {
    return G_nslot;
}

export func gset_G_nslot[v: i64] {
    set G_nslot = v;
}

// shared state: reads of G_modprog from other modules
export func gget_G_modprog[] return[i64] {
    return G_modprog;
}

export func gset_G_modprog[v: i64] {
    set G_modprog = v;
}

// shared state: reads of G_in_post from other modules
export func gget_G_in_post[] return[i64] {
    return G_in_post;
}

export func gset_G_in_post[v: i64] {
    set G_in_post = v;
}
