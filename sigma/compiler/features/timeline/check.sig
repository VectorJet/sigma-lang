/*
 * features/timeline/check — the execution graph (book 18.3).
 *
 * Top-level statements, hooks and the timeline are steps with "runs before"
 * edges; this checks the graph is acyclic and well formed.
 */

use[OPT_LIBRARY, SK_FUNC from defs];
use[N_APPLY, N_EXPRSTMT, N_FUNC, N_IDENT, N_IF, N_LIMIT, N_MATCH, N_OVER, N_SET, N_TIMELINE from syntax];
use[cstr_at, fe_alloc, fe_grow, opt_on, range_is from rt];
use[node_a, node_b, node_binding, node_c, node_con, node_e, node_kind, node_next from node];
use[as_sym, sym_some from records];
use[zork_reason, zork_ref from sigma::zork::context];
use[ty_void from sigma::compiler::infrastructure::types::database];
use[global_find, scope_mark, scope_reset from sigma::compiler::infrastructure::types::scope];
use[check_block_stmts, check_stmt, gset_G_fn_ret, gset_G_loop from sigma::compiler::core::hooks];
use[gget_G_modprog, gget_G_nslot, gset_G_nslot from sigma::compiler::core::hooks];
use[gget_G_modmode, gget_G_nmod, sema_module_prog from sigma::compiler::infrastructure::sema::modules];
use[msg_name, sem_err from sigma::compiler::infrastructure::sema::report];
use[gset_G_fn_mark from sigma::compiler::core::hooks];
use[gget_G_main, gget_G_zork, gset_G_fn from sigma::compiler::core::hooks];
use[exprstmt_expr from sigma::compiler::features::expressions::ast];
use[func_params from sigma::compiler::features::functions::ast];

mut G_hookcap: i64   = 0;
mut G_nhooks: i64    = 0;
mut G_hooks: i64     = 0;      // [function decl, kind, target decl]: kind 1 before, 2 after
mut G_timeline: i64  = 0;
mut G_top_nslot: i64 = 100000; // slots of top-level statements (in main's frame)

// a statement at module level (mixed-mode initialization)
export func is_top_stmt[n: i64] return[i64] {
    expr k = node_kind[n];
    if[k == N_SET || k == N_IF || k == N_LIMIT || k == N_OVER || k == N_MATCH || k == N_EXPRSTMT] {
        return 1;
    };
    return 0;
}

// check a top-level statement (or the timeline) as code of the module's
// initialization: its temporaries get slots of their own
export func check_top_stmt[n: i64, m: i64] {
    @unsafe {
        if[node_kind[n] == N_TIMELINE] {
            if[m != 0] {
                zork_ref["18.3"];
                zork_reason["timeline-placement"];
                sem_err["S006", n, "A timeline is declared in the root module"];
            } elif[G_timeline != 0] {
                zork_ref["18.3"];
                sem_err["C048", n, "A program has at most one timeline"];
            };
            set G_timeline = n;
        } elif[deref[bitcast[gget_G_modmode[] +% m *% 8, rawptr], i64] != 0] {
            zork_ref["18.2.2"];
            sem_err["C047", n, "Top-level statements run only in mixed-mode modules"];
        };
        expr mark = scope_mark[];
        gset_G_fn[n];
        gset_G_fn_ret[ty_void[]];
        gset_G_fn_mark[mark];
        gset_G_loop[0];
        gset_G_nslot[G_top_nslot];
        if[node_kind[n] == N_TIMELINE] {
            check_block_stmts[node_a[node_a[n]], 0];
        } else {
            check_stmt[n];
        };
        set G_top_nslot = gget_G_nslot[];
        scope_reset[mark];
        gset_G_fn[0];
    };
}

// hooks (-> before[main] / -> after[main]) and the timeline: one execution
// graph (book 18.3). C043 for a contradiction, C044 for a restated edge,
// C045 for a functional root program without its timeline.
export func check_entry_graph[] {
    @unsafe {
        set G_hooks   = fe_alloc[256 *% 24];
        set G_hookcap = 256;
        mut m: i64    = 0;
        limit[m < gget_G_nmod[]][m +%= 1] {
            mut it: i64 = node_a[sema_module_prog[m]];
            limit[it != 0] {
                if[node_kind[it] == N_FUNC] {
                    collect_hooks[it];
                };
                set it = node_next[it];
            };
        };
        // (a library compile, sigc --library, runs nothing: no timeline needed)
        if[deref[bitcast[gget_G_modmode[], rawptr], i64] == 2 && G_timeline == 0 && opt_on[OPT_LIBRARY] == 0] {
            zork_ref["18.2.3"];
            sem_err[
                "C045",
                deref[bitcast[gget_G_modprog[], rawptr], i64],
                "A functional root module needs exactly one timeline",
            ];
        };
        mut i: i64 = 0;
        limit[i < G_nhooks][i +%= 1] {
            expr hf   = deref[bitcast[G_hooks +% i *% 24, rawptr], i64];
            expr kind = deref[bitcast[G_hooks +% i *% 24 +% 8, rawptr], i64];
            expr tg   = deref[bitcast[G_hooks +% i *% 24 +% 16, rawptr], i64];
            if[hook_chain_depth[hf, 0] < 0] {
                sem_err[
                    "C043",
                    hf,
                    msg_name[
                        "Execution graph cycle: the hooks around '",
                        node_a[hf],
                        node_b[hf],
                        "' run around themselves",
                    ],
                ];
            } elif[is_graph_step[tg, 0] == 0] {
                zork_reason["hook-target"];
                sem_err[
                    "S006",
                    hf,
                    msg_name[
                        "The hook on '",
                        node_a[hf],
                        node_b[hf],
                        "' targets a function that is not a step of the execution graph (main, a timeline entry, or a hook; book 18.3)",
                    ],
                ];
            } elif[G_timeline != 0] {
                // hooks against the timeline's order
                expr pf = timeline_pos[hf];
                expr pt = timeline_pos[tg];
                if[pf >= 0 && pt >= 0] {
                    if[(kind == 1 && pf < pt) || (kind == 2 && pf > pt)] {
                        sem_err[
                            "C044",
                            hf,
                            msg_name[
                                "The hook on '",
                                node_a[hf],
                                node_b[hf],
                                "' restates an order the timeline already gives; state it once",
                            ],
                        ];
                    } else {
                        sem_err[
                            "C043",
                            hf,
                            msg_name[
                                "Execution graph cycle: the hook on '",
                                node_a[hf],
                                node_b[hf],
                                "' contradicts the timeline's order",
                            ],
                        ];
                    };
                };
            };
        };
    };
}

// is fn a step of the execution graph: main, a timeline entry, or itself
// a hook (of a step)?
export func is_graph_step[fn: i64, depth: i64] return[i64] {
    @unsafe {
        if[fn == 0 || depth > 256] {
            return 0;
        };
        if[G_timeline != 0 && timeline_pos[fn] >= 0] {
            return 1;
        };
        if[G_timeline == 0 && gget_G_main[] != 0 && as_sym[gget_G_main[]].decl == fn] {
            return 1;
        };
        mut i: i64 = 0;
        limit[i < G_nhooks][i +%= 1] {
            if[deref[bitcast[G_hooks +% i *% 24, rawptr], i64] == fn && is_graph_step[deref[bitcast[G_hooks +% i *% 24 +% 16, rawptr], i64], depth +% 1] == 1] {
                return 1;
            };
        };
        return 0;
    };
}

// how deep the hooks of fn nest, or -1 when they run around themselves
export func hook_chain_depth[fn: i64, depth: i64] return[i64] {
    @unsafe {
        if[depth > G_nhooks] {
            return 0 -% 1;
        };
        mut i: i64 = 0;
        limit[i < G_nhooks][i +%= 1] {
            if[deref[bitcast[G_hooks +% i *% 24, rawptr], i64] == fn && hook_chain_depth[deref[bitcast[G_hooks +% i *% 24 +% 16, rawptr], i64], depth +% 1] < 0] {
                return 0 -% 1;
            };
        };
        return depth;
    };
}

export func collect_hooks[fn: i64] {
    @unsafe {
        mut c: i64 = node_con[fn];
        limit[c != 0] {
            mut kind: i64 = 0;
            if[range_is[node_a[c], node_b[c], "before"] == 1] {
                set kind = 1;
            } elif[range_is[node_a[c], node_b[c], "after"] == 1] {
                set kind = 2;
            };
            if[kind != 0] {
                expr tg     = node_c[c];
                mut td: i64 = 0;
                if[tg != 0] {
                    expr ts = global_find[cstr_at[node_a[tg]], node_b[tg]];
                    if[sym_some[ts] && ts.kind == SK_FUNC] {
                        set td = ts.decl;
                    };
                };
                if[td == 0] {
                    zork_ref["18.3"];
                    zork_reason["hook-signature"];
                    sem_err["S006", c, "An execution hook names the function it runs around"];
                } elif[func_params[fn] != 0] {
                    zork_reason["hook-signature"];
                    sem_err["S006", fn, "A hook function takes no parameters"];
                } else {
                    if[G_nhooks >= G_hookcap] {
                        set G_hooks   = fe_grow[G_hooks, G_hookcap *% 24];
                        set G_hookcap = G_hookcap *% 2;
                    };
                    set deref[bitcast[G_hooks +% G_nhooks *% 24, rawptr], i64]       = fn;
                    set deref[bitcast[G_hooks +% G_nhooks *% 24 +% 8, rawptr], i64]  = kind;
                    set deref[bitcast[G_hooks +% G_nhooks *% 24 +% 16, rawptr], i64] = td;
                    set G_nhooks += 1;
                };
            };
            set c = node_next[c];
        };
    };
}

// the index of the timeline entry that calls fn, or -1
export func timeline_pos[fn: i64] return[i64] {
    mut i: i64  = 0;
    mut st: i64 = node_a[node_a[G_timeline]];
    limit[st != 0] {
        if[call_target_decl[st] == fn && fn != 0] {
            return i;
        };
        set i += 1;
        set st = node_next[st];
    };
    return 0 -% 1;
}

// the function a statement `f[]` calls, or 0
export func call_target_decl[st: i64] return[i64] {
    mut x: i64 = st;
    if[node_kind[x] == N_EXPRSTMT] {
        set x = exprstmt_expr[x];
    };
    if[x == 0 || node_kind[x] != N_APPLY] {
        return 0;
    };
    expr cl = node_a[x];
    if[node_kind[cl] == N_IDENT && node_e[cl] != 0 && node_binding[cl].kind == SK_FUNC] {
        return node_binding[cl].decl;
    };
    return 0;
}

// for gen: is main wrapped by an entry that runs hooks or a timeline, or
// installs a zork handler?
export func sema_entry_wrap[] return[i64] {
    if[G_timeline != 0 || G_nhooks != 0 || gget_G_zork[] != 0] {
        return 1;
    };
    return 0;
}

export func sema_timeline[] return[i64] {
    return G_timeline;
}

export func sema_hook_count[] return[i64] {
    return G_nhooks;
}

export func sema_hook_fn[i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[G_hooks +% i *% 24, rawptr], i64];
    };
}

export func sema_hook_kind[i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[G_hooks +% i *% 24 +% 8, rawptr], i64];
    };
}

export func sema_hook_target[i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[G_hooks +% i *% 24 +% 16, rawptr], i64];
    };
}
