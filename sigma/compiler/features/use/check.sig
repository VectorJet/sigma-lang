/*
 * features/use/check — semantic rules for `use` (book 18.5-18.7, 18.2).
 *
 * Pass 2 of semantic analysis: a use binds a namespace (the module under its
 * last path component or alias) or the selectively imported names into the
 * importing module's scope, honouring visibility (public/internal), export
 * re-exports, and the mode rules for importing between classic, mixed and
 * functional modules.
 */

// pass 2: use[...] binds namespaces and selectively imported names
use[SF_EXPORTED, SK_ALIAS, SK_NS, SK_STORE, SK_VARIANT, TN_NS, TY_UNION from defs];
use[N_USE from syntax];
use[cstr_at from rt];
use[cat3 from sigma::compiler::core::util];
use[node_a, node_b, node_flags, node_kind, node_next, node_src from node];
use[as_sym, as_ty, as_variant, sym_h, sym_none, sym_some, symbol, ty_h from records];
use[gget_G_fn_mark from sigma::compiler::core::hooks];
use[union_find_named from sigma::compiler::infrastructure::types::unions];
use[zork_fix, zork_note, zork_ref, zork_what from sigma::zork::context];
use[
    use_alias,
    use_grant,
    use_is_export,
    use_item_alias,
    use_items,
    use_module,
    use_path,
    from sigma::compiler::features::use::ast
];
use[ty_named from sigma::compiler::infrastructure::types::database];
use[
    cur_module,
    global_add,
    local_add,
    local_find,
    lookup,
    member_hidden,
    module_export,
    module_private_has,
    sym_new,
    types_is_aggregate,
    types_member_first,
    types_member_next,
    from sigma::compiler::infrastructure::types::scope
];
use[sema_module_count, sema_module_mode, sema_module_name from sigma::compiler::infrastructure::sema::modules];
use[msg_name, sem_err from sigma::compiler::infrastructure::sema::report];
use[effect_grant_use from sigma::compiler::features::effects::check];

// bind a use's symbol: file level, or in the current block (book 18.5.7);
// the existing symbol of that name it collides with, or none
mut G_use_local: i64 = 0; // the block use being bound, or 0 at file level

func use_bind[s: ptr[symbol]] return[ptr[symbol]] {
    if[G_use_local == 0] {
        return global_add[s];
    };
    return use_bind_local[s, G_use_local];
}

// a use statement in a block (book 18.5.7): its names live to the block's end
export func sem_use_local[n: i64] {
    if[node_kind[n] != N_USE] {
        return;
    };
    if[use_module[n] == 0 && use_items[n] != 0 && node_next[use_path[n]] == 0] {
        if[use_grant[n] != 0] {
            zork_ref["18.5.8"];
            zork_what["import"];
            sem_err[
                "C067",
                n,
                "This import brings in variants, which run no code: `with` goes on the import of a module",
            ];
        };
        sem_use_variants[n];
        return;
    };
    set G_use_local = n;
    sem_use[n];
    set G_use_local = 0;
}

export func sem_use[n: i64] {
    if[node_kind[n] != N_USE || use_module[n] == 0] {
        return;
    };
    expr target       = use_module[n] -% 1;
    expr items        = use_items[n];
    expr alias        = use_alias[n];
    mut exported: i64 = 0;
    if[use_is_export[n] == 1] {
        set exported = 1;
    };
    check_mode_import[n, node_src[n], target];
    effect_grant_use[n];
    if[items == 0] {
        // the whole module under its last path component or the alias
        mut last: i64 = use_path[n];
        limit[node_next[last] != 0] {
            set last = node_next[last];
        };
        mut nm: i64 = last;
        if[alias != 0] {
            set nm = alias;
        };
        expr ns    = sym_new[SK_NS, node_a[nm], node_b[nm], ty_named[TN_NS], n];
        set ns.aux = target;
        if[exported == 1] {
            set ns.flags = SF_EXPORTED;
        };
        if[sym_some[use_bind[ns]]] {
            if[exported == 1] {
                zork_ref["20.5"];
                sem_err[
                    "C062",
                    n,
                    msg_name["Duplicate export name '", node_a[nm], node_b[nm], "'"],
                ];
            } else {
                sem_err[
                    "D024",
                    n,
                    msg_name["Duplicate namespace '", node_a[nm], node_b[nm], "'"],
                ];
            };
        };
        return;
    };
    // use[item from path (as alias)]: resolved through the source module's
    // export table, so the binding points straight at the declaration
    if[use_is_glob[items] == 1] {
        zork_ref["18.5.7"];
        sem_err["C065", items, "A glob use imports the variants of an enum or error set, not a module's names"];
        return;
    };
    mut it: i64 = items;
    limit[it != 0] {
        expr ts = module_export[target, cstr_at[node_a[it]], node_b[it]];
        if[!sym_some[ts] && module_private_has[target, node_a[it], node_b[it]] == 1] {
            // a private declaration its interface names but leaves out
            if[exported == 1] {
                zork_ref["20.5"];
                sem_err[
                    "C061",
                    it,
                    msg_name["Cannot re-export private member '", node_a[it], node_b[it], "'"],
                ];
            } else {
                sem_err[
                    "C040",
                    it,
                    msg_name["Module member '", node_a[it], node_b[it], "' is not public"],
                ];
            };
        } elif[!sym_some[ts]] {
            sem_err[
                "C020",
                it,
                msg_name["Module has no member '", node_a[it], node_b[it], "'"],
            ];
        } elif[ts.kind != SK_NS && member_hidden[node_flags[ts.decl], ts.module] == 1] {
            if[exported == 1] {
                zork_ref["20.5"];
                sem_err[
                    "C061",
                    it,
                    msg_name["Cannot re-export private member '", node_a[it], node_b[it], "'"],
                ];
            } else {
                sem_err[
                    "C040",
                    it,
                    msg_name["Module member '", node_a[it], node_b[it], "' is not public"],
                ];
            };
        } else {
            mut nm: i64 = use_item_alias[it];
            if[nm == 0] {
                set nm = it;
                if[alias != 0] {
                    set nm = alias;
                };
            };
            mut cp: ptr[symbol] = sym_none[];
            if[ts.kind == SK_NS] {
                // a module the source re-exports: bind the namespace itself
                set cp     = sym_new[SK_NS, node_a[nm], node_b[nm], ty_named[TN_NS], it];
                set cp.aux = ts.aux;
            } else {
                set cp     = sym_new[SK_ALIAS, node_a[nm], node_b[nm], 0, it];
                set cp.aux = sym_h[ts];
            };
            if[exported == 1] {
                set cp.flags = SF_EXPORTED;
            };
            expr prev = use_bind[cp];
            if[sym_some[prev]] {
                if[exported == 0] {
                    use_dup_from[prev, ts, nm];
                };
                if[exported == 1] {
                    zork_ref["20.5"];
                    sem_err[
                        "C062",
                        it,
                        msg_name["Duplicate export name '", node_a[nm], node_b[nm], "'"],
                    ];
                } else {
                    sem_err[
                        "D024",
                        it,
                        msg_name["Duplicate imported name '", node_a[nm], node_b[nm], "'"],
                    ];
                };
            };
        };
        set it = node_next[it];
    };
}

// D024 for a name two modules export: say where each comes from, and that
// a qualified name picks one (two C headers can both expose a macro, as
// glibc's WIFEXITED in stdlib.h and sys/wait.h)
func use_dup_from[prev: ptr[symbol], ts: ptr[symbol], nm: i64] {
    // the earlier binding: an alias to the declaration, or the declaration
    mut ps: ptr[symbol] = prev;
    if[prev.kind == SK_ALIAS && prev.aux != 0] {
        set ps = as_sym[prev.aux];
    };
    if[ps.module == ts.module || ps.module < 0 || ts.module < 0] {
        return;
    };
    expr a: cstr   = sema_module_name[ps.module];
    expr b: cstr   = sema_module_name[ts.module];
    expr nmc: cstr = msg_name["", node_a[nm], node_b[nm], ""];
    zork_note[cat3[cat3["'", nmc, "' is already imported from '"], a, cat3["', and '", b, "' exports it too."]]];
    zork_fix[cat3[
        cat3["Import it from one module only, or call it qualified: ", a, "::"],
        nmc,
        cat3[" or ", b, cat3["::", nmc, ""]],
    ]];
}

// C042: the import table of book 18.2.3 (0 mixed, 1 classic, 2 functional)
export func check_mode_import[n: i64, importer: i64, target: i64] {
    if[target < 0 || target >= sema_module_count[] || importer < 0 || importer >= sema_module_count[]] {
        return;
    };
    expr im = sema_module_mode[importer];
    if[types_is_aggregate[target] == 1] {
        // a directory package has no mode of its own: each member must allow it
        mut m = types_member_first[target];
        limit[m != 0] {
            if[mode_import_bad[im, m -% 1] == 1] {
                zork_ref["18.2.3"];
                sem_err["C042", n, "This import is not allowed between these module modes"];
                return;
            };
            set m = types_member_next[m -% 1];
        };
        return;
    };
    if[mode_import_bad[im, target] == 1] {
        zork_ref["18.2.3"];
        sem_err["C042", n, "This import is not allowed between these module modes"];
    };
}

func mode_import_bad[im: i64, target: i64] return[i64] {
    if[target < 0 || target >= sema_module_count[]] {
        return 0;
    };
    expr tm = sema_module_mode[target];
    return ((im == 1 && tm == 0) || (im == 2 && tm != 2)) as i64;
}

// 1 when item is the `*` of use[* from Color]
export func use_is_glob[item: i64] return[i64] {
    @unsafe {
        if[item != 0 && node_b[item] == 1 && deref[bitcast[node_a[item], rawptr], u8] == 42] {
            return 1;
        };
        return 0;
    };
}

// a local name for one variant: SK_VARIANT, aux/value = the variant's own
// name (check_ident rewrites a use of it to Source.Variant, the source
// being the use's path)
func use_bind_variant[n: i64, at: i64, nm: i64, nlen: i64, vname: i64, vlen: i64] {
    expr vs      = sym_new[SK_VARIANT, nm, nlen, 0, n];
    set vs.aux   = vname;
    set vs.value = vlen;
    if[sym_some[use_bind_local[vs, n]]] {
        sem_err["D024", at, msg_name["Duplicate imported name '", nm, nlen, "'"]];
    };
}

// 1 when use a comes before use b in the same block (or is b): the block's
// statements are one node_next list
func use_same_block[a: i64, b: i64] return[i64] {
    mut x: i64 = a;
    limit[x != 0] {
        if[x == b] {
            return 1;
        };
        set x = node_next[x];
    };
    return 0;
}

/*
 * Bind s, from block use n, as a local (owner = n). A name another use of
 * the same block already binds is returned: two imports of one name are
 * ambiguous (D024). A glob is never in conflict, and any other local is
 * shadowed, as a second `expr` of the same name shadows the first.
 */
func use_bind_local[s: ptr[symbol], n: i64] return[ptr[symbol]] {
    expr e = local_find[s.name, s.len, gget_G_fn_mark[]];
    if[sym_some[e] && (e.kind == SK_ALIAS || e.kind == SK_NS || e.kind == SK_VARIANT) && e.owner != 0] {
        if[use_is_glob[use_items[e.owner]] == 0 && use_is_glob[use_items[n]] == 0 && use_same_block[e.owner, n] == 1] {
            return e;
        };
    };
    set s.owner  = n;
    set s.module = cur_module[];
    local_add[s];
    return sym_none[];
}

// use[Red, Green from Color] / use[* from Color] (book 18.5.7): Color is an
// enum store or an error set in scope
func sem_use_variants[n: i64] {
    expr src = use_path[n];
    expr ss  = lookup[node_a[src], node_b[src], gget_G_fn_mark[]];
    if[!sym_some[ss] || ss.kind != SK_STORE || ss.ty.kind != TY_UNION] {
        zork_ref["18.5.7"];
        sem_err[
            "D039",
            src,
            msg_name["Not a module, an enum or an error set: '", node_a[src], node_b[src], "'"],
        ];
        return;
    };
    expr ut    = ty_h[ss.ty];
    expr items = use_items[n];
    if[use_is_glob[items] == 1] {
        mut v: i64 = as_ty[ut].a;
        limit[v != 0] {
            expr vn = as_variant[v].name;
            expr vl = as_variant[v].len;
            // a glob never hides a name the block already binds
            if[vn != 0 && !sym_some[local_find[vn, vl, gget_G_fn_mark[]]]] {
                use_bind_variant[n, items, vn, vl, vn, vl];
            };
            set v = as_variant[v].next;
        };
        return;
    };
    mut it: i64 = items;
    limit[it != 0] {
        if[union_find_named[ut, node_a[it], node_b[it]] == 0] {
            sem_err[
                "C020",
                it,
                msg_name["No variant '", node_a[it], node_b[it], msg_name["' in '", node_a[src], node_b[src], "'"]],
            ];
        } else {
            mut nm: i64 = use_item_alias[it];
            if[nm == 0] {
                set nm = it;
                if[use_alias[n] != 0] {
                    set nm = use_alias[n];
                };
            };
            use_bind_variant[n, it, node_a[nm], node_b[nm], node_a[it], node_b[it]];
        };
        set it = node_next[it];
    };
}
