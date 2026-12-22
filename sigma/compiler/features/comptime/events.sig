/*
 * features/comptime/events — compiler events (book 22.16).
 *
 * `comptime on[event] G;` runs generator G when the compiler reaches an
 * event in the listener's module, and splices what G returns:
 *
 *   on[store]  each store the module declares, once it is collected: G[S]
 *   on[func]   each function the module declares (not generators): G[f]
 *   on[done]   the whole module, once every declaration is known (collected,
 *              laid out, resolved) and before any body is checked: G[];
 *              what it returns is collected, laid out and resolved too,
 *              and its bodies are checked with all the others
 *
 * A listener sees its own module's events, and, when it is exported, the
 * events of every module that uses its module (importing opts in); its
 * generator is its own module's, the declarations it sees the importer's.
 * Events fire for handwritten declarations only: code a generator injects
 * fires none (so listeners cannot feed each other without end), and
 * neither do the compiler's own declarations (no source position). Nothing is
 * kept between events: each run is an ordinary generator call.
 */

// is item it a listener (comptime on[...] G;)?
use[AK_CODE, CODE_DECLS, F_COMPTIME, F_EXPORT, F_PLACEHOLDER, PH_SEMANTIC from defs];
use[N_ATTR, N_FUNC, N_IDENT, N_STORE, N_USE from syntax];
use[cstr_addr, cstr_at, fe_alloc, mem_eq, range_is from rt];
use[
    node_a,
    node_b,
    node_c,
    node_clone,
    node_d,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_pos,
    node_prov,
    node_set_a,
    node_set_b,
    node_set_e,
    node_set_f,
    node_set_next,
    node_src,
    from node
];
use[zork_source_iface from sigma::zork::sources];
use[zork_ref from sigma::zork::context];
use[list_append from sigma::compiler::infrastructure::parser::cursor];
use[listeners_parsed from sigma::compiler::infrastructure::parser::program];
use[use_module from sigma::compiler::features::use::ast];
use[ty_array, ty_code from sigma::compiler::infrastructure::types::database];
use[cur_module, set_cur_module from sigma::compiler::infrastructure::types::scope];
use[gget_G_modprog, sema_ensure_checked, sema_pass_item from sigma::compiler::core::hooks];
use[gget_G_nmod, sema_module_prog from sigma::compiler::infrastructure::sema::modules];
use[msg_name, sem_err from sigma::compiler::infrastructure::sema::report];
use[ctx_inject_after, ctx_provenance, ctx_stamp from sigma::compiler::infrastructure::context::inject];
use[module_decl from sigma::compiler::features::comptime::check];
use[
    gen_call_code,
    gen_is_generator,
    gen_target_module,
    gget_G_gen_cat,
    from sigma::compiler::features::comptime::generate
];
use[set_ty from sigma::compiler::features::expressions::check];
use[count_args from sigma::compiler::features::functions::check];
use[vec_at, vec_len, vec_new, vec_push from util];

export func ev_is_listener[it: i64] return[i64] {
    if[it == 0 || node_kind[it] != N_ATTR || (node_flags[it] & F_COMPTIME) == 0] {
        return 0;
    };
    return range_is[node_a[it], node_b[it], "on"];
}

// does listener l listen for event word w?
export func ev_is[l: i64, w_text: cstr] return[i64] {
    expr e = node_c[l];
    if[e == 0] {
        return 0;
    };
    return range_is[node_a[e], node_b[e], w_text];
}

// the generator listener l of module owner names, or 0 (S062 reported)
export func ev_generator[l: i64, owner: i64] return[i64] {
    expr gn = node_d[l];
    if[gn == 0 || node_kind[gn] != N_IDENT] {
        zork_ref["22.16"];
        sem_err["S062", l, "comptime on[...] names a generator of this module"];
        return 0;
    };
    expr save = cur_module[];
    set_cur_module[owner];
    expr g = module_decl[node_a[gn], node_b[gn]];
    set_cur_module[save];
    if[gen_is_generator[g] == 0] {
        zork_ref["22.16"];
        sem_err[
            "S062",
            gn,
            msg_name[
                "comptime on[...]: '",
                node_a[gn],
                node_b[gn],
                "' is not a generator of this module",
            ],
        ];
        return 0;
    };
    return g;
}

// an event word that is not one of the events is S110 (at collect time)
export func ev_check_listener[l: i64] {
    if[ev_is[l, "store"] == 1 || ev_is[l, "func"] == 1 || ev_is[l, "done"] == 1 || ev_is[l, "checked"] == 1] {
        return;
    };
    zork_ref["22.16"];
    sem_err["S110", l, "comptime on[...] listens for store, func, done or checked"];
}

/*
 * pass 1 reached declaration it of the module: every on[store] / on[func]
 * listener of the module runs on it, and what it returns follows it.
 * Returns the last node spliced (or it).
 */
export func ev_declared[it: i64] return[i64] {
    expr event: cstr = cstr_at[ev_declaration_event[it]];
    if[event == null] {
        return it;
    };
    mut tail: i64 = it;
    expr ls       = ev_listeners_for[cur_module[]];
    mut li: i64   = 0;
    limit[li < vec_len[ls]][li +%= 1] {
        expr l = ev_listener_node[vec_at[ls, li]];
        if[ev_is[l, event] == 0] {
            continue;
        };
        expr g = ev_generator[l, ev_listener_owner[vec_at[ls, li]]];
        if[g == 0] {
            continue;
        };
        expr arg = node_clone[node_d[l]];
        node_set_a[arg, cstr_at[node_a[it]]];
        node_set_b[arg, cstr_at[node_b[it]]];
        node_set_next[arg, 0];
        expr items = gen_call_code[g, it, 0, arg];
        if[ev_made_declarations[items, g, it, "comptime on[...]: '"]] {
            set tail = ctx_inject_after[tail, items, ev_listener_provenance[g, it]];
        };
    };
    return tail;
}

/*
 * every declaration is known: each module's on[done] listeners run, and
 * the declarations they return are appended to the module and taken
 * through passes 1-4 (pass 5 checks them with the rest). 1 when anything
 * was added
 */
export func ev_done[] return[i64] {
    return ev_module_event["done", 4];
}

/*
 * on[checked] (book 22.16): every body is checked. A function the
 * listener makes whose name a @placeholder declared fills it in; the rest
 * go through all five passes. Then a placeholder still empty is S106
 */
export func ev_checked[] return[i64] {
    expr r = ev_module_event["checked", 5];
    ev_placeholders_filled[];
    return r;
}

func ev_listener_provenance[g: i64, at: i64] return[i64] {
    expr why = msg_name["listener '", node_a[g], node_b[g], "'"];
    return ctx_provenance[why, at, PH_SEMANTIC];
}

// a listener returned items where declarations go: true when they are
// declarations, else S109 is reported against at
func ev_made_declarations[items: i64, g: i64, at: i64, what_text: cstr] return[bool] {
    if[items == 0] {
        return false;
    };
    if[gget_G_gen_cat[] == CODE_DECLS] {
        return true;
    };
    zork_ref["22.16"];
    sem_err[
        "S109",
        at,
        msg_name[what_text, node_a[g], node_b[g], "' made an expression where declarations go"],
    ];
    return false;
}

// the event declaration it raises: "store", "func", or 0 for none (a
// declaration injected or made by the compiler itself, a generator, a
// function with no body or a foreign one)
func ev_declaration_event[it: i64] return[i64] {
    expr k = node_kind[it];
    if[node_prov[it] != 0 || node_pos[it] == 0] {
        return 0;
    };
    if[k == N_STORE] {
        return cstr_addr["store"];
    };
    if[k != N_FUNC || gen_is_generator[it] == 1 || node_e[it] == 0 || node_f[it] != 0] {
        return 0;
    };
    return cstr_addr["func"];
}

export func ev_module_event[ev_text: cstr, passes: i64] return[i64] {
    expr ev        = cstr_addr[ev_text];
    mut added: i64 = 0;
    expr save      = cur_module[];
    mut m: i64     = 0;
    limit[m < gget_G_nmod[]][m +%= 1] {
        if[sema_module_prog[m] == 0] {
            continue;
        };
        set_cur_module[m];
        expr ls     = ev_listeners_for[m];
        mut li: i64 = 0;
        limit[li < vec_len[ls]][li +%= 1] {
            if[ev_run_module_listener[vec_at[ls, li], ev, passes, m]] {
                set added = 1;
            };
        };
    };
    set_cur_module[save];
    return added;
}

// @decls[] (book 22.16): the module's functions and stores as code that
// refers to them (generators, generics and listeners left out)
export func ev_decl_counts[it: i64] return[i64] {
    expr k = node_kind[it];
    if[node_pos[it] == 0] {
        // made by the compiler itself (complex)
        return 0;
    };
    if[k == N_STORE && node_f[it] == 0] {
        return 1;
    };
    if[k == N_FUNC && node_e[it] != 0 && node_f[it] == 0 && gen_is_generator[it] == 0] {
        return 1;
    };
    return 0;
}

export func check_decls_value[n: i64] return[i64] {
    mut cnt: i64 = 0;
    mut it: i64  = node_a[sema_module_prog[gen_target_module[]]];
    limit[it != 0] {
        set cnt += ev_decl_counts[it];
        set it = node_next[it];
    };
    node_set_f[n, AK_CODE];
    return set_ty[n, ty_array[ty_code[], cnt]];
}

/*
 * listener cell lc of module m, for event ev: when it listens, its
 * declarations go at the end of m and through passes 1..passes. True
 * when anything was added
 */
func ev_run_module_listener[lc: i64, ev: i64, passes: i64, m: i64] return[bool] {
    expr l = ev_listener_node[lc];
    if[ev_is[l, cstr_at[ev]] == 0] {
        return false;
    };
    expr g = ev_generator[l, ev_listener_owner[lc]];
    set_cur_module[m];
    if[g == 0] {
        return false;
    };
    expr prog  = sema_module_prog[m];
    expr last  = ev_last_item[prog];
    expr items = ev_fill_placeholders[gen_call_code[g, last, 0, 0], prog];
    if[!ev_made_declarations[items, g, l, "comptime on[done]: '"] || node_a[prog] == 0] {
        return false;
    };
    expr count = count_args[items];
    ctx_inject_after[last, items, ev_listener_provenance[g, last]];
    mut pass: i64 = 1;
    limit[pass <= passes][pass +%= 1] {
        mut x: i64 = items;
        mut i: i64 = 0;
        limit[x != 0 && i < count][i +%= 1] {
            set_cur_module[m];
            sema_pass_item[x, pass, m];
            set x = node_next[x];
        };
    };
    return true;
}

// the last declaration of a module's program (the program itself when empty)
func ev_last_item[prog: i64] return[i64] {
    if[node_a[prog] == 0] {
        return prog;
    };
    mut last: i64 = node_a[prog];
    limit[node_next[last] != 0] {
        set last = node_next[last];
    };
    return last;
}

/*
 * the listeners that see module m's events (book 22.16): m's own, and the
 * exported listeners of every module m uses (importing one opts in). A
 * vec of listener cells (ev_listener_node, ev_listener_owner)
 */
export func ev_listeners_for[m: i64] return[i64] {
    expr v    = vec_new[];
    expr prog = sema_module_prog[m];
    if[prog == 0 || !listeners_parsed[]] {
        return v;
    };
    mut it: i64 = node_a[prog];
    limit[it != 0][it = node_next[it]] {
        if[ev_is_listener[it] == 1] {
            vec_push[v, ev_cell[it, m]];
        } elif[node_kind[it] == N_USE && use_module[it] != 0] {
            ev_add_exported_listeners[v, use_module[it] -% 1, m];
        };
    };
    return v;
}

func as_listener_cell[c: i64] return[ptr[listener_cell]] {
    @unsafe {
        return bitcast[c, ptr[listener_cell]];
    };
}

func ev_listener_owner[c: i64] return[i64] {
    return as_listener_cell[c].owner;
}

func ev_listener_node[c: i64] return[i64] {
    return as_listener_cell[c].node;
}

// the exported listeners of module d, which module m uses, appended to v
func ev_add_exported_listeners[v: i64, d: i64, m: i64] {
    expr dp = sema_module_prog[d];
    if[d == m || dp == 0] {
        return;
    };
    mut x: i64 = node_a[dp];
    limit[x != 0][x = node_next[x]] {
        if[ev_is_listener[x] == 1 && (node_flags[x] & F_EXPORT) != 0] {
            vec_push[v, ev_cell[x, d]];
        };
    };
}

// a listener and the module that declares it
store listener_cell {
    mut node:  i64;
    mut owner: i64;
}

func ev_cell[l: i64, owner: i64] return[cstr] {
    expr c                        = fe_alloc[sizeof[listener_cell] as i64];
    set as_listener_cell[c].node  = l;
    set as_listener_cell[c].owner = owner;
    return cstr_at[c];
}

// does the module use u imports export a listener (so the import is used
// through it, book 22.16)?
export func ev_module_listens[u: i64] return[i64] {
    if[use_module[u] == 0 || gget_G_modprog[] == 0 || !listeners_parsed[]] {
        return 0;
    };
    expr dp = sema_module_prog[(use_module[u] -% 1)];
    if[dp == 0] {
        return 0;
    };
    mut x: i64 = node_a[dp];
    limit[x != 0] {
        if[ev_is_listener[x] == 1 && (node_flags[x] & F_EXPORT) != 0] {
            return 1;
        };
        set x = node_next[x];
    };
    return 0;
}

// the declarations a listener made, less the functions that fill a
// @placeholder of the module (their bodies go into it, and it is checked)
export func ev_fill_placeholders[items: i64, prog: i64] return[i64] {
    @unsafe {
        expr head  = fe_alloc[8];
        mut x: i64 = items;
        limit[x != 0] {
            expr nx = node_next[x];
            node_set_next[x, 0];
            expr ph = ev_placeholder_named[prog, x];
            if[ph != 0] {
                node_set_e[ph, node_e[x]];
                ctx_stamp[ph, node_prov[x]];
                sema_ensure_checked[ph];
            } else {
                list_append[head, x];
            };
            set x = nx;
        };
        return deref[bitcast[head, rawptr], i64];
    };
}

// the empty @placeholder of module prog that function x fills, or 0
func ev_placeholder_named[prog: i64, x: i64] return[i64] {
    if[node_kind[x] != N_FUNC] {
        return 0;
    };
    mut it: i64 = node_a[prog];
    limit[it != 0] {
        if[node_kind[it] == N_FUNC && (node_flags[it] & F_PLACEHOLDER) != 0 && node_e[it] == 0 && mem_eq[node_a[it], node_b[it], cstr_at[node_a[x]], node_b[x]] == 1] {
            return it;
        };
        set it = node_next[it];
    };
    return 0;
}

// S106: a @placeholder of a module compiled here that nothing filled
export func ev_placeholders_filled[] {
    mut m: i64 = 0;
    limit[m < gget_G_nmod[]][m +%= 1] {
        expr prog = sema_module_prog[m];
        if[prog == 0] {
            continue;
        };
        mut it: i64 = node_a[prog];
        limit[it != 0] {
            if[node_kind[it] == N_FUNC && (node_flags[it] & F_PLACEHOLDER) != 0 && node_e[it] == 0 && zork_source_iface[node_src[it]] == 0] {
                zork_ref["22.16"];
                sem_err[
                    "S106",
                    it,
                    msg_name[
                        "@placeholder '",
                        node_a[it],
                        node_b[it],
                        "' was never defined: no on[checked] listener made a function of that name",
                    ],
                ];
            };
            set it = node_next[it];
        };
    };
}
