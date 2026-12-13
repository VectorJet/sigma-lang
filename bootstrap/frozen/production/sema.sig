// compiler/production/sema.sig — the semantic pass (book ch. 3-15, 28.10).
//
//   sema_run(program) -> 0 when the program is well-formed
//
// Three passes over the declarations:
//   1. collect: every top-level name gets a symbol (funcs, stores, consts,
//      globals, type aliases); duplicates are C023/D024.
//   2. resolve: store layouts, function signatures, const values (folded
//      exactly as i64; P031 on failure), global types.
//   3. check: every function and op body. Expressions get their type in
//      NTY; identifiers, calls, and members are bound to their symbols
//      (compiler/production/defs.sig, "semantic annotations").
//
// Literals are typed from context (book 4.4): an integer literal takes the
// type its slot needs, with a range check (S005), and defaults to i64.

declare op[sema_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text
};

expr[G_prog] = 0;
expr[G_fn] = 0;           // the function or op being checked
expr[G_fn_ret] = 0;       // its return type
expr[G_fn_mark] = 0;      // scope mark at its entry
expr[G_loop] = 0;         // loop nesting depth
expr[G_nslot] = 0;        // local slots allocated in the current function
expr[G_cv] = 0;           // eval_const result value
expr[G_stores] = 0;       // TY_LIST of store declarations (layout order)
expr[G_main] = 0;         // the main function symbol
// generics (book 16.2): bindings in scope, instances, bodies to check
expr[G_gbinds] = 0;       // N_PARAM list of the instance being resolved (NTY = bound type)
expr[G_insts] = 0;        // instance records (see instantiate)
expr[G_pending] = 0;      // TY_LIST of instance records whose bodies await checking
expr[G_ninst] = 0;
expr[G_instlist] = 0;     // TY_LIST of every instance record, for codegen
// the modules of the program (book ch. 18); module id = source id
const[int][MAX_MODS] = 1024;
expr[G_nmod] = 0;
expr[G_order] = 0;    // module ids in import order, dependencies first
expr[G_unit] = 0;     // separate compilation (book 18.12): 0 whole program, 1 a module, 2 the root
expr[G_modext] = 0;   // MAX_MODS: 1 a module read from its interface, 2 a C header's module
expr[G_norder] = 0;
expr[G_modprog] = 0;      // MAX_MODS N_PROGRAM nodes
expr[G_modname] = 0;      // MAX_MODS C-string namespace names
expr[G_modsym] = 0;       // MAX_MODS sigIL symbol prefixes (unique)
expr[G_modmode] = 0;      // MAX_MODS: 0 mixed, 1 classic, 2 functional

// ── diagnostics ─────────────────────────────────────────────────────────

declare func[sem_err(code[ptr], n[ptr], msg[ptr])] return[void] {
    mut expr[pos] = 0;
    mut expr[src] = 0;
    if[n != 0] {
        op set[pos] = qword[n + NPOS];
        op set[src] = qword[n + NSRC];
    };
    mut expr[phase] = PH_SEMANTIC;
    if[deref[code] == 67] {
        op set[phase] = PH_CODEGEN;
    };
    if[deref[code] == 80] {
        op set[phase] = PH_PARSE;
    };
    if[deref[code] == 68] {
        op set[phase] = PH_DRIVER;
    };
    eval diag_report[phase, code, msg, src, pos];
}

// "<a><name><b>" with name a byte range
declare func[msg_name(a[ptr], name[ptr], nlen[int], b[ptr])] return[ptr] {
    expr[m] = buf_new[96];
    eval buf_cstr[m, a];
    eval buf_mem[m, name, nlen];
    eval buf_cstr[m, b];
    return buf_cstr_copy[m];
}

// "<a><type1><b><type2><c>"
declare func[msg_types(a[ptr], t1[ptr], b[ptr], t2[ptr], c[ptr])] return[ptr] {
    expr[m] = buf_new[96];
    eval buf_cstr[m, a];
    eval buf_cstr[m, ty_name[t1]];
    eval buf_cstr[m, b];
    // single-type messages pass ("", void) as the second part
    if[qword[t2] != TY_VOID || deref[c] != 0] {
        eval buf_cstr[m, ty_name[t2]];
    };
    eval buf_cstr[m, c];
    return buf_cstr_copy[m];
}

declare func[node_name_is(n[ptr], s[ptr])] return[int] {
    if[n == 0] {
        return 0;
    };
    if[qword[n] != N_IDENT] {
        return 0;
    };
    return range_is[qword[n + NA], qword[n + NB], s];
}

// ── entry ───────────────────────────────────────────────────────────────

declare func[sema_main_symbol()] return[ptr] {
    return G_main;
}

declare func[sema_const_value()] return[int] {
    return G_cv;
}

declare func[sema_fn_mark()] return[int] {
    return G_fn_mark;
}

declare func[sema_stores()] return[ptr] {
    return G_stores;
}

// sema_add_module(program, namespace name) -> module id; modules are added
// in source-id order (the root first), so module id = source id
declare func[sema_add_module(prog[ptr], name[ptr])] return[int] {
    if[G_modprog == 0] {
        op set[G_modext] = fe_alloc[MAX_MODS * 8];
        op set[G_modprog] = fe_alloc[MAX_MODS * 8];
        op set[G_modname] = fe_alloc[MAX_MODS * 8];
        op set[G_modmode] = fe_alloc[MAX_MODS * 8];
        op set[G_modsym] = fe_alloc[MAX_MODS * 8];
    };
    expr[id] = G_nmod;
    if[id >= MAX_MODS] {
        eval diag_report[PH_DRIVER, "D050", "Too many modules", 0 - 1, 0];
        return 0;
    };
    op set[qword[G_modprog + id * 8]] = prog;
    op set[qword[G_modname + id * 8]] = name;
    // two modules may share a name (lib/util.sig under two roots): the
    // later one's symbols get the module id as well
    op set[qword[G_modsym + id * 8]] = name;
    mut expr[j] = 0;
    limit[][j < id][j += 1] {
        if[cstr_eq[qword[G_modname + j * 8], name] == 1] {
            expr[b] = buf_new[32];
            eval buf_cstr[b, name];
            eval buf_cstr[b, ".m"];
            eval buf_int[b, id];
            op set[qword[G_modsym + id * 8]] = buf_cstr_copy[b];
        };
    };
    op set[G_nmod] = id + 1;
    return id;
}

declare func[sema_module_sym(m[int])] return[ptr] {
    return qword[G_modsym + m * 8];
}

// the program's root module has no symbol prefix; a module compiled on
// its own (book 18.12) has its canonical name
declare func[sema_set_module_sym(m[int], ms[ptr])] return[void] {
    op set[qword[G_modsym + m * 8]] = ms;
}

// does module m's symbols carry a module prefix?
declare func[sema_module_prefixed(m[int])] return[int] {
    expr[ms] = qword[G_modsym + m * 8];
    if[ms == 0 || deref[ms] == 0] {
        return 0;
    };
    return 1;
}

declare func[sema_set_unit(k[int])] return[void] {
    op set[G_unit] = k;
}

declare func[sema_unit()] return[int] {
    return G_unit;
}

declare func[sema_set_module_ext(m[int], k[int])] return[void] {
    op set[qword[G_modext + m * 8]] = k;
}

declare func[sema_module_ext(m[int])] return[int] {
    return qword[G_modext + m * 8];
}

declare func[sema_module_mode(m[int])] return[int] {
    return qword[G_modmode + m * 8];
}

declare func[sema_module_count()] return[int] {
    return G_nmod;
}

declare func[sema_module_prog(m[int])] return[ptr] {
    return qword[G_modprog + m * 8];
}

declare func[sema_module_name(m[int])] return[ptr] {
    return qword[G_modname + m * 8];
}

// the import order (book 18.6): a topological order of the import graph,
// each module after the modules it imports; the driver supplies it
declare func[sema_set_order(ord[ptr], n[int])] return[void] {
    op set[G_order] = ord;
    op set[G_norder] = n;
}

// the i-th module in import order (module ids when no order was given)
declare func[sema_order_at(i[int])] return[int] {
    if[G_norder != G_nmod || G_order == 0] {
        return i;
    };
    return qword[G_order + i * 8];
}

// run one pass (1 collect, 2 use, 3 layout, 4 resolve, 5 check) over
// every module's declarations, in import order: a module's imports have
// their export tables before the module resolves against them
declare func[sema_pass(which[int])] return[void] {
    mut expr[oi] = 0;
    limit[][oi < G_nmod][oi += 1] {
        expr[m] = sema_order_at[oi];
        eval set_cur_module[m];
        mut expr[it] = qword[qword[G_modprog + m * 8] + NA];
        if[which == 5 && qword[G_modext + m * 8] == 1] {
            // read from its interface: checked when it was compiled; the
            // bodies it carries are checked on demand (book 18.12)
            op set[it] = 0;
        };
        limit[][it != 0][] {
            if[qword[it] == N_STORE && which == 1 && qword[it + NCON] != 0] {
                // derive[G] (book 22.8): collect the store, then splice
                // what each generator makes after it
                eval sem_collect[it];
                eval run_derives[it];
            } elif[qword[it] == N_COMPTIME && (which == 1 || which == 4)] {
                eval comptime_consts[it, which];
            } elif[qword[it] == N_FOREIGN] {
                eval foreign_pass[it, which];
            } elif[which == 1] {
                eval sem_collect[it];
            } elif[which == 2] {
                eval sem_use[it];
            } elif[which == 3] {
                if[is_generic_decl[it] == 1] {
                    // laid out per instance
                } elif[(qword[it] == N_STORE || qword[it] == N_ERRSET) && qword[qword[it + NTY]] == TY_UNION] {
                    if[qword[it] == N_STORE] {
                        // store[enum, i32]: the tag's declared width (an
                        // imported C enum keeps its own, book 26.4.3)
                        expr[wt] = qword[it + NE];
                        if[wt != 0] {
                            expr[wtty] = resolve_type[wt];
                            if[ty_is_int[wtty] == 0 || ty_size[wtty] < 1 || ty_size[wtty] > 8] {
                                eval sem_err["S006", wt, "An enum store's backing width is an integer type of 1 to 8 bytes"];
                            } else {
                                op set[qword[qword[it + NTY] + TTAG]] = ty_size[wtty];
                            };
                        };
                    };
                    eval enum_variants[it];
                } elif[qword[it] == N_STORE] {
                    eval store_layout[it];
                };
            } elif[which == 4] {
                if[is_generic_decl[it] == 0] {
                    eval sem_resolve[it];
                };
            } elif[is_top_stmt[it] == 1 || qword[it] == N_TIMELINE] {
                eval check_top_stmt[it, m];
            } else {
                if[is_generic_decl[it] == 0] {
                    eval sem_check_item[it];
                };
            };
            op set[it] = qword[it + NNEXT];
        };
    };
    eval set_cur_module[0];
}

declare func[sema_run(prog[ptr])] return[int] {
    op set[G_prog] = prog;
    if[G_nmod == 0] {
        eval sema_add_module[prog, "main"];
    };
    // module modes (book 18.2): classic unless the module says otherwise
    mut expr[mm] = 0;
    limit[][mm < G_nmod][mm += 1] {
        op set[qword[G_modmode + mm * 8]] = 1;
        mut expr[mi] = qword[qword[G_modprog + mm * 8] + NA];
        limit[][mi != 0][] {
            if[qword[mi] == N_MODE] {
                if[range_is[qword[mi + NA], qword[mi + NB], "classic"] == 1] {
                    op set[qword[G_modmode + mm * 8]] = 1;
                } elif[range_is[qword[mi + NA], qword[mi + NB], "functional"] == 1] {
                    op set[qword[G_modmode + mm * 8]] = 2;
                } elif[range_is[qword[mi + NA], qword[mi + NB], "mixed"] == 1] {
                    op set[qword[G_modmode + mm * 8]] = 0;
                } else {
                    eval sem_err["S006", mi, "A module mode is classic, mixed, or functional"];
                };
            };
            op set[mi] = qword[mi + NNEXT];
        };
    };
    eval inject_complex[];
    eval drop_other_arch[];
    eval sema_pass[1];
    eval sema_pass[2];
    eval sema_pass[3];
    eval sema_pass[4];
    if[diag_error_count[] > 0] {
        return 1;
    };
    eval sema_pass[5];
    if[G_unit != 1] {
        // the execution graph is the program's: its root checks it
        eval check_entry_graph[];
    };
    eval check_pending_instances[];
    if[diag_error_count[] == 0] {
        eval cte_run_pending[];
    };
    eval check_main[];
    if[diag_error_count[] > 0] {
        return 1;
    };
    return 0;
}

// one declaration's bodies (pass 5)
declare func[sem_check_item(it[ptr])] return[void] {
    expr[k] = qword[it];
    if[k == N_FUNC && qword[it + NE] != 0] {
        eval check_function[it, 0];
    };
    if[k == N_STORE] {
        if[(qword[it + NFLAGS] & F_ZORK) != 0] {
            eval check_zork_handler[it];
        };
        mut expr[m] = qword[it + NC];
        limit[][m != 0][] {
            if[(qword[m] == N_OPDECL || qword[m] == N_FUNC) && qword[m + NE] != 0] {
                eval check_function[m, it];
            };
            op set[m] = qword[m + NNEXT];
        };
    };
}

// main (book 18.4): return[i64] or none; no parameters or (argc, argv);
// not in a functional module (S051); a program without main is a library
declare func[check_main()] return[void] {
    if[G_main == 0] {
        if[qword[G_modmode] != 2 && opt_on[OPT_LIBRARY] == 0 && G_unit != 1] {
            eval diag_report[PH_WARNING, "W022", "No main found: compiling as a library", 0, 0];
        };
        return;
    };
    expr[fn] = qword[G_main + SDECL];
    if[qword[G_modmode + qword[fn + NSRC] * 8] == 2] {
        eval sem_err["S051", fn, "main cannot be defined in a functional module"];
    };
    expr[rt] = qword[fn + NTY];
    if[qword[rt] != TY_VOID && rt != ty_named[TN_I64]] {
        eval sem_err["S006", fn, msg_types["main returns i64 or nothing, not ", rt, "", ty_void[], ""]];
    };
    mut expr[np] = 0;
    mut expr[p] = qword[fn + NC];
    limit[][p != 0][] {
        op set[np] += 1;
        op set[p] = qword[p + NNEXT];
    };
    if[np != 0 && np != 2] {
        eval sem_err["S006", fn, "main takes no parameters or [argc: i64, argv: rawptr[cstr]]"];
    };
    if[np == 2] {
        // the parameters' types are on their symbols (signatures are resolved by now)
        expr[s0] = qword[qword[fn + NC] + NE];
        expr[s1] = qword[qword[qword[fn + NC] + NNEXT] + NE];
        if[s0 != 0 && qword[s0 + STYPE] != ty_named[TN_I64]] {
            eval sem_err["S006", fn, "main's first parameter is argc: i64"];
        };
        if[s1 != 0 && qword[qword[s1 + STYPE]] != TY_RAWPTR && qword[qword[s1 + STYPE]] != TY_PTR] {
            eval sem_err["S006", fn, "main's second parameter is argv: rawptr[cstr]"];
        };
    }
}

// pass 2: use[...] binds namespaces and selectively imported names
declare func[sem_use(n[ptr])] return[void] {
    if[qword[n] != N_USE || qword[n + NE] == 0] {
        return;
    };
    expr[target] = qword[n + NE] - 1;
    expr[items] = qword[n + ND];
    expr[alias] = qword[n + NC];
    mut expr[exported] = 0;
    if[(qword[n + NFLAGS] & F_EXPORT) != 0] {
        op set[exported] = 1;
    };
    eval check_mode_import[n, qword[n + NSRC], target];
    if[items == 0] {
        // the whole module under its last path component or the alias
        mut expr[last] = qword[n + NA];
        limit[][qword[last + NNEXT] != 0][] {
            op set[last] = qword[last + NNEXT];
        };
        mut expr[nm] = last;
        if[alias != 0] {
            op set[nm] = alias;
        };
        expr[ns] = sym_new[SK_NS, qword[nm + NA], qword[nm + NB], ty_named[TN_NS], n];
        op set[qword[ns + SAUX]] = target;
        if[exported == 1] {
            op set[qword[ns + SFLAGS]] = SF_EXPORTED;
        };
        if[global_add[ns] != 0] {
            if[exported == 1] {
                eval sem_err["C062", n, msg_name["Duplicate export name '", qword[nm + NA], qword[nm + NB], "' (book 20.5)"]];
            } else {
                eval sem_err["D024", n, msg_name["Duplicate namespace '", qword[nm + NA], qword[nm + NB], "'"]];
            };
        };
        return;
    };
    // use[item from path (as alias)]: resolved through the source module's
    // export table, so the binding points straight at the declaration
    mut expr[it] = items;
    limit[][it != 0][] {
        expr[ts] = module_export[target, qword[it + NA], qword[it + NB]];
        if[ts == 0] {
            eval sem_err["C020", it, msg_name["Module has no member '", qword[it + NA], qword[it + NB], "'"]];
        } elif[qword[ts] != SK_NS && member_hidden[qword[qword[ts + SDECL] + NFLAGS], qword[ts + SMOD]] == 1] {
            if[exported == 1] {
                eval sem_err["C061", it, msg_name["Cannot re-export private member '", qword[it + NA], qword[it + NB], "' (book 20.5)"]];
            } else {
                eval sem_err["C040", it, msg_name["Module member '", qword[it + NA], qword[it + NB], "' is not public"]];
            };
        } else {
            mut expr[nm] = it;
            if[alias != 0] {
                op set[nm] = alias;
            };
            mut expr[cp] = 0;
            if[qword[ts] == SK_NS] {
                // a module the source re-exports: bind the namespace itself
                op set[cp] = sym_new[SK_NS, qword[nm + NA], qword[nm + NB], ty_named[TN_NS], it];
                op set[qword[cp + SAUX]] = qword[ts + SAUX];
            } else {
                op set[cp] = sym_new[SK_ALIAS, qword[nm + NA], qword[nm + NB], 0, it];
                op set[qword[cp + SAUX]] = ts;
            };
            if[exported == 1] {
                op set[qword[cp + SFLAGS]] = SF_EXPORTED;
            };
            if[global_add[cp] != 0] {
                if[exported == 1] {
                    eval sem_err["C062", it, msg_name["Duplicate export name '", qword[nm + NA], qword[nm + NB], "' (book 20.5)"]];
                } else {
                    eval sem_err["D024", it, msg_name["Duplicate imported name '", qword[nm + NA], qword[nm + NB], "'"]];
                };
            };
        };
        op set[it] = qword[it + NNEXT];
    };
}

// a public member of another module (book 18.5): an entry of its export
// table, which may be a re-exported namespace (lib::console::print)
declare func[module_member(ns[ptr], name[ptr], nlen[int], at[ptr])] return[ptr] {
    expr[m] = module_export[qword[ns + SAUX], name, nlen];
    if[m == 0] {
        eval sem_err["C029", at, msg_name["Module has no member '", name, nlen, "'"]];
        return 0;
    };
    if[qword[m] == SK_NS] {
        return m;
    };
    if[member_hidden[qword[qword[m + SDECL] + NFLAGS], qword[m + SMOD]] == 1] {
        eval sem_err["C040", at, msg_name["Module member '", name, nlen, "' is not public"]];
    };
    return m;
}


// pass 1
declare func[sem_collect(n[ptr])] return[void] {
    expr[k] = qword[n];
    mut expr[s] = 0;
    if[k == N_FUNC] {
        op set[s] = sym_new[SK_FUNC, qword[n + NA], qword[n + NB], 0, n];
        if[qword[n + NF] != 0] {
            op set[qword[s + SFLAGS]] = SF_GENERIC;
        };
    } elif[k == N_STORE && qword[n + NF] != 0] {
        // a generic store: instantiated on use (book 16.2.5)
        op set[s] = sym_new[SK_STORE, qword[n + NA], qword[n + NB], 0, n];
        op set[qword[s + SFLAGS]] = SF_GENERIC;
        op set[qword[s + STYPE]] = ty_named[TN_TYPE];
    } elif[k == N_STORE && is_enum_store[n] == 1] {
        // store[enum] (book 14.1): a tagged union of its variants
        op set[s] = sym_new[SK_STORE, qword[n + NA], qword[n + NB], 0, n];
        op set[qword[s + STYPE]] = ty_union_new[n, fe_cstr_of[qword[n + NA], qword[n + NB]]];
        op set[qword[n + NTY]] = qword[s + STYPE];
    } elif[k == N_ERRSET] {
        // errset (book 23.4.1): a store[enum] of tag-only variants
        op set[s] = sym_new[SK_STORE, qword[n + NA], qword[n + NB], 0, n];
        op set[qword[s + STYPE]] = ty_union_new[n, fe_cstr_of[qword[n + NA], qword[n + NB]]];
        op set[qword[n + NTY]] = qword[s + STYPE];
    } elif[k == N_STORE] {
        op set[s] = sym_new[SK_STORE, qword[n + NA], qword[n + NB], 0, n];
        op set[qword[s + STYPE]] = ty_store[n, qword[n + NA], qword[n + NB]];
        if[sema_module_prefixed[cur_module[]] == 1] {
            // a store of another module: its sigIL type name says so
            expr[sb] = buf_new[32];
            eval buf_cstr[sb, "@S."];
            eval buf_cstr[sb, sema_module_sym[cur_module[]]];
            eval buf_byte[sb, 46];
            eval buf_mem[sb, qword[n + NA], qword[n + NB]];
            op set[qword[qword[s + STYPE] + TSIG]] = buf_cstr_copy[sb];
        };
        op set[qword[n + NTY]] = qword[s + STYPE];
    } elif[k == N_CONST] {
        op set[s] = sym_new[SK_CONST, qword[n + NA], qword[n + NB], 0, n];
    } elif[k == N_CONSTRAINT] {
        // not a type or a value: bounds and store[Iface] find it by name
        op set[G_constraints] = ty_cons[n, G_constraints];
        return;
    } elif[k == N_BIND] {
        op set[s] = sym_new[SK_GLOBAL, qword[n + NA], qword[n + NB], 0, n];
        if[(qword[n + NFLAGS] & F_MUT) != 0] {
            op set[qword[s + SFLAGS]] = SF_MUT;
        };
    } elif[k == N_TYPEDEF] {
        op set[s] = sym_new[SK_TYPE, qword[n + NA], qword[n + NB], 0, n];
    } else {
        return;
    };
    op set[qword[n + NSYM]] = s;
    expr[old] = global_add[s];
    if[old != 0] {
        if[k == N_FUNC && qword[old] == SK_FUNC] {
            if[range_is[qword[n + NA], qword[n + NB], "main"] == 1] {
                eval sem_err["C023", n, "Duplicate definition of main"];
            } else {
                eval sem_err["C023", n, msg_name["Duplicate function '", qword[n + NA], qword[n + NB], "'"]];
            };
        } else {
            eval sem_err["D024", n, msg_name["Duplicate declaration of '", qword[n + NA], qword[n + NB], "'"]];
        };
    };
    if[k == N_FUNC && range_is[qword[n + NA], qword[n + NB], "main"] == 1] {
        if[G_main == 0] {
            op set[G_main] = s;
        } elif[old == 0] {
            eval sem_err["C023", n, "Duplicate definition of main (another module defines it)"];
        };
    };
}

// pass 2
declare func[sem_resolve(n[ptr])] return[void] {
    expr[k] = qword[n];
    expr[s] = qword[n + NSYM];
    if[k == N_FUNC] {
        op set[qword[s + STYPE]] = func_signature[n, 0];
    } elif[k == N_STORE] {
        if[is_region_store[n] == 1] {
            eval check_region_ops[n];
        };
        if[qword[n + ND] != 0 && qword[qword[n + ND]] == N_IDENT && constraint_named[qword[qword[n + ND] + NA], qword[qword[n + ND] + NB]] != 0] {
            eval implement_interface[n, constraint_named[qword[qword[n + ND] + NA], qword[qword[n + ND] + NB]]];
        };
        // op signatures (enum stores may have ops and consts too)
        mut expr[m] = qword[n + NC];
        limit[][m != 0][] {
            if[qword[m] == N_OPDECL || qword[m] == N_FUNC] {
                expr[os] = sym_new[SK_OP, qword[m + NA], qword[m + NB], 0, m];
                op set[qword[os + SOWNER]] = n;
                op set[qword[os + STYPE]] = func_signature[m, n];
                op set[qword[m + NSYM]] = os;
            };
            if[qword[m] == N_CONST] {
                expr[cs] = sym_new[SK_CONST, qword[m + NA], qword[m + NB], 0, m];
                op set[qword[cs + SOWNER]] = n;
                op set[qword[m + NSYM]] = cs;
                eval resolve_const[m, cs];
            };
            op set[m] = qword[m + NNEXT];
        };
    } elif[k == N_CONST] {
        eval resolve_const[n, s];
    } elif[k == N_BIND && qword[n + NC] != 0 && qword[n + NC] != 0 && qword[resolve_type[qword[n + NC]]] == TY_SYM] {
        // a module-level formula (book 21.4)
        op set[qword[s + STYPE]] = ty_named[TN_SYM];
        op set[qword[n + NTY]] = ty_named[TN_SYM];
        if[qword[n + ND] != 0] {
            op set[G_fn_mark] = scope_mark[];
            op set[qword[s + SVAL]] = sym_simplify[sym_build[qword[n + ND]]];
        };
    } elif[k == N_BIND] {
        // a global: its type from the annotation or the initializer
        mut expr[t] = 0;
        if[qword[n + NC] != 0] {
            op set[t] = resolve_type[qword[n + NC]];
        };
        if[qword[n + ND] != 0] {
            op set[G_fn_mark] = scope_mark[];
            expr[vt] = check_value[qword[n + ND], t];
            if[t == 0] {
                op set[t] = vt;
            } elif[assignable[vt, t] == 0] {
                eval sem_err["S005", qword[n + ND], msg_types["Initializer of type ", vt, " is not assignable to ", t, ""]];
            };
        };
        if[t == 0] {
            eval sem_err["S006", n, "A global needs a type or an initializer"];
            op set[t] = ty_error[];
        };
        op set[qword[s + STYPE]] = t;
        op set[qword[n + NTY]] = t;
    } elif[k == N_TYPEDEF] {
        op set[qword[s + STYPE]] = resolve_type[qword[n + NC]];
    };
}

declare func[resolve_const(n[ptr], s[ptr])] return[void] {
    mut expr[t] = 0;
    if[qword[n + NC] != 0] {
        op set[t] = resolve_type[qword[n + NC]];
    };
    // a module constant sees no locals; a local one keeps its function's
    expr[save_mark] = G_fn_mark;
    if[G_fn == 0] {
        op set[G_fn_mark] = scope_mark[];
    };
    expr[vt] = check_value[qword[n + ND], t];
    op set[G_fn_mark] = save_mark;
    if[t == 0] {
        op set[t] = vt;
    } elif[assignable[vt, t] == 0] {
        eval sem_err["S005", qword[n + ND], msg_types["Constant of type ", vt, " is not assignable to ", t, ""]];
    };
    op set[qword[s + STYPE]] = t;
    op set[qword[n + NTY]] = t;
    if[(ty_is_int[t] == 1 || qword[t] == TY_BOOL || qword[t] == TY_CHAR) && cte_needs[qword[n + ND]] == 0 && diag_error_count[] == 0 && cte_const_now[n, s] == 1] {
        // computed exactly (book 21.1); calls wait until bodies are checked
    } elif[ty_is_int[t] == 1 || qword[t] == TY_BOOL || qword[t] == TY_CHAR] {
        if[eval_const[qword[n + ND]] == 1] {
            op set[qword[s + SVAL]] = G_cv;
            op set[qword[s + SKNOWN]] = 1;
        } else {
            // calls, comptime blocks, or constants computed that way: run
            // once every body is checked (ch. 21)
            eval cte_defer[1, n, s];
        };
    } elif[cte_needs[qword[n + ND]] == 1 || (t != 0 && (qword[t] == TY_F64 || qword[t] == TY_F32 || qword[t] == TY_STR || qword[t] == TY_STORE))] {
        // a float, str or store constant (book 21.1): folded to a literal
        eval cte_defer[1, n, s];
    };
}

// func_signature(decl, owner store) -> TY_FUNC; parameter symbols are made
// when the body is checked
declare func[func_signature(n[ptr], owner[ptr])] return[ptr] {
    mut expr[ret] = ty_void[];
    if[qword[n + ND] != 0 && qword[qword[n + ND]] == N_IDENT && range_is[qword[qword[n + ND] + NA], qword[qword[n + ND] + NB], "expr"] == 1] {
        // return[expr]: a generator whose @ast result is spliced (22.4)
        op set[qword[n + NFLAGS]] = qword[n + NFLAGS] | F_MACRO;
    } elif[qword[n + ND] != 0] {
        op set[ret] = resolve_type[qword[n + ND]];
    };
    expr[head] = fe_alloc[8];
    mut expr[tail] = 0;
    // `...` (C variadics only, book 26.4) ends the list: unlink it
    mut expr[variadic] = 0;
    mut expr[prev] = 0;
    mut expr[vp] = qword[n + NC];
    limit[][vp != 0][] {
        if[(qword[vp + NFLAGS] & F_RAW) != 0 && qword[vp + NC] == 0 && qword[vp + NB] == 0] {
            op set[variadic] = 1;
            if[prev == 0] {
                op set[qword[n + NC]] = qword[vp + NNEXT];
            } else {
                op set[qword[prev + NNEXT]] = qword[vp + NNEXT];
            };
        } else {
            op set[prev] = vp;
        };
        op set[vp] = qword[vp + NNEXT];
    };
    if[(qword[n + NFLAGS] & F_VARIADIC) != 0] {
        op set[variadic] = 1;
    };
    eval refine_signature[n];
    mut expr[p] = qword[n + NC];
    limit[][p != 0][] {
        mut expr[pt] = ty_error[];
        if[(qword[n + NFLAGS] & F_MACRO) != 0] {
            // a generator's parameters are names for splicing (book 22.8)
        } elif[qword[p + NC] != 0] {
            op set[pt] = concrete_type[resolve_type[qword[p + NC]], p, "A parameter"];
        } elif[int_name_bits[qword[p + NA], qword[p + NB]] > 0 || range_is[qword[p + NA], qword[p + NB], "int"] == 1 || range_is[qword[p + NA], qword[p + NB], "float"] == 1 || range_is[qword[p + NA], qword[p + NB], "bool"] == 1 || range_is[qword[p + NA], qword[p + NB], "str"] == 1] {
            // pred nonneg[i64]: a type where the parameter's name goes
            eval sem_err["S006", p, msg_name["Parameter '", qword[p + NA], qword[p + NB], "' is a type, not a name: parameters are written name: T (pred nonneg[x: i64] = x >= 0)"]];
        } else {
            eval sem_err["S006", p, msg_name["Parameter '", qword[p + NA], qword[p + NB], "' needs a type"]];
        };
        op set[qword[p + NTY]] = pt;
        expr[cell] = ty_cons[pt, 0];
        if[tail == 0] {
            op set[qword[head]] = cell;
        } else {
            op set[qword[tail + TB]] = cell;
        };
        op set[tail] = cell;
        op set[p] = qword[p + NNEXT];
    };
    op set[qword[n + NTY]] = ret;
    if[variadic == 1] {
        if[(qword[n + NFLAGS] & F_FOREIGN) == 0] {
            eval sem_err["S059", n, "Only foreign C functions can be variadic (book 26.4)"];
        };
        op set[qword[n + NFLAGS]] = qword[n + NFLAGS] | F_VARIADIC;
        // its own copy: TB = 1 marks the variadic tail
        expr[vt] = fe_alloc[TYPE_SIZE];
        eval fe_copy[vt, ty_func_eff[qword[head], ret, 0], TYPE_SIZE];
        op set[qword[vt + TB]] = 1;
        return vt;
    };
    mut expr[eff] = 0;
    if[(qword[n + NFLAGS] & F_PURE) != 0] {
        op set[eff] = 1;
    } elif[(qword[n + NFLAGS] & F_ISOLATED) != 0] {
        op set[eff] = 3;
    };
    return ty_func_eff[qword[head], ret, eff];
}

// a store whose constraint is bitfield: fields occupy exact bit widths
// (book 5.2, 14.1)
declare func[is_bitfield_store(n[ptr])] return[int] {
    expr[c] = qword[n + ND];
    if[c != 0 && node_name_is[c, "bitfield"] == 1] {
        return 1;
    };
    return 0;
}

// the bit width of a bitfield field: its declared integer width, one for
// bit/bool, and whole bytes for anything else
declare func[bitfield_field_bits(ft[ptr])] return[int] {
    if[qword[ft] == TY_INT || qword[ft] == TY_ULIT] {
        return ty_bits[ft];
    };
    if[qword[ft] == TY_BOOL] {
        return 1;
    };
    return ty_size[ft] * 8;
}

// store layout: fields in order, aligned as C does (book 14.x, 26.5). A
// packed store aligns every field to one byte; a bitfield store allocates
// fields in declaration order at exact bit offsets over one backing integer
// whose width is the total (book 5.2).
declare func[store_layout(n[ptr])] return[void] {
    expr[t] = qword[n + NTY];
    if[qword[t + TB] == 1 || qword[t + TALIGN] == 0 - 1] {
        // done (TB = 1), or in progress
        return;
    };
    // mark in progress (recursion through a store field is S094)
    op set[qword[t + TALIGN]] = 0 - 1;
    expr[bf] = is_bitfield_store[n];
    mut expr[pk] = 0;
    if[(qword[n + NFLAGS] & F_PACKED) != 0] {
        op set[pk] = 1;
    };
    // store[union]: a C union, every field at offset 0 (book 26.4.3)
    mut expr[un] = 0;
    if[(qword[n + NFLAGS] & F_UNION) != 0] {
        op set[un] = 1;
    };
    mut expr[off] = 0;
    mut expr[bits] = 0;
    mut expr[al] = 1;
    mut expr[idx] = 0;
    mut expr[m] = qword[n + NC];
    limit[][m != 0][] {
        if[qword[m] == N_FIELD] {
            expr[ft] = concrete_type[resolve_type[qword[m + NC]], m, "A field"];
            op set[qword[m + NTY]] = ft;
            eval store_ensure[ft, m];
            if[qword[m + ND] != 0] {
                // the field's default (book 14.2.3), checked like an initializer
                op set[G_fn_mark] = scope_mark[];
                expr[dt] = check_value[qword[m + ND], ft];
                if[assignable[dt, ft] == 0] {
                    eval sem_err["S011", qword[m + ND], msg_types["Default of type ", dt, " does not fit field type ", ft, ""]];
                };
            };
            expr[fs] = sym_new[SK_FIELD, qword[m + NA], qword[m + NB], ft, m];
            op set[qword[fs + SAUX]] = idx;
            op set[qword[fs + SOWNER]] = n;
            if[(qword[m + NFLAGS] & F_MUT) != 0] {
                op set[qword[fs + SFLAGS]] = SF_MUT;
            };
            if[bf == 1] {
                // SID is the bit offset for a bitfield field
                op set[qword[fs + SID]] = bits;
                op set[bits] += bitfield_field_bits[ft];
            } else {
                mut expr[fa] = ty_align[ft];
                if[pk == 1] {
                    // packed: no inter-field padding (book 26.5)
                    op set[fa] = 1;
                };
                if[un == 1] {
                    // a union's members share the first byte
                    op set[qword[fs + SID]] = 0;
                    expr[fsz] = ty_size[ft];
                    if[fsz > off] {
                        op set[off] = fsz;
                    };
                } else {
                    op set[off] = (off + fa - 1) / fa * fa;
                    op set[qword[fs + SID]] = off;
                    op set[off] += ty_size[ft];
                };
                if[fa > al] {
                    op set[al] = fa;
                };
            };
            op set[qword[m + NSYM]] = fs;
            op set[idx] += 1;
        };
        op set[m] = qword[m + NNEXT];
    };
    if[bf == 1] {
        // the backing integer is as wide as the fields together
        if[bits < 1] {
            op set[bits] = 8;
        };
        expr[bt] = ty_int[bits, 0];
        op set[qword[t + TSIZE]] = ty_size[bt];
        op set[qword[t + TALIGN]] = ty_align[bt];
        op set[qword[t + TA]] = bits;
    } else {
        if[un == 1] {
            // the largest member, aligned to the strictest one
            op set[qword[t + TSIZE]] = off;
            op set[qword[t + TALIGN]] = al;
        } else {
            if[pk == 1] {
                // packed stores have byte alignment and no trailing padding
                op set[al] = 1;
            } else {
                op set[off] = (off + al - 1) / al * al;
            };
            op set[qword[t + TSIZE]] = off;
            op set[qword[t + TALIGN]] = al;
        };
    };
    op set[qword[t + TB]] = 1;
    op set[G_stores] = ty_cons[n, G_stores];
}

// lay out the stores a field type contains before using its size;
// a store reached while its own layout is in progress contains itself
declare func[store_ensure(t[ptr], at[ptr])] return[void] {
    if[qword[t] == TY_ARRAY] {
        eval store_ensure[qword[t + TA], at];
        return;
    };
    if[qword[t] != TY_STORE] {
        return;
    };
    if[qword[t + TALIGN] == 0 - 1] {
        eval sem_err["S094", at, "A store cannot contain itself without indirection"];
        op set[qword[t + TALIGN]] = 1;
        return;
    };
    if[qword[t + TB] == 0] {
        eval store_layout[qword[t + TC]];
    };
}

// a store whose body is variants (or whose constraint is enum) is an enum
declare func[is_enum_store(n[ptr])] return[int] {
    expr[c] = qword[n + ND];
    if[c != 0 && node_name_is[c, "enum"] == 1] {
        return 1;
    };
    if[c != 0] {
        return 0;
    };
    mut expr[has_var] = 0;
    mut expr[m] = qword[n + NC];
    limit[][m != 0][] {
        if[qword[m] == N_FIELD] {
            return 0;
        };
        if[qword[m] == N_VARIANT] {
            op set[has_var] = 1;
        };
        op set[m] = qword[m + NNEXT];
    };
    return has_var;
}

declare func[list_append_ty(hp[ptr], t[ptr])] return[void] {
    expr[c] = ty_cons[t, 0];
    if[qword[hp] == 0] {
        op set[qword[hp]] = c;
        return;
    };
    mut expr[x] = qword[hp];
    limit[][qword[x + TB] != 0][] {
        op set[x] = qword[x + TB];
    };
    op set[qword[x + TB]] = c;
}

// member_find(store decl, name) -> field / op / const symbol, or 0
declare func[member_find(st[ptr], name[ptr], nlen[int])] return[ptr] {
    mut expr[m] = qword[st + NC];
    limit[][m != 0][] {
        expr[k] = qword[m];
        if[(k == N_FIELD || k == N_OPDECL || k == N_FUNC || k == N_CONST) && mem_eq[qword[m + NA], qword[m + NB], name, nlen] == 1] {
            return qword[m + NSYM];
        };
        op set[m] = qword[m + NNEXT];
    };
    return 0;
}

// ── types from syntax ───────────────────────────────────────────────────

// iN / uN spelled as an identifier -> width, else 0
declare func[int_name_bits(p[ptr], n[int])] return[int] {
    if[n < 2] {
        return 0;
    };
    expr[c] = deref[p];
    if[c != 105 && c != 117] {
        return 0;
    };
    mut expr[v] = 0;
    mut expr[k] = 1;
    limit[][k < n][k += 1] {
        expr[d] = deref[p + k];
        if[d < 48 || d > 57] {
            return 0;
        };
        op set[v] = v * 10 + d - 48;
        if[v > 16777216] {
            return 0 - 1;
        };
    };
    if[deref[p + 1] == 48] {
        return 0;
    };
    return v;
}

declare func[resolve_type(n[ptr])] return[ptr] {
    if[n == 0] {
        return ty_void[];
    };
    expr[k] = qword[n];
    if[k == N_IDENT] {
        expr[p] = qword[n + NA];
        expr[len] = qword[n + NB];
        expr[bits] = int_name_bits[p, len];
        if[bits < 0] {
            eval sem_err["S039", n, "Integer width exceeds the compiler's resources"];
            return ty_error[];
        };
        if[bits > 0] {
            if[deref[p] == 105] {
                return ty_int[bits, 1];
            };
            return ty_int[bits, 0];
        };
        if[range_is[p, len, "int"] == 1] { return ty_named[TN_I64]; };
        if[range_is[p, len, "float"] == 1] { return ty_named[TN_F64]; };
        if[range_is[p, len, "f64"] == 1] { return ty_named[TN_F64]; };
        if[range_is[p, len, "f32"] == 1] { return ty_named[TN_F32]; };
        if[range_is[p, len, "byte"] == 1] { return ty_named[TN_U8]; };
        if[range_is[p, len, "bool"] == 1] { return ty_named[TN_BOOL]; };
        if[range_is[p, len, "bit"] == 1] { return ty_int[1, 0]; };
        if[range_is[p, len, "char"] == 1] { return ty_named[TN_CHAR]; };
        if[range_is[p, len, "str"] == 1] { return ty_named[TN_STR]; };
        if[range_is[p, len, "cstr"] == 1] { return ty_named[TN_CSTR]; };
        if[range_is[p, len, "void"] == 1] { return ty_void[]; };
        if[range_is[p, len, "any"] == 1] { return ty_named[TN_ANY]; };
        if[range_is[p, len, "rawptr"] == 1] { return ty_named[TN_RAWPTR]; };
        if[range_is[p, len, "voidptr"] == 1] { return ty_named[TN_RAWPTR]; };
        if[range_is[p, len, "null"] == 1] { return ty_named[TN_NULL]; };
        if[range_is[p, len, "sym"] == 1] { return ty_named[TN_SYM]; };
        expr[gb] = gbind_find[p, len];
        if[gb != 0] {
            return gb;
        };
        expr[mf] = meta_family_named[p, len];
        if[mf != 0 && global_find[p, len] == 0] {
            return ty_meta[mf];
        };
        expr[s] = global_find[p, len];
        if[s != 0 && qword[s] == SK_STORE && (qword[s + SFLAGS] & SF_GENERIC) != 0] {
            eval sem_err["S049", n, msg_name["Generic store '", p, len, "' needs type arguments"]];
            return ty_error[];
        };
        if[s != 0 && qword[s] == SK_STORE] {
            return qword[s + STYPE];
        };
        if[s != 0 && qword[s] == SK_TYPE] {
            if[qword[s + STYPE] == 0] {
                op set[qword[s + STYPE]] = resolve_type[qword[qword[s + SDECL] + NC]];
            };
            return qword[s + STYPE];
        };
        eval sem_err["C051", n, msg_name["Unknown type '", p, len, "'"]];
        return ty_error[];
    };
    if[k == N_MEMBER && (qword[qword[n + NA]] == N_IDENT || (qword[n + NFLAGS] & F_PATH) != 0)] {
        // module::Type
        expr[nso] = path_namespace[qword[n + NA]];
        if[nso != 0 && (qword[n + NFLAGS] & F_PATH) == 0] {
            eval sem_err["C063", n, msg_name["A module type is written with '::': write '", 0, 0, msg_name[path_text[qword[n + NA]], qword[n + NB], qword[n + NC], "'"]]];
            return ty_error[];
        };
        if[nso != 0 && qword[nso] == SK_NS] {
            expr[tm] = module_member[nso, qword[n + NB], qword[n + NC], n];
            if[tm != 0 && (qword[tm] == SK_STORE || qword[tm] == SK_TYPE)] {
                if[qword[tm] == SK_TYPE && qword[tm + STYPE] == 0] {
                    op set[qword[tm + STYPE]] = resolve_type[qword[qword[tm + SDECL] + NC]];
                };
                return qword[tm + STYPE];
            };
        };
        if[nso == 0 && qword[qword[n + NA]] == N_IDENT && is_type_expr[qword[n + NA]] == 1] {
            // tok.Num: a variant names a value of its enum, not a type
            expr[ut] = resolve_type[qword[n + NA]];
            if[qword[ut] == TY_UNION && union_find_named[ut, qword[n + NB], qword[n + NC]] != 0] {
                eval sem_err["S006", n, msg_name["Variant '", qword[n + NB], qword[n + NC], "' is not a type: every variant has its enum's type, so name the enum"]];
                return ty_error[];
            };
        };
        eval sem_err["C051", n, "Unknown type"];
        return ty_error[];
    };
    if[k == N_UNARY && qword[n + NA] == T_STAR] {
        return ty_ptr[resolve_type[qword[n + NB]]];
    };
    if[k == N_UNARY && qword[n + NA] == KW_ISOLATED && qword[n + NB] != 0 && qword[qword[n + NB]] == N_TYPEFUNC && (qword[qword[n + NB] + NFLAGS] & F_RAW) == 0] {
        // isolated func[P...] return[R]: a function pointer to isolated code
        op set[qword[qword[n + NB] + NFLAGS]] = qword[qword[n + NB] + NFLAGS] | F_ISOLATED;
        return resolve_type[qword[n + NB]];
    };
    if[k == N_UNARY] {
        // own / mut / noescape / inout / isolated: modifiers over the type
        return resolve_type[qword[n + NB]];
    };
    if[k == N_APPLY] {
        expr[callee] = qword[n + NA];
        expr[a1] = qword[n + NB];
        if[qword[callee] == N_IDENT && gbind_find[qword[callee + NA], qword[callee + NB]] == 0] {
            expr[gss] = global_find[qword[callee + NA], qword[callee + NB]];
            if[gss != 0 && qword[gss] == SK_STORE && (qword[gss + SFLAGS] & SF_GENERIC) != 0] {
                // box[i64] as a type: the store instance
                expr[ist] = instantiate_store[gss, type_args[a1], n];
                if[ist == 0] {
                    return ty_error[];
                };
                return qword[ist + STYPE];
            };
        };
        expr[mgt] = generic_store_of[callee];
        if[mgt != 0] {
            // module.box[i64] as a type
            expr[mit] = instantiate_store[mgt, type_args[a1], n];
            if[mit == 0] {
                return ty_error[];
            };
            return qword[mit + STYPE];
        };
        if[node_name_is[callee, "ptr"] == 1 || node_name_is[callee, "rawptr"] == 1] {
            if[a1 == 0] {
                return ty_named[TN_RAWPTR];
            };
            return ty_ptr[concrete_type[resolve_type[a1], a1, "A pointee"]];
        };
        if[qword[callee] == N_APPLY && node_name_is[qword[callee + NA], "ptr"] == 1] {
            // ptr[T][N]: a checked pointer to N elements; thin for now
            return ty_ptr[resolve_type[qword[callee + NB]]];
        };
        if[(node_name_is[callee, "vector"] == 1 || node_name_is[callee, "matrix"] == 1 || node_name_is[callee, "tensor"] == 1) && a1 != 0] {
            return resolve_math_type[n, callee, a1];
        };
        if[refinement_of[n] != 0] {
            // P[Base]: values have the base type; the refinement lives on
            // the slot that declares it (book 2.3.3)
            return resolve_type[a1];
        };
        if[node_name_is[callee, "slice"] == 1 && a1 != 0] {
            return ty_slice[concrete_type[resolve_type[a1], a1, "A slice element"]];
        };
        if[node_name_is[callee, "rawslice"] == 1 && a1 != 0] {
            // a slice without its length: a plain pointer (book 2.2.4)
            return ty_ptr[concrete_type[resolve_type[a1], a1, "A pointee"]];
        };
        if[node_name_is[callee, "array"] == 1] {
            if[a1 == 0 || qword[a1 + NNEXT] == 0] {
                eval sem_err["S006", n, "array[T, N] needs an element type and a length"];
                return ty_error[];
            };
            expr[et] = concrete_type[resolve_type[a1], a1, "An array element"];
            mut expr[dok] = eval_const[qword[a1 + NNEXT]];
            if[dok == 0] {
                // a dimension that needs compile-time execution (book 21.2)
                eval check_value[qword[a1 + NNEXT], ty_named[TN_I64]];
                if[diag_error_count[] == 0 && cte_eval_now[qword[a1 + NNEXT]] == 1] {
                    op set[G_cv] = cte_value[];
                    op set[dok] = 1;
                };
            };
            if[dok == 0 || G_cv < 0] {
                eval sem_err["P031", qword[a1 + NNEXT], "An array dimension must be a non-negative compile-time constant"];
                return ty_error[];
            };
            expr[d1] = G_cv;
            if[qword[qword[a1 + NNEXT] + NNEXT] != 0] {
                // array[T, D1, D2, ...]: row-major, an array of D1 rows of
                // array[T, D2, ...] (book 2.2.2)
                expr[inner] = fe_alloc[NODE_SIZE];
                eval fe_copy[inner, n, NODE_SIZE];
                expr[ia] = fe_alloc[NODE_SIZE];
                eval fe_copy[ia, a1, NODE_SIZE];
                op set[qword[ia + NNEXT]] = qword[qword[a1 + NNEXT] + NNEXT];
                op set[qword[inner + NB]] = ia;
                return ty_array[resolve_type[inner], d1];
            };
            return ty_array[et, d1];
        };
        if[node_name_is[callee, "u"] == 1 || node_name_is[callee, "i"] == 1] {
            // u[7] / i[N]: a computed width
            if[const_or_cte[a1] == 0 || G_cv <= 0] {
                eval sem_err["S069", n, "An integer width must be a positive compile-time constant"];
                return ty_error[];
            };
            if[node_name_is[callee, "i"] == 1] {
                return ty_int[G_cv, 1];
            };
            return ty_int[G_cv, 0];
        };
        if[node_name_is[callee, "union"] == 1] {
            expr[uh2] = fe_alloc[8];
            mut expr[ua] = a1;
            limit[][ua != 0][] {
                eval list_append_ty[uh2, resolve_type[ua]];
                op set[ua] = qword[ua + NNEXT];
            };
            return ty_union_of[qword[uh2]];
        };
        if[node_name_is[callee, "Option"] == 1 && a1 != 0] {
            expr[oh2] = fe_alloc[8];
            eval list_append_ty[oh2, resolve_type[a1]];
            eval list_append_ty[oh2, ty_named[TN_NULL]];
            return ty_union_of[qword[oh2]];
        };
        if[node_name_is[callee, "Result"] == 1 && a1 != 0 && qword[a1 + NNEXT] != 0] {
            return ty_result[resolve_type[a1], resolve_type[qword[a1 + NNEXT]]];
        };
        if[node_name_is[callee, "int"] == 1] {
            // int[signed, width] / int[signed=0, width=7]
            mut expr[sg] = 1;
            mut expr[w] = 64;
            mut expr[a] = a1;
            mut expr[pos] = 0;
            limit[][a != 0][] {
                mut expr[v] = a;
                mut expr[which] = pos;
                if[qword[a] == N_NAMEDARG] {
                    op set[v] = qword[a + NC];
                    if[range_is[qword[a + NA], qword[a + NB], "width"] == 1] {
                        op set[which] = 1;
                    } else {
                        op set[which] = 0;
                    };
                };
                if[const_or_cte[v] == 0] {
                    eval sem_err["P031", v, "int[signed, width] needs compile-time arguments"];
                    return ty_error[];
                };
                if[which == 0] {
                    op set[sg] = G_cv;
                } else {
                    op set[w] = G_cv;
                };
                op set[pos] += 1;
                op set[a] = qword[a + NNEXT];
            };
            if[w <= 0] {
                eval sem_err["S069", n, "An integer width must be positive"];
                return ty_error[];
            };
            return ty_int[w, sg];
        };
    };
    if[k == N_TYPEUNION] {
        expr[uh] = fe_alloc[8];
        mut expr[um] = qword[n + NA];
        limit[][um != 0][] {
            eval list_append_ty[uh, resolve_type[um]];
            op set[um] = qword[um + NNEXT];
        };
        return ty_union_of[qword[uh]];
    };
    if[k == N_BINARY && qword[n + NA] == T_BANG] {
        // T!E = Result[T, E] (book 23.4.2)
        expr[okt] = resolve_type[qword[n + NB]];
        expr[en] = qword[n + NC];
        if[qword[en] == N_WILD || node_name_is[en, "_"] == 1] {
            // T!_ (book 23.4.3): the body decides the error set
            return ty_result[okt, ty_infer_set[]];
        };
        return ty_result[okt, resolve_type[en]];
    };
    if[k == N_TRY && (qword[n + NFLAGS] & F_RAW) != 0] {
        // T? = T | null
        expr[oh] = fe_alloc[8];
        eval list_append_ty[oh, resolve_type[qword[n + NA]]];
        eval list_append_ty[oh, ty_named[TN_NULL]];
        return ty_union_of[qword[oh]];
    };
    if[k == N_APPLY && node_name_is[qword[n + NA], "closure"] == 1] {
        return ty_error[];
    };
    if[k == N_TYPEFUNC] {
        expr[head] = fe_alloc[8];
        mut expr[tail] = 0;
        mut expr[p] = qword[n + NA];
        limit[][p != 0][] {
            expr[cell] = ty_cons[resolve_type[p], 0];
            if[tail == 0] {
                op set[qword[head]] = cell;
            } else {
                op set[qword[tail + TB]] = cell;
            };
            op set[tail] = cell;
            op set[p] = qword[p + NNEXT];
        };
        mut expr[rt] = ty_void[];
        if[qword[n + NB] != 0] {
            op set[rt] = resolve_type[qword[n + NB]];
        };
        if[(qword[n + NFLAGS] & F_RAW) != 0] {
            return ty_closure[qword[head], rt];
        };
        if[(qword[n + NFLAGS] & F_ISOLATED) != 0] {
            return ty_func_eff[qword[head], rt, 3];
        };
        return ty_func_eff[qword[head], rt, 0];
    };
    eval sem_err["C051", n, "Unknown or unsupported type"];
    return ty_error[];
}

// ── constant evaluation (i64 for now; the bc engine is book 32.10.1) ────

declare func[lit_int_value(p[ptr], n[int])] return[int] {
    mut expr[base_n] = 10;
    mut expr[k] = 0;
    mut expr[v] = 0;
    if[n > 2 && deref[p] == 48 && (deref[p + 1] == 120 || deref[p + 1] == 88)] {
        op set[base_n] = 16;
        op set[k] = 2;
    } elif[n > 2 && deref[p] == 48 && (deref[p + 1] == 98 || deref[p + 1] == 66)] {
        op set[base_n] = 2;
        op set[k] = 2;
    } elif[n > 2 && deref[p] == 48 && (deref[p + 1] == 111 || deref[p + 1] == 79)] {
        op set[base_n] = 8;
        op set[k] = 2;
    };
    limit[][k < n][k += 1] {
        expr[c] = deref[p + k];
        if[c != 95] {
            op set[v] = v * base_n + hex_val[c];
        };
    };
    return v;
}

// does the literal's magnitude exceed 64 bits?
declare func[lit_is_wide(p[ptr], n[int])] return[int] {
    mut expr[digits] = 0;
    mut expr[k] = 0;
    mut expr[base_n] = 10;
    if[n > 2 && deref[p] == 48 && (deref[p + 1] == 120 || deref[p + 1] == 88)] {
        op set[base_n] = 16;
        op set[k] = 2;
    } elif[n > 2 && deref[p] == 48 && (deref[p + 1] == 98 || deref[p + 1] == 66)] {
        op set[base_n] = 2;
        op set[k] = 2;
    } elif[n > 2 && deref[p] == 48 && (deref[p + 1] == 111 || deref[p + 1] == 79)] {
        op set[base_n] = 8;
        op set[k] = 2;
    };
    // skip leading zeros
    limit[][k < n && (deref[p + k] == 48 || deref[p + k] == 95)][k += 1] { };
    limit[][k < n][k += 1] {
        if[deref[p + k] != 95] {
            op set[digits] += 1;
        };
    };
    if[base_n == 10 && digits > 19] {
        return 1;
    };
    if[base_n == 16 && digits > 16] {
        return 1;
    };
    if[base_n == 2 && digits > 64] {
        return 1;
    };
    if[base_n == 8 && digits > 21] {
        return 1;
    };
    return 0;
}

// eval_const(n) -> 1 and G_cv = value when n folds to an integer
declare func[eval_const(n[ptr])] return[int] {
    if[n == 0] {
        return 0;
    };
    expr[k] = qword[n];
    if[k == N_INT] {
        if[lit_is_wide[qword[n + NA], qword[n + NB]] == 1] {
            return 0;
        };
        op set[G_cv] = lit_int_value[qword[n + NA], qword[n + NB]];
        return 1;
    };
    if[k == N_BOOL] {
        op set[G_cv] = qword[n + NA];
        return 1;
    };
    if[k == N_CHAR || k == N_BYTE] {
        op set[G_cv] = char_lit_value[n];
        return 1;
    };
    if[k == N_IDENT] {
        expr[s] = lookup[qword[n + NA], qword[n + NB], G_fn_mark];
        if[s != 0 && qword[s] == SK_CONST && qword[s + SKNOWN] == 1] {
            op set[G_cv] = qword[s + SVAL];
            return 1;
        };
        return 0;
    };
    if[k == N_MEMBER] {
        expr[s] = qword[n + NE];
        if[s != 0 && qword[s] == SK_CONST && qword[s + SKNOWN] == 1] {
            op set[G_cv] = qword[s + SVAL];
            return 1;
        };
        return 0;
    };
    if[k == N_UNARY] {
        if[eval_const[qword[n + NB]] == 0] {
            return 0;
        };
        expr[o] = qword[n + NA];
        if[o == T_MINUS || o == T_MINUSW] {
            op set[G_cv] = 0 - G_cv;
            return 1;
        };
        if[o == T_TILDE] {
            op set[G_cv] = 0 - G_cv - 1;
            return 1;
        };
        if[o == T_BANG] {
            if[G_cv == 0] {
                op set[G_cv] = 1;
            } else {
                op set[G_cv] = 0;
            };
            return 1;
        };
        return 0;
    };
    if[k == N_AS || k == N_EVALEXPR] {
        return eval_const[qword[n + NA]];
    };
    if[k == N_BINARY] {
        if[eval_const[qword[n + NB]] == 0] {
            return 0;
        };
        expr[l] = G_cv;
        if[eval_const[qword[n + NC]] == 0] {
            return 0;
        };
        expr[r] = G_cv;
        expr[o] = qword[n + NA];
        if[o == T_PLUS || o == T_PLUSW] { op set[G_cv] = l + r; return 1; };
        if[o == T_MINUS || o == T_MINUSW] { op set[G_cv] = l - r; return 1; };
        if[o == T_STAR || o == T_STARW] { op set[G_cv] = l * r; return 1; };
        if[o == T_SLASH || o == T_PERCENT] {
            if[r == 0] {
                eval sem_err["P031", n, "Compile-time evaluation failed: division by zero"];
                op set[G_cv] = 0;
                return 1;
            };
            if[o == T_SLASH] {
                op set[G_cv] = l / r;
            } else {
                op set[G_cv] = l % r;
            };
            return 1;
        };
        if[o == T_AMP] { op set[G_cv] = l & r; return 1; };
        if[o == T_PIPE] { op set[G_cv] = l | r; return 1; };
        if[o == T_XOR] { op set[G_cv] = l ^ r; return 1; };
        if[o == T_SHL] { op set[G_cv] = l << r; return 1; };
        if[o == T_SHR] { op set[G_cv] = l >> r; return 1; };
        if[o == T_CARET] {
            mut expr[acc] = 1;
            mut expr[e] = r;
            limit[][e > 0][e -= 1] {
                op set[acc] = acc * l;
            };
            op set[G_cv] = acc;
            return 1;
        };
        if[o == T_EQEQ] { op set[G_cv] = bool_int[l == r]; return 1; };
        if[o == T_NE] { op set[G_cv] = bool_int[l != r]; return 1; };
        if[o == T_LT] { op set[G_cv] = bool_int[l < r]; return 1; };
        if[o == T_LE] { op set[G_cv] = bool_int[l <= r]; return 1; };
        if[o == T_GT] { op set[G_cv] = bool_int[l > r]; return 1; };
        if[o == T_GE] { op set[G_cv] = bool_int[l >= r]; return 1; };
        return 0;
    };
    return 0;
}

declare func[bool_int(b[bool])] return[int] {
    if[b] {
        return 1;
    };
    return 0;
}

// the value of 'c' / b'c' (escapes and UTF-8 decoded)
declare func[char_lit_value(n[ptr])] return[int] {
    mut expr[p] = qword[n + NA] + 1;
    if[qword[n] == N_BYTE] {
        op set[p] = qword[n + NA] + 2;
    };
    expr[c] = deref[p];
    if[c == 92] {
        expr[e] = deref[p + 1];
        if[e == 110] { return 10; };
        if[e == 116] { return 9; };
        if[e == 114] { return 13; };
        if[e == 48] { return 0; };
        if[e == 120] {
            return hex_val[deref[p + 2]] * 16 + hex_val[deref[p + 3]];
        };
        return e;
    };
    if[c < 128] {
        return c;
    };
    // UTF-8 sequence
    if[c < 224] {
        return ((c & 31) << 6) | (deref[p + 1] & 63);
    };
    if[c < 240] {
        return ((c & 15) << 12) | ((deref[p + 1] & 63) << 6) | (deref[p + 2] & 63);
    };
    return ((c & 7) << 18) | ((deref[p + 1] & 63) << 12) | ((deref[p + 2] & 63) << 6) | (deref[p + 3] & 63);
}

// does v fit int<bits, sgn>? (bits <= 64)
declare func[int_fits(v[int], bits[int], sgn[int])] return[int] {
    if[bits >= 64] {
        if[sgn == 0 && v < 0] {
            return 0;
        };
        return 1;
    };
    if[sgn == 1] {
        expr[lim] = 1 << (bits - 1);
        if[v >= 0 - lim && v < lim] {
            return 1;
        };
        return 0;
    };
    if[v >= 0 && v < (1 << bits)] {
        return 1;
    };
    return 0;
}

// ── expressions ─────────────────────────────────────────────────────────

// check_value(n, want): check an expression whose value is used; untyped
// literals become want (range-checked) or their default type
declare func[check_value(n[ptr], want[ptr])] return[ptr] {
    mut expr[t] = check_expr[n, want];
    if[qword[t] == TY_ULIT || qword[t] == TY_FLIT] {
        mut expr[target] = ty_default[t];
        if[want != 0 && ty_is_numeric[want] == 1] {
            if[qword[t] == TY_ULIT || ty_is_float[want] == 1] {
                op set[target] = want;
            };
        } elif[want != 0 && qword[want] == TY_UNION && qword[t] == TY_ULIT] {
            // a literal into a union takes its only integer variant
            expr[lv] = union_only_int[want];
            if[lv != 0] {
                op set[target] = lv;
            };
        };
        eval concretize[n, target];
        op set[t] = target;
    };
    if[want != 0 && qword[t] == TY_NULL && (qword[want] == TY_PTR || qword[want] == TY_RAWPTR || qword[want] == TY_CSTR)] {
        op set[qword[n + NTY]] = want;
        op set[t] = want;
    };
    if[want != 0 && qword[want] == TY_UNION && union_int_niche[want] != 0 && ty_is_int[t] == 1 && eval_const[n] == 1] {
        // T | null stores v + 1: T's maximum would read as null (book 12.3)
        expr[nb] = qword[qword[union_int_niche[want] + VPAY] + TA];
        if[(nb == 64 && G_cv == 0 - 1) || (nb < 64 && G_cv == (1 << nb) - 1)] {
            eval sem_err["S043", n, msg_types["The maximum of ", qword[union_int_niche[want] + VPAY], " cannot be stored in ", want, " (null takes its encoding)"]];
        };
    };
    if[want != 0 && qword[t] == TY_INT && qword[want] == TY_INT && qword[want + TA] <= 64 && eval_const[n] == 1] {
        // a constant expression flowing into a narrower slot: range check
        if[is_literal_tree[n] == 1 && int_fits[G_cv, qword[want + TA], qword[want + TB]] == 0] {
            eval sem_err["S005", n, msg_types["Value out of range for ", want, "", ty_void[], ""]];
        };
    };
    return t;
}

// a tree of literals and operators only (its type came from context)
declare func[is_literal_tree(n[ptr])] return[int] {
    expr[k] = qword[n];
    if[k == N_INT || k == N_CHAR || k == N_BYTE] {
        return 1;
    };
    if[k == N_UNARY] {
        return is_literal_tree[qword[n + NB]];
    };
    if[k == N_BINARY] {
        if[is_literal_tree[qword[n + NB]] == 1 && is_literal_tree[qword[n + NC]] == 1] {
            return 1;
        };
    };
    return 0;
}

// give every still-untyped node under n the type t
declare func[concretize(n[ptr], t[ptr])] return[void] {
    if[n == 0] {
        return;
    };
    expr[nt] = qword[n + NTY];
    if[nt == 0 || (qword[nt] != TY_ULIT && qword[nt] != TY_FLIT)] {
        return;
    };
    op set[qword[n + NTY]] = t;
    expr[k] = qword[n];
    if[k == N_UNARY] {
        eval concretize[qword[n + NB], t];
    } elif[k == N_BINARY] {
        expr[o] = qword[n + NA];
        if[is_compare_op[o] == 0] {
            eval concretize[qword[n + NB], t];
            eval concretize[qword[n + NC], t];
        };
    } elif[k == N_EVALEXPR] {
        eval concretize[qword[n + NA], t];
    } elif[k == N_INT && qword[t] == TY_INT && qword[t + TA] <= 64 && lit_is_wide[qword[n + NA], qword[n + NB]] == 1 && (qword[t + TA] != 64 || qword[t + TB] != 0 || lit_fits_u64[qword[n + NA], qword[n + NB]] == 0)] {
        eval sem_err["S005", n, msg_types["Literal out of range for ", t, "", ty_void[], ""]];
    };
}

declare func[is_compare_op(o[int])] return[int] {
    if[o == T_LT || o == T_GT || o == T_LE || o == T_GE || o == T_EQEQ || o == T_NE] {
        return 1;
    };
    return 0;
}

declare func[set_ty(n[ptr], t[ptr])] return[ptr] {
    op set[qword[n + NTY]] = t;
    return t;
}

// check_expr(n, want) -> the expression's type (want is a hint, may be 0)
declare func[check_expr(n[ptr], want[ptr])] return[ptr] {
    if[n == 0] {
        return ty_error[];
    };
    expr[k] = qword[n];
    if[k == N_INT] {
        return set_ty[n, ty_named[TN_ULIT]];
    };
    if[k == N_FLOAT] {
        return set_ty[n, ty_named[TN_FLIT]];
    };
    if[k == N_STR] {
        if[want != 0 && qword[want] == TY_CSTR] {
            return set_ty[n, ty_named[TN_CSTR]];
        };
        return set_ty[n, ty_named[TN_STR]];
    };
    if[k == N_CHAR] {
        return set_ty[n, ty_named[TN_CHAR]];
    };
    if[k == N_BYTE] {
        return set_ty[n, ty_named[TN_U8]];
    };
    if[k == N_BOOL] {
        return set_ty[n, ty_named[TN_BOOL]];
    };
    if[k == N_NULL] {
        return set_ty[n, ty_named[TN_NULL]];
    };
    if[k == N_IDENT] {
        if[want != 0 && qword[want] == TY_UNION && lookup[qword[n + NA], qword[n + NB], G_fn_mark] == 0] {
            // a bare tag-only variant of the expected union: Red
            expr[bv] = union_find_named[want, qword[n + NA], qword[n + NB]];
            if[bv != 0 && qword[bv + VPAY] == 0] {
                op set[qword[n + NE]] = bv;
                op set[qword[n + NF]] = AK_VARIANT;
                return set_ty[n, want];
            };
        };
        return check_ident[n];
    };
    if[k == N_TRY] {
        return check_try[n];
    };
    if[k == N_CATCH] {
        return check_catch[n, want];
    };
    if[k == N_MEMBER] {
        return check_member[n];
    };
    if[k == N_APPLY] {
        return check_apply[n, want];
    };
    if[k == N_UNARY] {
        return check_unary[n, want];
    };
    if[k == N_BINARY] {
        return check_binary[n, want];
    };
    if[k == N_AS] {
        return check_as[n];
    };
    if[k == N_EVALEXPR] {
        return set_ty[n, check_expr[qword[n + NA], want]];
    };
    if[k == N_ARRAYLIT] {
        return check_array_lit[n, want];
    };
    if[k == N_SYMEVAL] {
        return check_sym_eval[n, want];
    };
    if[k == N_COMPTIME] {
        return check_comptime[n, want];
    };
    if[k == N_ADDR] {
        expr[at] = check_value[qword[n + NA], 0];
        if[is_place[qword[n + NA]] == 0] {
            eval sem_err["S006", n, "addr[] needs a place (a variable, field, or element)"];
        };
        expr[pl] = qword[n + NA];
        if[qword[pl] == N_MEMBER && qword[pl + NF] == AK_FIELD && qword[pl + NE] != 0] {
            if[is_bitfield_store[qword[qword[pl + NE] + SOWNER]] == 1] {
                eval sem_err["S006", n, "A bitfield field has no address; read or assign it by name"];
            };
        };
        return set_ty[n, ty_ptr[at]];
    };
    if[k == N_DEREF] {
        expr[pt] = check_value[qword[n + NA], 0];
        if[qword[pt] == TY_PTR && qword[n + NB] != 0] {
            // deref[p, T] forces the access width (book 9.1): W015; a
            // pointer-bearing or wider T is an unsafe capability (5.15)
            expr[dt] = resolve_type[qword[n + NB]];
            eval diag_report[PH_WARNING, "W015", "deref[p, T] forces the access width (book 9.1)", qword[n + NSRC], qword[n + NPOS]];
            if[(ty_bearing[dt] == 1 || ty_size[dt] > ty_size[qword[pt + TA]]) && in_unsafe[] == 0] {
                eval sem_err["S006", n, msg_types["deref[p, ", dt, "] reinterprets memory: allowed only inside unsafe (book 5.15)", ty_void[], ""]];
            };
            return set_ty[n, dt];
        };
        if[qword[pt] == TY_PTR] {
            return set_ty[n, qword[pt + TA]];
        };
        if[qword[pt] == TY_RAWPTR && qword[n + NB] != 0] {
            if[in_unsafe[] == 0] {
                eval sem_err["S006", n, "Dereferencing a rawptr is allowed only inside unsafe (book 5.15)"];
            };
            return set_ty[n, resolve_type[qword[n + NB]]];
        };
        if[qword[pt] != TY_ERROR] {
            eval sem_err["S006", n, msg_types["deref[] needs a pointer, not ", pt, "", ty_void[], ""]];
        };
        return set_ty[n, ty_error[]];
    };
    if[k == N_MATCH] {
        return check_match[n, want, 1];
    };
    if[k == N_CLOSURE] {
        return check_closure[n];
    };
    if[k == N_IF] {
        return check_if_expr[n, want];
    };
    eval sem_err["S006", n, "This expression is not supported yet"];
    return set_ty[n, ty_error[]];
}

declare func[check_ident(n[ptr])] return[ptr] {
    expr[s] = lookup[qword[n + NA], qword[n + NB], G_fn_mark];
    if[G_isolated == 1 && s != 0 && qword[s] == SK_GLOBAL && (qword[s + SFLAGS] & SF_MUT) != 0] {
        eval sem_err["S054", n, msg_name["Isolated code touches the mutable global '", qword[n + NA], qword[n + NB], "' (book 5.13, 17.9.1)"]];
    };
    if[s == 0] {
        if[node_name_is[n, "io"] == 1] {
            return set_ty[n, ty_named[TN_NS]];
        };
        if[int_name_bits[qword[n + NA], qword[n + NB]] > 0 || qword[n + NC] != 0 || is_builtin_type_name[n] == 1] {
            return set_ty[n, ty_named[TN_TYPE]];
        };
        if[closure_outer_name[n] == 1] {
            eval sem_err["S063", n, msg_name["'", qword[n + NA], qword[n + NB], "' is used in the closure but not captured: add value[...] or borrow[...]"]];
            return set_ty[n, ty_error[]];
        };
        expr[nsx] = ns_exporting[qword[n + NA], qword[n + NB]];
        if[nsx != 0] {
            // a member of an imported module: names from other modules are qualified
            eval sem_err["C020", n, msg_name["Undefined variable '", qword[n + NA], qword[n + NB], msg_name["': it belongs to an imported module, so write ", qword[nsx + SNAME], qword[nsx + SLEN], msg_name["::", qword[n + NA], qword[n + NB], ", or import it with use[name from module]"]]]];
            return set_ty[n, ty_error[]];
        };
        eval sem_err["C020", n, msg_name["Undefined variable '", qword[n + NA], qword[n + NB], "'"]];
        return set_ty[n, ty_error[]];
    };
    op set[qword[n + NE]] = s;
    expr[sk] = qword[s];
    if[sk == SK_STORE || sk == SK_TYPE] {
        return set_ty[n, ty_named[TN_TYPE]];
    };
    if[sk == SK_FUNC && (qword[s + SFLAGS] & SF_GENERIC) != 0] {
        eval sem_err["S049", n, msg_name["Generic function '", qword[n + NA], qword[n + NB], "' used without type arguments"]];
        return set_ty[n, ty_error[]];
    };
    if[qword[s + STYPE] == 0 && sk == SK_FUNC && qword[s + SDECL] != 0 && qword[qword[s + SDECL]] == N_FUNC] {
        // used before its declaration was resolved (a CTE dimension)
        op set[qword[s + STYPE]] = func_signature[qword[s + SDECL], 0];
    };
    if[qword[s + STYPE] == 0] {
        return set_ty[n, ty_error[]];
    };
    return set_ty[n, qword[s + STYPE]];
}

declare func[is_builtin_type_name(n[ptr])] return[int] {
    if[node_name_is[n, "int"] == 1 || node_name_is[n, "float"] == 1 || node_name_is[n, "f32"] == 1 || node_name_is[n, "f64"] == 1] {
        return 1;
    };
    if[node_name_is[n, "byte"] == 1 || node_name_is[n, "bool"] == 1 || node_name_is[n, "char"] == 1 || node_name_is[n, "str"] == 1 || node_name_is[n, "cstr"] == 1] {
        return 1;
    };
    return 0;
}

// a place: something `set` and addr[] can target
// std/io under any local name (`use[std::io as console]`, a re-export):
// the module that exports println and readln. The compiler lowers the
// names it does not define itself (io_builtin) in such a module.
declare func[is_io_module(m[int])] return[int] {
    if[module_export[m, "println", 7] != 0 && module_export[m, "readln", 6] != 0] {
        return 1;
    };
    return 0;
}

// the application kind of an io.* name the compiler lowers itself, or 0
declare func[io_builtin(name[ptr], nlen[int])] return[int] {
    if[range_is[name, nlen, "out"] == 1] {
        return AK_OUT;
    };
    if[range_is[name, nlen, "print"] == 1] {
        return AK_PRINT;
    };
    if[range_is[name, nlen, "in"] == 1] {
        return AK_IN;
    };
    if[range_is[name, nlen, "scan"] == 1] {
        return AK_SCAN;
    };
    return 0;
}

declare func[is_place(n[ptr])] return[int] {
    expr[k] = qword[n];
    if[k == N_IDENT] {
        expr[s] = qword[n + NE];
        if[s != 0 && (qword[s] == SK_LOCAL || qword[s] == SK_PARAM || qword[s] == SK_GLOBAL)] {
            return 1;
        };
        return 0;
    };
    if[k == N_MEMBER && qword[n + NF] == AK_FIELD] {
        return 1;
    };
    if[k == N_MEMBER && qword[n + NF] == AK_MODREF && qword[qword[n + NE]] == SK_GLOBAL] {
        return 1;
    };
    if[k == N_APPLY && qword[n + NF] == AK_INDEX] {
        return 1;
    };
    if[k == N_DEREF] {
        return 1;
    };
    return 0;
}

// is the place mutable? (book 15.3) reports S009 when not
declare func[check_mutable(n[ptr])] return[void] {
    expr[k] = qword[n];
    if[k == N_IDENT] {
        expr[s] = qword[n + NE];
        if[s == 0] {
            return;
        };
        if[(qword[s + SFLAGS] & SF_MUT) == 0] {
            eval diag_note[msg_name["'", qword[n + NA], qword[n + NB], "' is not declared mut."]];
            eval sem_err["S009", n, "Cannot mutate an immutable binding"];
        };
        return;
    };
    if[k == N_MEMBER && qword[n + NF] == AK_MODREF] {
        expr[gs] = qword[n + NE];
        if[(qword[gs + SFLAGS] & SF_MUT) == 0] {
            eval sem_err["S009", n, "Cannot mutate an immutable binding"];
        };
        return;
    };
    if[k == N_MEMBER] {
        expr[f] = qword[n + NE];
        if[f != 0 && qword[f] == SK_FIELD && (qword[f + SFLAGS] & SF_MUT) == 0] {
            eval diag_note[msg_name["field '", qword[n + NB], qword[n + NC], "' is not declared mut."]];
            eval sem_err["S009", n, "Cannot mutate an immutable field"];
        };
        return;
    };
    if[k == N_APPLY] {
        // an element: the container must be a mutable place, or a pointer
        expr[base_n] = qword[n + NA];
        expr[bt] = qword[base_n + NTY];
        if[bt != 0 && qword[bt] == TY_ARRAY] {
            eval check_mutable[base_n];
        };
        return;
    };
}

// io.out / io.print and store/instance members
declare func[check_member(n[ptr])] return[ptr] {
    expr[obj] = qword[n + NA];
    expr[name] = qword[n + NB];
    expr[nlen] = qword[n + NC];
    if[qword[obj] == N_APPLY && qword[qword[obj + NA]] == N_ATNAME && range_is[qword[qword[obj + NA] + NA], qword[qword[obj + NA] + NB], "@typeInfo"] == 1] {
        return check_type_info[n, obj, name, nlen];
    };
    if[qword[obj] == N_APPLY && qword[qword[obj + NA]] == N_ATNAME && range_is[qword[qword[obj + NA] + NA], qword[qword[obj + NA] + NB], "@syntax"] == 1] {
        return check_syntax_field[n, obj, name, nlen];
    };
    expr[ot] = check_expr[obj, 0];
    if[qword[ot] == TY_ERROR] {
        return set_ty[n, ty_error[]];
    };
    // '::' follows a module and only a module; '.' never does (book 18.5.1)
    mut expr[ispath] = 0;
    if[(qword[n + NFLAGS] & F_PATH) != 0] {
        op set[ispath] = 1;
    };
    if[ispath == 1 && qword[ot] != TY_NS] {
        eval sem_err["C064", n, msg_name["'::' follows a module name; use '.' for '", name, nlen, "'"]];
        return set_ty[n, ty_error[]];
    };
    if[ispath == 0 && qword[ot] == TY_NS] {
        eval sem_err["C063", n, msg_name["A module member is written with '::': write '", 0, 0, msg_name[path_text[obj], name, nlen, "'"]]];
        return set_ty[n, ty_error[]];
    };
    if[qword[ot] == TY_NS && (qword[obj] == N_IDENT || qword[obj] == N_MEMBER) && qword[obj + NE] != 0 && qword[qword[obj + NE]] == SK_NS] {
        // module::member (book 18.5.5); obj is a namespace binding, or a
        // namespace another module re-exports (lib::console)
        expr[nsym] = qword[obj + NE];
        if[io_builtin[name, nlen] != 0 && module_export[qword[nsym + SAUX], name, nlen] == 0 && is_io_module[qword[nsym + SAUX]] == 1] {
            // io.out / io.print / io.in / io.scan: typed I/O the compiler
            // lowers per argument type (book 25.5.2)
            op set[qword[n + NF]] = io_builtin[name, nlen];
            return set_ty[n, ty_named[TN_NS]];
        };
        expr[mm] = module_member[qword[obj + NE], name, nlen, n];
        if[mm == 0] {
            return set_ty[n, ty_error[]];
        };
        op set[qword[n + NE]] = mm;
        if[qword[mm] == SK_NS] {
            return set_ty[n, ty_named[TN_NS]];
        };
        op set[qword[n + NF]] = AK_MODREF;
        if[qword[mm] == SK_STORE || qword[mm] == SK_TYPE] {
            return set_ty[n, ty_named[TN_TYPE]];
        };
        if[qword[mm + STYPE] == 0] {
            return set_ty[n, ty_error[]];
        };
        return set_ty[n, qword[mm + STYPE]];
    };
    if[qword[ot] == TY_NS && node_name_is[obj, "io"] == 1] {
        if[io_builtin[name, nlen] != 0] {
            op set[qword[n + NF]] = io_builtin[name, nlen];
            return set_ty[n, ty_named[TN_NS]];
        };
        eval sem_err["C018", n, msg_name["Unresolved operation 'io::", name, nlen, "'"]];
        return set_ty[n, ty_error[]];
    };
    if[qword[ot] == TY_TYPE] {
        // Store.member: a const or an op used as a function
        expr[ss] = qword[obj + NE];
        if[ss == 0] {
            eval sem_err["C028", n, "Member access: this is not a store"];
            return set_ty[n, ty_error[]];
        };
        if[ss != 0 && qword[ss] == SK_STORE && qword[qword[ss + STYPE]] == TY_UNION] {
            // Name.Variant (book 14.1, 23.4.1)
            expr[ut] = qword[ss + STYPE];
            expr[vv] = union_find_named[ut, name, nlen];
            if[vv != 0] {
                op set[qword[n + NE]] = vv;
                op set[qword[n + NF]] = AK_VARIANT;
                return set_ty[n, ut];
            };
        };
        if[ss != 0 && qword[ss] == SK_STORE] {
            expr[m] = member_find[qword[ss + SDECL], name, nlen];
            if[m == 0] {
                eval sem_err["C018", n, msg_name["Unresolved operation '", name, nlen, "'"]];
                return set_ty[n, ty_error[]];
            };
            op set[qword[n + NE]] = m;
            if[qword[m] == SK_CONST] {
                op set[qword[n + NF]] = AK_CONSTREF;
                return set_ty[n, qword[m + STYPE]];
            };
            if[qword[m] == SK_OP] {
                op set[qword[n + NF]] = AK_FUNCREF;
                return set_ty[n, qword[m + STYPE]];
            };
        };
        eval sem_err["C028", n, "Member access: this is not a store"];
        return set_ty[n, ty_error[]];
    };
    if[qword[ot] == TY_UNION && range_is[name, nlen, "tag"] == 1] {
        // the discriminant (book 12.5)
        op set[qword[n + NF]] = AK_TAG;
        return set_ty[n, ty_named[TN_U8]];
    };
    if[qword[ot] == TY_STR && range_is[name, nlen, "data"] == 1] {
        // a str's data pointer (book 4.4.3: { data: rawptr[u8], len })
        op set[qword[n + NF]] = AK_FIELD;
        op set[qword[n + NE]] = 0;
        return set_ty[n, ty_ptr[ty_named[TN_U8]]];
    };
    if[qword[ot] == TY_STR || qword[ot] == TY_ARRAY || qword[ot] == TY_SLICE] {
        if[range_is[name, nlen, "len"] == 1 || range_is[name, nlen, "length"] == 1] {
            op set[qword[n + NF]] = AK_LEN;
            if[qword[ot] == TY_ARRAY] {
                // a compile-time length: it fits any integer type
                return set_ty[n, ty_named[TN_ULIT]];
            };
            return set_ty[n, ty_named[TN_U64]];
        };
    };
    mut expr[st] = ot;
    if[qword[st] == TY_PTR && qword[qword[st + TA]] == TY_STORE] {
        op set[st] = qword[st + TA];
    };
    if[qword[st] == TY_STORE] {
        expr[m] = member_find[qword[st + TC], name, nlen];
        if[m == 0] {
            eval sem_err["C029", n, msg_name["Unknown field '", name, nlen, "'"]];
            return set_ty[n, ty_error[]];
        };
        op set[qword[n + NE]] = m;
        eval need_cap[obj, 4, n];
        if[qword[m] == SK_FIELD] {
            if[qword[m + SDECL] != 0 && member_hidden[qword[qword[m + SDECL] + NFLAGS], qword[qword[m + SDECL] + NSRC]] == 1] {
                eval sem_err["C040", n, msg_name["Field '", name, nlen, "' is not public"]];
            };
            op set[qword[n + NF]] = AK_FIELD;
            return set_ty[n, qword[m + STYPE]];
        };
        if[qword[m] == SK_OP] {
            if[qword[m + SDECL] != 0 && member_hidden[qword[qword[m + SDECL] + NFLAGS], qword[qword[m + SDECL] + NSRC]] == 1] {
                eval sem_err["C040", n, msg_name["Store operation '", name, nlen, "' is not public"]];
            };
            op set[qword[n + NF]] = AK_OPCALL;
            return set_ty[n, qword[m + STYPE]];
        };
        if[qword[m] == SK_CONST] {
            op set[qword[n + NF]] = AK_CONSTREF;
            return set_ty[n, qword[m + STYPE]];
        };
    };
    eval sem_err["C028", n, msg_types["Member access: ", ot, " is not a store", ty_void[], ""]];
    return set_ty[n, ty_error[]];
}

// check the arguments of a call against a TY_FUNC parameter list
// (skip = 1 when the first parameter is the store instance)
declare func[check_call_args(n[ptr], fty[ptr], args[ptr], skip[int])] return[void] {
    eval mark_isolated_args[n, args, skip];
    mut expr[p] = qword[fty + TA];
    if[skip == 1 && p != 0] {
        op set[p] = qword[p + TB];
    };
    mut expr[a] = args;
    mut expr[na] = 0;
    mut expr[np] = 0;
    limit[][a != 0][] {
        mut expr[pt] = 0;
        if[p != 0] {
            op set[pt] = qword[p + TA];
        };
        expr[at] = check_value[a, pt];
        if[pt != 0 && assignable[at, pt] == 0] {
            eval sem_err["S007", a, msg_types["Argument of type ", at, " does not match parameter type ", pt, ""]];
        };
        op set[na] += 1;
        if[p != 0] {
            op set[p] = qword[p + TB];
        };
        op set[a] = qword[a + NNEXT];
    };
    mut expr[q] = qword[fty + TA];
    limit[][q != 0][] {
        op set[np] += 1;
        op set[q] = qword[q + TB];
    };
    if[skip == 1 && np > 0] {
        op set[np] -= 1;
    };
    if[qword[fty + TB] == 1 && na >= np] {
        // C variadic: the extra arguments travel in integer registers
        mut expr[xa] = args;
        mut expr[xi] = 0;
        limit[][xa != 0][] {
            if[xi >= np && qword[xa + NTY] != 0] {
                expr[xt] = ty_default[qword[xa + NTY]];
                if[qword[xa + NTY] != xt] {
                    eval concretize[xa, xt];
                };
                expr[xk] = qword[xt];
                if[xk != TY_INT && xk != TY_BOOL && xk != TY_CHAR && xk != TY_PTR && xk != TY_RAWPTR && xk != TY_CSTR && xk != TY_ERROR] {
                    eval sem_err["S059", xa, msg_types["A variadic C argument must be an integer or a pointer, not ", xt, "", ty_void[], ""]];
                };
            };
            op set[xi] += 1;
            op set[xa] = qword[xa + NNEXT];
        };
        return;
    };
    if[na != np] {
        expr[m] = buf_new[64];
        eval buf_cstr[m, "Expected "];
        eval buf_int[m, np];
        eval buf_cstr[m, " arguments, found "];
        eval buf_int[m, na];
        eval sem_err["S008", n, buf_cstr_copy[m]];
    };
}

declare func[check_apply(n[ptr], want[ptr])] return[ptr] {
    expr[callee] = qword[n + NA];
    expr[args] = qword[n + NB];
    if[qword[callee] == N_IDENT && node_name_is[callee, "typeof"] == 1 && args != 0 && lookup[qword[callee + NA], qword[callee + NB], G_fn_mark] == 0] {
        return check_typeof[n, args];
    };
    if[qword[callee] == N_IDENT] {
        expr[gs] = lookup[qword[callee + NA], qword[callee + NB], G_fn_mark];
        if[gs != 0 && qword[gs] == SK_FUNC && qword[gs + SDECL] != 0 && (qword[qword[gs + SDECL] + NFLAGS] & F_MACRO) != 0] {
            return splice_call[n, qword[gs + SDECL], want];
        };
        if[gs == 0 && args != 0 && G_gbinds != 0 && bound_op_named[callee, count_args[args]] != 0] {
            // add[a, b] under T: Addable (book 16.2.2): the instance's op
            return check_constraint_call[n, want];
        };
    };
    // @widthOf[T], @minVal[T], @maxVal[T], @fits[T][x], @compileLog[...]
    if[qword[callee] == N_ATNAME || (qword[callee] == N_APPLY && qword[qword[callee + NA]] == N_ATNAME)] {
        expr[folded] = check_intrinsic[n, want];
        if[folded != 0] {
            return folded;
        };
    };
    if[qword[callee] == N_IDENT && args != 0 && lookup[qword[callee + NA], qword[callee + NB], G_fn_mark] == 0] {
        if[node_name_is[callee, "volatile_load"] == 1 && qword[args + NNEXT] == 0] {
            return check_volatile[n, args, 0];
        };
        if[node_name_is[callee, "volatile_store"] == 1 && qword[args + NNEXT] != 0 && qword[qword[args + NNEXT] + NNEXT] == 0] {
            return check_volatile[n, args, 1];
        };
    };
    if[qword[callee] == N_IDENT && args != 0 && qword[args + NNEXT] != 0 && qword[qword[args + NNEXT] + NNEXT] == 0 && lookup[qword[callee + NA], qword[callee + NB], G_fn_mark] == 0] {
        if[node_name_is[callee, "bitcast"] == 1] {
            return check_bitcast[n, args];
        };
        if[node_name_is[callee, "view"] == 1] {
            return check_view[n, args];
        };
    };
    // old[expr] (book 17.7): the value before the body ran
    if[node_name_is[callee, "old"] == 1 && lookup[qword[callee + NA], qword[callee + NB], G_fn_mark] == 0 && args != 0] {
        expr[ot] = check_value[args, want];
        if[G_in_post == 0] {
            eval sem_err["S082", n, "old[...] is only meaningful in a postcondition"];
            return set_ty[n, ot];
        };
        op set[qword[n + NE]] = new_local[SK_LOCAL, "old", 3, ot, n, 0];
        op set[qword[n + NF]] = AK_OLD;
        return set_ty[n, ot];
    };
    // take[place] / swap[place, v] (book 5.10): move out of memory
    if[(node_name_is[callee, "take"] == 1 || node_name_is[callee, "swap"] == 1) && lookup[qword[callee + NA], qword[callee + NB], G_fn_mark] == 0 && args != 0] {
        expr[pt] = check_value[args, 0];
        if[is_place[args] == 0] {
            eval sem_err["S006", args, "take / swap need a place (a field, element, or deref target)"];
        } else {
            eval check_mutable[args];
        };
        if[node_name_is[callee, "take"] == 1] {
            if[qword[args + NNEXT] != 0] {
                eval sem_err["S008", n, "take takes one place"];
            };
            // what remains is null: the place must have a null
            if[qword[pt] != TY_PTR && qword[pt] != TY_RAWPTR && (qword[pt] != TY_UNION || union_find_type[pt, ty_named[TN_NULL]] == 0) && qword[pt] != TY_ERROR] {
                eval sem_err["S007", args, msg_types["take leaves null behind, so the place's type must allow null, not ", pt, "", ty_void[], ""]];
            };
            op set[qword[n + NF]] = AK_TAKE;
        } else {
            expr[nv] = qword[args + NNEXT];
            if[nv == 0 || qword[nv + NNEXT] != 0] {
                eval sem_err["S008", n, "swap takes a place and a value"];
                return set_ty[n, ty_error[]];
            };
            expr[vt] = check_value[nv, pt];
            if[assignable[vt, pt] == 0] {
                eval sem_err["S007", nv, msg_types["swap stores a ", vt, " into a place of type ", pt, ""]];
            };
            op set[qword[n + NF]] = AK_SWAP;
        };
        return set_ty[n, pt];
    };
    if[qword[callee] == N_IDENT && args != 0 && rt_refine_code[callee] != 0] {
        // __sigma_is_prime[n] / __sigma_is_ascii[s] ...: runtime helpers
        expr[rk] = rt_refine_code[callee];
        if[rk == 5] {
            // __sigma_mkstr[p, n]: a str viewing n bytes at p (zork glue)
            eval check_value[args, ty_named[TN_RAWPTR]];
            if[qword[args + NNEXT] != 0] {
                eval check_value[qword[args + NNEXT], ty_named[TN_I64]];
            };
            op set[qword[n + NF]] = AK_RTCALL;
            op set[qword[n + NE]] = rk;
            return set_ty[n, ty_named[TN_STR]];
        };
        if[rk == 1] {
            eval check_value[args, ty_named[TN_I64]];
        } else {
            eval check_value[args, ty_named[TN_STR]];
        };
        op set[qword[n + NF]] = AK_RTCALL;
        op set[qword[n + NE]] = rk;
        return set_ty[n, ty_named[TN_BOOL]];
    };
    // dot / cross / norm / transpose on mathematical types (book 2.2.3)
    if[qword[callee] == N_IDENT && args != 0 && lookup[qword[callee + NA], qword[callee + NB], G_fn_mark] == 0] {
        mut expr[mw] = 0;
        if[node_name_is[callee, "dot"] == 1] { op set[mw] = 1; };
        if[node_name_is[callee, "cross"] == 1] { op set[mw] = 2; };
        if[node_name_is[callee, "norm"] == 1] { op set[mw] = 3; };
        if[node_name_is[callee, "transpose"] == 1] { op set[mw] = 4; };
        if[mw != 0] {
            return check_math_builtin[n, mw, args];
        };
    };
    // panic[msg] (R012)
    if[node_name_is[callee, "panic"] == 1 && lookup[qword[callee + NA], qword[callee + NB], G_fn_mark] == 0] {
        if[args != 0] {
            expr[pmt] = check_value[args, ty_named[TN_STR]];
            if[qword[pmt] != TY_STR && qword[pmt] != TY_ERROR] {
                eval sem_err["S007", args, "panic takes a str message"];
            };
        };
        op set[qword[n + NF]] = AK_PANIC;
        return set_ty[n, ty_void[]];
    };
    // sizeof(T) / sizeof[T]
    if[node_name_is[callee, "len"] == 1 && args != 0 && qword[args + NNEXT] == 0 && lookup[qword[callee + NA], qword[callee + NB], G_fn_mark] == 0] {
        // len[x]: the length of an array, slice, or str (book 10.8.1)
        expr[lt] = check_value[args, 0];
        expr[lk] = qword[lt];
        if[lk != TY_ARRAY && lk != TY_SLICE && lk != TY_STR] {
            if[lk != TY_ERROR] {
                eval sem_err["S007", args, msg_types["len[] needs an array, slice, or str, not ", lt, "", ty_void[], ""]];
            };
            return set_ty[n, ty_error[]];
        };
        op set[qword[n + NA]] = args;
        op set[qword[n + NF]] = AK_LEN;
        if[lk == TY_ARRAY] {
            return set_ty[n, ty_named[TN_ULIT]];
        };
        return set_ty[n, ty_named[TN_U64]];
    };
    if[node_name_is[callee, "require_sendable"] == 1] {
        // require_sendable(T): T may cross threads, so it holds no address (book 5.13, S021).
        // Evaluates like sizeof(T); `eval` it in a generic body.
        expr[rt] = resolve_type[args];
        if[ty_bearing[rt] == 1] {
            eval sem_err["S021", n, msg_types["", rt, " is not sendable: it holds an address, so it cannot be shared between threads (book 5.13)", ty_void[], ""]];
        };
        op set[qword[n + NF]] = AK_SIZEOF;
        op set[qword[n + NE]] = rt;
        return set_ty[n, ty_named[TN_U64]];
    };
    if[node_name_is[callee, "sizeof"] == 1] {
        expr[st] = resolve_type[args];
        op set[qword[n + NF]] = AK_SIZEOF;
        op set[qword[n + NE]] = st;
        return set_ty[n, ty_named[TN_U64]];
    };
    // Ok[x] / Err[e] / Variant[...] taking their union from the expected type
    if[qword[callee] == N_IDENT && want != 0 && qword[want] == TY_UNION && lookup[qword[callee + NA], qword[callee + NB], G_fn_mark] == 0] {
        expr[cv] = union_find_named[want, qword[callee + NA], qword[callee + NB]];
        if[cv != 0] {
            op set[qword[callee + NE]] = cv;
            op set[qword[callee + NF]] = AK_VARIANT;
            op set[qword[callee + NTY]] = want;
            return check_variant_args[n, cv, want];
        };
    };
    if[qword[callee] == N_IDENT && (node_name_is[callee, "Ok"] == 1 || node_name_is[callee, "Err"] == 1) && lookup[qword[callee + NA], qword[callee + NB], G_fn_mark] == 0] {
        eval sem_err["S006", n, "Ok[...] / Err[...] need an expected Result type (annotate the binding or return type)"];
        eval check_args_loose[args];
        return set_ty[n, ty_error[]];
    };
    // a generic function: f[T][args] (explicit) or f[args] (inferred)
    expr[gfs] = generic_callee[callee];
    if[gfs != 0] {
        expr[inferred] = infer_type_args[gfs, args, n];
        if[inferred == 0] {
            eval check_args_loose[args];
            return set_ty[n, ty_error[]];
        };
        expr[isym] = instantiate_func[gfs, inferred, n];
        if[isym == 0] {
            return set_ty[n, ty_error[]];
        };
        op set[qword[callee + NE]] = isym;
        op set[qword[callee + NTY]] = qword[isym + STYPE];
        if[qword[callee] == N_MEMBER] {
            op set[qword[callee + NF]] = AK_MODREF;
        };
    };
    if[qword[callee] == N_APPLY && qword[callee + NA] != 0 && qword[qword[callee + NA]] == N_MEMBER] {
        expr[mgs] = generic_store_of[qword[callee + NA]];
        if[mgs != 0] {
            // module.box[T][field = v]: a generic store of an imported module
            expr[mist] = instantiate_store[mgs, type_args[qword[callee + NB]], callee];
            if[mist == 0] {
                eval check_args_loose[args];
                return set_ty[n, ty_error[]];
            };
            op set[qword[callee + NE]] = mist;
            op set[qword[callee + NTY]] = ty_named[TN_TYPE];
            return check_instance[n, mist];
        };
    };
    if[qword[callee] == N_APPLY && qword[callee + NA] != 0 && qword[qword[callee + NA]] == N_IDENT] {
        expr[egs] = lookup[qword[qword[callee + NA] + NA], qword[qword[callee + NA] + NB], G_fn_mark];
        if[egs != 0 && qword[egs] == SK_FUNC && (qword[egs + SFLAGS] & SF_GENERIC) != 0] {
            // f[T][args]: explicit type arguments
            expr[eisym] = instantiate_func[egs, type_args[qword[callee + NB]], callee];
            if[eisym == 0] {
                eval check_args_loose[args];
                return set_ty[n, ty_error[]];
            };
            op set[qword[callee + NE]] = eisym;
            op set[qword[callee + NF]] = AK_FUNCREF;
            op set[qword[callee + NTY]] = qword[eisym + STYPE];
            eval check_call_args[n, qword[eisym + STYPE], args, 0];
            op set[qword[n + NF]] = AK_CALL;
            return set_ty[n, qword[qword[eisym + STYPE] + TC]];
        };
        if[egs != 0 && qword[egs] == SK_STORE && (qword[egs + SFLAGS] & SF_GENERIC) != 0] {
            // box[T][field = v]: an instance of the store instance
            expr[sist] = instantiate_store[egs, type_args[qword[callee + NB]], callee];
            if[sist == 0] {
                eval check_args_loose[args];
                return set_ty[n, ty_error[]];
            };
            op set[qword[callee + NE]] = sist;
            op set[qword[callee + NTY]] = ty_named[TN_TYPE];
            return check_instance[n, sist];
        };
    };
    mut expr[ct] = 0;
    if[gfs != 0] {
        op set[ct] = qword[callee + NTY];
    } else {
        op set[ct] = check_expr[callee, 0];
    };
    expr[ck] = qword[ct];
    if[qword[callee] == N_MEMBER && qword[callee + NF] == AK_VARIANT] {
        return check_variant_args[n, qword[callee + NE], ct];
    };
    if[ck == TY_ERROR] {
        eval check_args_loose[args];
        return set_ty[n, ty_error[]];
    };
    // io.out[x] / io.out[T][x] / io.print[a, b, ...] / io.in[place] / io.scan[p, q, ...]
    if[qword[callee] == N_MEMBER && (qword[callee + NF] == AK_OUT || qword[callee + NF] == AK_PRINT || qword[callee + NF] == AK_IN || qword[callee + NF] == AK_SCAN)] {
        expr[iok] = qword[callee + NF];
        if[args != 0 && qword[args + NNEXT] == 0 && is_type_expr[args] == 1 && iok == AK_OUT] {
            // io.out[T]: a type argument; the next [x] applies it
            op set[qword[n + NF]] = AK_TYPEAPP;
            op set[qword[n + NE]] = resolve_type[args];
            return set_ty[n, ty_named[TN_NS]];
        };
        if[args == 0] {
            eval sem_err["S008", n, "io needs at least one value"];
            return set_ty[n, ty_error[]];
        };
        if[qword[args + NNEXT] != 0 && (iok == AK_OUT || iok == AK_IN)] {
            eval sem_err["S008", n, "io.out and io.in take exactly one value (io.print and io.scan take any number)"];
            return set_ty[n, ty_error[]];
        };
        mut expr[ia] = args;
        limit[][ia != 0][] {
            expr[vt] = check_value[ia, 0];
            if[iok == AK_OUT || iok == AK_PRINT] {
                eval check_printable[ia, vt];
            } else {
                eval check_scannable[ia, vt];
            };
            op set[ia] = qword[ia + NNEXT];
        };
        op set[qword[n + NF]] = iok;
        if[iok == AK_IN || iok == AK_SCAN] {
            return set_ty[n, ty_named[TN_BOOL]];
        };
        return set_ty[n, ty_void[]];
    };
    if[qword[callee] == N_APPLY && qword[callee + NF] == AK_TYPEAPP] {
        expr[want_t] = qword[callee + NE];
        if[args == 0 || qword[args + NNEXT] != 0] {
            eval sem_err["S008", n, "io.out takes exactly one value"];
            return set_ty[n, ty_error[]];
        };
        expr[vt] = check_value[args, want_t];
        if[assignable[vt, want_t] == 0] {
            eval sem_err["S007", args, msg_types["io.out[", want_t, "] got a value of type ", vt, ""]];
        };
        eval check_printable[args, want_t];
        op set[qword[n + NF]] = AK_OUT;
        op set[qword[n + NE]] = want_t;
        return set_ty[n, ty_void[]];
    };
    // Store[field = v, ...]: an instance
    if[ck == TY_TYPE && (qword[callee] == N_IDENT || qword[callee] == N_MEMBER) && qword[callee + NE] != 0 && qword[qword[callee + NE]] == SK_STORE && qword[qword[qword[callee + NE] + STYPE]] == TY_STORE] {
        return check_instance[n, qword[callee + NE]];
    };
    // a function call
    if[ck == TY_FUNC && result_infer_set[qword[ct + TC]] != 0] {
        // the callee's T!_ set is complete once its body is checked
        expr[irs] = qword[callee + NE];
        if[irs != 0 && (qword[irs] == SK_FUNC || qword[irs] == SK_OP) && qword[irs + SDECL] != 0] {
            eval sema_ensure_checked[qword[irs + SDECL]];
        };
    };
    if[ck == TY_FUNC && qword[qword[ct + TC]] == TY_META] {
        // return[num]: the body decides the concrete type (book 1.2)
        expr[rs] = qword[callee + NE];
        if[rs != 0 && (qword[rs] == SK_FUNC || qword[rs] == SK_OP) && qword[rs + SDECL] != 0] {
            eval sema_ensure_checked[qword[rs + SDECL]];
            op set[ct] = qword[rs + STYPE];
            op set[qword[callee + NTY]] = ct;
        };
        if[qword[qword[ct + TC]] == TY_META] {
            eval sem_err["S047", n, "The return type of this call is not known yet (a recursive call before any return?)"];
            eval check_args_loose[args];
            return set_ty[n, ty_error[]];
        };
    };
    if[ck == TY_FUNC] {
        eval need_cap[callee, 3, n];
        mut expr[skip] = 0;
        if[qword[callee] == N_MEMBER && qword[callee + NF] == AK_OPCALL] {
            op set[skip] = 1;
        };
        if[qword[callee] == N_MEMBER && qword[callee + NF] == AK_FUNCREF && is_namespace_store_op[qword[callee + NE]] == 1 && count_args[args] + 1 == count_types[qword[ct + TA]]] {
            // Store.op[args] on a store with no fields: the instance is implicit
            op set[skip] = 1;
            op set[qword[n + NFLAGS]] = qword[n + NFLAGS] | F_RAW;
        };
        eval check_call_args[n, ct, args, skip];
        op set[qword[n + NF]] = AK_CALL;
        expr[cfs] = qword[callee + NE];
        if[(qword[callee] == N_IDENT || qword[callee] == N_MEMBER) && cfs != 0 && (qword[cfs] == SK_FUNC || qword[cfs] == SK_OP) && qword[cfs + SDECL] != 0 && (qword[qword[cfs + SDECL] + NFLAGS] & F_UNSAFE) != 0 && in_unsafe[] == 0] {
            // calling an unsafe function is itself an unsafe-boundary act (book 5.15)
            eval sem_err["S006", n, msg_name["Call to unsafe '", qword[qword[cfs + SDECL] + NA], qword[qword[cfs + SDECL] + NB], "' outside an unsafe function or unsafe { } block (book 5.15)"]];
        };
        expr[cfs] = qword[callee + NE];
        if[(qword[callee] == N_IDENT || qword[callee] == N_MEMBER) && cfs != 0 && qword[cfs] == SK_FUNC && qword[cfs + SDECL] != 0 && (qword[qword[cfs + SDECL] + NFLAGS] & F_FOREIGN) != 0] {
            if[(qword[qword[cfs + SDECL] + NFLAGS] & F_INTERNC) == 0 && (G_fn == 0 || (qword[G_fn + NFLAGS] & F_UNSAFE_FFI) == 0)] {
                eval diag_report[PH_WARNING, "W028", "Unsafe FFI call: mark the calling function #[unsafe_ffi] once its foreign calls are verified (book 26.9)", qword[n + NSRC], qword[n + NPOS]];
            };
        };
        if[G_isolated == 1 && cfs != 0 && qword[cfs] == SK_FUNC && qword[cfs + SDECL] != 0 && (qword[qword[cfs + SDECL] + NFLAGS] & (F_ISOLATED | F_PURE | F_FOREIGN)) == 0] {
            eval sem_err["S054", n, msg_name["Isolated code calls '", qword[qword[cfs + SDECL] + NA], qword[qword[cfs + SDECL] + NB], "', which is neither isolated nor pure: declare it isolated func or pure func (book 5.13, 17.9.1)"]];
        };
        if[(qword[callee] == N_IDENT || qword[callee] == N_MEMBER) && cfs != 0 && qword[cfs] == SK_FUNC && qword[cfs + SDECL] != 0 && (qword[qword[cfs + SDECL] + NFLAGS] & F_COMPTIME) != 0] {
            // a comptime func is always evaluated at compile time (book 22.2)
            eval cte_defer[4, n, 0];
        };
        if[(qword[callee] == N_IDENT || qword[callee] == N_MEMBER) && cfs != 0 && qword[cfs] == SK_FUNC && qword[cfs + SDECL] != 0 && qword[qword[cfs + SDECL] + NCON] != 0] {
            // a precondition provably false here is S081 (book 17.12)
            eval cte_defer[5, n, 0];
        };
        return set_ty[n, qword[ct + TC]];
    };
    if[ck == TY_CLOSURE] {
        eval need_cap[callee, 3, n];
        // invoking a closure (book 13.16.5): through its environment
        eval check_call_args[n, ct, args, 0];
        op set[qword[n + NF]] = AK_CALL;
        return set_ty[n, qword[ct + TC]];
    };
    // indexing
    if[(ck == TY_ARRAY || ck == TY_SLICE) && args != 0 && qword[args + NNEXT] != 0 && qword[args] != N_RANGE] {
        // a[i, j, ...] is a[i][j]... (book 2.2.2)
        expr[inner] = fe_alloc[NODE_SIZE];
        eval fe_copy[inner, n, NODE_SIZE];
        expr[first] = fe_alloc[NODE_SIZE];
        eval fe_copy[first, args, NODE_SIZE];
        op set[qword[first + NNEXT]] = 0;
        op set[qword[inner + NB]] = first;
        op set[qword[inner + NNEXT]] = 0;
        op set[qword[n + NA]] = inner;
        op set[qword[n + NB]] = qword[args + NNEXT];
        return check_apply[n, want];
    };
    if[ck == TY_ARRAY || ck == TY_PTR || ck == TY_STR || ck == TY_CSTR || ck == TY_SLICE] {
        eval need_cap[callee, 2, n];
        if[args == 0 || qword[args + NNEXT] != 0] {
            eval sem_err["C027", n, "Indexing takes exactly one index"];
            return set_ty[n, ty_error[]];
        };
        if[qword[args] == N_RANGE] {
            return check_slicing[n, ct, args];
        };
        expr[it] = check_value[args, ty_named[TN_I64]];
        if[ty_is_int[it] == 0 && qword[it] != TY_ERROR] {
            eval sem_err["C027", args, msg_types["An index must be an integer, not ", it, "", ty_void[], ""]];
        };
        op set[qword[n + NF]] = AK_INDEX;
        if[index_proven[callee, args, ct] == 1] {
            op set[qword[n + NFLAGS]] = qword[n + NFLAGS] | F_NOCHECK;
        };
        if[ck == TY_ARRAY || ck == TY_PTR || ck == TY_SLICE] {
            return set_ty[n, qword[ct + TA]];
        };
        return set_ty[n, ty_named[TN_U8]];
    };
    eval sem_err["C018", n, msg_types["This value of type ", ct, " cannot be called or indexed", ty_void[], ""]];
    eval check_args_loose[args];
    return set_ty[n, ty_error[]];
}

declare func[check_args_loose(args[ptr])] return[void] {
    mut expr[a] = args;
    limit[][a != 0][] {
        if[qword[a] != N_NAMEDARG] {
            eval check_value[a, 0];
        };
        op set[a] = qword[a + NNEXT];
    };
}

// is n (an argument) a type rather than a value?
declare func[is_type_expr(n[ptr])] return[int] {
    expr[k] = qword[n];
    if[k == N_IDENT] {
        if[qword[n + NC] != 0] {
            return 1;
        };
        if[int_name_bits[qword[n + NA], qword[n + NB]] > 0] {
            return 1;
        };
        if[is_builtin_type_name[n] == 1] {
            expr[s] = lookup[qword[n + NA], qword[n + NB], G_fn_mark];
            if[s == 0] {
                return 1;
            };
        };
        expr[s2] = lookup[qword[n + NA], qword[n + NB], G_fn_mark];
        if[s2 != 0 && (qword[s2] == SK_STORE || qword[s2] == SK_TYPE)] {
            return 1;
        };
        return 0;
    };
    if[k == N_APPLY && (node_name_is[qword[n + NA], "ptr"] == 1 || node_name_is[qword[n + NA], "array"] == 1 || node_name_is[qword[n + NA], "slice"] == 1 || node_name_is[qword[n + NA], "vector"] == 1 || node_name_is[qword[n + NA], "matrix"] == 1 || node_name_is[qword[n + NA], "tensor"] == 1)] {
        return 1;
    };
    if[k == N_TYPEFUNC || k == N_TYPEUNION] {
        return 1;
    };
    return 0;
}

// io.in / io.scan read into a place of a scalar type: ints, floats, bool, char
declare func[check_scannable(n[ptr], t[ptr])] return[void] {
    expr[k] = qword[t];
    if[k == TY_ERROR] {
        return;
    };
    if[is_place[n] == 0] {
        eval sem_err["S006", n, "io.in / io.scan read into a place (a variable, field, or element)"];
        return;
    };
    if[k == TY_STR || k == TY_CSTR] {
        eval sem_err["S007", n, "io.in reads numbers, bool and char; a str needs a buffer (std/io reader)"];
        return;
    };
    if[(k == TY_INT && qword[t + TA] <= 64) || k == TY_BOOL || k == TY_CHAR || k == TY_F32 || k == TY_F64] {
        return;
    };
    eval sem_err["S007", n, msg_types["io.in cannot read a value of type ", t, "", ty_void[], ""]];
}

declare func[check_printable(n[ptr], t[ptr])] return[void] {
    expr[k] = qword[t];
    if[k == TY_INT || k == TY_BOOL || k == TY_CHAR || k == TY_STR || k == TY_CSTR || k == TY_F32 || k == TY_F64 || k == TY_ERROR || k == TY_PTR || k == TY_RAWPTR] {
        return;
    };
    if[ty_is_complex[t] == 1] {
        // a+bi (book 1.4)
        return;
    };
    if[k == TY_SLICE && qword[t + TA] == ty_named[TN_U8]] {
        // bytes print as text
        return;
    };
    eval sem_err["S007", n, msg_types["io.out cannot print a value of type ", t, "", ty_void[], ""]];
}

// Store[field = v, ...]
declare func[check_instance(n[ptr], ss[ptr])] return[ptr] {
    expr[st] = qword[ss + SDECL];
    expr[t] = qword[ss + STYPE];
    op set[qword[n + NF]] = AK_INSTANCE;
    op set[qword[n + NE]] = ss;
    mut expr[a] = qword[n + NB];
    limit[][a != 0][] {
        if[qword[a] != N_NAMEDARG] {
            eval sem_err["S011", a, "A store instance takes field = value entries"];
        } else {
            expr[f] = member_find[st, qword[a + NA], qword[a + NB]];
            if[f == 0 || qword[f] != SK_FIELD] {
                eval sem_err["C029", a, msg_name["Unknown field '", qword[a + NA], qword[a + NB], "'"]];
                eval check_value[qword[a + NC], 0];
            } else {
                op set[qword[a + NE]] = f;
                if[qword[f + SDECL] != 0 && member_hidden[qword[qword[f + SDECL] + NFLAGS], qword[qword[f + SDECL] + NSRC]] == 1] {
                    eval sem_err["C040", a, msg_name["Field '", qword[a + NA], qword[a + NB], "' is not public"]];
                };
                expr[ft] = qword[f + STYPE];
                expr[vt] = check_value[qword[a + NC], ft];
                if[qword[a + ND] == T_EQ] {
                    if[assignable[vt, ft] == 0] {
                        eval sem_err["S011", qword[a + NC], msg_types["Value of type ", vt, " does not fit field type ", ft, ""]];
                    };
                } elif[ty_is_numeric[ft] == 0 || ty_is_numeric[vt] == 0] {
                    eval sem_err["S004", a, "A compound field initializer needs numeric operands"];
                };
            };
        };
        op set[a] = qword[a + NNEXT];
    };
    return set_ty[n, t];
}

declare func[check_unary(n[ptr], want[ptr])] return[ptr] {
    expr[o] = qword[n + NA];
    expr[t] = check_expr[qword[n + NB], want];
    if[qword[t] == TY_ERROR] {
        return set_ty[n, t];
    };
    if[o == T_BANG] {
        if[qword[t] != TY_BOOL] {
            eval sem_err["S004", n, msg_types["'!' needs a bool, not ", t, "", ty_void[], ""]];
        };
        return set_ty[n, ty_named[TN_BOOL]];
    };
    if[o == T_TILDE] {
        if[ty_is_int[t] == 0] {
            eval sem_err["S004", n, msg_types["'~' needs an integer, not ", t, "", ty_void[], ""]];
        };
        return set_ty[n, t];
    };
    if[(o == T_MINUS || o == T_MINUSW) && ty_is_complex[t] == 1] {
        op set[qword[n + NF]] = 7;
        return set_ty[n, t];
    };
    if[o == T_MINUS || o == T_MINUSW] {
        if[ty_is_numeric[t] == 0] {
            eval sem_err["S004", n, msg_types["Unary '-' needs a number, not ", t, "", ty_void[], ""]];
        };
        return set_ty[n, t];
    };
    eval sem_err["S006", n, "This unary operator is not supported yet"];
    return set_ty[n, ty_error[]];
}

declare func[is_arith_op(o[int])] return[int] {
    if[o == T_PLUS || o == T_MINUS || o == T_STAR || o == T_SLASH || o == T_PERCENT || o == T_CARET] {
        return 1;
    };
    if[o == T_PLUSW || o == T_MINUSW || o == T_STARW || o == T_PLUSS || o == T_MINUSS || o == T_STARS] {
        return 1;
    };
    return 0;
}

declare func[is_bit_op(o[int])] return[int] {
    if[o == T_AMP || o == T_PIPE || o == T_XOR || o == T_SHL || o == T_SHR || o == T_ROTL || o == T_ROTR] {
        return 1;
    };
    return 0;
}

declare func[check_binary(n[ptr], want[ptr])] return[ptr] {
    expr[o] = qword[n + NA];
    expr[l] = qword[n + NB];
    expr[r] = qword[n + NC];
    if[o == T_ANDAND || o == T_OROR || o == KW_XOR || o == KW_NOR] {
        expr[lt] = check_value[l, ty_named[TN_BOOL]];
        expr[rt] = check_value[r, ty_named[TN_BOOL]];
        if[(qword[lt] != TY_BOOL && qword[lt] != TY_ERROR) || (qword[rt] != TY_BOOL && qword[rt] != TY_ERROR)] {
            eval sem_err["S004", n, msg_types["Logical operators need bool operands, found ", lt, " and ", rt, ""]];
        };
        return set_ty[n, ty_named[TN_BOOL]];
    };
    if[(o == T_EQEQ || o == T_NE) && (is_typeof_node[l] == 1 || is_typeof_node[r] == 1)] {
        return fold_type_compare[n, o, l, r];
    };
    if[is_compare_op[o] == 1] {
        // a chain a < b < c: the left operand is itself a comparison
        if[qword[l] == N_BINARY && is_compare_op[qword[l + NA]] == 1 && o != T_EQEQ && o != T_NE] {
            eval check_expr[l, 0];
            expr[mid] = qword[l + NC];
            expr[mt] = qword[mid + NTY];
            expr[rt] = check_expr[r, mt];
            expr[u] = ty_unify_num[mt, rt];
            if[u == 0] {
                eval compare_err[n, mt, rt];
            } else {
                eval concretize[r, ty_default[u]];
            };
            op set[qword[n + NFLAGS]] = qword[n + NFLAGS] | F_RAW;
            return set_ty[n, ty_named[TN_BOOL]];
        };
        expr[lt] = check_expr[l, 0];
        expr[rt] = check_expr[r, lt];
        if[o != T_EQEQ && o != T_NE] {
            // ordering needs T: num; identity is always allowed (16.2.2)
            eval need_cap[l, 1, n];
            eval need_cap[r, 1, n];
        };
        if[ty_is_complex[lt] == 1 || ty_is_complex[rt] == 1] {
            if[lt != rt || (o != T_EQEQ && o != T_NE)] {
                eval sem_err["S004", n, "Complex numbers compare only with == and != against another complex"];
            };
            op set[qword[n + NF]] = 7;
            return set_ty[n, ty_named[TN_BOOL]];
        };
        mut expr[u] = 0;
        if[ty_is_numeric[lt] == 1 && ty_is_numeric[rt] == 1] {
            op set[u] = ty_unify_num[lt, rt];
        } elif[lt == rt && (qword[lt] == TY_BOOL || qword[lt] == TY_CHAR || qword[lt] == TY_PTR || qword[lt] == TY_RAWPTR)] {
            op set[u] = lt;
        } elif[qword[lt] == TY_STR && qword[rt] == TY_STR] {
            // strings compare by byte sequence (book 6.5)
            op set[u] = lt;
        } elif[qword[lt] == TY_ERROR || qword[rt] == TY_ERROR] {
            op set[u] = ty_error[];
        } elif[(qword[lt] == TY_NULL && qword[rt] == TY_CSTR) || (qword[rt] == TY_NULL && qword[lt] == TY_CSTR)] {
            op set[u] = ty_named[TN_CSTR];
        } elif[(qword[lt] == TY_NULL && (qword[rt] == TY_PTR || qword[rt] == TY_RAWPTR)) || (qword[rt] == TY_NULL && (qword[lt] == TY_PTR || qword[lt] == TY_RAWPTR))] {
            op set[u] = ty_named[TN_RAWPTR];
        };
        if[u == 0] {
            eval compare_err[n, lt, rt];
            return set_ty[n, ty_named[TN_BOOL]];
        };
        expr[cu] = ty_default[u];
        eval concretize[l, cu];
        eval concretize[r, cu];
        if[qword[cu] == TY_CSTR] {
            if[qword[l] == N_NULL] {
                op set[qword[l + NTY]] = cu;
            };
            if[qword[r] == N_NULL] {
                op set[qword[r + NTY]] = cu;
            };
        };
        op set[qword[n + NE]] = cu;
        return set_ty[n, ty_named[TN_BOOL]];
    };
    if[is_arith_op[o] == 1 || is_bit_op[o] == 1] {
        expr[lt] = check_expr[l, want];
        expr[rt] = check_expr[r, lt];
        if[qword[lt] == TY_ERROR || qword[rt] == TY_ERROR] {
            return set_ty[n, ty_error[]];
        };
        if[ty_math_kind[lt] != 0 || ty_math_kind[rt] != 0] {
            return check_math_binary[n, o, lt, rt];
        };
        if[ty_is_complex[lt] == 1 || ty_is_complex[rt] == 1] {
            // complex arithmetic (book 6.x); no implicit conversion in
            if[lt != rt || (o != T_PLUS && o != T_MINUS && o != T_STAR && o != T_SLASH)] {
                eval sem_err["S004", n, msg_types["Complex arithmetic needs two complex operands and + - * /, found ", lt, " and ", rt, " (convert with as complex)"]];
                return set_ty[n, ty_error[]];
            };
            op set[qword[n + NF]] = 7;
            return set_ty[n, lt];
        };
        eval need_cap[l, 1, n];
        eval need_cap[r, 1, n];
        if[is_bit_op[o] == 1] {
            if[ty_is_int[lt] == 0 || ty_is_int[rt] == 0] {
                eval sem_err["S004", n, msg_types["Bitwise operators need integers, found ", lt, " and ", rt, ""]];
                return set_ty[n, ty_error[]];
            };
            if[o == T_SHL || o == T_SHR || o == T_ROTL || o == T_ROTR] {
                // the result has the left operand's type; the count adapts
                if[qword[lt] == TY_ULIT && want != 0 && ty_is_int[want] == 1] {
                    eval concretize[l, want];
                    op set[qword[l + NTY]] = want;
                };
                mut expr[ltt] = qword[l + NTY];
                if[qword[ltt] == TY_ULIT] {
                    return set_ty[n, ltt];
                };
                eval concretize[r, ltt];
                return set_ty[n, ltt];
            };
        };
        if[ty_is_numeric[lt] == 0 || ty_is_numeric[rt] == 0] {
            eval sem_err["S004", n, msg_types["Arithmetic needs numbers, found ", lt, " and ", rt, ""]];
            return set_ty[n, ty_error[]];
        };
        expr[u] = ty_unify_num[lt, rt];
        if[u == 0] {
            eval sem_err["S004", n, msg_types["Mixed operand types ", lt, " and ", rt, " need an explicit cast"]];
            return set_ty[n, ty_error[]];
        };
        if[o == T_PERCENT && ty_is_float[u] == 1] {
            eval sem_err["S004", n, "'%' needs integer operands"];
        };
        if[qword[u] != TY_ULIT && qword[u] != TY_FLIT] {
            eval concretize[l, u];
            eval concretize[r, u];
        };
        return set_ty[n, u];
    };
    eval sem_err["S006", n, "This operator is not supported yet"];
    return set_ty[n, ty_error[]];
}

// x as T (book 7.x): numeric conversions and same-size reinterpretation
declare func[check_as(n[ptr])] return[ptr] {
    mut expr[tn] = qword[n + NB];
    if[tn != 0 && qword[tn] == N_TUPLE] {
        // as[T] / as[truncate, T]: the last entry is the type
        mut expr[a] = qword[tn + NA];
        limit[][a != 0 && qword[a + NNEXT] != 0][] {
            if[node_name_is[a, "truncate"] == 1] {
                op set[qword[n + NFLAGS]] = qword[n + NFLAGS] | F_ERR;
            };
            op set[a] = qword[a + NNEXT];
        };
        op set[tn] = a;
    };
    expr[target] = concrete_type[resolve_type[tn], tn, "The target of as"];
    expr[vt] = check_value[qword[n + NA], target];
    if[qword[vt] == TY_ANY && qword[target] != TY_ANY] {
        // any as T: checked against the carried type id (book 3.3.10)
        op set[qword[n + NE]] = target;
        op set[qword[n + NF]] = AK_ANYAS;
        return set_ty[n, target];
    };
    if[qword[vt] == TY_UNION && (qword[n + NFLAGS] & F_RAW) == 0] {
        // u as T: the payload when the tag is T, else R003 (book 12.6)
        expr[av] = union_find_type[vt, target];
        if[av == 0 || qword[av + VPAY] != target] {
            eval sem_err["S044", n, msg_types["as: ", target, " is not a variant of ", vt, ""]];
        };
        op set[qword[n + NE]] = target;
        op set[qword[n + NF]] = AK_VARIANT;
        op set[qword[n + NSYM]] = av;
        return set_ty[n, target];
    };
    if[ty_is_complex[vt] == 1 && ty_is_complex[target] == 0 && ty_is_numeric[target] == 1] {
        // complex -> scalar: the real part, with W019 (book 7.5)
        eval diag_report[PH_WARNING, "W019", "Converting complex to a scalar discards the imaginary part", qword[n + NSRC], qword[n + NPOS]];
        expr[rp] = fe_alloc[NODE_SIZE];
        eval fe_copy[rp, n, NODE_SIZE];
        op set[qword[rp]] = N_MEMBER;
        op set[qword[rp + NA]] = qword[n + NA];
        op set[qword[rp + NB]] = "re";
        op set[qword[rp + NC]] = 2;
        op set[qword[rp + NE]] = 0;
        op set[qword[rp + NF]] = 0;
        op set[qword[rp + NTY]] = 0;
        op set[qword[rp + NNEXT]] = 0;
        op set[qword[n + NA]] = rp;
        return check_as[n];
    };
    if[ty_is_complex[target] == 1 && ty_is_complex[vt] == 0 && ty_is_numeric[vt] == 1] {
        return complex_from_scalar[n];
    };
    expr[sk] = qword[vt];
    expr[dk] = qword[target];
    op set[qword[n + NE]] = target;
    if[sk == TY_ERROR || dk == TY_ERROR] {
        return set_ty[n, target];
    };
    if[sk == TY_CLOSURE && dk == TY_FUNC] {
        // book 13.16.7: only a zero-capture closure becomes a thin func
        expr[cn] = qword[n + NA];
        if[qword[cn] != N_CLOSURE || qword[cn + NA] != 0] {
            eval sem_err["S066", n, "Only a closure with no captures converts to a func"];
        } elif[ty_list_eq[qword[vt + TA], qword[target + TA]] == 0 || qword[vt + TC] != qword[target + TC]] {
            eval sem_err["S006", n, msg_types["Cannot convert ", vt, " to ", target, ""]];
        };
        op set[qword[n + NE]] = target;
        return set_ty[n, target];
    };
    mut expr[ok] = 0;
    if[ty_is_numeric[vt] == 1 && ty_is_numeric[target] == 1] {
        op set[ok] = 1;
    };
    if[(sk == TY_CHAR || sk == TY_BOOL) && dk == TY_INT] {
        op set[ok] = 1;
    };
    if[sk == TY_INT && dk == TY_CHAR] {
        op set[ok] = 1;
    };
    if[(sk == TY_PTR || sk == TY_RAWPTR || sk == TY_CSTR) && (dk == TY_PTR || dk == TY_RAWPTR || dk == TY_CSTR)] {
        op set[ok] = 1;
    };
    if[vt == target] {
        op set[ok] = 1;
    };
    if[sk == TY_ARRAY && dk == TY_ARRAY && ty_size[vt] == ty_size[target] && ty_scalar[vt] == ty_scalar[target]] {
        // an array and its mathematical counterpart (book 2.2.3)
        op set[ok] = 1;
    };
    if[(sk == TY_SLICE && qword[vt + TA] == ty_named[TN_U8] && dk == TY_STR) || (sk == TY_STR && dk == TY_SLICE && qword[target + TA] == ty_named[TN_U8])] {
        // bytes and str share { data, len } (book 2.2.4)
        op set[ok] = 1;
    };
    if[ok == 0] {
        eval sem_err["S006", n, msg_types["Cannot convert ", vt, " to ", target, " with as"]];
    };
    return set_ty[n, target];
}

// ── statements ──────────────────────────────────────────────────────────

declare func[new_local(kind[int], name[ptr], nlen[int], t[ptr], decl[ptr], mutable[int])] return[ptr] {
    expr[s] = sym_new[kind, name, nlen, t, decl];
    if[mutable == 1] {
        op set[qword[s + SFLAGS]] = SF_MUT;
    };
    op set[qword[s + SID]] = G_nslot;
    op set[G_nslot] += 1;
    eval local_add[s];
    return s;
}

// check_function(decl, owner store or 0)
declare func[check_function(fn[ptr], owner[ptr])] return[void] {
    if[(qword[fn + NFLAGS] & F_MACRO) != 0] {
        // a splicing generator: checked where its @ast lands (book 22.9)
        return;
    };
    expr[fsym] = qword[fn + NSYM];
    if[fsym != 0] {
        if[(qword[fsym + SFLAGS] & SF_CHECKED) != 0] {
            return;
        };
        op set[qword[fsym + SFLAGS]] = qword[fsym + SFLAGS] | SF_CHECKED;
    };
    expr[mark] = scope_mark[];
    op set[G_fn] = fn;
    op set[G_fn_ret] = qword[fn + NTY];
    op set[G_fn_mark] = mark;
    op set[G_loop] = 0;
    op set[G_nslot] = 0;
    mut expr[p] = qword[fn + NC];
    limit[][p != 0][] {
        expr[pt] = qword[p + NTY];
        expr[ps] = new_local[SK_PARAM, qword[p + NA], qword[p + NB], pt, p, 0];
        if[qword[p + NCON] != 0 && qword[qword[p + NCON]] == 0 - 77] {
            // a refined parameter: its precondition proves it in the body
            eval refsym_add[ps, qword[p + NCON]];
        };
        if[qword[pt] == TY_STORE] {
            // a store parameter is the caller's instance (book 15.1):
            // its fields are reached through the address it holds
            op set[qword[ps + SFLAGS]] = SF_BYREF;
        };
        op set[qword[p + NE]] = ps;
        op set[p] = qword[p + NNEXT];
    };
    expr[body] = qword[fn + NE];
    eval check_contracts[fn];
    op set[G_nsafe] = 0;
    eval pre_range_facts[fn];
    expr[raw] = raw_body[fn];
    if[raw != 0] {
        // = @sigil { ... } (book 25.3): the body is sigIL, not checked here
        // (an @asm body is the target's assembly, book 15.8)
        op set[qword[fn + NFLAGS]] = qword[fn + NFLAGS] | F_RAWBODY;
        expr[fs0] = qword[fn + NSYM];
        if[fs0 != 0] {
            op set[qword[fs0 + SAUX]] = G_nslot;
        };
        eval scope_reset[mark];
        op set[G_fn] = 0;
        return;
    };
    eval check_block_stmts[qword[body + NA], 1];
    // memory safety (book ch. 5)
    if[diag_error_count[] == 0] {
        eval safety_check_fn[fn];
    };
    // S057: a non-void function must not fall off its end
    if[qword[G_fn_ret] != TY_VOID && qword[G_fn_ret] != TY_ERROR && block_terminates[body] == 0] {
        if[range_is[qword[fn + NA], qword[fn + NB], "main"] == 0] {
            eval sem_err["S057", fn, msg_name["Function '", qword[fn + NA], qword[fn + NB], "' can reach its end without returning a value"]];
        };
    };
    eval check_infer_set[fn];
    // record the slot count for codegen (aux of the function symbol)
    expr[fs] = qword[fn + NSYM];
    if[fs != 0] {
        op set[qword[fs + SAUX]] = G_nslot;
    };
    eval scope_reset[mark];
    op set[G_fn] = 0;
}

// check a statement list; top = 1 for a function body (its last
// expression without ';' is the implicit return)
declare func[check_block_stmts(first[ptr], top[int])] return[void] {
    mut expr[s] = first;
    limit[][s != 0][] {
        if[top == 1 && qword[s + NNEXT] == 0 && qword[s] == N_EXPRSTMT && (qword[s + NFLAGS] & F_NOSEMI) != 0 && qword[qword[s + NA]] != N_RAWBLOCK] {
            // implicit return (book 10.4)
            expr[e] = qword[s + NA];
            if[qword[G_fn_ret] == TY_VOID] {
                eval check_value[e, 0];
            } elif[qword[G_fn_ret] == TY_META] {
                eval deduce_return[e];
            } else {
                expr[t] = check_value[e, G_fn_ret];
                if[assignable[t, G_fn_ret] == 0] {
                    eval sem_err["S006", e, msg_types["Implicit return of ", t, " where ", G_fn_ret, " is expected"]];
                };
                op set[qword[s + NFLAGS]] = qword[s + NFLAGS] | F_RAW;
            };
        } else {
            eval check_stmt[s];
        };
        op set[s] = qword[s + NNEXT];
    };
}

declare func[check_block(b[ptr])] return[void] {
    expr[mark] = scope_mark[];
    eval check_block_stmts[qword[b + NA], 0];
    eval scope_reset[mark];
}

declare func[check_stmt(s[ptr])] return[void] {
    expr[k] = qword[s];
    if[k == N_BIND] {
        eval check_bind[s];
        return;
    };
    if[k == N_CONST] {
        expr[cs] = new_local[SK_CONST, qword[s + NA], qword[s + NB], 0, s, 0];
        op set[qword[s + NE]] = cs;
        eval resolve_const[s, cs];
        return;
    };
    if[k == N_SET || k == N_ASSIGN] {
        eval check_set[s];
        return;
    };
    if[k == N_RETURN] {
        if[qword[s + NA] == 0] {
            if[qword[G_fn_ret] != TY_VOID && range_is[qword[G_fn + NA], qword[G_fn + NB], "main"] == 0] {
                eval sem_err["S006", s, msg_types["'return;' in a function returning ", G_fn_ret, "", ty_void[], ""]];
            };
            return;
        };
        if[qword[G_fn_ret] == TY_META] {
            eval deduce_return[qword[s + NA]];
            return;
        };
        expr[t] = check_value[qword[s + NA], G_fn_ret];
        if[assignable[t, G_fn_ret] == 0] {
            if[G_ret_deduced == G_fn && G_fn != 0] {
                eval sem_err["S047", qword[s + NA], msg_types["Ambiguous return type: this return is ", t, ", an earlier one fixed ", G_fn_ret, ""]];
            } else {
                eval sem_err["S006", qword[s + NA], msg_types["Return value of type ", t, " where ", G_fn_ret, " is expected"]];
            };
        };
        return;
    };
    if[k == N_BREAK] {
        if[G_loop == 0] {
            eval sem_err["S010", s, "break used outside a loop"];
        };
        return;
    };
    if[k == N_CONTINUE] {
        if[G_loop == 0] {
            eval sem_err["S010", s, "continue used outside a loop"];
        };
        return;
    };
    if[k == N_GUARD] {
        eval check_cond[qword[s + NA]];
        eval check_block[qword[s + NB]];
        if[block_terminates[qword[s + NB]] == 0] {
            eval sem_err["S088", s, "The guard's else block must terminate on every path"];
        };
        return;
    };
    if[k == N_HALT] {
        return;
    };
    if[k == N_IF] {
        eval check_if_stmt[s];
        return;
    };
    if[k == N_LIMIT] {
        expr[mark] = scope_mark[];
        if[qword[s + NA] != 0] {
            eval check_limit_init[qword[s + NA]];
        };
        if[qword[s + NB] != 0] {
            eval check_cond[qword[s + NB]];
        };
        if[qword[s + NC] != 0] {
            eval check_stmt[qword[s + NC]];
        };
        eval check_loop_invariants[s];
        op set[G_loop] += 1;
        eval check_block[qword[s + ND]];
        op set[G_loop] -= 1;
        eval scope_reset[mark];
        return;
    };
    if[k == N_OVER] {
        expr[mark] = scope_mark[];
        expr[ft] = check_expr[qword[s + NC], 0];
        expr[tt] = check_expr[qword[s + ND], ft];
        mut expr[u] = ty_unify_num[ft, tt];
        if[u == 0 || ty_is_int[u] == 0] {
            eval sem_err["S004", s, msg_types["over needs integer bounds, found ", ft, " and ", tt, ""]];
            op set[u] = ty_named[TN_I64];
        };
        op set[u] = ty_default[u];
        eval concretize[qword[s + NC], u];
        eval concretize[qword[s + ND], u];
        if[qword[s + NE] != 0] {
            eval check_value[qword[s + NE], u];
        };
        expr[vs] = new_local[SK_LOCAL, qword[s + NA], qword[s + NB], u, s, 0];
        op set[qword[s + NTY]] = u;
        eval over_set_sym[s, vs];
        eval check_loop_invariants[s];
        expr[safe_mark] = G_nsafe;
        eval over_range_fact[s, vs];
        op set[G_loop] += 1;
        eval check_block[qword[s + NF]];
        op set[G_loop] -= 1;
        op set[G_nsafe] = safe_mark;
        eval scope_reset[mark];
        return;
    };
    if[k == N_MATCH] {
        eval check_match[s, 0, 0];
        return;
    };
    if[k == N_EVAL || k == N_OPSTMT] {
        eval check_value[qword[s + NA], 0];
        return;
    };
    if[k == N_EXPRSTMT && qword[s + NA] != 0 && qword[qword[s + NA]] == N_MATCH && is_typeof_node[qword[qword[s + NA] + NA]] == 1] {
        // match typeof[T] { ... } as a statement: it becomes the chosen arm
        expr[mnx] = qword[s + NNEXT];
        eval fe_copy[s, qword[s + NA], NODE_SIZE];
        op set[qword[s + NNEXT]] = mnx;
        eval check_match[s, 0, 0];
        return;
    };
    if[k == N_EXPRSTMT && qword[s + NA] != 0 && qword[qword[s + NA]] == N_RAWBLOCK] {
        // a @sigil block among statements (book 31.2): sigIL, unchecked
        expr[rb] = qword[s + NA];
        if[range_is[qword[qword[rb + NA] + NA], qword[qword[rb + NA] + NB], "@asm"] == 1] {
            eval sem_err["C080", rb, "@asm is an op body (op f[...] = @asm { ... }): sigil cannot place raw assembly among statements; use a @sigil block"];
        };
        return;
    };
    if[k == N_EXPRSTMT && qword[s + NA] != 0 && qword[qword[s + NA]] == N_MATCH] {
        // a match statement: its arms may be blocks
        eval check_match[qword[s + NA], 0, 0];
        return;
    };
    if[k == N_EXPRSTMT] {
        eval check_value[qword[s + NA], 0];
        return;
    };
    if[k == N_BLOCK] {
        if[(qword[s + NFLAGS] & F_UNSAFE) != 0] {
            op set[G_unsafe_depth] += 1;
            eval check_block[s];
            op set[G_unsafe_depth] -= 1;
            return;
        };
        eval check_block[s];
        return;
    };
    if[k == N_BLOCKEXPR] {
        eval check_block[qword[s + NA]];
        return;
    };
    if[k == N_ATTR || k == N_OPAQUE] {
        return;
    };
    if[k == N_DEFER] {
        // defer / errdefer (book 23.7): the statement runs at scope exit
        eval check_stmt[qword[s + NA]];
        return;
    };
    if[k == N_ASSERT] {
        eval check_cond[qword[s + NA]];
        return;
    };
    if[k == N_COMPTIME] {
        // a comptime block as a statement: run at compile time (book 22.1)
        eval check_comptime[s, ty_void[]];
        return;
    };
    eval sem_err["S006", s, "This statement is not supported yet"];
}

// the loop variable of an over statement: after checking, the N_OVER
// node's b slot (the name length) holds the variable's symbol
declare func[over_set_sym(s[ptr], vs[ptr])] return[void] {
    op set[qword[s + NB]] = vs;
}

declare func[check_cond(c[ptr])] return[void] {
    expr[t] = check_value[c, ty_named[TN_BOOL]];
    if[qword[t] != TY_BOOL && qword[t] != TY_ERROR] {
        eval sem_err["S004", c, msg_types["A condition must be bool, not ", t, "", ty_void[], ""]];
    };
}

declare func[check_if_stmt(s[ptr])] return[void] {
    eval check_cond[qword[s + NA]];
    eval check_block[qword[s + NB]];
    expr[e] = qword[s + NC];
    if[e != 0] {
        if[qword[e] == N_IF] {
            eval check_if_stmt[e];
        } else {
            eval check_block[e];
        };
    };
}

// if used as a value: each branch's last expression is the value
declare func[check_if_expr(s[ptr], want[ptr])] return[ptr] {
    eval check_if_stmt[s];
    return set_ty[s, ty_void[]];
}

// limit[i = 0]: assigns an existing mutable variable or declares i
declare func[check_limit_init(a[ptr])] return[void] {
    if[qword[a] == N_ASSIGN && qword[qword[a + NA]] == N_IDENT && qword[a + NC] == T_EQ] {
        expr[id] = qword[a + NA];
        expr[s] = lookup[qword[id + NA], qword[id + NB], G_fn_mark];
        if[s == 0] {
            expr[t] = check_value[qword[a + NB], 0];
            expr[ls] = new_local[SK_LOCAL, qword[id + NA], qword[id + NB], t, a, 1];
            op set[qword[id + NE]] = ls;
            op set[qword[id + NTY]] = t;
            op set[qword[a + NFLAGS]] = F_RAW;    // declares the variable
            return;
        };
    };
    eval check_stmt[a];
}

declare func[check_bind(s[ptr])] return[void] {
    mut expr[t] = 0;
    if[qword[s + NC] != 0] {
        op set[t] = resolve_type[qword[s + NC]];
    };
    if[t != 0 && qword[t] == TY_SYM] {
        // expr f: sym = formula (book 21.4): a formula, not a slot
        expr[sls] = new_local[SK_LOCAL, qword[s + NA], qword[s + NB], t, s, 0];
        op set[qword[s + NE]] = sls;
        if[qword[s + ND] == 0] {
            eval sem_err["S006", s, "A sym binding needs a formula"];
            return;
        };
        op set[qword[sls + SVAL]] = sym_simplify[sym_build[qword[s + ND]]];
        return;
    };
    if[qword[s + NC] != 0 && refinement_of[qword[s + NC]] != 0 && G_fn != 0] {
        eval refine_binding[s, refinement_of[qword[s + NC]]];
    };
    if[t != 0 && qword[t] == TY_META] {
        // expr x: num = v (book 1.2 rule 3): no num slot exists; the
        // binding takes v's concrete type, which must belong to num
        expr[mt] = t;
        op set[t] = 0;
        if[qword[s + ND] == 0] {
            eval sem_err["S086", s, msg_types["A ", mt, " binding needs an initializer: a meta-type cannot be instantiated", ty_void[], ""]];
            op set[t] = ty_error[];
        } elif[qword[mt + TA] == MF_CALLABLE] {
            eval sem_err["S086", s, "A binding cannot be declared bare callable: give its concrete signature (book 1.8)"];
            op set[t] = ty_error[];
        } else {
            expr[iv] = check_value[qword[s + ND], 0];
            expr[ivc] = ty_default[iv];
            if[qword[iv] != ivc] {
                eval concretize[qword[s + ND], ivc];
            };
            if[meta_member[ivc, mt] == 0] {
                eval sem_err["S005", qword[s + ND], msg_types["Initializer of type ", ivc, " is not a member of ", mt, ""]];
            };
            op set[t] = ivc;
            op set[qword[s + NC]] = 0;
        };
    };
    if[qword[s + ND] != 0] {
        expr[vt] = check_value[qword[s + ND], t];
        if[t == 0] {
            op set[t] = vt;
            if[qword[t] == TY_NULL] {
                eval sem_err["S046", s, "Ambiguous null: give the binding a type"];
                op set[t] = ty_error[];
            };
            if[qword[t] == TY_VOID || qword[t] == TY_NS || qword[t] == TY_TYPE] {
                eval sem_err["S006", qword[s + ND], msg_types["Cannot bind a value of type ", vt, "", ty_void[], ""]];
                op set[t] = ty_error[];
            };
        } elif[assignable[vt, t] == 0] {
            eval sem_err["S005", qword[s + ND], msg_types["Initializer of type ", vt, " is not assignable to ", t, ""]];
        };
    } elif[t == 0] {
        eval sem_err["S006", s, "A binding needs a type or an initializer"];
        op set[t] = ty_error[];
    };
    mut expr[m] = 0;
    if[(qword[s + NFLAGS] & F_MUT) != 0] {
        op set[m] = 1;
    };
    expr[ls] = new_local[SK_LOCAL, qword[s + NA], qword[s + NB], t, s, m];
    op set[qword[s + NE]] = ls;
    eval refine_binding_done[s];
    op set[qword[s + NTY]] = t;
}

// set place = v / set place op= v
declare func[check_set(s[ptr])] return[void] {
    expr[place] = qword[s + NA];
    expr[pt] = check_expr[place, 0];
    if[qword[pt] == TY_ERROR] {
        eval check_value[qword[s + NB], 0];
        return;
    };
    if[is_place[place] == 0] {
        eval sem_err["S011", place, "The target of set must be a variable, field, or element"];
        eval check_value[qword[s + NB], 0];
        return;
    };
    eval check_mutable[place];
    expr[vt] = check_value[qword[s + NB], pt];
    expr[o] = qword[s + NC];
    if[qword[place] == N_IDENT && qword[place + NE] != 0 && refsym_find[qword[place + NE]] != 0] {
        eval refine_assign[s, place, refsym_find[qword[place + NE]], o];
    };
    if[o == T_EQ] {
        if[assignable[vt, pt] == 0] {
            eval sem_err["S011", qword[s + NB], msg_types["Cannot assign a value of type ", vt, " to a place of type ", pt, ""]];
        };
        return;
    };
    // compound: the operator applies at the place's type
    expr[base_op] = o - T_ASSIGN_OFS;
    if[is_bit_op[base_op] == 1] {
        if[ty_is_int[pt] == 0 || ty_is_int[vt] == 0] {
            eval sem_err["S004", s, msg_types["Bitwise compound assignment needs integers, found ", pt, " and ", vt, ""]];
        };
        return;
    };
    if[ty_is_numeric[pt] == 0 || ty_is_numeric[vt] == 0] {
        eval sem_err["S004", s, msg_types["Compound assignment needs numbers, found ", pt, " and ", vt, ""]];
        return;
    };
    if[assignable[vt, pt] == 0] {
        eval sem_err["S011", qword[s + NB], msg_types["Cannot combine a value of type ", vt, " into a place of type ", pt, ""]];
    };
}

// match on an integer/char/bool (unions are book ch. 12, B5)
declare func[check_match(s[ptr], want[ptr], is_value[int])] return[ptr] {
    if[is_typeof_node[qword[s + NA]] == 1] {
        return fold_type_match[s, want, is_value];
    };
    expr[st] = check_value[qword[s + NA], 0];
    if[qword[st] == TY_UNION] {
        return check_match_union[s, st, want, is_value];
    };
    mut expr[result] = 0;
    mut expr[has_default] = 0;
    mut expr[narm] = 0;
    mut expr[arm] = qword[s + NB];
    limit[][arm != 0][] {
        op set[narm] += 1;
        expr[mark] = scope_mark[];
        expr[pat] = qword[arm + NA];
        expr[pk] = qword[pat];
        if[pk == N_WILD] {
            op set[has_default] = 1;
        } elif[pk == N_RANGE] {
            if[qword[pat + NA] != 0] {
                eval check_value[qword[pat + NA], st];
            };
            if[qword[pat + NB] != 0] {
                eval check_value[qword[pat + NB], st];
            };
        } elif[pk == N_IDENT && lookup[qword[pat + NA], qword[pat + NB], G_fn_mark] == 0] {
            // a binding pattern: names the scrutinee
            expr[bs] = new_local[SK_LOCAL, qword[pat + NA], qword[pat + NB], st, pat, 0];
            op set[qword[pat + NE]] = bs;
            op set[qword[pat + NTY]] = st;
            op set[qword[pat + NFLAGS]] = qword[pat + NFLAGS] | F_RAW;
            if[qword[arm + NB] == 0] {
                op set[has_default] = 1;
            };
        } elif[pk == N_TYPEUNION] {
            mut expr[alt] = qword[pat + NA];
            limit[][alt != 0][] {
                eval check_value[alt, st];
                op set[alt] = qword[alt + NNEXT];
            };
        } else {
            expr[pt] = check_value[pat, st];
            if[assignable[pt, st] == 0 && qword[pt] != TY_ERROR && qword[st] != TY_ERROR] {
                eval sem_err["S006", pat, msg_types["Pattern of type ", pt, " cannot match a value of type ", st, ""]];
            };
        };
        if[qword[arm + NB] != 0] {
            eval check_cond[qword[arm + NB]];
        };
        op set[result] = check_arm_body[qword[arm + NC], want, result, is_value];
        eval scope_reset[mark];
        op set[arm] = qword[arm + NNEXT];
    };
    if[narm == 0] {
        eval sem_err["S016", s, "Empty match statement"];
    };
    eval warn_match_arms[s];
    if[has_default == 0 && qword[st] != TY_BOOL && qword[st] != TY_ERROR] {
        eval sem_err["S041", s, "Non-exhaustive match: add a _ arm"];
    };
    op set[qword[s + NE]] = st;
    if[result == 0] {
        op set[result] = ty_void[];
    };
    return set_ty[s, result];
}

// ── sum types: construction, match, ?, catch (book 12, 23) ──────────────

// arguments of a variant constructor against its payload
declare func[check_variant_args(n[ptr], v[ptr], ut[ptr])] return[ptr] {
    op set[qword[n + NF]] = AK_VARIANT;
    op set[qword[n + NE]] = v;
    expr[pay] = qword[v + VPAY];
    expr[args] = qword[n + NB];
    if[pay == 0] {
        if[args != 0] {
            eval sem_err["S008", n, msg_name["Variant '", qword[v + VNAME], qword[v + VLEN], "' carries no payload"]];
        };
        return set_ty[n, ut];
    };
    if[qword[pay] == TY_TUPLE] {
        mut expr[m] = qword[pay + TA];
        mut expr[a] = args;
        limit[][m != 0 && a != 0][] {
            mut expr[av] = a;
            if[qword[a] == N_NAMEDARG] {
                op set[av] = qword[a + NC];
            };
            expr[at] = check_value[av, qword[m + TA]];
            if[assignable[at, qword[m + TA]] == 0] {
                eval sem_err["S007", av, msg_types["Payload of type ", at, " where ", qword[m + TA], " is expected"]];
            };
            op set[m] = qword[m + TB];
            op set[a] = qword[a + NNEXT];
        };
        if[m != 0 || a != 0] {
            eval sem_err["S008", n, "Wrong number of payload values for this variant"];
        };
        return set_ty[n, ut];
    };
    if[args == 0 || qword[args + NNEXT] != 0] {
        eval sem_err["S008", n, "This variant takes exactly one payload value"];
        return set_ty[n, ut];
    };
    expr[at] = check_value[args, pay];
    if[assignable[at, pay] == 0] {
        eval sem_err["S007", args, msg_types["Payload of type ", at, " where ", pay, " is expected"]];
    };
    return set_ty[n, ut];
}

// the variant a pattern names, or 0: a variant name (Red, Ok[v]) or a
// variant's type (i64, str, null, i64[n])
declare func[pattern_variant(st[ptr], pat[ptr])] return[ptr] {
    mut expr[head] = pat;
    if[qword[pat] == N_APPLY] {
        op set[head] = qword[pat + NA];
    };
    if[qword[head] == N_NULL] {
        return union_find_type[st, ty_named[TN_NULL]];
    };
    if[qword[head] == N_MEMBER && (qword[qword[head + NA]] == N_IDENT || (qword[qword[head + NA]] == N_MEMBER && (qword[qword[head + NA] + NFLAGS] & F_PATH) != 0))] {
        // Color.Red, or mod::Color.Red from another module, as a pattern
        return union_find_named[st, qword[head + NB], qword[head + NC]];
    };
    if[qword[head] == N_APPLY && qword[st + TC] == 0 && is_type_expr[head] == 1] {
        // ptr[T][p]: a variant named by a constructed type
        return union_find_type[st, resolve_type[head]];
    };
    if[qword[head] != N_IDENT] {
        return 0;
    };
    expr[byname] = union_find_named[st, qword[head + NA], qword[head + NB]];
    if[byname != 0] {
        return byname;
    };
    if[qword[st + TC] == 0 && (is_type_expr[head] == 1 || gbind_find[qword[head + NA], qword[head + NB]] != 0)] {
        expr[pt] = resolve_type[head];
        mut expr[v] = qword[st + TA];
        limit[][v != 0][] {
            if[qword[v + VPAY] == pt] {
                return v;
            };
            op set[v] = qword[v + VNEXT];
        };
    };
    return 0;
}

declare func[check_match_union(s[ptr], st[ptr], want[ptr], is_value[int])] return[ptr] {
    mut expr[result] = 0;
    mut expr[has_default] = 0;
    expr[seen] = fe_alloc[qword[st + TB] * 8 + 8];
    mut expr[arm] = qword[s + NB];
    if[arm == 0] {
        eval sem_err["S016", s, "Empty match statement"];
    };
    expr[scrut] = qword[s + NA];
    limit[][arm != 0][] {
        expr[mark] = scope_mark[];
        expr[pat] = qword[arm + NA];
        expr[pk] = qword[pat];
        if[pk == N_WILD] {
            op set[has_default] = 1;
        } else {
            expr[v] = pattern_variant[st, pat];
            if[v == 0] {
                if[pk == N_IDENT && qword[arm + NB] == 0 && lookup[qword[pat + NA], qword[pat + NB], G_fn_mark] == 0] {
                    // a catch-all binding of the whole union
                    expr[bs] = new_local[SK_LOCAL, qword[pat + NA], qword[pat + NB], st, pat, 0];
                    op set[qword[pat + NE]] = bs;
                    op set[qword[pat + NFLAGS]] = qword[pat + NFLAGS] | F_RAW;
                    op set[has_default] = 1;
                } else {
                    eval sem_err["S041", pat, msg_types["This pattern names no variant of ", st, "", ty_void[], ""]];
                };
            } else {
                op set[qword[pat + NSYM]] = v;
                if[qword[seen + qword[v + VIDX] * 8] == 1 && qword[arm + NB] == 0] {
                    eval sem_err["S042", pat, "Duplicate variant arm in match"];
                };
                if[qword[arm + NB] == 0] {
                    op set[qword[seen + qword[v + VIDX] * 8]] = 1;
                };
                eval bind_variant_payload[pat, v, scrut];
            };
        };
        if[qword[arm + NB] != 0] {
            eval check_cond[qword[arm + NB]];
        };
        op set[result] = check_arm_body[qword[arm + NC], want, result, is_value];
        eval scope_reset[mark];
        op set[arm] = qword[arm + NNEXT];
    };
    eval warn_match_arms[s];
    if[has_default == 0] {
        // exhaustiveness (S041): every variant needs an arm
        expr[mb] = buf_new[64];
        mut expr[missing] = 0;
        mut expr[v] = qword[st + TA];
        limit[][v != 0][] {
            if[qword[seen + qword[v + VIDX] * 8] == 0] {
                if[missing > 0] {
                    eval buf_cstr[mb, ", "];
                };
                if[qword[v + VNAME] != 0] {
                    eval buf_mem[mb, qword[v + VNAME], qword[v + VLEN]];
                } else {
                    eval buf_cstr[mb, ty_name[qword[v + VPAY]]];
                };
                op set[missing] += 1;
            };
            op set[v] = qword[v + VNEXT];
        };
        if[missing > 0] {
            expr[m2] = buf_new[96];
            eval buf_cstr[m2, "Non-exhaustive match: missing variants: "];
            eval buf_mem[m2, buf_data[mb], buf_len[mb]];
            eval sem_err["S041", s, buf_cstr_copy[m2]];
        };
    };
    op set[qword[s + NE]] = st;
    if[result == 0] {
        op set[result] = ty_void[];
    };
    return set_ty[s, result];
}

// the payload bindings of a variant pattern: T[n] / Ok[v] / Node[a, b];
// a bare type pattern (i64 =>) rebinds the scrutinee's own name to the
// payload snapshot (book 12.5)
declare func[bind_variant_payload(pat[ptr], v[ptr], scrut[ptr])] return[void] {
    expr[pay] = qword[v + VPAY];
    if[qword[pat] == N_APPLY] {
        mut expr[a] = qword[pat + NB];
        if[pay == 0] {
            if[a != 0] {
                eval sem_err["S008", pat, "This variant carries no payload to bind"];
            };
            return;
        };
        if[qword[pay] == TY_TUPLE] {
            mut expr[m] = qword[pay + TA];
            limit[][a != 0 && m != 0][] {
                eval bind_one[a, qword[m + TA]];
                op set[a] = qword[a + NNEXT];
                op set[m] = qword[m + TB];
            };
            return;
        };
        if[a != 0] {
            eval bind_one[a, pay];
        };
        return;
    };
    if[pay != 0 && qword[v + VNAME] == 0 && qword[scrut] == N_IDENT] {
        // i64 => : the scrutinee's name now means the payload
        expr[bs] = new_local[SK_LOCAL, qword[scrut + NA], qword[scrut + NB], pay, pat, 0];
        op set[qword[pat + NE]] = bs;
    };
}

declare func[bind_one(a[ptr], t[ptr])] return[void] {
    if[qword[a] == N_WILD] {
        return;
    };
    if[qword[a] != N_IDENT] {
        eval sem_err["S006", a, "A payload binding must be a name or _"];
        return;
    };
    expr[bs] = new_local[SK_LOCAL, qword[a + NA], qword[a + NB], t, a, 0];
    op set[qword[a + NE]] = bs;
    op set[qword[a + NTY]] = t;
}

// e? (book 23.5): the Ok payload, or return the error from this function;
// on T | null, the T, or return null
declare func[check_try(n[ptr])] return[ptr] {
    expr[t] = check_value[qword[n + NA], 0];
    if[qword[t] == TY_ERROR] {
        return set_ty[n, t];
    };
    if[ty_is_result[t] == 1] {
        expr[okt] = qword[qword[t + TA] + VPAY];
        expr[errt] = qword[qword[qword[t + TA] + VNEXT] + VPAY];
        if[G_fn_ret == 0 || ty_is_result[G_fn_ret] == 0] {
            eval sem_err["S090", n, msg_types["? propagates ", errt, " but the function does not return a Result", ty_void[], ""]];
            return set_ty[n, okt];
        };
        expr[fe] = qword[qword[qword[G_fn_ret + TA] + VNEXT] + VPAY];
        if[assignable[errt, fe] == 0] {
            eval sem_err["S090", n, msg_types["Error type ", errt, " is not assignable to the function's error type ", fe, ""]];
        };
        return set_ty[n, okt];
    };
    if[qword[t] == TY_UNION && union_find_type[t, ty_named[TN_NULL]] != 0] {
        if[G_fn_ret == 0 || qword[G_fn_ret] != TY_UNION || union_find_type[G_fn_ret, ty_named[TN_NULL]] == 0] {
            eval sem_err["S090", n, "? on an optional needs a function returning an optional"];
        };
        return set_ty[n, union_non_null[t]];
    };
    eval sem_err["S090", n, msg_types["? needs a Result or an optional, not ", t, "", ty_void[], ""]];
    return set_ty[n, ty_error[]];
}

// T | null without its null: T itself, or the smaller union
declare func[union_non_null(t[ptr])] return[ptr] {
    expr[head] = fe_alloc[8];
    mut expr[v] = qword[t + TA];
    limit[][v != 0][] {
        if[qword[v + VPAY] != ty_named[TN_NULL]] {
            eval list_append_ty[head, qword[v + VPAY]];
        };
        op set[v] = qword[v + VNEXT];
    };
    return ty_union_of[qword[head]];
}

// e catch[default] / catch[e] { handler } / catch[Variant => v, ...]
// (book 23.6): the Ok payload, or the recovery value
declare func[check_catch(n[ptr], want[ptr])] return[ptr] {
    expr[t] = check_value[qword[n + NA], 0];
    if[qword[t] == TY_ERROR] {
        return set_ty[n, t];
    };
    mut expr[okt] = 0;
    mut expr[errt] = 0;
    if[ty_is_result[t] == 1] {
        op set[okt] = qword[qword[t + TA] + VPAY];
        op set[errt] = qword[qword[qword[t + TA] + VNEXT] + VPAY];
    } elif[qword[t] == TY_UNION && union_find_type[t, ty_named[TN_NULL]] != 0] {
        op set[okt] = union_non_null[t];
        op set[errt] = ty_named[TN_NULL];
    } else {
        eval sem_err["S096", n, msg_types["catch needs a Result or an optional, not ", t, "", ty_void[], ""]];
        return set_ty[n, ty_error[]];
    };
    op set[qword[n + NE]] = t;
    expr[args] = qword[n + NB];
    if[qword[n + NC] != 0] {
        // catch[e] { handler }: e binds the error; the block's value
        expr[mark] = scope_mark[];
        if[args != 0 && qword[args] == N_IDENT] {
            expr[bs] = new_local[SK_LOCAL, qword[args + NA], qword[args + NB], errt, args, 0];
            op set[qword[args + NE]] = bs;
        };
        eval check_value_block[qword[n + NC], okt];
        eval scope_reset[mark];
        return set_ty[n, okt];
    };
    mut expr[a] = args;
    limit[][a != 0][] {
        if[qword[a] == N_ARM] {
            // Variant => value: the pattern names an error variant
            expr[pat] = qword[a + NA];
            if[qword[errt] == TY_UNION] {
                expr[v] = pattern_variant[errt, pat];
                if[v == 0 && qword[pat] != N_WILD] {
                    eval sem_err["S041", pat, msg_types["No variant of ", errt, " matches this catch arm", ty_void[], ""]];
                };
                op set[qword[pat + NSYM]] = v;
            };
            expr[body] = qword[a + NC];
            if[qword[body] == N_GUARD] {
                eval check_stmt[body];
                eval sem_err["S006", body, "A guard statement does not produce a catch-arm value"];
            } elif[qword[body] == N_RETURN || qword[body] == N_HALT || qword[body] == N_BREAK || qword[body] == N_CONTINUE] {
                eval check_stmt[body];
            } else {
                expr[bt] = check_value[body, okt];
                if[assignable[bt, okt] == 0] {
                    eval sem_err["S006", body, msg_types["catch value of type ", bt, " where ", okt, " is expected"]];
                };
            };
        } else {
            expr[dt] = check_value[a, okt];
            if[assignable[dt, okt] == 0] {
                eval sem_err["S006", a, msg_types["catch value of type ", dt, " where ", okt, " is expected"]];
            };
        };
        op set[a] = qword[a + NNEXT];
    };
    op set[qword[n + NE]] = t;
    return set_ty[n, okt];
}

// a block used as a value: its statements, the last expression's value
declare func[check_value_block(b[ptr], want[ptr])] return[void] {
    mut expr[s2] = qword[b + NA];
    limit[][s2 != 0][] {
        if[qword[s2 + NNEXT] == 0 && qword[s2] == N_EXPRSTMT && (qword[s2 + NFLAGS] & F_NOSEMI) != 0] {
            expr[vt] = check_value[qword[s2 + NA], want];
            if[assignable[vt, want] == 0] {
                eval sem_err["S006", qword[s2 + NA], msg_types["Block value of type ", vt, " where ", want, " is expected"]];
            };
            op set[qword[s2 + NFLAGS]] = qword[s2 + NFLAGS] | F_RAW;
        } else {
            eval check_stmt[s2];
        };
        op set[s2] = qword[s2 + NNEXT];
    };
}

// the @sigil / @asm node of a `= @sigil { ... }` body, or 0
declare func[raw_body(fn[ptr])] return[ptr] {
    expr[b] = qword[fn + NE];
    if[b == 0] {
        return 0;
    };
    expr[st] = qword[b + NA];
    if[st == 0 || qword[st + NNEXT] != 0 || qword[st] != N_EXPRSTMT] {
        return 0;
    };
    if[qword[qword[st + NA]] == N_RAWBLOCK] {
        return qword[st + NA];
    };
    return 0;
}

// an op of a store without fields (a namespace store such as sys)
declare func[is_namespace_store_op(s[ptr])] return[int] {
    if[s == 0 || qword[s] != SK_OP] {
        return 0;
    };
    expr[st] = qword[s + SOWNER];
    mut expr[m] = qword[st + NC];
    limit[][m != 0][] {
        if[qword[m] == N_FIELD] {
            return 0;
        };
        op set[m] = qword[m + NNEXT];
    };
    return 1;
}

declare func[count_args(a[ptr])] return[int] {
    mut expr[n] = 0;
    mut expr[x] = a;
    limit[][x != 0][] {
        op set[n] += 1;
        op set[x] = qword[x + NNEXT];
    };
    return n;
}

declare func[count_types(l[ptr])] return[int] {
    mut expr[n] = 0;
    mut expr[x] = l;
    limit[][x != 0][] {
        op set[n] += 1;
        op set[x] = qword[x + TB];
    };
    return n;
}

// the namespace a module path names (io, lib::console), or 0; reports
// nothing (the caller does, or falls back to ordinary checking)
declare func[path_namespace(c[ptr])] return[ptr] {
    if[qword[c] == N_IDENT] {
        expr[ns] = lookup[qword[c + NA], qword[c + NB], G_fn_mark];
        if[ns != 0 && qword[ns] == SK_NS] {
            return ns;
        };
        return 0;
    };
    if[qword[c] == N_MEMBER && (qword[c + NFLAGS] & F_PATH) != 0] {
        expr[outer] = path_namespace[qword[c + NA]];
        if[outer == 0] {
            return 0;
        };
        expr[inner] = module_export[qword[outer + SAUX], qword[c + NB], qword[c + NC]];
        if[inner != 0 && qword[inner] == SK_NS] {
            return inner;
        };
    };
    return 0;
}

// "a::b::" for a module path node (C063's fix-it)
declare func[path_text(c[ptr])] return[ptr] {
    expr[b] = buf_new[32];
    eval path_text_into[b, c];
    return buf_cstr_copy[b];
}

declare func[path_text_into(b[ptr], c[ptr])] return[void] {
    if[qword[c] == N_MEMBER] {
        eval path_text_into[b, qword[c + NA]];
        eval buf_mem[b, qword[c + NB], qword[c + NC]];
        eval buf_cstr[b, "::"];
    } elif[qword[c] == N_IDENT] {
        eval buf_mem[b, qword[c + NA], qword[c + NB]];
        eval buf_cstr[b, "::"];
    };
}

// C040 for a private member of another module (book 18.7)
declare func[check_private_member(m[ptr], at[ptr])] return[void] {
    if[member_hidden[qword[qword[m + SDECL] + NFLAGS], qword[m + SMOD]] == 1] {
        eval sem_err["C040", at, msg_name["Module member '", qword[at + NB], qword[at + NC], "' is not public"]];
    };
}

// ── generics (book 16.2) ────────────────────────────────────────────────

declare func[is_generic_decl(it[ptr])] return[int] {
    if[(qword[it] == N_FUNC || qword[it] == N_STORE) && qword[it + NF] != 0 && qword[it + NSYM] != 0] {
        if[(qword[qword[it + NSYM] + SFLAGS] & SF_GENERIC) != 0] {
            return 1;
        };
    };
    return 0;
}

// a bound generic parameter's type, or 0
declare func[gbind_find(p[ptr], n[int])] return[ptr] {
    mut expr[x] = G_gbinds;
    limit[][x != 0][] {
        if[mem_eq[qword[x + NA], qword[x + NB], p, n] == 1] {
            return qword[x + NTY];
        };
        op set[x] = qword[x + NNEXT];
    };
    return 0;
}

// a list of type argument nodes -> TY_LIST of types
declare func[type_args(a[ptr])] return[ptr] {
    expr[head] = fe_alloc[8];
    mut expr[x] = a;
    limit[][x != 0][] {
        eval list_append_ty[head, concrete_type[resolve_type[x], x, "A type argument"]];
        op set[x] = qword[x + NNEXT];
    };
    return qword[head];
}

// the generic function symbol a callee names (f / module.f), or 0
declare func[generic_callee(c[ptr])] return[ptr] {
    mut expr[g] = 0;
    if[qword[c] == N_IDENT] {
        op set[g] = lookup[qword[c + NA], qword[c + NB], G_fn_mark];
    };
    if[qword[c] == N_MEMBER && (qword[c + NFLAGS] & F_PATH) != 0] {
        // module::f: a generic function of an imported module
        expr[ns] = path_namespace[qword[c + NA]];
        if[ns != 0] {
            op set[g] = module_export[qword[ns + SAUX], qword[c + NB], qword[c + NC]];
            if[g != 0 && qword[g] == SK_FUNC && (qword[g + SFLAGS] & SF_GENERIC) != 0] {
                eval check_private_member[g, c];
            };
        };
    };
    if[g != 0 && qword[g] == SK_FUNC && (qword[g + SFLAGS] & SF_GENERIC) != 0] {
        return g;
    };
    return 0;
}

// module.S for a generic store S of an imported module, or 0
declare func[generic_store_of(c[ptr])] return[ptr] {
    if[qword[c] != N_MEMBER || (qword[c + NFLAGS] & F_PATH) == 0] {
        return 0;
    };
    expr[ns] = path_namespace[qword[c + NA]];
    if[ns == 0] {
        return 0;
    };
    expr[g] = module_export[qword[ns + SAUX], qword[c + NB], qword[c + NC]];
    if[g != 0 && qword[g] == SK_STORE && (qword[g + SFLAGS] & SF_GENERIC) != 0] {
        eval check_private_member[g, c];
        return g;
    };
    return 0;
}

// bind generic parameter names in a type syntax node to an argument type
declare func[unify(tn[ptr], at[ptr], gparams[ptr], binds[ptr])] return[void] {
    if[tn == 0 || at == 0] {
        return;
    };
    if[qword[tn] == N_IDENT] {
        mut expr[g] = gparams;
        mut expr[i] = 0;
        limit[][g != 0][] {
            if[mem_eq[qword[g + NA], qword[g + NB], qword[tn + NA], qword[tn + NB]] == 1] {
                if[qword[binds + i * 8] == 0] {
                    op set[qword[binds + i * 8]] = ty_default[at];
                };
                return;
            };
            op set[i] += 1;
            op set[g] = qword[g + NNEXT];
        };
        return;
    };
    if[qword[tn] == N_APPLY && qword[tn + NB] != 0] {
        if[(node_name_is[qword[tn + NA], "ptr"] == 1 && qword[at] == TY_PTR) || (node_name_is[qword[tn + NA], "array"] == 1 && qword[at] == TY_ARRAY)] {
            eval unify[qword[tn + NB], qword[at + TA], gparams, binds];
        };
    };
    if[qword[tn] == N_UNARY && qword[tn + NA] == T_STAR && qword[at] == TY_PTR] {
        eval unify[qword[tn + NB], qword[at + TA], gparams, binds];
    };
    if[qword[tn] == N_APPLY && node_name_is[qword[tn + NA], "Result"] == 1 && qword[tn + NB] != 0 && qword[at] == TY_UNION && qword[at + TC] == 1] {
        // Result[T, E] against a result: Ok's payload, then Err's
        expr[okv] = qword[at + TA];
        eval unify[qword[tn + NB], qword[okv + VPAY], gparams, binds];
        if[qword[qword[tn + NB] + NNEXT] != 0 && qword[okv + VNEXT] != 0] {
            eval unify[qword[qword[tn + NB] + NNEXT], qword[qword[okv + VNEXT] + VPAY], gparams, binds];
        };
    };
    if[qword[tn] == N_TYPEUNION && qword[at] == TY_UNION] {
        // T | null against a union: T takes what the other alternatives
        // leave (book 16.2.4)
        mut expr[galt] = 0;
        mut expr[alt] = qword[tn + NA];
        limit[][alt != 0][] {
            if[qword[alt] == N_IDENT && gparam_index[alt, gparams] >= 0] {
                op set[galt] = alt;
            };
            op set[alt] = qword[alt + NNEXT];
        };
        if[galt == 0] {
            return;
        };
        mut expr[left] = 0;
        mut expr[nleft] = 0;
        mut expr[v] = qword[at + TA];
        limit[][v != 0][] {
            mut expr[covered] = 0;
            op set[alt] = qword[tn + NA];
            limit[][alt != 0][] {
                if[alt != galt && qword[v + VPAY] != 0 && resolve_type[alt] == qword[v + VPAY]] {
                    op set[covered] = 1;
                };
                op set[alt] = qword[alt + NNEXT];
            };
            if[covered == 0] {
                op set[left] = qword[v + VPAY];
                op set[nleft] += 1;
            };
            op set[v] = qword[v + VNEXT];
        };
        if[nleft == 1 && left != 0] {
            eval unify[galt, left, gparams, binds];
        };
    };
}

// the position of generic parameter n in gparams, or -1
declare func[gparam_index(n[ptr], gparams[ptr])] return[int] {
    mut expr[g] = gparams;
    mut expr[i] = 0;
    limit[][g != 0][] {
        if[mem_eq[qword[g + NA], qword[g + NB], qword[n + NA], qword[n + NB]] == 1] {
            return i;
        };
        op set[i] += 1;
        op set[g] = qword[g + NNEXT];
    };
    return 0 - 1;
}

// infer_type_args(generic symbol, args, at) -> TY_LIST, or 0 (reported)
declare func[infer_type_args(gs[ptr], args[ptr], at[ptr])] return[ptr] {
    expr[d] = qword[gs + SDECL];
    expr[gparams] = qword[d + NF];
    expr[ng] = count_args[gparams];
    expr[binds] = fe_alloc[ng * 8 + 8];
    mut expr[p] = qword[d + NC];
    mut expr[a] = args;
    limit[][p != 0 && a != 0][] {
        expr[atype] = check_expr[a, 0];
        eval unify[qword[p + NC], atype, gparams, binds];
        op set[p] = qword[p + NNEXT];
        op set[a] = qword[a + NNEXT];
    };
    expr[head] = fe_alloc[8];
    mut expr[i] = 0;
    mut expr[g] = gparams;
    limit[][i < ng][i += 1] {
        if[qword[binds + i * 8] == 0] {
            eval sem_err["S047", at, msg_name["Cannot infer the type parameter '", qword[g + NA], qword[g + NB], "': give it explicitly, f[T][args]"]];
            return 0;
        };
        eval list_append_ty[head, qword[binds + i * 8]];
        op set[g] = qword[g + NNEXT];
    };
    return qword[head];
}

// bind a clone's generic parameters to tyargs, checking their bounds
// (book 16.2.2: num, word, ...); 0 on an arity or bound error
declare func[bind_generics(clone[ptr], tyargs[ptr], at[ptr])] return[int] {
    mut expr[g] = qword[clone + NF];
    mut expr[t] = tyargs;
    limit[][g != 0 && t != 0][] {
        expr[ty] = qword[t + TA];
        op set[qword[g + NTY]] = ty;
        eval check_bound[qword[g + NC], ty, at];
        mut expr[xb] = qword[g + NCON];
        limit[][xb != 0][] {
            eval check_bound[xb, ty, at];
            op set[xb] = qword[xb + NNEXT];
        };
        op set[g] = qword[g + NNEXT];
        op set[t] = qword[t + TB];
    };
    if[g != 0 || t != 0] {
        eval sem_err["S008", at, "Wrong number of type arguments"];
        return 0;
    };
    return 1;
}

// an instance record: +0 generic decl  +8 type args  +16 clone
//   +24 instance symbol  +32 owner (store clone for ops)  +40 next
declare func[inst_find(d[ptr], tyargs[ptr])] return[ptr] {
    mut expr[r] = G_insts;
    limit[][r != 0][] {
        if[qword[r] == d && ty_list_eq[qword[r + 8], tyargs] == 1] {
            return r;
        };
        op set[r] = qword[r + 40];
    };
    return 0;
}

declare func[inst_new(d[ptr], tyargs[ptr], clone[ptr], isym[ptr], owner[ptr])] return[ptr] {
    expr[r] = fe_alloc[48];
    op set[qword[r]] = d;
    op set[qword[r + 8]] = tyargs;
    op set[qword[r + 16]] = clone;
    op set[qword[r + 24]] = isym;
    op set[qword[r + 32]] = owner;
    op set[qword[r + 40]] = G_insts;
    op set[G_insts] = r;
    op set[G_instlist] = ty_cons[r, G_instlist];
    return r;
}

// rename an instance: <name>.g<n> (its own symbol in the output)
// an instance's name depends only on the generic and its type arguments
// (book 28.10.5): box[i64] is box.g.i64 in every module that makes it
declare func[inst_rename(clone[ptr], tyargs[ptr])] return[void] {
    op set[G_ninst] += 1;
    expr[b] = buf_new[32];
    eval buf_mem[b, qword[clone + NA], qword[clone + NB]];
    eval buf_cstr[b, ".g"];
    mut expr[t] = tyargs;
    limit[][t != 0][] {
        eval buf_byte[b, 46];
        eval mangle_type[b, qword[t + TA]];
        op set[t] = qword[t + TB];
    };
    op set[qword[clone + NA]] = buf_data[b];
    op set[qword[clone + NB]] = buf_len[b];
}

// a type's name in sigIL symbol characters: a store by its sigIL type
// (which names its module), [ ] , as _L _R _C, '_' doubled
declare func[mangle_type(b[ptr], t[ptr])] return[void] {
    mut expr[nm] = ty_name[t];
    if[t != 0 && qword[t] == TY_STORE && qword[t + TSIG] != 0] {
        op set[nm] = qword[t + TSIG] + 1;
    };
    mut expr[i] = 0;
    limit[][deref[nm + i] != 0][i += 1] {
        expr[c] = deref[nm + i];
        if[(c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122)] {
            eval buf_byte[b, c];
        } elif[c == 46] {
            eval buf_cstr[b, "_D"];
        } elif[c == 95] {
            eval buf_cstr[b, "__"];
        } elif[c == 91] {
            eval buf_cstr[b, "_L"];
        } elif[c == 93] {
            eval buf_cstr[b, "_R"];
        } elif[c == 44] {
            eval buf_cstr[b, "_C"];
        } elif[c != 32] {
            eval buf_cstr[b, "_X"];
            eval buf_int[b, c];
        };
    };
}

declare func[sema_instances()] return[ptr] {
    return G_instlist;
}

// instantiate_func(generic symbol, type args, at) -> instance symbol
declare func[instantiate_func(gs[ptr], tyargs[ptr], at[ptr])] return[ptr] {
    expr[d] = qword[gs + SDECL];
    expr[old] = inst_find[d, tyargs];
    if[old != 0] {
        return qword[old + 24];
    };
    expr[clone] = reparse_decl[d];
    if[bind_generics[clone, tyargs, at] == 0] {
        return 0;
    };
    eval inst_rename[clone, tyargs];
    expr[isym] = sym_new[SK_FUNC, qword[clone + NA], qword[clone + NB], 0, clone];
    op set[qword[isym + SMOD]] = qword[gs + SMOD];
    op set[qword[clone + NSYM]] = isym;
    expr[rec] = inst_new[d, tyargs, clone, isym, 0];
    expr[saveb] = G_gbinds;
    expr[savem] = cur_module[];
    op set[G_gbinds] = qword[clone + NF];
    eval set_cur_module[qword[gs + SMOD]];
    op set[qword[isym + STYPE]] = func_signature[clone, 0];
    eval set_cur_module[savem];
    op set[G_gbinds] = saveb;
    op set[G_pending] = ty_cons[rec, G_pending];
    return isym;
}

// instantiate_store(generic store symbol, type args, at) -> instance
// store symbol: its own layout and ops
declare func[instantiate_store(gs[ptr], tyargs[ptr], at[ptr])] return[ptr] {
    expr[d] = qword[gs + SDECL];
    expr[old] = inst_find[d, tyargs];
    if[old != 0] {
        return qword[old + 24];
    };
    expr[clone] = reparse_decl[d];
    if[bind_generics[clone, tyargs, at] == 0] {
        return 0;
    };
    // the instance's name says its arguments: box[i64]
    expr[nb] = buf_new[32];
    eval buf_mem[nb, qword[clone + NA], qword[clone + NB]];
    eval buf_byte[nb, 91];
    mut expr[t] = tyargs;
    limit[][t != 0][] {
        eval buf_cstr[nb, ty_name[qword[t + TA]]];
        op set[t] = qword[t + TB];
        if[t != 0] {
            eval buf_cstr[nb, ", "];
        };
    };
    eval buf_byte[nb, 93];
    expr[shown] = buf_cstr_copy[nb];
    eval inst_rename[clone, tyargs];
    expr[isym] = sym_new[SK_STORE, qword[clone + NA], qword[clone + NB], 0, clone];
    op set[qword[isym + SMOD]] = qword[gs + SMOD];
    op set[qword[clone + NSYM]] = isym;
    expr[ty] = ty_store[clone, qword[clone + NA], qword[clone + NB]];
    op set[qword[ty + TNAME]] = shown;
    op set[qword[isym + STYPE]] = ty;
    op set[qword[clone + NTY]] = ty;
    expr[rec] = inst_new[d, tyargs, clone, isym, 0];
    expr[saveb] = G_gbinds;
    expr[savem] = cur_module[];
    op set[G_gbinds] = qword[clone + NF];
    eval set_cur_module[qword[gs + SMOD]];
    eval store_layout[clone];
    eval sem_resolve[clone];
    eval set_cur_module[savem];
    op set[G_gbinds] = saveb;
    // its ops are checked like instance bodies
    mut expr[m] = qword[clone + NC];
    limit[][m != 0][] {
        if[(qword[m] == N_OPDECL || qword[m] == N_FUNC) && qword[m + NE] != 0 && qword[m + NSYM] != 0] {
            expr[orec] = fe_alloc[48];
            op set[qword[orec + 16]] = m;
            op set[qword[orec + 24]] = qword[m + NSYM];
            op set[qword[orec + 32]] = clone;
            op set[G_pending] = ty_cons[orec, G_pending];
            op set[G_instlist] = ty_cons[orec, G_instlist];
        };
        op set[m] = qword[m + NNEXT];
    };
    return isym;
}

// check the bodies of instances (more may appear while checking)
declare func[check_pending_instances()] return[void] {
    limit[][G_pending != 0][] {
        expr[cell] = G_pending;
        op set[G_pending] = qword[cell + TB];
        expr[rec] = qword[cell + TA];
        expr[clone] = qword[rec + 16];
        expr[owner] = qword[rec + 32];
        if[qword[clone + NE] != 0] {
            expr[saveb] = G_gbinds;
            if[owner != 0] {
                op set[G_gbinds] = qword[owner + NF];
            } else {
                op set[G_gbinds] = qword[clone + NF];
            };
            eval set_cur_module[qword[clone + NSRC]];
            eval check_function[clone, owner];
            op set[G_gbinds] = saveb;
        };
    };
    eval set_cur_module[0];
}

// ── closures (book 13.16) ───────────────────────────────────────────────

expr[G_nclo] = 0;
expr[G_closure_list] = 0;   // TY_LIST of checked closure nodes (codegen lifts them)

declare func[sema_closures()] return[ptr] {
    return G_closure_list;
}

// closure[captures][params] return[R] { body }: the captures become the
// fields of an environment; the body is checked as its own function, in
// which only parameters and captures are visible (S063 otherwise)
declare func[check_closure(n[ptr])] return[ptr] {
    if[qword[n + NSYM] != 0 && qword[n + NTY] != 0] {
        // checked already (a generic call infers from its arguments
        // first): one closure, one function
        return qword[n + NTY];
    };
    // spawned code (book 5.13): isolated, with sendable captures
    mut expr[iso] = 0;
    if[(qword[n + NFLAGS] & F_ISOLATED) != 0] {
        op set[iso] = 1;
    };
    // the captures, evaluated in the enclosing function
    mut expr[off] = 0;
    mut expr[c] = qword[n + NA];
    limit[][c != 0][] {
        mut expr[mode] = 0;      // 0 value, 1 borrow, 2 move
        mut expr[src] = c;
        if[qword[c] == N_APPLY && qword[qword[c + NA]] == N_IDENT && qword[c + NB] != 0] {
            expr[mn] = qword[c + NA];
            if[node_name_is[mn, "borrow"] == 1] {
                op set[mode] = 1;
            } elif[node_name_is[mn, "move"] == 1] {
                op set[mode] = 2;
            } elif[node_name_is[mn, "value"] == 0] {
                eval sem_err["S063", c, "A capture is value[x], borrow[x], or move[x]"];
            };
            op set[src] = qword[c + NB];
        };
        if[qword[src] != N_IDENT] {
            eval sem_err["S065", src, "A capture names a binding of the enclosing scope; write closure[][] to capture nothing"];
        } else {
            expr[ct] = check_value[src, 0];
            expr[os] = qword[src + NE];
            if[iso == 1] {
                eval check_sendable[c, mode, ct, os];
            };
            if[os == 0 || (qword[os] != SK_LOCAL && qword[os] != SK_PARAM && qword[os] != SK_CONST && qword[os] != SK_GLOBAL)] {
                eval sem_err["S065", src, msg_name["Capture of '", qword[src + NA], qword[src + NB], "', which is not a binding in scope"]];
            };
            // the environment field: a copy, or the address for borrow
            mut expr[fsz] = ty_size[ct];
            mut expr[fal] = ty_align[ct];
            if[mode == 1] {
                op set[fsz] = 8;
                op set[fal] = 8;
            };
            if[fal < 1] {
                op set[fal] = 1;
            };
            op set[off] = (off + fal - 1) / fal * fal;
            op set[qword[c + NTY]] = ct;
            op set[qword[c + NF]] = off;
            op set[qword[c + ND]] = mode;
            op set[off] += fsz;
        };
        op set[c] = qword[c + NNEXT];
    };
    op set[qword[n + NE]] = off;      // environment size
    // the signature
    mut expr[rt] = ty_void[];
    if[qword[n + NC] != 0] {
        op set[rt] = resolve_type[qword[n + NC]];
    };
    expr[ph] = fe_alloc[8];
    mut expr[p] = qword[n + NB];
    limit[][p != 0][] {
        mut expr[pt] = ty_error[];
        if[qword[p + NC] != 0] {
            op set[pt] = resolve_type[qword[p + NC]];
        };
        op set[qword[p + NTY]] = pt;
        eval list_append_ty[ph, pt];
        op set[p] = qword[p + NNEXT];
    };
    expr[cty] = ty_closure[qword[ph], rt];
    // the body, as a function of its own
    expr[save_fn] = G_fn;
    expr[save_ret] = G_fn_ret;
    expr[save_mark] = G_fn_mark;
    expr[save_loop] = G_loop;
    expr[save_nslot] = G_nslot;
    expr[mark] = scope_mark[];
    if[save_fn != 0 && (qword[save_fn + NFLAGS] & F_UNSAFE) != 0] {
        // a closure inside the unsafe boundary is inside it too (book 5.15)
        op set[qword[n + NFLAGS]] = qword[n + NFLAGS] | F_UNSAFE;
    };
    op set[G_fn] = n;
    op set[G_fn_ret] = rt;
    op set[G_fn_mark] = mark;
    op set[G_loop] = 0;
    op set[G_nslot] = 0;
    op set[c] = qword[n + NA];
    limit[][c != 0][] {
        mut expr[src] = c;
        if[qword[c] == N_APPLY] {
            op set[src] = qword[c + NB];
        };
        if[qword[src] == N_IDENT && qword[c + NTY] != 0] {
            expr[cs] = new_local[SK_LOCAL, qword[src + NA], qword[src + NB], qword[c + NTY], c, 0];
            op set[qword[cs + SFLAGS]] = SF_CAPTURE;
            op set[qword[cs + SAUX]] = qword[c + NF];
            if[qword[c + ND] == 1] {
                op set[qword[cs + SID]] = 0 - 1;   // borrow: the field holds an address
            };
            op set[qword[c + NSYM]] = cs;
        };
        op set[c] = qword[c + NNEXT];
    };
    op set[p] = qword[n + NB];
    limit[][p != 0][] {
        expr[ps] = new_local[SK_PARAM, qword[p + NA], qword[p + NB], qword[p + NTY], p, 0];
        if[qword[qword[p + NTY]] == TY_STORE] {
            op set[qword[ps + SFLAGS]] = SF_BYREF;
        };
        op set[qword[p + NE]] = ps;
        op set[p] = qword[p + NNEXT];
    };
    expr[body] = qword[n + ND];
    expr[save_iso] = G_isolated;
    op set[G_isolated] = iso;
    if[body != 0] {
        eval check_block_stmts[qword[body + NA], 1];
        if[qword[rt] != TY_VOID && qword[rt] != TY_ERROR && block_terminates[body] == 0] {
            eval sem_err["S057", n, "This closure can reach its end without returning a value"];
        };
    };
    op set[G_isolated] = save_iso;
    op set[qword[n + NFLAGS]] = G_nslot;     // its slot count (flags are unused on closures)
    op set[G_nclo] += 1;
    op set[qword[n + NSYM]] = G_nclo;
    eval scope_reset[mark];
    op set[G_fn] = save_fn;
    op set[G_fn_ret] = save_ret;
    op set[G_fn_mark] = save_mark;
    op set[G_loop] = save_loop;
    op set[G_nslot] = save_nslot;
    op set[G_closure_list] = ty_cons[n, G_closure_list];
    return set_ty[n, cty];
}

// a name used in a closure that the closure did not capture (S063)
declare func[closure_outer_name(n[ptr])] return[int] {
    if[G_fn == 0 || qword[G_fn] != N_CLOSURE] {
        return 0;
    };
    expr[os] = local_find[qword[n + NA], qword[n + NB], 0];
    if[os != 0] {
        return 1;
    };
    return 0;
}

// pre / post conditions of a function (book 17.2, 17.3): bool conditions;
// post sees the return value as `result` (or the named return)
declare func[check_contracts(fn[ptr])] return[void] {
    mut expr[c] = qword[fn + NCON];
    if[(qword[fn + NFLAGS] & F_CONTRACT_OFF) != 0 && c != 0] {
        eval diag_report[PH_WARNING, "W032", "Contract disabled by unsafe contract_off (book 17.4)", qword[fn + NSRC], qword[fn + NPOS]];
    };
    if[(qword[fn + NFLAGS] & F_UNCHECKED) != 0 && opt_on[OPT_REPORT_CHECKS] == 1] {
        eval diag_report[PH_WARNING, "W037", "Bounds checks removed by #[unchecked] (book 27.5.1)", qword[fn + NSRC], qword[fn + NPOS]];
    };
    limit[][c != 0][] {
        if[range_is[qword[c + NA], qword[c + NB], "post"] == 1 && opt_on[OPT_REPORT_CHECKS] == 1 && opt_on[OPT_CONTRACT_OFF] == 0 && (qword[fn + NFLAGS] & F_CONTRACT_OFF) == 0] {
            eval diag_report[PH_WARNING, "W031", "Runtime contract check inserted: postcondition", qword[c + NSRC], qword[c + NPOS]];
        };
        if[range_is[qword[c + NA], qword[c + NB], "post"] == 1] {
            op set[G_in_post] = 1;
            expr[mark] = scope_mark[];
            // on a T!E function, result is the Ok payload (book 17.3)
            mut expr[prt] = G_fn_ret;
            if[ty_is_result[prt] == 1] {
                op set[prt] = qword[qword[prt + TA] + VPAY];
            };
            if[qword[prt] != TY_VOID] {
                expr[rs] = new_local[SK_LOCAL, "result", 6, prt, c, 0];
                op set[qword[c + NE]] = rs;
                expr[rn] = named_result[fn];
                if[rn != 0] {
                    expr[rs2] = new_local[SK_LOCAL, qword[rn + 8], qword[rn + 16], prt, c, 0];
                    op set[qword[rs2 + SID]] = qword[rs + SID];
                };
            };
            eval check_cond[qword[c + NC]];
            eval scope_reset[mark];
            op set[G_in_post] = 0;
            eval contract_pure[qword[c + NC]];
        } elif[range_is[qword[c + NA], qword[c + NB], "pre"] == 1] {
            eval check_cond[qword[c + NC]];
            eval contract_pure[qword[c + NC]];
        };
        op set[c] = qword[c + NNEXT];
    };
}

// the token of a named result (return[out: T]), or 0
declare func[named_result(fn[ptr])] return[ptr] {
    expr[toks] = qword[fn + NTOKS];
    if[toks == 0] {
        return 0;
    };
    // scan the declaration's tokens for `return [ IDENT :`
    mut expr[i] = qword[fn + NTOKI];
    expr[n] = qword[fn + NTOKN];
    limit[][i + 3 < n][i += 1] {
        expr[t] = toks + i * TOK_SIZE;
        if[qword[t] == T_LBRACE] {
            return 0;
        };
        if[qword[t] == KW_RETURN && qword[t + TOK_SIZE] == T_LBRACK && qword[t + 2 * TOK_SIZE] == T_IDENT && qword[t + 3 * TOK_SIZE] == T_COLON] {
            return t + 2 * TOK_SIZE;
        };
    };
    return 0;
}

// x[a..b], x[..b], x[a..], x[:], x[a until b]: a view of an array,
// slice, or str (book 6.10). Bounds are inclusive except until's end,
// which is excluded; constant bounds on an array are
// checked here (S093), the rest at run time (R001).
declare func[check_slicing(n[ptr], ct[ptr], r[ptr])] return[ptr] {
    expr[ck] = qword[ct];
    if[ck != TY_ARRAY && ck != TY_SLICE && ck != TY_STR] {
        eval sem_err["C027", r, msg_types["A value of type ", ct, " cannot be sliced", ty_void[], ""]];
        return set_ty[n, ty_error[]];
    };
    mut expr[lo] = 0 - 1;
    mut expr[hi] = 0 - 1;
    mut expr[hiknown] = 0;
    if[qword[r + NA] != 0] {
        expr[lt] = check_value[qword[r + NA], ty_named[TN_I64]];
        if[ty_is_int[lt] == 0 && qword[lt] != TY_ERROR] {
            eval sem_err["C027", qword[r + NA], "A slice bound must be an integer"];
        };
        if[eval_const[qword[r + NA]] == 1] {
            op set[lo] = G_cv;
        };
    };
    if[qword[r + NB] != 0] {
        expr[ht] = check_value[qword[r + NB], ty_named[TN_I64]];
        if[ty_is_int[ht] == 0 && qword[ht] != TY_ERROR] {
            eval sem_err["C027", qword[r + NB], "A slice bound must be an integer"];
        };
        if[eval_const[qword[r + NB]] == 1] {
            op set[hi] = G_cv;
            if[(qword[r + NFLAGS] & F_UNTIL) != 0] {
                // a until b: the last element is b - 1
                op set[hi] -= 1;
                op set[hiknown] = 1;
            };
        };
    };
    if[hi >= 0] {
        op set[hiknown] = 1;
    };
    if[lo >= 0 && hiknown == 1 && hi + 1 < lo] {
        if[(qword[r + NFLAGS] & F_UNTIL) != 0] {
            eval sem_err["S093", r, "This slice range is reversed: the end is below the start"];
        } else {
            eval sem_err["S093", r, "This slice range is reversed: the end is more than one below the start"];
        };
    };
    if[ck == TY_ARRAY && (lo >= qword[ct + TB] + 1 || hi >= qword[ct + TB])] {
        eval sem_err["S093", r, "This slice range is outside the array"];
    };
    op set[qword[n + NF]] = AK_SLICE;
    if[ck == TY_STR] {
        return set_ty[n, ty_named[TN_STR]];
    };
    return set_ty[n, ty_slice[qword[ct + TA]]];
}

// [a, b, c]: a fixed array (book 10.x patterns, 2.2): the element type
// comes from the expected array or slice, else from the first element
declare func[check_array_lit(n[ptr], want[ptr])] return[ptr] {
    mut expr[et] = 0;
    if[want != 0 && (qword[want] == TY_ARRAY || qword[want] == TY_SLICE)] {
        op set[et] = qword[want + TA];
    };
    mut expr[count] = 0;
    mut expr[x] = qword[n + NA];
    limit[][x != 0][] {
        expr[xt] = check_value[x, et];
        if[et == 0] {
            op set[et] = xt;
        } elif[assignable[xt, et] == 0 && qword[xt] != TY_ERROR] {
            eval sem_err["S007", x, msg_types["Array element: expected ", et, ", found ", xt, ""]];
        };
        op set[count] += 1;
        op set[x] = qword[x + NNEXT];
    };
    if[et == 0] {
        eval sem_err["S006", n, "The element type of an empty array literal is unknown here"];
        return set_ty[n, ty_error[]];
    };
    if[want != 0 && qword[want] == TY_ARRAY && qword[want + TB] != count && qword[want + TA] == et] {
        eval sem_err["S007", n, msg_types["This array literal does not fill ", want, "", ty_void[], ""]];
    };
    return set_ty[n, ty_array[et, count]];
}

// ── compile time (book ch. 21-22) ───────────────────────────────────────

// comptime { ... } (book 22.1): checked as a body of its own whose return
// is the block's value; run by the CTE interpreter after checking
declare func[check_comptime(n[ptr], want[ptr])] return[ptr] {
    mut expr[rt] = want;
    if[rt == 0 || (ty_is_int[rt] == 0 && qword[rt] != TY_BOOL && qword[rt] != TY_CHAR && qword[rt] != TY_VOID)] {
        op set[rt] = ty_named[TN_I64];
    };
    if[qword[rt] == TY_ULIT] {
        op set[rt] = ty_named[TN_I64];
    };
    expr[save_fn] = G_fn;
    expr[save_ret] = G_fn_ret;
    expr[save_loop] = G_loop;
    expr[mark] = scope_mark[];
    op set[G_fn] = n;
    op set[G_fn_ret] = rt;
    op set[G_loop] = 0;
    eval check_block_stmts[qword[qword[n + NA] + NA], 1];
    eval scope_reset[mark];
    op set[G_fn] = save_fn;
    op set[G_fn_ret] = save_ret;
    op set[G_loop] = save_loop;
    if[qword[rt] == TY_VOID] {
        eval cte_defer[3, n, 0];
    } elif[save_fn != 0] {
        // inside a function: folded to a literal after checking
        eval cte_defer[2, n, 0];
    };
    return set_ty[n, rt];
}

// a top-level comptime block (book 21.7, 22.4-22.8): its consts are the
// module's; @ast declarations it returns or a generator call it makes are
// spliced into the module after the block; `type X = make_store[F]` and
// `make_enum[V]` build stores from compile-time tuples
declare func[comptime_consts(n[ptr], which[int])] return[void] {
    mut expr[tail] = n;
    mut expr[st] = qword[qword[n + NA] + NA];
    limit[][st != 0][] {
        expr[k] = qword[st];
        if[k == N_CONST && which == 1 && qword[st + NC] == 0 && is_type_value[qword[st + ND]] == 1] {
            // const MyInt = int[signed=0, width=W] (book 22.5.1): a type
            op set[qword[st]] = N_TYPEDEF;
            op set[qword[st + NC]] = qword[st + ND];
            op set[qword[st + ND]] = 0;
            eval sem_collect[st];
        } elif[k == N_TYPEDEF && which == 1 && (qword[st + NC] == 0 || qword[qword[st + NC]] != N_APPLY || make_type_callee[qword[st + NC]] == 0)] {
            eval sem_collect[st];
        } elif[k == N_CONST] {
            if[qword[st + ND] == 0 || qword[qword[st + ND]] != N_TUPLE] {
                if[which == 1] {
                    eval sem_collect[st];
                } else {
                    eval sem_resolve[st];
                };
            };
        } elif[which == 1] {
            if[k == N_TYPEDEF && qword[st + NC] != 0 && qword[qword[st + NC]] == N_APPLY && make_type_callee[qword[st + NC]] == 1] {
                expr[made] = make_type_decl[st, n];
                if[made != 0] {
                    op set[tail] = splice_after[tail, made];
                };
            } elif[k == N_BIND] {
                // expr x = @ast { ... }: used by a later return
            } elif[(k == N_RETURN || k == N_EVAL || k == N_EXPRSTMT) && qword[st + NA] != 0] {
                expr[items] = ast_value_items[qword[st + NA], n];
                if[items != 0] {
                    op set[tail] = splice_after[tail, items];
                };
            } else {
                eval sem_err["S006", st, "A top-level comptime block holds consts, make_store / make_enum types, and @ast declarations or generator calls"];
            };
        };
        op set[st] = qword[st + NNEXT];
    };
}

// link items (a list) after node at; returns the last of them
declare func[splice_after(at[ptr], items[ptr])] return[ptr] {
    mut expr[last] = items;
    limit[][qword[last + NNEXT] != 0][] {
        op set[last] = qword[last + NNEXT];
    };
    op set[qword[last + NNEXT]] = qword[at + NNEXT];
    op set[qword[at + NNEXT]] = items;
    return last;
}

// the declarations a comptime value denotes: an @ast { decls } block, a
// binding of one, or a generator call (book 22.4, 22.8)
declare func[ast_value_items(v[ptr], blk[ptr])] return[ptr] {
    expr[k] = qword[v];
    if[k == N_BLOCKEXPR && (qword[v + NFLAGS] & F_RAW) != 0] {
        return parse_ast_items[v, 0, 0];
    };
    if[k == N_IDENT] {
        mut expr[st] = qword[qword[blk + NA] + NA];
        limit[][st != 0][] {
            if[qword[st] == N_BIND && mem_eq[qword[st + NA], qword[st + NB], qword[v + NA], qword[v + NB]] == 1 && qword[st + ND] != 0] {
                return ast_value_items[qword[st + ND], blk];
            };
            op set[st] = qword[st + NNEXT];
        };
    };
    if[k == N_APPLY] {
        return generator_items[v];
    };
    eval sem_err["S062", v, "A comptime block splices @ast { declarations } or a generator's result"];
    return 0;
}

// the module-level declaration named (p, n) in the current module
declare func[module_decl(p[ptr], n[int])] return[ptr] {
    mut expr[it] = qword[qword[G_modprog + cur_module[] * 8] + NA];
    limit[][it != 0][] {
        if[(qword[it] == N_FUNC || qword[it] == N_STORE) && mem_eq[qword[it + NA], qword[it + NB], p, n] == 1] {
            return it;
        };
        op set[it] = qword[it + NNEXT];
    };
    return 0;
}

// the @ast { decls } block a generator returns, or 0
declare func[generator_block(g[ptr])] return[ptr] {
    if[g == 0 || qword[g + NE] == 0] {
        return 0;
    };
    mut expr[st] = qword[qword[g + NE] + NA];
    limit[][st != 0][] {
        if[qword[st] == N_RETURN && qword[st + NA] != 0 && qword[qword[st + NA]] == N_BLOCKEXPR && (qword[qword[st + NA] + NFLAGS] & F_RAW) != 0] {
            return qword[st + NA];
        };
        op set[st] = qword[st + NNEXT];
    };
    return 0;
}

// gen[T...][args...] / gen[args...] as a comptime statement: the
// generator's declarations, its parameters substituted (book 22.8)
declare func[generator_items(call[ptr])] return[ptr] {
    mut expr[callee] = qword[call + NA];
    mut expr[targs] = 0;
    expr[vargs] = qword[call + NB];
    if[qword[callee] == N_APPLY] {
        op set[targs] = qword[callee + NB];
        op set[callee] = qword[callee + NA];
    };
    if[qword[callee] != N_IDENT] {
        eval sem_err["S062", call, "A generator is called by name"];
        return 0;
    };
    expr[g] = module_decl[qword[callee + NA], qword[callee + NB]];
    if[g != 0 && syntax_transform[g, vargs] == 1] {
        // fn.add_attribute[...] on @syntax[target] (book 22.7): the
        // declaration itself changed; nothing new to splice
        return 0;
    };
    expr[blk] = generator_block[g];
    if[blk == 0] {
        eval sem_err["S062", call, msg_name["'", qword[callee + NA], qword[callee + NB], "' is not a generator returning @ast { declarations }"]];
        return 0;
    };
    expr[sub] = fe_alloc[(count_args[targs] + count_args[vargs] + 1) * 40];
    mut expr[ns] = 0;
    // type parameters: the type's name
    mut expr[gp] = qword[g + NF];
    mut expr[ta] = targs;
    limit[][gp != 0 && ta != 0][] {
        expr[e] = sub + ns * 40;
        op set[qword[e]] = qword[gp + NA];
        op set[qword[e + 8]] = qword[gp + NB];
        op set[qword[e + 16]] = 1;
        op set[qword[e + 24]] = qword[ta + NA];
        op set[qword[e + 32]] = qword[ta + NB];
        op set[ns] += 1;
        op set[gp] = qword[gp + NNEXT];
        op set[ta] = qword[ta + NNEXT];
    };
    // value parameters: string values (names) or identifiers
    mut expr[vp] = qword[g + NC];
    mut expr[va] = vargs;
    limit[][vp != 0 && va != 0][] {
        expr[e2] = sub + ns * 40;
        op set[qword[e2]] = qword[vp + NA];
        op set[qword[e2 + 8]] = qword[vp + NB];
        if[qword[va] == N_STR && qword[va + NB] >= 2] {
            op set[qword[e2 + 16]] = 2;
            op set[qword[e2 + 24]] = qword[va + NA] + 1;
            op set[qword[e2 + 32]] = qword[va + NB] - 2;
        } else {
            op set[qword[e2 + 16]] = 1;
            op set[qword[e2 + 24]] = qword[va + NA];
            op set[qword[e2 + 32]] = qword[va + NB];
        };
        op set[ns] += 1;
        op set[vp] = qword[vp + NNEXT];
        op set[va] = qword[va + NNEXT];
    };
    return parse_ast_items[blk, sub, ns];
}

// derive[G, ...] on a store: each generator called with the store
declare func[run_derives(st[ptr])] return[void] {
    mut expr[tail] = st;
    mut expr[gi] = qword[st + NCON];
    limit[][gi != 0][] {
        expr[g] = module_decl[qword[gi + NA], qword[gi + NB]];
        expr[blk] = generator_block[g];
        if[blk == 0] {
            eval sem_err["S062", gi, msg_name["derive: '", qword[gi + NA], qword[gi + NB], "' is not a generator returning @ast { declarations }"]];
        } else {
            expr[sub] = fe_alloc[40];
            mut expr[ns] = 0;
            mut expr[tp] = qword[g + NF];
            if[tp == 0] {
                // Describe[T]: a lone parameter group names the type
                op set[tp] = qword[g + NC];
            };
            if[tp != 0] {
                op set[qword[sub]] = qword[tp + NA];
                op set[qword[sub + 8]] = qword[tp + NB];
                op set[qword[sub + 16]] = 1;
                op set[qword[sub + 24]] = qword[st + NA];
                op set[qword[sub + 32]] = qword[st + NB];
                op set[ns] = 1;
            };
            expr[items] = parse_ast_items[blk, sub, ns];
            if[items != 0] {
                op set[tail] = splice_after[tail, items];
            };
        };
        op set[gi] = qword[gi + NNEXT];
    };
}

// the tuple a make_store / make_enum argument names: a literal or a
// const of this comptime block
declare func[comptime_tuple(a[ptr], blk[ptr])] return[ptr] {
    if[a != 0 && qword[a] == N_TUPLE] {
        return a;
    };
    if[a != 0 && qword[a] == N_IDENT] {
        mut expr[st] = qword[qword[blk + NA] + NA];
        limit[][st != 0][] {
            if[qword[st] == N_CONST && mem_eq[qword[st + NA], qword[st + NB], qword[a + NA], qword[a + NB]] == 1] {
                return comptime_tuple[qword[st + ND], blk];
            };
            op set[st] = qword[st + NNEXT];
        };
    };
    return 0;
}

// a name from a string literal node, or 0 when it is not one
declare func[str_name(x[ptr], out_len[ptr])] return[ptr] {
    if[x == 0 || qword[x] != N_STR || qword[x + NB] < 3] {
        return 0;
    };
    op set[qword[out_len]] = qword[x + NB] - 2;
    return qword[x + NA] + 1;
}

// type X = make_store[(("x", f32), ...)] / make_enum[("A", "B")] (book
// 22.5.1, 22.8): the store declaration those tuples describe
declare func[make_type_decl(td[ptr], blk[ptr])] return[ptr] {
    expr[ap] = qword[td + NC];
    expr[mk] = qword[ap + NA];
    mut expr[which] = 0;
    if[node_name_is[mk, "make_store"] == 1] {
        op set[which] = 1;
    } elif[node_name_is[mk, "make_enum"] == 1] {
        op set[which] = 2;
    };
    if[which == 0] {
        eval sem_err["S006", td, "A comptime type is built with make_store[...] or make_enum[...]"];
        return 0;
    };
    expr[tup] = comptime_tuple[qword[ap + NB], blk];
    if[tup == 0] {
        eval sem_err["S006", ap, "make_store / make_enum take a compile-time tuple"];
        return 0;
    };
    expr[stn] = mk_node[N_STORE, td];
    op set[qword[stn + NA]] = qword[td + NA];
    op set[qword[stn + NB]] = qword[td + NB];
    expr[head] = fe_alloc[8];
    expr[lenb] = fe_alloc[8];
    mut expr[e] = qword[tup + NA];
    limit[][e != 0][] {
        if[which == 1] {
            // ("name", Type)
            mut expr[nm] = 0;
            mut expr[ty] = 0;
            if[qword[e] == N_TUPLE && qword[e + NA] != 0] {
                op set[nm] = str_name[qword[e + NA], lenb];
                op set[ty] = qword[qword[e + NA] + NNEXT];
            };
            if[nm == 0 || ty == 0] {
                eval sem_err["S006", e, "make_store fields are (\"name\", Type) pairs"];
                return 0;
            };
            expr[f] = mk_node[N_FIELD, e];
            op set[qword[f + NA]] = nm;
            op set[qword[f + NB]] = qword[lenb];
            op set[qword[f + NC]] = ty;
            op set[qword[f + NFLAGS]] = F_MUT;
            eval list_append[head, f];
        } else {
            expr[vn] = str_name[e, lenb];
            if[vn == 0] {
                eval sem_err["S006", e, "make_enum variants are names in quotes"];
                return 0;
            };
            expr[vv] = mk_node[N_VARIANT, e];
            op set[qword[vv + NA]] = vn;
            op set[qword[vv + NB]] = qword[lenb];
            eval list_append[head, vv];
        };
        op set[e] = qword[e + NNEXT];
    };
    op set[qword[stn + NC]] = qword[head];
    return stn;
}

// the decimal text of 2^bits - 1, for any width
declare func[pow2_minus1_text(bits[int])] return[ptr] {
    expr[dg] = fe_alloc[bits / 3 + 8];   // little-endian decimal digits
    mut expr[nd] = 1;
    op set[deref[dg]] = 1;
    mut expr[i] = 0;
    limit[][i < bits][i += 1] {
        mut expr[carry] = 0;
        mut expr[j] = 0;
        limit[][j < nd][j += 1] {
            expr[d] = deref[dg + j] * 2 + carry;
            op set[deref[dg + j]] = d % 10;
            op set[carry] = d / 10;
        };
        if[carry != 0] {
            op set[deref[dg + nd]] = carry;
            op set[nd] += 1;
        };
    };
    // 2^bits ends in 2, 4, 6 or 8 (or is 1): subtract one in place
    op set[deref[dg]] = deref[dg] - 1;
    expr[b] = buf_new[nd + 1];
    mut expr[top] = nd - 1;
    limit[][top > 0 && deref[dg + top] == 0][top -= 1] {
    };
    limit[][top >= 0][top -= 1] {
        eval buf_byte[b, 48 + deref[dg + top]];
    };
    return buf_cstr_copy[b];
}

// replace n by an integer literal with the given decimal text
declare func[fold_int_text(n[ptr], text[ptr], neg[int])] return[void] {
    expr[nxt] = qword[n + NNEXT];
    expr[lit] = fe_alloc[NODE_SIZE];
    eval fe_copy[lit, n, NODE_SIZE];
    op set[qword[lit]] = N_INT;
    op set[qword[lit + NA]] = text;
    op set[qword[lit + NB]] = cstr_len[text];
    op set[qword[lit + NNEXT]] = 0;
    op set[qword[lit + NTY]] = 0;
    if[neg == 1] {
        op set[qword[n]] = N_UNARY;
        op set[qword[n + NA]] = T_MINUS;
        op set[qword[n + NB]] = lit;
    } else {
        eval fe_copy[n, lit, NODE_SIZE];
    };
    op set[qword[n + NC]] = 0;
    op set[qword[n + ND]] = 0;
    op set[qword[n + NE]] = 0;
    op set[qword[n + NF]] = 0;
    op set[qword[n + NTY]] = 0;
    op set[qword[n + NNEXT]] = nxt;
}

// decimal text plus one
declare func[inc_text(t[ptr])] return[ptr] {
    expr[len] = cstr_len[t];
    expr[out] = fe_alloc[len + 2];
    mut expr[carry] = 1;
    mut expr[i] = len - 1;
    limit[][i >= 0][i -= 1] {
        expr[d] = deref[t + i] - 48 + carry;
        op set[deref[out + i + 1]] = 48 + d % 10;
        op set[carry] = d / 10;
    };
    if[carry != 0] {
        op set[deref[out]] = 49;
        return out;
    };
    return out + 1;
}

// a decimal literal of 20 digits that still fits u64 (<= 2^64 - 1)
declare func[lit_fits_u64(p[ptr], n[int])] return[int] {
    expr[b] = buf_new[32];
    mut expr[k] = 0;
    limit[][k < n][k += 1] {
        expr[c] = deref[p + k];
        if[c >= 48 && c <= 57 && (buf_len[b] > 0 || c != 48)] {
            eval buf_byte[b, c];
        } elif[c != 95 && c != 48] {
            return 0;
        };
    };
    if[buf_len[b] < 20] {
        return 1;
    };
    if[buf_len[b] > 20] {
        return 0;
    };
    return digits_le[buf_data[b], "18446744073709551615", 20];
}

// two n-digit decimal strings: a <= lim
declare func[digits_le(a[ptr], lim[ptr], n[int])] return[int] {
    mut expr[i] = 0;
    limit[][i < n][i += 1] {
        expr[x] = deref[a + i];
        expr[y] = deref[lim + i];
        if[x < y] {
            return 1;
        };
        if[x > y] {
            return 0;
        };
    };
    return 1;
}

// ── foreign "C" (book ch. 26) ───────────────────────────────────────────

// the functions of a foreign block in the declaration passes
declare func[foreign_pass(n[ptr], which[int])] return[void] {
    mut expr[d] = qword[n + NC];
    limit[][d != 0][] {
        if[qword[d] == N_FUNC] {
            if[which == 1] {
                eval sem_collect[d];
            } elif[which == 4] {
                eval sem_resolve[d];
                eval check_c_signature[d];
            };
        } elif[qword[d] == N_BIND] {
            // a global variable of the C library (book 26.4.3)
            if[which == 1] {
                eval sem_collect[d];
            } elif[which == 4] {
                eval sem_resolve[d];
                if[qword[d + NC] == 0] {
                    eval sem_err["S006", d, "A foreign global needs a type"];
                } elif[c_mappable[qword[qword[d + NSYM] + STYPE], 0] == 0] {
                    eval sem_err["S059", d, msg_types["Foreign global of type ", qword[qword[d + NSYM] + STYPE], " has no C mapping (book 26.2)", ty_void[], ""]];
                };
            };
        };
        op set[d] = qword[d + NNEXT];
    };
}

// a type that crosses the C boundary as the book's table maps it (26.2)
declare func[c_mappable(t[ptr], is_ret[int])] return[int] {
    expr[k] = qword[t];
    if[k == TY_INT] {
        if[qword[t + TA] <= 64] {
            return 1;
        };
        return 0;
    };
    if[k == TY_BOOL || k == TY_CHAR || k == TY_F32 || k == TY_F64 || k == TY_PTR || k == TY_RAWPTR || k == TY_CSTR || k == TY_FUNC || k == TY_ERROR] {
        return 1;
    };
    if[k == TY_VOID && is_ret == 1] {
        return 1;
    };
    if[k == TY_STR && is_ret == 0] {
        // { data, len }: two words in registers on every target ABI
        return 1;
    };
    if[k == TY_STORE || k == TY_UNION] {
        // a C struct by value (book 26.4, 26.5): the target ABI's rules
        return 1;
    };
    return 0;
}

// S059: a foreign signature must use C-mappable types
declare func[check_c_signature(fn[ptr])] return[void] {
    mut expr[p] = qword[fn + NC];
    limit[][p != 0][] {
        expr[pt] = qword[p + NTY];
        if[pt != 0 && c_mappable[pt, 0] == 0] {
            eval sem_err["S059", p, msg_types["Foreign C parameter of type ", pt, " has no C mapping (book 26.2)", ty_void[], ""]];
        };
        op set[p] = qword[p + NNEXT];
    };
    expr[rt] = qword[fn + NTY];
    if[rt != 0 && c_mappable[rt, 1] == 0] {
        eval sem_err["S059", fn, msg_types["Foreign C return type ", rt, " has no C mapping here", ty_void[], ""]];
    };
}

// ── module initialization, hooks, timelines (book 18.2-18.3) ───────────

expr[G_top_nslot] = 100000;  // slots of top-level statements (in main's frame)
expr[G_timeline] = 0;
expr[G_hooks] = 0;           // [function decl, kind, target decl]: kind 1 before, 2 after
expr[G_nhooks] = 0;
expr[G_hookcap] = 0;

// a statement at module level (mixed-mode initialization)
declare func[is_top_stmt(n[ptr])] return[int] {
    expr[k] = qword[n];
    if[k == N_OPSTMT || k == N_EVAL || k == N_SET || k == N_IF || k == N_LIMIT || k == N_OVER || k == N_MATCH || k == N_EXPRSTMT] {
        return 1;
    };
    return 0;
}

// check a top-level statement (or the timeline) as code of the module's
// initialization: its temporaries get slots of their own
declare func[check_top_stmt(n[ptr], m[int])] return[void] {
    if[qword[n] == N_TIMELINE] {
        if[m != 0] {
            eval sem_err["S006", n, "A timeline is declared in the root module (book 18.3)"];
        } elif[G_timeline != 0] {
            eval sem_err["C048", n, "A program has at most one timeline (book 18.3)"];
        };
        op set[G_timeline] = n;
    } elif[qword[G_modmode + m * 8] != 0] {
        eval sem_err["C047", n, "Top-level statements run only in mixed-mode modules (book 18.2.2)"];
    };
    expr[mark] = scope_mark[];
    op set[G_fn] = n;
    op set[G_fn_ret] = ty_void[];
    op set[G_fn_mark] = mark;
    op set[G_loop] = 0;
    op set[G_nslot] = G_top_nslot;
    if[qword[n] == N_TIMELINE] {
        eval check_block_stmts[qword[qword[n + NA] + NA], 0];
    } else {
        eval check_stmt[n];
    };
    op set[G_top_nslot] = G_nslot;
    eval scope_reset[mark];
    op set[G_fn] = 0;
}

// hooks (-> before[main] / -> after[main]) and the timeline: one execution
// graph (book 18.3). C043 for a contradiction, C044 for a restated edge,
// C045 for a functional root program without its timeline.
declare func[check_entry_graph()] return[void] {
    op set[G_hooks] = fe_alloc[256 * 24];
    op set[G_hookcap] = 256;
    mut expr[m] = 0;
    limit[][m < G_nmod][m += 1] {
        mut expr[it] = qword[qword[G_modprog + m * 8] + NA];
        limit[][it != 0][] {
            if[qword[it] == N_FUNC] {
                eval collect_hooks[it];
            };
            op set[it] = qword[it + NNEXT];
        };
    };
    // (a library compile, sigc --library, runs nothing: no timeline needed)
    if[qword[G_modmode] == 2 && G_timeline == 0 && opt_on[OPT_LIBRARY] == 0] {
        eval sem_err["C045", qword[G_modprog], "A functional root module needs exactly one timeline (book 18.2.3)"];
    };
    mut expr[i] = 0;
    limit[][i < G_nhooks][i += 1] {
        expr[hf] = qword[G_hooks + i * 24];
        expr[kind] = qword[G_hooks + i * 24 + 8];
        expr[tg] = qword[G_hooks + i * 24 + 16];
        if[hook_chain_depth[hf, 0] < 0] {
            eval sem_err["C043", hf, msg_name["Execution graph cycle: the hooks around '", qword[hf + NA], qword[hf + NB], "' run around themselves"]];
        } elif[is_graph_step[tg, 0] == 0] {
            eval sem_err["S006", hf, msg_name["The hook on '", qword[hf + NA], qword[hf + NB], "' targets a function that is not a step of the execution graph (main, a timeline entry, or a hook; book 18.3)"]];
        } elif[G_timeline != 0] {
            // hooks against the timeline's order
            expr[pf] = timeline_pos[hf];
            expr[pt] = timeline_pos[tg];
            if[pf >= 0 && pt >= 0] {
                if[(kind == 1 && pf < pt) || (kind == 2 && pf > pt)] {
                    eval sem_err["C044", hf, msg_name["The hook on '", qword[hf + NA], qword[hf + NB], "' restates an order the timeline already gives; state it once"]];
                } else {
                    eval sem_err["C043", hf, msg_name["Execution graph cycle: the hook on '", qword[hf + NA], qword[hf + NB], "' contradicts the timeline's order"]];
                };
            };
        };
    };
}

// is fn a step of the execution graph: main, a timeline entry, or itself
// a hook (of a step)?
declare func[is_graph_step(fn[ptr], depth[int])] return[int] {
    if[fn == 0 || depth > 256] {
        return 0;
    };
    if[G_timeline != 0 && timeline_pos[fn] >= 0] {
        return 1;
    };
    if[G_timeline == 0 && G_main != 0 && qword[G_main + SDECL] == fn] {
        return 1;
    };
    mut expr[i] = 0;
    limit[][i < G_nhooks][i += 1] {
        if[qword[G_hooks + i * 24] == fn && is_graph_step[qword[G_hooks + i * 24 + 16], depth + 1] == 1] {
            return 1;
        };
    };
    return 0;
}

// how deep the hooks of fn nest, or -1 when they run around themselves
declare func[hook_chain_depth(fn[ptr], depth[int])] return[int] {
    if[depth > G_nhooks] {
        return 0 - 1;
    };
    mut expr[i] = 0;
    limit[][i < G_nhooks][i += 1] {
        if[qword[G_hooks + i * 24] == fn && hook_chain_depth[qword[G_hooks + i * 24 + 16], depth + 1] < 0] {
            return 0 - 1;
        };
    };
    return depth;
}

declare func[collect_hooks(fn[ptr])] return[void] {
    mut expr[c] = qword[fn + NCON];
    limit[][c != 0][] {
        mut expr[kind] = 0;
        if[range_is[qword[c + NA], qword[c + NB], "before"] == 1] {
            op set[kind] = 1;
        } elif[range_is[qword[c + NA], qword[c + NB], "after"] == 1] {
            op set[kind] = 2;
        };
        if[kind != 0] {
            expr[tg] = qword[c + NC];
            mut expr[td] = 0;
            if[tg != 0] {
                expr[ts] = global_find[qword[tg + NA], qword[tg + NB]];
                if[ts != 0 && qword[ts] == SK_FUNC] {
                    op set[td] = qword[ts + SDECL];
                };
            };
            if[td == 0] {
                eval sem_err["S006", c, "An execution hook names the function it runs around (book 18.3)"];
            } elif[qword[fn + NC] != 0] {
                eval sem_err["S006", fn, "A hook function takes no parameters"];
            } else {
                if[G_nhooks >= G_hookcap] {
                    op set[G_hooks] = fe_grow[G_hooks, G_hookcap * 24];
                    op set[G_hookcap] = G_hookcap * 2;
                };
                op set[qword[G_hooks + G_nhooks * 24]] = fn;
                op set[qword[G_hooks + G_nhooks * 24 + 8]] = kind;
                op set[qword[G_hooks + G_nhooks * 24 + 16]] = td;
                op set[G_nhooks] += 1;
            };
        };
        op set[c] = qword[c + NNEXT];
    };
}

// the index of the timeline entry that calls fn, or -1
declare func[timeline_pos(fn[ptr])] return[int] {
    mut expr[i] = 0;
    mut expr[st] = qword[qword[G_timeline + NA] + NA];
    limit[][st != 0][] {
        if[call_target_decl[st] == fn && fn != 0] {
            return i;
        };
        op set[i] += 1;
        op set[st] = qword[st + NNEXT];
    };
    return 0 - 1;
}

// the function a statement `eval f[]` / `f[]` calls, or 0
declare func[call_target_decl(st[ptr])] return[ptr] {
    mut expr[x] = st;
    if[qword[x] == N_EVAL || qword[x] == N_EXPRSTMT || qword[x] == N_OPSTMT] {
        op set[x] = qword[x + NA];
    };
    if[x == 0 || qword[x] != N_APPLY] {
        return 0;
    };
    expr[cl] = qword[x + NA];
    if[qword[cl] == N_IDENT && qword[cl + NE] != 0 && qword[qword[cl + NE]] == SK_FUNC] {
        return qword[qword[cl + NE] + SDECL];
    };
    return 0;
}

// C042: the import table of book 18.2.3 (0 mixed, 1 classic, 2 functional)
declare func[check_mode_import(n[ptr], importer[int], target[int])] return[void] {
    if[target < 0 || target >= G_nmod || importer < 0 || importer >= G_nmod] {
        return;
    };
    expr[im] = qword[G_modmode + importer * 8];
    expr[tm] = qword[G_modmode + target * 8];
    if[(im == 1 && tm == 0) || (im == 2 && tm != 2)] {
        eval sem_err["C042", n, "This import is not allowed between these module modes (book 18.2.3)"];
    };
}

// for gen: is main wrapped by an entry that runs hooks or a timeline, or
// installs a zork handler?
declare func[sema_entry_wrap()] return[int] {
    if[G_timeline != 0 || G_nhooks != 0 || G_zork != 0] {
        return 1;
    };
    return 0;
}

declare func[sema_timeline()] return[ptr] {
    return G_timeline;
}

declare func[sema_hook_count()] return[int] {
    return G_nhooks;
}

declare func[sema_hook_fn(i[int])] return[ptr] {
    return qword[G_hooks + i * 24];
}

declare func[sema_hook_kind(i[int])] return[int] {
    return qword[G_hooks + i * 24 + 8];
}

declare func[sema_hook_target(i[int])] return[ptr] {
    return qword[G_hooks + i * 24 + 16];
}

declare func[sema_main_decl()] return[ptr] {
    if[G_main == 0] {
        return 0;
    };
    return qword[G_main + SDECL];
}

expr[G_in_post] = 0;   // checking a postcondition: old[...] is allowed

// S080: a contract condition is pure (book 17.9): no I/O, no calls of
// functions that are not declared pure
declare func[contract_pure(n[ptr])] return[void] {
    if[n == 0] {
        return;
    };
    expr[k] = qword[n];
    if[k == N_BINARY] {
        eval contract_pure[qword[n + NB]];
        eval contract_pure[qword[n + NC]];
        return;
    };
    if[k == N_UNARY] {
        eval contract_pure[qword[n + NB]];
        return;
    };
    if[k == N_AS || k == N_EVALEXPR || k == N_MEMBER || k == N_DEREF || k == N_ADDR] {
        eval contract_pure[qword[n + NA]];
        return;
    };
    if[k == N_APPLY] {
        expr[ak] = qword[n + NF];
        if[ak == AK_OUT || ak == AK_PRINT || ak == AK_IN || ak == AK_SCAN || ak == AK_TAKE || ak == AK_SWAP || ak == AK_PANIC || ak == AK_VLOAD || ak == AK_VSTORE] {
            eval sem_err["S080", n, "A contract condition must be pure: no I/O or state changes (book 17.9)"];
            return;
        };
        if[ak == AK_CALL] {
            expr[cl] = qword[n + NA];
            mut expr[pure] = 0;
            if[(qword[cl] == N_IDENT || qword[cl] == N_MEMBER) && qword[cl + NE] != 0 && (qword[qword[cl + NE]] == SK_FUNC || qword[qword[cl + NE]] == SK_OP)] {
                expr[cd] = qword[qword[cl + NE] + SDECL];
                if[cd != 0 && (qword[cd + NFLAGS] & F_PURE) != 0] {
                    op set[pure] = 1;
                };
            };
            if[pure == 0] {
                eval sem_err["S080", n, "A contract condition may call only functions declared pure (book 17.9)"];
                return;
            };
        };
        if[ak != AK_OLD] {
            mut expr[a] = qword[n + NB];
            limit[][a != 0][] {
                eval contract_pure[a];
                op set[a] = qword[a + NNEXT];
            };
        };
        return;
    };
}

declare func[check_loop_invariants(s[ptr])] return[void] {
    mut expr[c] = qword[s + NCON];
    limit[][c != 0][] {
        eval check_cond[qword[c + NC]];
        eval contract_pure[qword[c + NC]];
        op set[c] = qword[c + NNEXT];
    };
}

// the payload type of a union's single integer variant, or 0
declare func[union_only_int(u[ptr])] return[ptr] {
    mut expr[found] = 0;
    mut expr[v] = qword[u + TA];
    limit[][v != 0][] {
        if[qword[v + VPAY] != 0 && qword[qword[v + VPAY]] == TY_INT] {
            if[found != 0] {
                return 0;
            };
            op set[found] = qword[v + VPAY];
        };
        op set[v] = qword[v + VNEXT];
    };
    return found;
}

// check a function's body now (CTE needs it before pass 5 reaches it);
// the state of whatever is being checked is kept
declare func[sema_ensure_checked(fn[ptr])] return[void] {
    expr[fs] = qword[fn + NSYM];
    if[fs == 0 || qword[fn + NE] == 0 || (qword[fs + SFLAGS] & SF_CHECKED) != 0] {
        return;
    };
    if[qword[fs + STYPE] == 0] {
        op set[qword[fs + STYPE]] = func_signature[fn, 0];
    };
    expr[s_fn] = G_fn;
    expr[s_ret] = G_fn_ret;
    expr[s_mark] = G_fn_mark;
    expr[s_loop] = G_loop;
    expr[s_nslot] = G_nslot;
    expr[s_post] = G_in_post;
    expr[s_mod] = cur_module[];
    eval set_cur_module[qword[fn + NSRC]];
    mut expr[owner] = 0;
    if[qword[fs + SOWNER] != 0] {
        op set[owner] = qword[fs + SOWNER];
    };
    eval check_function[fn, owner];
    eval set_cur_module[s_mod];
    op set[G_fn] = s_fn;
    op set[G_fn_ret] = s_ret;
    op set[G_fn_mark] = s_mark;
    op set[G_loop] = s_loop;
    op set[G_nslot] = s_nslot;
    op set[G_in_post] = s_post;
}

// ── mathematical types (book 2.2.3) ─────────────────────────────────────

// vector[T, N], matrix[T, R, C], tensor[T, rank=R, dims=[...], variance=..]
declare func[resolve_math_type(n[ptr], callee[ptr], a1[ptr])] return[ptr] {
    expr[et] = resolve_type[a1];
    if[ty_is_numeric[et] == 0] {
        eval sem_err["S007", a1, msg_types["A mathematical type holds numbers, not ", et, "", ty_void[], ""]];
        return ty_error[];
    };
    expr[nb] = buf_new[48];
    eval buf_mem[nb, qword[callee + NA], qword[callee + NB]];
    eval buf_byte[nb, 91];
    eval buf_cstr[nb, qword[et + TNAME]];
    mut expr[layout] = et;
    if[node_name_is[callee, "tensor"] == 1] {
        mut expr[rank] = 0 - 1;
        mut expr[dims] = 0;
        mut expr[varn] = 0;
        mut expr[a] = qword[a1 + NNEXT];
        limit[][a != 0][] {
            if[qword[a] == N_NAMEDARG && range_is[qword[a + NA], qword[a + NB], "rank"] == 1 && eval_const[qword[a + NC]] == 1] {
                op set[rank] = G_cv;
            } elif[qword[a] == N_NAMEDARG && range_is[qword[a + NA], qword[a + NB], "dims"] == 1] {
                op set[dims] = qword[a + NC];
            } elif[qword[a] == N_NAMEDARG && range_is[qword[a + NA], qword[a + NB], "variance"] == 1] {
                // the transformation law is part of the type (book 2.2.3)
                expr[vn] = qword[a + NC];
                if[vn != 0 && qword[vn] == N_IDENT && range_is[qword[vn + NA], qword[vn + NB], "covariant"] == 1] {
                    op set[varn] = 1;
                } elif[vn != 0 && qword[vn] == N_IDENT && range_is[qword[vn + NA], qword[vn + NB], "contravariant"] == 1] {
                    op set[varn] = 2;
                } elif[vn != 0 && qword[vn] == N_IDENT && range_is[qword[vn + NA], qword[vn + NB], "mixed"] == 1] {
                    op set[varn] = 3;
                } else {
                    eval sem_err["S006", a, "variance is covariant, contravariant, or mixed"];
                };
            };
            op set[a] = qword[a + NNEXT];
        };
        if[dims == 0 || qword[dims] != N_ARRAYLIT] {
            eval sem_err["S006", n, "tensor needs dims=[d1, d2, ...]"];
            return ty_error[];
        };
        // the dimensions innermost first, then nested outward
        mut expr[cnt] = 0;
        expr[vals] = fe_alloc[(count_args[qword[dims + NA]] + 1) * 8];
        mut expr[d] = qword[dims + NA];
        limit[][d != 0][] {
            if[eval_const[d] == 0 || G_cv < 0] {
                eval sem_err["P031", d, "A tensor dimension must be a non-negative compile-time constant"];
                return ty_error[];
            };
            op set[qword[vals + cnt * 8]] = G_cv;
            op set[cnt] += 1;
            op set[d] = qword[d + NNEXT];
        };
        if[rank >= 0 && rank != cnt] {
            eval sem_err["S006", n, "tensor rank must equal the number of dims"];
            return ty_error[];
        };
        mut expr[i] = cnt - 1;
        limit[][i >= 0][i -= 1] {
            op set[layout] = ty_array[layout, qword[vals + i * 8]];
            eval buf_cstr[nb, ", "];
            op set[i] = i;
        };
        op set[i] = 0;
        limit[][i < cnt][i += 1] {
            eval buf_int[nb, qword[vals + i * 8]];
            if[i + 1 < cnt] {
                eval buf_cstr[nb, "x"];
            };
        };
        if[varn == 1] { eval buf_cstr[nb, ", covariant"]; };
        if[varn == 2] { eval buf_cstr[nb, ", contravariant"]; };
        if[varn == 3] { eval buf_cstr[nb, ", mixed"]; };
        eval buf_byte[nb, 93];
        return ty_math[3 + 16 * varn, layout, buf_cstr_copy[nb]];
    };
    expr[d1n] = qword[a1 + NNEXT];
    if[d1n == 0 || eval_const[d1n] == 0 || G_cv < 0] {
        eval sem_err["P031", n, "A vector or matrix dimension must be a non-negative compile-time constant"];
        return ty_error[];
    };
    expr[d1] = G_cv;
    eval buf_cstr[nb, ", "];
    eval buf_int[nb, d1];
    if[node_name_is[callee, "vector"] == 1] {
        eval buf_byte[nb, 93];
        return ty_math[1, ty_array[et, d1], buf_cstr_copy[nb]];
    };
    expr[d2n] = qword[d1n + NNEXT];
    if[d2n == 0 || eval_const[d2n] == 0 || G_cv < 0] {
        eval sem_err["P031", n, "matrix[T, R, C] needs a row and a column count"];
        return ty_error[];
    };
    eval buf_cstr[nb, ", "];
    eval buf_int[nb, G_cv];
    eval buf_byte[nb, 93];
    return ty_math[2, ty_array[ty_array[et, G_cv], d1], buf_cstr_copy[nb]];
}

declare func[mat_rows(t[ptr])] return[int] {
    return qword[t + TB];
}

declare func[mat_cols(t[ptr])] return[int] {
    return qword[qword[t + TA] + TB];
}

// a scalar operand takes the element type
declare func[math_scalar_ok(s_n[ptr], st[ptr], et[ptr])] return[int] {
    if[ty_is_numeric[st] == 0] {
        return 0;
    };
    if[qword[st] == TY_ULIT || qword[st] == TY_FLIT] {
        eval concretize[s_n, et];
        return 1;
    };
    if[assignable[st, et] == 1] {
        return 1;
    };
    return 0;
}

// NF modes: 1 elementwise, 2 scalar op math, 3 math op scalar, 4 matrix *
// matrix, 5 matrix * vector
declare func[check_math_binary(n[ptr], o[int], lt[ptr], rt[ptr])] return[ptr] {
    expr[l] = qword[n + NB];
    expr[r] = qword[n + NC];
    expr[lk] = ty_math_kind[lt];
    expr[rk] = ty_math_kind[rt];
    if[o != T_PLUS && o != T_MINUS && o != T_STAR && o != T_SLASH] {
        eval sem_err["S004", n, msg_types["This operator is not defined on ", lt, " and ", rt, ""]];
        return set_ty[n, ty_error[]];
    };
    if[lk != 0 && rk != 0] {
        if[(o == T_PLUS || o == T_MINUS) && lt == rt] {
            op set[qword[n + NF]] = 1;
            return set_ty[n, lt];
        };
        if[o == T_STAR && lk == 2 && rk == 2 && mat_cols[lt] == mat_rows[rt] && ty_scalar[lt] == ty_scalar[rt]] {
            op set[qword[n + NF]] = 4;
            expr[rb] = buf_new[48];
            eval buf_cstr[rb, "matrix["];
            eval buf_cstr[rb, qword[ty_scalar[lt] + TNAME]];
            eval buf_cstr[rb, ", "];
            eval buf_int[rb, mat_rows[lt]];
            eval buf_cstr[rb, ", "];
            eval buf_int[rb, mat_cols[rt]];
            eval buf_byte[rb, 93];
            return set_ty[n, ty_math[2, ty_array[ty_array[ty_scalar[lt], mat_cols[rt]], mat_rows[lt]], buf_cstr_copy[rb]]];
        };
        if[o == T_STAR && lk == 2 && rk == 1 && mat_cols[lt] == qword[rt + TB] && ty_scalar[lt] == ty_scalar[rt]] {
            op set[qword[n + NF]] = 5;
            expr[vb] = buf_new[48];
            eval buf_cstr[vb, "vector["];
            eval buf_cstr[vb, qword[ty_scalar[lt] + TNAME]];
            eval buf_cstr[vb, ", "];
            eval buf_int[vb, mat_rows[lt]];
            eval buf_byte[vb, 93];
            return set_ty[n, ty_math[1, ty_array[ty_scalar[lt], mat_rows[lt]], buf_cstr_copy[vb]]];
        };
        if[o == T_STAR && lk == 1 && rk == 1] {
            eval sem_err["S007", n, "vector * vector is not defined: use dot[v, w] or cross[v, w]"];
            return set_ty[n, ty_error[]];
        };
        eval sem_err["S007", n, msg_types["The shapes do not match: ", lt, " and ", rt, ""]];
        return set_ty[n, ty_error[]];
    };
    if[lk == 0 && o == T_STAR && math_scalar_ok[l, lt, ty_scalar[rt]] == 1] {
        op set[qword[n + NF]] = 2;
        return set_ty[n, rt];
    };
    if[rk == 0 && (o == T_STAR || o == T_SLASH) && math_scalar_ok[r, rt, ty_scalar[lt]] == 1] {
        op set[qword[n + NF]] = 3;
        return set_ty[n, lt];
    };
    eval sem_err["S007", n, msg_types["This operator is not defined on ", lt, " and ", rt, ""]];
    return set_ty[n, ty_error[]];
}

declare func[check_math_builtin(n[ptr], which[int], args[ptr])] return[ptr] {
    expr[a] = args;
    expr[at] = check_value[a, 0];
    expr[k] = ty_math_kind[at];
    op set[qword[n + NF]] = AK_MATH;
    op set[qword[n + NE]] = which;
    if[which == 1 || which == 2] {
        expr[b] = qword[a + NNEXT];
        if[b == 0] {
            eval sem_err["S008", n, "dot / cross take two vectors"];
            return set_ty[n, ty_error[]];
        };
        expr[bt] = check_value[b, at];
        if[k != 1 || bt != at] {
            eval sem_err["S007", n, msg_types["dot / cross need two vectors of one type, found ", at, " and ", bt, ""]];
            return set_ty[n, ty_error[]];
        };
        if[which == 2] {
            if[qword[at + TB] != 3] {
                eval sem_err["S007", n, "cross is defined for 3-dimensional vectors"];
                return set_ty[n, ty_error[]];
            };
            return set_ty[n, at];
        };
        return set_ty[n, ty_scalar[at]];
    };
    if[which == 3] {
        if[k != 1 || ty_scalar[at] != ty_named[TN_F64]] {
            eval sem_err["S007", n, msg_types["norm needs a vector of f64, not ", at, "", ty_void[], ""]];
            return set_ty[n, ty_error[]];
        };
        return set_ty[n, ty_named[TN_F64]];
    };
    if[k != 2] {
        eval sem_err["S007", n, msg_types["transpose needs a matrix, not ", at, "", ty_void[], ""]];
        return set_ty[n, ty_error[]];
    };
    expr[tb] = buf_new[48];
    eval buf_cstr[tb, "matrix["];
    eval buf_cstr[tb, qword[ty_scalar[at] + TNAME]];
    eval buf_cstr[tb, ", "];
    eval buf_int[tb, mat_cols[at]];
    eval buf_cstr[tb, ", "];
    eval buf_int[tb, mat_rows[at]];
    eval buf_byte[tb, 93];
    return set_ty[n, ty_math[2, ty_array[ty_array[ty_scalar[at], mat_rows[at]], mat_cols[at]], buf_cstr_copy[tb]]];
}

// ── meta-types (book 1.1-1.8, 3.3.3, 13.13, 16.2.2) ─────────────────────

// a meta-type where storage or a signature needs a concrete type is S006
// (book 1.2 rule 3: meta-types are never instantiated)
declare func[concrete_type(t[ptr], n[ptr], what[ptr])] return[ptr] {
    if[t == 0 || qword[t] != TY_META] {
        return t;
    };
    if[qword[t + TA] == MF_CALLABLE] {
        eval sem_err["S086", n, msg_name["", what, cstr_len[what], " cannot be bare callable: give a concrete func[...] or closure[...] signature (book 13.13)"]];
        return ty_error[];
    };
    expr[b] = buf_new[96];
    eval buf_cstr[b, what];
    eval buf_cstr[b, " needs a concrete type, not the meta-type "];
    eval buf_cstr[b, qword[t + TNAME]];
    eval buf_cstr[b, " (use it as a generic bound)"];
    eval sem_err["S086", n, buf_cstr_copy[b]];
    return ty_error[];
}

// one generic bound against the bound type (S050); a name that is not a
// meta-type is a user constraint, satisfied at instantiation
declare func[check_bound(bound[ptr], ty[ptr], at[ptr])] return[void] {
    if[bound == 0 || qword[ty] == TY_ERROR] {
        return;
    };
    if[qword[bound] == N_IDENT && constraint_named[qword[bound + NA], qword[bound + NB]] != 0] {
        eval check_constraint[constraint_named[qword[bound + NA], qword[bound + NB]], ty, at];
        return;
    };
    if[qword[bound] != N_IDENT || meta_family_named[qword[bound + NA], qword[bound + NB]] == 0] {
        return;
    };
    expr[m] = ty_meta[meta_family_named[qword[bound + NA], qword[bound + NB]]];
    if[meta_member[ty, m] == 0] {
        eval sem_err["S050", at, msg_types["Type parameter bound violated: ", ty, " is not a member of ", m, ""]];
    };
}

declare func[is_typeof_node(n[ptr])] return[int] {
    if[n != 0 && qword[n] == N_APPLY && qword[qword[n + NA]] == N_IDENT && node_name_is[qword[n + NA], "typeof"] == 1] {
        return 1;
    };
    return 0;
}

// typeof T / typeof x (book 1.2.1): the family of a type, or of a value's
// type; NC keeps the type itself, NE the family
declare func[check_typeof(n[ptr], arg[ptr])] return[ptr] {
    mut expr[t] = 0;
    if[is_type_expr[arg] == 1 || (qword[arg] == N_IDENT && gbind_find[qword[arg + NA], qword[arg + NB]] != 0) || (qword[arg] == N_IDENT && meta_family_named[qword[arg + NA], qword[arg + NB]] != 0 && lookup[qword[arg + NA], qword[arg + NB], G_fn_mark] == 0)] {
        op set[t] = resolve_type[arg];
    } elif[is_typeof_node[arg] == 1] {
        eval check_typeof[arg, qword[arg + NB]];
        op set[t] = qword[arg + NE];
    } else {
        op set[t] = ty_default[check_value[arg, 0]];
    };
    if[qword[t] == TY_ERROR] {
        return set_ty[n, ty_error[]];
    };
    expr[fam] = meta_family_of[t];
    if[fam == 0] {
        eval sem_err["S006", arg, msg_types["", t, " belongs to no meta-type family (book 1.3, 1.9)", ty_void[], ""]];
        return set_ty[n, ty_error[]];
    };
    op set[qword[n + NC]] = t;
    op set[qword[n + NE]] = ty_meta[fam];
    op set[qword[n + NF]] = AK_TYPEAPP;
    return set_ty[n, ty_named[TN_TYPE]];
}

// the type a type-valued operand denotes: typeof's family, or a type name
declare func[type_operand(x[ptr])] return[ptr] {
    if[is_typeof_node[x] == 1] {
        if[qword[x + NE] == 0] {
            eval check_typeof[x, qword[x + NB]];
        };
        return qword[x + NE];
    };
    if[qword[x] == N_IDENT && meta_family_named[qword[x + NA], qword[x + NB]] != 0 && lookup[qword[x + NA], qword[x + NB], G_fn_mark] == 0] {
        return resolve_type[x];
    };
    if[is_type_expr[x] == 1 || (qword[x] == N_IDENT && gbind_find[qword[x + NA], qword[x + NB]] != 0)] {
        return resolve_type[x];
    };
    return 0;
}

// does family / type a satisfy pattern b? A meta-type pattern accepts its
// members and sub-families; a concrete pattern needs the same type.
declare func[type_matches(a[ptr], orig[ptr], b[ptr])] return[int] {
    if[a == 0 || b == 0] {
        return 0;
    };
    if[qword[b] == TY_META] {
        if[orig != 0 && qword[orig] != TY_META && meta_member[orig, b] == 1] {
            return 1;
        };
        if[qword[a] == TY_META && meta_within[qword[a + TA], qword[b + TA]] == 1] {
            return 1;
        };
        return 0;
    };
    if[orig != 0 && orig == b] {
        return 1;
    };
    return 0;
}

// typeof x == callable: folded during checking (book 13.13)
declare func[fold_type_compare(n[ptr], o[int], l[ptr], r[ptr])] return[ptr] {
    mut expr[res] = 0;
    if[is_typeof_node[l] == 1] {
        expr[lt] = type_operand[l];
        expr[rt] = type_operand[r];
        if[lt == 0 || rt == 0] {
            eval sem_err["S004", n, "typeof compares with a type or a meta-type"];
            return set_ty[n, ty_error[]];
        };
        op set[res] = type_matches[lt, qword[l + NC], rt];
    } else {
        expr[lt2] = type_operand[l];
        expr[rt2] = type_operand[r];
        if[lt2 == 0 || rt2 == 0] {
            eval sem_err["S004", n, "typeof compares with a type or a meta-type"];
            return set_ty[n, ty_error[]];
        };
        op set[res] = type_matches[rt2, qword[r + NC], lt2];
    };
    if[o == T_NE] {
        op set[res] = 1 - res;
    };
    expr[nxt] = qword[n + NNEXT];
    op set[qword[n]] = N_BOOL;
    op set[qword[n + NA]] = res;
    op set[qword[n + NB]] = 0;
    op set[qword[n + NC]] = 0;
    op set[qword[n + NE]] = 0;
    op set[qword[n + NF]] = 0;
    op set[qword[n + NNEXT]] = nxt;
    return set_ty[n, ty_named[TN_BOOL]];
}

// match typeof[T] { num => a, array => b, _ => c } (book 10.9.3): the arm
// is chosen during checking and the others never exist
declare func[fold_type_match(s[ptr], want[ptr], is_value[int])] return[ptr] {
    expr[sc] = qword[s + NA];
    expr[fam] = type_operand[sc];
    if[fam == 0] {
        return set_ty[s, ty_error[]];
    };
    expr[orig] = qword[sc + NC];
    mut expr[chosen] = 0;
    mut expr[arm] = qword[s + NB];
    limit[][arm != 0 && chosen == 0][] {
        expr[pat] = qword[arm + NA];
        if[pat != 0 && qword[pat] == N_WILD] {
            op set[chosen] = arm;
        } else {
            expr[pt] = type_operand[pat];
            if[pt == 0] {
                eval sem_err["S041", pat, "A typeof match arm names a type or a meta-type"];
            } elif[type_matches[fam, orig, pt] == 1] {
                op set[chosen] = arm;
            };
        };
        op set[arm] = qword[arm + NNEXT];
    };
    if[chosen == 0] {
        eval sem_err["S041", s, msg_types["No arm of this typeof match accepts ", orig, "", ty_void[], ""]];
        return set_ty[s, ty_error[]];
    };
    expr[body] = qword[chosen + NC];
    expr[nxt] = qword[s + NNEXT];
    expr[bk] = qword[body];
    if[bk == N_SET || bk == N_RETURN || bk == N_BREAK || bk == N_CONTINUE || bk == N_GUARD || bk == N_HALT || bk == N_OPSTMT || bk == N_EVAL] {
        // a statement arm: the match becomes that statement
        eval fe_copy[s, body, NODE_SIZE];
        op set[qword[s + NNEXT]] = nxt;
        eval check_stmt[s];
        return set_ty[s, ty_void[]];
    };
    if[is_value == 1] {
        eval fe_copy[s, body, NODE_SIZE];
        op set[qword[s + NNEXT]] = nxt;
        return check_expr[s, want];
    };
    if[qword[body] == N_BLOCK] {
        eval fe_copy[s, body, NODE_SIZE];
        op set[qword[s + NNEXT]] = nxt;
    } else {
        op set[qword[s]] = N_EXPRSTMT;
        op set[qword[s + NA]] = body;
        op set[qword[s + NB]] = 0;
        op set[qword[s + NFLAGS]] = 0;
        op set[qword[s + NNEXT]] = nxt;
        if[qword[body] == N_SET || qword[body] == N_RETURN || qword[body] == N_BREAK || qword[body] == N_CONTINUE || qword[body] == N_GUARD || qword[body] == N_HALT || qword[body] == N_OPSTMT || qword[body] == N_EVAL] {
            eval fe_copy[s, body, NODE_SIZE];
            op set[qword[s + NNEXT]] = nxt;
        };
    };
    eval check_stmt[s];
    return set_ty[s, ty_void[]];
}

expr[G_ret_deduced] = 0;   // the function whose return type a body fixed

// return[num] (book 1.2 rule 2): the first value returned fixes the
// concrete type, which must belong to the meta-type; later returns must
// agree (S047 otherwise)
declare func[deduce_return(v[ptr])] return[void] {
    expr[mt] = G_fn_ret;
    expr[vt] = check_value[v, 0];
    expr[ct] = ty_default[vt];
    if[qword[vt] != qword[ct]] {
        eval concretize[v, ct];
    };
    if[qword[ct] == TY_ERROR] {
        return;
    };
    if[meta_member[ct, mt] == 0] {
        eval sem_err["S006", v, msg_types["Return value of type ", ct, " is not a member of ", mt, ""]];
        return;
    };
    // the function now returns ct: its declaration and symbol say so
    op set[G_fn_ret] = ct;
    op set[G_ret_deduced] = G_fn;
    if[G_fn != 0 && (qword[G_fn] == N_FUNC || qword[G_fn] == N_OPDECL)] {
        op set[qword[G_fn + NTY]] = ct;
        expr[fs] = qword[G_fn + NSYM];
        if[fs != 0 && qword[fs + STYPE] != 0 && qword[qword[fs + STYPE]] == TY_FUNC] {
            op set[qword[fs + STYPE]] = ty_func_eff[qword[qword[fs + STYPE] + TA], ct, 0];
        };
    };
}

// ── operations a type parameter's bound allows (book 16.2.2) ────────────

// the generic parameter (an N_PARAM of the instance) whose name is the
// declared type of binding x, or 0
declare func[generic_param_of(x[ptr])] return[ptr] {
    if[G_gbinds == 0 || x == 0 || qword[x] != N_IDENT] {
        return 0;
    };
    expr[s] = qword[x + NE];
    if[s == 0 || (qword[s] != SK_LOCAL && qword[s] != SK_PARAM)] {
        return 0;
    };
    expr[d] = qword[s + SDECL];
    if[d == 0 || (qword[d] != N_PARAM && qword[d] != N_BIND)] {
        return 0;
    };
    expr[tn] = qword[d + NC];
    if[tn == 0 || qword[tn] != N_IDENT] {
        return 0;
    };
    mut expr[g] = G_gbinds;
    limit[][g != 0][] {
        if[mem_eq[qword[g + NA], qword[g + NB], qword[tn + NA], qword[tn + NB]] == 1] {
            return g;
        };
        op set[g] = qword[g + NNEXT];
    };
    return 0;
}

// does bound node b grant capability cap (1 arithmetic and ordering,
// 2 indexing, 3 calling, 4 field access)? A user constraint (not a
// meta-type name) is taken to grant what its instances provide.
declare func[bound_grants(b[ptr], cap[int])] return[int] {
    if[b == 0 || qword[b] != N_IDENT] {
        return 1;
    };
    expr[cd] = constraint_named[qword[b + NA], qword[b + NB]];
    if[cd != 0] {
        // a user constraint grants the operators its ops name
        if[cap == 1 && constraint_has_operator[cd] == 1] {
            return 1;
        };
        return 0;
    };
    expr[f] = meta_family_named[qword[b + NA], qword[b + NB]];
    if[f == 0] {
        return 1;
    };
    if[cap == 1 && f == MF_NUM] { return 1; };
    if[cap == 2 && (f == MF_CONTAINER || f == MF_ARRAY || f == MF_MATH)] { return 1; };
    if[cap == 3 && f == MF_CALLABLE] { return 1; };
    if[cap == 4 && (f == MF_AGGREGATE || f == MF_STRUCTYPE || f == MF_OPTYPE)] { return 1; };
    return 0;
}

// S050 when operand x has a generic type whose bounds do not grant cap
declare func[need_cap(x[ptr], cap[int], at[ptr])] return[void] {
    expr[g] = generic_param_of[x];
    if[g == 0 || (cap == 4 && G_con_call == 1)] {
        return;
    };
    if[qword[g + NC] != 0 && bound_grants[qword[g + NC], cap] == 1] {
        return;
    };
    mut expr[xb] = qword[g + NCON];
    limit[][xb != 0][] {
        if[bound_grants[xb, cap] == 1] {
            return;
        };
        op set[xb] = qword[xb + NNEXT];
    };
    mut expr[what] = "arithmetic and ordering need a num bound";
    if[cap == 2] { op set[what] = "indexing needs a container or array bound"; };
    if[cap == 3] { op set[what] = "calling needs a callable bound"; };
    if[cap == 4] { op set[what] = "field access needs an aggregate bound"; };
    mut expr[gname] = qword[g + NA];
    mut expr[glen] = qword[g + NB];
    if[qword[g + NC] != 0 && qword[qword[g + NC]] == N_IDENT && glen >= 3 && deref[gname] == 95 && deref[gname + 1] == 95] {
        // an implicit generic: name the parameter's meta-type instead
        op set[gname] = qword[qword[g + NC] + NA];
        op set[glen] = qword[qword[g + NC] + NB];
    };
    expr[b] = buf_new[96];
    eval buf_cstr[b, "Type parameter bound violated: "];
    eval buf_mem[b, gname, glen];
    eval buf_cstr[b, " does not allow this ("];
    eval buf_cstr[b, what];
    eval buf_cstr[b, ", book 16.2.2)"];
    eval sem_err["S050", at, buf_cstr_copy[b]];
}

// ── complex (book 1.4, 7.5) ─────────────────────────────────────────────

declare func[mk_node(kind[int], like[ptr])] return[ptr] {
    expr[x] = fe_alloc[NODE_SIZE];
    if[like != 0] {
        op set[qword[x + NPOS]] = qword[like + NPOS];
        op set[qword[x + NSRC]] = qword[like + NSRC];
    };
    op set[qword[x]] = kind;
    return x;
}

declare func[mk_ident(p[ptr], n[int], like[ptr])] return[ptr] {
    expr[x] = mk_node[N_IDENT, like];
    op set[qword[x + NA]] = p;
    op set[qword[x + NB]] = n;
    return x;
}

// store complex { mut re: f64; mut im: f64; } in the root module, before
// any declaration is collected; F_RAW marks it as the built-in one
declare func[inject_complex()] return[void] {
    expr[prog] = qword[G_modprog];
    expr[st] = mk_node[N_STORE, 0];
    op set[qword[st + NA]] = "complex";
    op set[qword[st + NB]] = 7;
    op set[qword[st + NFLAGS]] = F_RAW;
    expr[fr] = mk_node[N_FIELD, 0];
    op set[qword[fr + NA]] = "re";
    op set[qword[fr + NB]] = 2;
    op set[qword[fr + NC]] = mk_ident["f64", 3, 0];
    op set[qword[fr + NFLAGS]] = F_MUT;
    expr[fi] = mk_node[N_FIELD, 0];
    op set[qword[fi + NA]] = "im";
    op set[qword[fi + NB]] = 2;
    op set[qword[fi + NC]] = mk_ident["f64", 3, 0];
    op set[qword[fi + NFLAGS]] = F_MUT;
    op set[qword[fr + NNEXT]] = fi;
    op set[qword[st + NC]] = fr;
    op set[qword[st + NNEXT]] = qword[prog + NA];
    op set[qword[prog + NA]] = st;
}

// x as complex = complex[re = x as f64, im = 0.0] (book 7.5)
declare func[complex_from_scalar(n[ptr])] return[ptr] {
    expr[src] = qword[n + NA];
    expr[cv] = mk_node[N_AS, n];
    op set[qword[cv + NA]] = src;
    op set[qword[cv + NB]] = mk_ident["f64", 3, n];
    expr[a1] = mk_node[N_NAMEDARG, n];
    op set[qword[a1 + NA]] = "re";
    op set[qword[a1 + NB]] = 2;
    op set[qword[a1 + NC]] = cv;
    op set[qword[a1 + ND]] = T_EQ;
    expr[zero] = mk_node[N_FLOAT, n];
    op set[qword[zero + NA]] = "0.0";
    op set[qword[zero + NB]] = 3;
    expr[a2] = mk_node[N_NAMEDARG, n];
    op set[qword[a2 + NA]] = "im";
    op set[qword[a2 + NB]] = 2;
    op set[qword[a2 + NC]] = zero;
    op set[qword[a2 + ND]] = T_EQ;
    op set[qword[a1 + NNEXT]] = a2;
    expr[nxt] = qword[n + NNEXT];
    op set[qword[n]] = N_APPLY;
    op set[qword[n + NA]] = mk_ident["complex", 7, n];
    op set[qword[n + NB]] = a1;
    op set[qword[n + NC]] = 0;
    op set[qword[n + NE]] = 0;
    op set[qword[n + NF]] = 0;
    op set[qword[n + NFLAGS]] = 0;
    op set[qword[n + NNEXT]] = nxt;
    return check_expr[n, 0];
}

// @syntax[item].kind / .name / .parameters / .return_type (book 22.7): the
// structure of a named declaration, folded during checking
declare func[check_syntax_field(n[ptr], obj[ptr], name[ptr], nlen[int])] return[ptr] {
    expr[arg] = qword[obj + NB];
    if[arg == 0 || qword[arg] != N_IDENT] {
        eval sem_err["S006", obj, "@syntax names a declaration in scope"];
        return set_ty[n, ty_error[]];
    };
    expr[d] = module_decl[qword[arg + NA], qword[arg + NB]];
    if[d == 0] {
        eval sem_err["C020", arg, msg_name["@syntax: no declaration named '", qword[arg + NA], qword[arg + NB], "'"]];
        return set_ty[n, ty_error[]];
    };
    if[range_is[name, nlen, "kind"] == 1] {
        mut expr[kn] = "function";
        if[qword[d] == N_STORE] {
            op set[kn] = "store";
        };
        eval make_str_lit[n, kn, cstr_len[kn]];
        return check_expr[n, 0];
    };
    if[range_is[name, nlen, "name"] == 1] {
        eval make_str_lit[n, qword[d + NA], qword[d + NB]];
        return check_expr[n, 0];
    };
    if[range_is[name, nlen, "parameters"] == 1 || range_is[name, nlen, "members"] == 1] {
        mut expr[cnt] = 0;
        mut expr[p] = qword[d + NC];
        limit[][p != 0][] {
            op set[cnt] += 1;
            op set[p] = qword[p + NNEXT];
        };
        expr[b] = buf_new[16];
        eval buf_int[b, cnt];
        eval fold_int_text[n, buf_cstr_copy[b], 0];
        return check_expr[n, 0];
    };
    if[range_is[name, nlen, "return_type"] == 1 && qword[d] == N_FUNC] {
        mut expr[rn] = "void";
        mut expr[rl] = 4;
        expr[rt] = qword[d + ND];
        if[rt != 0 && qword[rt] == N_IDENT] {
            op set[rn] = qword[rt + NA];
            op set[rl] = qword[rt + NB];
        };
        eval make_str_lit[n, rn, rl];
        return check_expr[n, 0];
    };
    eval sem_err["C029", n, msg_name["@syntax has kind, name, parameters, members, return_type; not '", name, nlen, "'"]];
    return set_ty[n, ty_error[]];
}

// ── inferred error sets (book 23.4.3) ────────────────────────────────────

// the inferred error set of a Result type, or 0
declare func[result_infer_set(t[ptr])] return[ptr] {
    if[t == 0 || qword[t] != TY_UNION || qword[t + TC] != 1] {
        return 0;
    };
    expr[ev] = qword[qword[t + TA] + VNEXT];
    if[ev != 0 && is_infer_set[qword[ev + VPAY]] == 1] {
        return qword[ev + VPAY];
    };
    return 0;
}

// after a T!_ body: an empty set is S099; public API gets W036
declare func[check_infer_set(fn[ptr])] return[void] {
    expr[is] = result_infer_set[qword[fn + NTY]];
    if[is == 0] {
        return;
    };
    if[qword[is + TB] == 0] {
        eval sem_err["S099", fn, "This T!_ function has no error paths: declare it return[T] (book 23.4.3)"];
        return;
    };
    if[(qword[fn + NFLAGS] & (F_PUBLIC | F_EXPORT)) != 0] {
        eval diag_report[PH_WARNING, "W036", "A public function with an inferred error set (T!_): pin the error type in its signature", qword[fn + NSRC], qword[fn + NPOS]];
    };
}

// ── refinement types (book 2.3.3, 3.3.9, 17.5) ──────────────────────────
// A refinement is a record [-77, builtin code, predicate decl, base node].
// Values carry the base type; the slot that declares P[Base] checks what
// it receives: a constant at compile time (S087), anything else with a
// runtime assertion (R011), unless the value already has the refinement.
// Refined parameters and returns become pre / post contracts.

expr[G_refsyms] = 0;     // [symbol, refinement] pairs
expr[G_nrefsyms] = 0;
expr[G_refcap] = 0;

declare func[builtin_refinement_code(p[ptr], n[int])] return[int] {
    if[range_is[p, n, "positive"] == 1] { return 1; };
    if[range_is[p, n, "nonnegative"] == 1] { return 2; };
    if[range_is[p, n, "even"] == 1] { return 3; };
    if[range_is[p, n, "prime"] == 1] { return 4; };
    if[range_is[p, n, "composite"] == 1] { return 5; };
    if[range_is[p, n, "empty"] == 1] { return 6; };
    if[range_is[p, n, "nonempty"] == 1] { return 7; };
    if[range_is[p, n, "ascii"] == 1] { return 8; };
    if[range_is[p, n, "utf8_valid"] == 1] { return 9; };
    if[range_is[p, n, "printable"] == 1] { return 10; };
    return 0;
}

// the refinement a type node P[Base] names, or 0
declare func[refinement_of(tn[ptr])] return[ptr] {
    if[tn == 0 || qword[tn] != N_APPLY || qword[qword[tn + NA]] != N_IDENT || qword[tn + NB] == 0 || qword[qword[tn + NB] + NNEXT] != 0] {
        return 0;
    };
    expr[cl] = qword[tn + NA];
    expr[code] = builtin_refinement_code[qword[cl + NA], qword[cl + NB]];
    mut expr[pd] = 0;
    if[code == 0] {
        expr[ps] = global_find[qword[cl + NA], qword[cl + NB]];
        if[ps == 0 || qword[ps] != SK_FUNC || qword[ps + SDECL] == 0 || (qword[qword[ps + SDECL] + NFLAGS] & F_PRED) == 0] {
            return 0;
        };
        op set[pd] = qword[ps + SDECL];
    };
    expr[r] = fe_alloc[32];
    op set[qword[r]] = 0 - 77;
    op set[qword[r + 8]] = code;
    op set[qword[r + 16]] = pd;
    op set[qword[r + 24]] = qword[tn + NB];
    return r;
}

declare func[refine_same(a[ptr], b[ptr])] return[int] {
    if[a != 0 && b != 0 && qword[a + 8] == qword[b + 8] && qword[a + 16] == qword[b + 16]] {
        return 1;
    };
    return 0;
}

declare func[refsym_add(s[ptr], r[ptr])] return[void] {
    if[G_refsyms == 0] {
        op set[G_refsyms] = fe_alloc[4096 * 16];
        op set[G_refcap] = 4096;
    };
    if[G_nrefsyms >= G_refcap] {
        op set[G_refsyms] = fe_grow[G_refsyms, G_refcap * 16];
        op set[G_refcap] = G_refcap * 2;
    };
    op set[qword[G_refsyms + G_nrefsyms * 16]] = s;
    op set[qword[G_refsyms + G_nrefsyms * 16 + 8]] = r;
    op set[G_nrefsyms] += 1;
}

declare func[refsym_find(s[ptr])] return[ptr] {
    mut expr[i] = G_nrefsyms - 1;
    limit[][i >= 0][i -= 1] {
        if[qword[G_refsyms + i * 16] == s] {
            return qword[G_refsyms + i * 16 + 8];
        };
    };
    return 0;
}

declare func[refine_name(r[ptr])] return[ptr] {
    if[qword[r + 16] != 0] {
        expr[d] = qword[r + 16];
        expr[b] = buf_new[32];
        eval buf_mem[b, qword[d + NA], qword[d + NB]];
        return buf_cstr_copy[b];
    };
    expr[c] = qword[r + 8];
    if[c == 1] { return "positive"; };
    if[c == 2] { return "nonnegative"; };
    if[c == 3] { return "even"; };
    if[c == 4] { return "prime"; };
    if[c == 5] { return "composite"; };
    if[c == 6] { return "empty"; };
    if[c == 7] { return "nonempty"; };
    if[c == 8] { return "ascii"; };
    if[c == 9] { return "utf8_valid"; };
    return "printable";
}

// __sigma_is_prime and friends: 1 prime, 2 ascii, 3 utf8, 4 printable
declare func[rt_refine_code(callee[ptr])] return[int] {
    if[node_name_is[callee, "__sigma_is_prime"] == 1] { return 1; };
    if[node_name_is[callee, "__sigma_is_ascii"] == 1] { return 2; };
    if[node_name_is[callee, "__sigma_is_utf8"] == 1] { return 3; };
    if[node_name_is[callee, "__sigma_is_printable"] == 1] { return 4; };
    if[node_name_is[callee, "__sigma_mkstr"] == 1] { return 5; };
    return 0;
}

declare func[mk_int_lit(v[int], like[ptr])] return[ptr] {
    expr[b] = buf_new[24];
    eval buf_int[b, v];
    expr[x] = mk_node[N_INT, like];
    op set[qword[x + NA]] = buf_cstr_copy[b];
    op set[qword[x + NB]] = buf_len[b];
    return x;
}

declare func[mk_bin(o[int], a[ptr], b[ptr], like[ptr])] return[ptr] {
    expr[x] = mk_node[N_BINARY, like];
    op set[qword[x + NA]] = o;
    op set[qword[x + NB]] = a;
    op set[qword[x + NC]] = b;
    return x;
}

declare func[mk_call1(p[ptr], n[int], arg[ptr], like[ptr])] return[ptr] {
    expr[x] = mk_node[N_APPLY, like];
    op set[qword[x + NA]] = mk_ident[p, n, like];
    op set[qword[x + NB]] = arg;
    return x;
}

// the condition "v satisfies r" as an unchecked expression tree; v is
// built fresh by mk_v (an identifier name)
declare func[refine_cond(r[ptr], vp[ptr], vn[int], like[ptr])] return[ptr] {
    expr[v] = mk_ident[vp, vn, like];
    if[qword[r + 16] != 0] {
        expr[d] = qword[r + 16];
        return mk_call1[qword[d + NA], qword[d + NB], v, like];
    };
    expr[c] = qword[r + 8];
    if[c == 1] { return mk_bin[T_GT, v, mk_int_lit[0, like], like]; };
    if[c == 2] { return mk_bin[T_GE, v, mk_int_lit[0, like], like]; };
    if[c == 3] { return mk_bin[T_EQEQ, mk_bin[T_PERCENT, v, mk_int_lit[2, like], like], mk_int_lit[0, like], like]; };
    if[c == 4] { return mk_call1["__sigma_is_prime", 16, v, like]; };
    if[c == 5] {
        expr[ng] = mk_node[N_UNARY, like];
        op set[qword[ng + NA]] = T_BANG;
        op set[qword[ng + NB]] = mk_call1["__sigma_is_prime", 16, mk_ident[vp, vn, like], like];
        return mk_bin[T_ANDAND, mk_bin[T_GT, v, mk_int_lit[1, like], like], ng, like];
    };
    if[c == 6 || c == 7] {
        expr[ln] = mk_node[N_MEMBER, like];
        op set[qword[ln + NA]] = v;
        op set[qword[ln + NB]] = "len";
        op set[qword[ln + NC]] = 3;
        if[c == 6] {
            return mk_bin[T_EQEQ, ln, mk_int_lit[0, like], like];
        };
        return mk_bin[T_GT, ln, mk_int_lit[0, like], like];
    };
    if[c == 8] { return mk_call1["__sigma_is_ascii", 16, v, like]; };
    if[c == 9] { return mk_call1["__sigma_is_utf8", 15, v, like]; };
    return mk_call1["__sigma_is_printable", 20, v, like];
}

// the value v flowing into a slot refined by r: proven, constant-checked
// (S087), or needs a runtime check (1)
declare func[refine_value(r[ptr], v[ptr], at[ptr])] return[int] {
    if[v != 0 && qword[v] == N_IDENT && qword[v + NE] != 0 && refine_same[refsym_find[qword[v + NE]], r] == 1] {
        return 0;
    };
    expr[k] = refine_const[r, v];
    if[k == 1] {
        return 0;
    };
    if[k == 0] {
        expr[nm] = refine_name[r];
        eval sem_err["S087", at, msg_name["Refinement violated: this value is not ", nm, cstr_len[nm], " (book 2.3.3)"]];
        return 0;
    };
    return 1;
}

// insert `assert cond` after statement s (checked when the walk reaches it)
declare func[insert_assert(s[ptr], cond[ptr])] return[void] {
    if[opt_on[OPT_DENY_UNCHECKED] == 1 && opt_on[OPT_CONTRACT_OFF] == 0] {
        eval sem_err["S084", s, "This refinement cannot be verified here, and -Z deny-unchecked forbids a runtime check"];
    } elif[opt_on[OPT_REPORT_CHECKS] == 1 && opt_on[OPT_CONTRACT_OFF] == 0] {
        eval diag_report[PH_WARNING, "W031", "Runtime contract check inserted: refinement", qword[s + NSRC], qword[s + NPOS]];
    };
    expr[a] = mk_node[N_ASSERT, s];
    op set[qword[a + NA]] = cond;
    op set[qword[a + NNEXT]] = qword[s + NNEXT];
    op set[qword[s + NNEXT]] = a;
}

// expr x: P[T] = v
declare func[refine_binding(s[ptr], r[ptr])] return[void] {
    if[qword[s + ND] == 0] {
        eval sem_err["S087", s, "A refined binding needs a value that satisfies its refinement"];
        return;
    };
    // the binding's symbol is made by check_bind; register after it
    op set[G_pending_ref] = r;
    op set[G_pending_ref_s] = s;
}

expr[G_pending_ref] = 0;
expr[G_pending_ref_s] = 0;

// called once check_bind made the symbol
declare func[refine_binding_done(s[ptr])] return[void] {
    if[G_pending_ref_s != s || G_pending_ref == 0] {
        return;
    };
    expr[r] = G_pending_ref;
    op set[G_pending_ref] = 0;
    op set[G_pending_ref_s] = 0;
    expr[ls] = qword[s + NE];
    if[ls == 0] {
        return;
    };
    if[refine_value[r, qword[s + ND], qword[s + ND]] == 1] {
        eval insert_assert[s, refine_cond[r, qword[s + NA], qword[s + NB], s]];
    };
    eval refsym_add[ls, r];
}

// set x = v / set x op= v on a refined binding
declare func[refine_assign(s[ptr], place[ptr], r[ptr], o[int])] return[void] {
    if[o == T_EQ] {
        if[refine_value[r, qword[s + NB], qword[s + NB]] == 0] {
            return;
        };
    };
    eval insert_assert[s, refine_cond[r, qword[place + NA], qword[place + NB], s]];
}

// refined parameters and returns become pre / post clauses (once)
declare func[refine_signature(fn[ptr])] return[void] {
    if[(qword[fn + NFLAGS] & F_MACRO) != 0] {
        return;
    };
    mut expr[p] = qword[fn + NC];
    limit[][p != 0][] {
        if[qword[p + NCON] == 0 && qword[p + NC] != 0] {
            expr[r] = refinement_of[qword[p + NC]];
            if[r != 0] {
                op set[qword[p + NCON]] = r;
                expr[cl] = mk_node[N_ATTR, p];
                op set[qword[cl + NA]] = "pre";
                op set[qword[cl + NB]] = 3;
                op set[qword[cl + NC]] = refine_cond[r, qword[p + NA], qword[p + NB], p];
                eval list_append[fn + NCON, cl];
            };
        };
        op set[p] = qword[p + NNEXT];
    };
    expr[rt] = qword[fn + ND];
    if[rt != 0 && (qword[rt + NFLAGS] & F_RAW) == 0] {
        expr[rr] = refinement_of[rt];
        if[rr != 0] {
            op set[qword[rt + NFLAGS]] = qword[rt + NFLAGS] | F_RAW;
            expr[pc] = mk_node[N_ATTR, rt];
            op set[qword[pc + NA]] = "post";
            op set[qword[pc + NB]] = 4;
            op set[qword[pc + NC]] = refine_cond[rr, "result", 6, rt];
            eval list_append[fn + NCON, pc];
        };
    };
}

// ── user constraints and interfaces (book 16.2.2, 17.13) ────────────────
// A constraint is a named set of operations. A store satisfies it by
// declaring ops of the same names and arities; a primitive through its
// operators (add is +, lt is <, ... per Chapter 6). Inside an instance a
// constraint op is called by name, add[a, b], and resolves to the store's
// op or the operator. An interface is a constraint whose ops carry
// contracts: store[Iface] Impl must provide every op, and inherits them.

expr[G_constraints] = 0;
expr[G_con_call] = 0;   // checking add[a, b] rewritten to a.add[b]

declare func[constraint_named(p[ptr], n[int])] return[ptr] {
    mut expr[l] = G_constraints;
    limit[][l != 0][] {
        expr[c] = qword[l + TA];
        if[mem_eq[qword[c + NA], qword[c + NB], p, n] == 1] {
            return c;
        };
        op set[l] = qword[l + TB];
    };
    return 0;
}

// the operator an op name stands for on primitives, or 0
declare func[op_operator(p[ptr], n[int])] return[int] {
    if[range_is[p, n, "add"] == 1] { return T_PLUS; };
    if[range_is[p, n, "sub"] == 1] { return T_MINUS; };
    if[range_is[p, n, "mul"] == 1] { return T_STAR; };
    if[range_is[p, n, "div"] == 1] { return T_SLASH; };
    if[range_is[p, n, "rem"] == 1 || range_is[p, n, "mod"] == 1] { return T_PERCENT; };
    if[range_is[p, n, "eq"] == 1] { return T_EQEQ; };
    if[range_is[p, n, "ne"] == 1] { return T_NE; };
    if[range_is[p, n, "lt"] == 1] { return T_LT; };
    if[range_is[p, n, "le"] == 1] { return T_LE; };
    if[range_is[p, n, "gt"] == 1] { return T_GT; };
    if[range_is[p, n, "ge"] == 1] { return T_GE; };
    if[range_is[p, n, "neg"] == 1] { return T_MINUS; };
    return 0;
}

declare func[constraint_has_operator(c[ptr])] return[int] {
    mut expr[m] = qword[c + NC];
    limit[][m != 0][] {
        if[qword[m] == N_OPDECL && op_operator[qword[m + NA], qword[m + NB]] != 0] {
            return 1;
        };
        op set[m] = qword[m + NNEXT];
    };
    return 0;
}

// does primitive type t provide the operator behind op name p?
declare func[prim_has_op(p[ptr], n[int], t[ptr])] return[int] {
    expr[o] = op_operator[p, n];
    if[o == 0] {
        return 0;
    };
    expr[k] = qword[t];
    if[o == T_EQEQ || o == T_NE] {
        if[ty_is_numeric[t] == 1 || k == TY_BOOL || k == TY_CHAR || k == TY_STR] {
            return 1;
        };
        return 0;
    };
    if[o == T_LT || o == T_LE || o == T_GT || o == T_GE] {
        if[(ty_is_numeric[t] == 1 && ty_is_complex[t] == 0) || k == TY_CHAR] {
            return 1;
        };
        return 0;
    };
    return ty_is_numeric[t];
}

// the op of store declaration sd named p / n with `arity` parameters
declare func[store_op_named(sd[ptr], p[ptr], n[int], arity[int])] return[ptr] {
    mut expr[m] = qword[sd + NC];
    limit[][m != 0][] {
        if[(qword[m] == N_OPDECL || qword[m] == N_FUNC) && mem_eq[qword[m + NA], qword[m + NB], p, n] == 1 && count_args[qword[m + NC]] == arity] {
            return m;
        };
        op set[m] = qword[m + NNEXT];
    };
    return 0;
}

declare func[constraint_miss(c[ptr], ty[ptr], m[ptr], at[ptr])] return[void] {
    expr[b] = buf_new[96];
    eval buf_cstr[b, "Type parameter bound violated: "];
    eval buf_cstr[b, ty_name[ty]];
    eval buf_cstr[b, " does not satisfy "];
    eval buf_mem[b, qword[c + NA], qword[c + NB]];
    eval buf_cstr[b, " (no op "];
    eval buf_mem[b, qword[m + NA], qword[m + NB]];
    eval buf_cstr[b, ", book 16.2.2)"];
    eval sem_err["S050", at, buf_cstr_copy[b]];
}

// S050 unless ty provides every op of constraint c
declare func[check_constraint(c[ptr], ty[ptr], at[ptr])] return[void] {
    mut expr[m] = qword[c + NC];
    limit[][m != 0][] {
        if[qword[m] == N_OPDECL] {
            mut expr[ok] = 0;
            if[qword[ty] == TY_STORE] {
                if[store_op_named[qword[ty + TC], qword[m + NA], qword[m + NB], count_args[qword[m + NC]]] != 0] {
                    op set[ok] = 1;
                };
            } else {
                op set[ok] = prim_has_op[qword[m + NA], qword[m + NB], ty];
            };
            if[ok == 0] {
                eval constraint_miss[c, ty, m, at];
                return;
            };
        };
        op set[m] = qword[m + NNEXT];
    };
}

// does one bound node name a constraint with op `callee` of this arity?
declare func[bound_has_op(b[ptr], callee[ptr], arity[int])] return[int] {
    if[b == 0 || qword[b] != N_IDENT] {
        return 0;
    };
    expr[c] = constraint_named[qword[b + NA], qword[b + NB]];
    if[c == 0] {
        return 0;
    };
    mut expr[m] = qword[c + NC];
    limit[][m != 0][] {
        if[qword[m] == N_OPDECL && mem_eq[qword[m + NA], qword[m + NB], qword[callee + NA], qword[callee + NB]] == 1 && count_args[qword[m + NC]] == arity] {
            return 1;
        };
        op set[m] = qword[m + NNEXT];
    };
    return 0;
}

// the generic parameter whose bounds provide op `callee`, or 0
declare func[bound_op_named(callee[ptr], arity[int])] return[ptr] {
    mut expr[g] = G_gbinds;
    limit[][g != 0][] {
        if[bound_has_op[qword[g + NC], callee, arity] == 1] {
            return g;
        };
        mut expr[xb] = qword[g + NCON];
        limit[][xb != 0][] {
            if[bound_has_op[xb, callee, arity] == 1] {
                return g;
            };
            op set[xb] = qword[xb + NNEXT];
        };
        op set[g] = qword[g + NNEXT];
    };
    return 0;
}

// name[a, rest...] -> a.name[rest...] on a store, or the operator
declare func[check_constraint_call(n[ptr], want[ptr])] return[ptr] {
    expr[callee] = qword[n + NA];
    expr[a0] = qword[n + NB];
    expr[at0] = check_expr[a0, 0];
    if[qword[at0] == TY_STORE] {
        expr[mb] = mk_node[N_MEMBER, callee];
        op set[qword[mb + NA]] = a0;
        op set[qword[mb + NB]] = qword[callee + NA];
        op set[qword[mb + NC]] = qword[callee + NB];
        op set[qword[n + NA]] = mb;
        op set[qword[n + NB]] = qword[a0 + NNEXT];
        op set[qword[a0 + NNEXT]] = 0;
        // the op the bound promised: not a field access needing aggregate
        op set[G_con_call] = 1;
        expr[rt] = check_apply[n, want];
        op set[G_con_call] = 0;
        return rt;
    };
    expr[o] = op_operator[qword[callee + NA], qword[callee + NB]];
    expr[a1] = qword[a0 + NNEXT];
    if[o == 0 || prim_has_op[qword[callee + NA], qword[callee + NB], ty_default[at0]] == 0] {
        eval sem_err["S050", n, msg_types["Type parameter bound violated: ", at0, " has no such operation (book 16.2.2)", ty_void[], ""]];
        return set_ty[n, ty_error[]];
    };
    op set[qword[a0 + NNEXT]] = 0;
    if[a1 == 0] {
        op set[qword[n]] = N_UNARY;
        op set[qword[n + NA]] = o;
        op set[qword[n + NB]] = a0;
    } else {
        op set[qword[n]] = N_BINARY;
        op set[qword[n + NA]] = o;
        op set[qword[n + NB]] = a0;
        op set[qword[n + NC]] = a1;
    };
    op set[qword[n + NE]] = 0;
    op set[qword[n + NF]] = 0;
    return check_expr[n, want];
}

// store[Iface] Impl: every interface op is provided; the impl's ops take
// the interface's contracts (book 17.13)
declare func[implement_interface(sd[ptr], c[ptr])] return[void] {
    mut expr[m] = qword[c + NC];
    limit[][m != 0][] {
        if[qword[m] == N_OPDECL] {
            expr[im] = store_op_named[sd, qword[m + NA], qword[m + NB], count_args[qword[m + NC]]];
            if[im == 0] {
                eval constraint_miss[c, qword[sd + NTY], m, sd];
            } else {
                mut expr[cl] = qword[m + NCON];
                limit[][cl != 0][] {
                    expr[cp] = fe_alloc[NODE_SIZE];
                    eval fe_copy[cp, cl, NODE_SIZE];
                    op set[qword[cp + NNEXT]] = 0;
                    eval list_append[im + NCON, cp];
                    op set[cl] = qword[cl + NNEXT];
                };
            };
        };
        op set[m] = qword[m + NNEXT];
    };
}

// ── zork handler (book 23.9) ────────────────────────────────────────────

expr[G_zork] = 0;

// one handler per program, with op handle[self, e: Error]
declare func[check_zork_handler(st[ptr])] return[void] {
    if[G_zork != 0] {
        eval sem_err["S006", st, "A program has at most one zork handler (book 23.9)"];
        return;
    };
    op set[G_zork] = st;
    mut expr[m] = qword[st + NC];
    limit[][m != 0][] {
        if[qword[m] == N_OPDECL && range_is[qword[m + NA], qword[m + NB], "handle"] == 1 && count_args[qword[m + NC]] == 2] {
            return;
        };
        op set[m] = qword[m + NNEXT];
    };
    eval sem_err["S006", st, "A zork handler declares op handle[self: Handler, e: Error] (book 23.9)"];
}

// for gen: the glue function the runtime's panic path calls, or 0
declare func[sema_zork_entry()] return[ptr] {
    if[G_zork == 0] {
        return 0;
    };
    expr[s] = global_find["__sigma_zork_entry", 18];
    if[s == 0 || qword[s] != SK_FUNC] {
        return 0;
    };
    return qword[s + SDECL];
}

// ── proven indices (book 6.10, 17.11, 27.5.1) ───────────────────────────
// While a loop or a function body is checked, facts "index symbol i is in
// [0, len(b))" (or "in [0, bound)") hold; an index a[i] they cover needs
// no runtime check. Facts come from over loops bounded by a length or a
// constant, and from preconditions i < a.len on parameters.

expr[G_safe] = 0;    // [index symbol, base symbol or 0, bound]
expr[G_nsafe] = 0;

declare func[safe_push(isym[ptr], bsym[ptr], bound[int])] return[void] {
    if[G_safe == 0] {
        op set[G_safe] = fe_alloc[256 * 24];
    };
    if[G_nsafe < 256 && isym != 0] {
        op set[qword[G_safe + G_nsafe * 24]] = isym;
        op set[qword[G_safe + G_nsafe * 24 + 8]] = bsym;
        op set[qword[G_safe + G_nsafe * 24 + 16]] = bound;
        op set[G_nsafe] += 1;
    };
}

// the immutable binding whose length n reads (b.len, b.length, len[b]),
// or 0
declare func[length_of_sym(n[ptr])] return[ptr] {
    if[n == 0] {
        return 0;
    };
    mut expr[b] = 0;
    if[qword[n] == N_MEMBER && (range_is[qword[n + NB], qword[n + NC], "len"] == 1 || range_is[qword[n + NB], qword[n + NC], "length"] == 1)] {
        op set[b] = qword[n + NA];
    } elif[qword[n] == N_APPLY && qword[qword[n + NA]] == N_IDENT && node_name_is[qword[n + NA], "len"] == 1 && qword[n + NB] != 0 && qword[qword[n + NB] + NNEXT] == 0] {
        op set[b] = qword[n + NB];
    };
    if[b == 0 || qword[b] != N_IDENT || qword[b + NE] == 0] {
        return 0;
    };
    expr[bs] = qword[b + NE];
    if[(qword[bs] != SK_LOCAL && qword[bs] != SK_PARAM) || (qword[bs + SFLAGS] & SF_MUT) != 0] {
        return 0;
    };
    return bs;
}

// over[i = c until b.len] / over[i = c to b.len - 1] / constant bounds
declare func[over_range_fact(s[ptr], vs[ptr])] return[void] {
    if[(qword[s + NFLAGS] & F_REVERSE) != 0 || qword[s + NE] != 0] {
        return;
    };
    if[eval_const[qword[s + NC]] == 0 || G_cv < 0] {
        return;
    };
    expr[hi] = qword[s + ND];
    if[(qword[s + NFLAGS] & F_UNTIL) != 0] {
        expr[bs] = length_of_sym[hi];
        if[bs != 0] {
            eval safe_push[vs, bs, 0];
        } elif[eval_const[hi] == 1] {
            eval safe_push[vs, 0, G_cv];
        };
        return;
    };
    if[qword[hi] == N_BINARY && qword[hi + NA] == T_MINUS && eval_const[qword[hi + NC]] == 1 && G_cv == 1] {
        expr[bs2] = length_of_sym[qword[hi + NB]];
        if[bs2 != 0] {
            eval safe_push[vs, bs2, 0];
            return;
        };
    };
    if[eval_const[hi] == 1] {
        eval safe_push[vs, 0, G_cv + 1];
    };
}

// is parameter symbol ps known non-negative (unsigned, or pre[i >= 0])?
declare func[nonneg_param(fn[ptr], ps[ptr])] return[int] {
    expr[t] = qword[ps + STYPE];
    if[t != 0 && qword[t] == TY_INT && qword[t + TB] == 0] {
        return 1;
    };
    mut expr[c] = qword[fn + NCON];
    limit[][c != 0][] {
        if[range_is[qword[c + NA], qword[c + NB], "pre"] == 1 && nonneg_in[qword[c + NC], ps] == 1] {
            return 1;
        };
        op set[c] = qword[c + NNEXT];
    };
    return 0;
}

declare func[nonneg_in(e[ptr], ps[ptr])] return[int] {
    if[e == 0 || qword[e] != N_BINARY] {
        return 0;
    };
    if[qword[e + NA] == T_ANDAND] {
        if[nonneg_in[qword[e + NB], ps] == 1 || nonneg_in[qword[e + NC], ps] == 1] {
            return 1;
        };
        return 0;
    };
    expr[l] = qword[e + NB];
    expr[r] = qword[e + NC];
    if[qword[e + NA] == T_GE && qword[l] == N_IDENT && qword[l + NE] == ps && eval_const[r] == 1 && G_cv >= 0] {
        return 1;
    };
    return 0;
}

// i < a.len (and conjunctions) in a precondition
declare func[pre_fact(fn[ptr], e[ptr])] return[void] {
    if[e == 0 || qword[e] != N_BINARY] {
        return;
    };
    if[qword[e + NA] == T_ANDAND] {
        eval pre_fact[fn, qword[e + NB]];
        eval pre_fact[fn, qword[e + NC]];
        return;
    };
    expr[l] = qword[e + NB];
    expr[r] = qword[e + NC];
    if[qword[e + NA] == T_LT && qword[l] == N_IDENT && qword[l + NE] != 0 && qword[qword[l + NE]] == SK_PARAM] {
        expr[bs] = length_of_sym[r];
        if[bs != 0 && nonneg_param[fn, qword[l + NE]] == 1] {
            eval safe_push[qword[l + NE], bs, 0];
        };
    };
}

declare func[pre_range_facts(fn[ptr])] return[void] {
    mut expr[c] = qword[fn + NCON];
    limit[][c != 0][] {
        if[range_is[qword[c + NA], qword[c + NB], "pre"] == 1] {
            eval pre_fact[fn, qword[c + NC]];
        };
        op set[c] = qword[c + NNEXT];
    };
}

// a[i] where a fact covers i for a
declare func[index_proven(bnode[ptr], idx[ptr], bt[ptr])] return[int] {
    if[idx == 0 || qword[idx] != N_IDENT || qword[idx + NE] == 0 || bnode == 0 || qword[bnode] != N_IDENT || qword[bnode + NE] == 0] {
        return 0;
    };
    expr[is] = qword[idx + NE];
    expr[bs] = qword[bnode + NE];
    mut expr[i] = 0;
    limit[][i < G_nsafe][i += 1] {
        expr[f] = G_safe + i * 24;
        if[qword[f] == is] {
            if[qword[f + 8] == bs] {
                return 1;
            };
            if[qword[f + 8] == 0 && qword[bt] == TY_ARRAY && qword[f + 16] <= qword[bt + TB]] {
                return 1;
            };
        };
    };
    return 0;
}

// ── the unsafe boundary (book 5.15) ─────────────────────────────────────

// inside an unsafe function (or closure), or under -C unsafe-pointers
declare func[in_unsafe()] return[int] {
    if[opt_on[OPT_UNSAFE_PTRS] == 1] {
        return 1;
    };
    if[G_unsafe_depth > 0] {
        return 1;
    };
    if[G_fn != 0 && (qword[G_fn + NFLAGS] & F_UNSAFE) != 0] {
        return 1;
    };
    return 0;
}

// does a value of type t carry an address (book 5.8)?
declare func[ty_bearing(t[ptr])] return[int] {
    if[t == 0] {
        return 0;
    };
    expr[k] = qword[t];
    if[k == TY_PTR || k == TY_RAWPTR || k == TY_SLICE || k == TY_STR || k == TY_CSTR || k == TY_CLOSURE || k == TY_FUNC || k == TY_ANY] {
        return 1;
    };
    if[k == TY_ARRAY] {
        return ty_bearing[qword[t + TA]];
    };
    if[k == TY_STORE] {
        mut expr[m] = qword[qword[t + TC] + NC];
        limit[][m != 0][] {
            if[qword[m] == N_FIELD && ty_bearing[qword[m + NTY]] == 1] {
                return 1;
            };
            op set[m] = qword[m + NNEXT];
        };
        return 0;
    };
    if[k == TY_UNION || k == TY_TUPLE] {
        return 1;
    };
    return 0;
}

declare func[bitcastable(t[ptr])] return[int] {
    expr[k] = qword[t];
    if[k == TY_INT || k == TY_F32 || k == TY_F64 || k == TY_PTR || k == TY_RAWPTR || k == TY_CSTR || k == TY_BOOL || k == TY_CHAR || k == TY_FUNC] {
        return 1;
    };
    return 0;
}

// bitcast[v, T] (book 7.9): same size, no check, unsafe only
declare func[check_bitcast(n[ptr], args[ptr])] return[ptr] {
    expr[vt] = ty_default[check_value[args, 0]];
    expr[dt] = resolve_type[qword[args + NNEXT]];
    if[in_unsafe[] == 0] {
        eval sem_err["S006", n, "bitcast is allowed only inside unsafe (book 5.15, 7.9)"];
    };
    if[qword[vt] == TY_ERROR || qword[dt] == TY_ERROR] {
        return set_ty[n, ty_error[]];
    };
    if[bitcastable[vt] == 0 || bitcastable[dt] == 0 || ty_size[vt] != ty_size[dt]] {
        eval sem_err["S006", n, msg_types["bitcast needs scalar types of the same size: ", vt, " and ", dt, ""]];
        return set_ty[n, ty_error[]];
    };
    op set[qword[n + NF]] = AK_BITCAST;
    op set[qword[n + NE]] = dt;
    return set_ty[n, dt];
}

// volatile_load[p] / volatile_store[p, v]: one hardware-register access of an
// 8/16/32/64-bit integer or pointer through p; sigil keeps every one of them
// (never merged, forwarded, reordered or dropped). Unsafe only.
declare func[check_volatile(n[ptr], args[ptr], st[int])] return[ptr] {
    expr[pt] = check_value[args, 0];
    if[in_unsafe[] == 0] {
        eval sem_err["S006", n, "volatile_load / volatile_store are allowed only inside unsafe (book 5.15)"];
    };
    if[qword[pt] != TY_PTR] {
        if[qword[pt] != TY_ERROR] {
            eval sem_err["S006", n, msg_types["volatile access needs a ptr[T], not ", pt, "", ty_void[], ""]];
        };
        return set_ty[n, ty_error[]];
    };
    expr[et] = qword[pt + TA];
    mut expr[ok] = 0;
    if[qword[et] == TY_PTR || qword[et] == TY_RAWPTR] {
        op set[ok] = 1;
    } elif[qword[et] == TY_INT && (qword[et + TA] == 8 || qword[et + TA] == 16 || qword[et + TA] == 32 || qword[et + TA] == 64)] {
        op set[ok] = 1;
    };
    if[ok == 0] {
        if[qword[et] != TY_ERROR] {
            eval sem_err["S007", n, msg_types["volatile access needs an 8/16/32/64-bit integer or a pointer, not ", et, "", ty_void[], ""]];
        };
        return set_ty[n, ty_error[]];
    };
    if[st == 1] {
        expr[vt] = check_value[qword[args + NNEXT], et];
        if[assignable[vt, et] == 0] {
            eval sem_err["S007", n, msg_types["volatile_store stores a ", vt, " into a ", et, ""]];
        };
        op set[qword[n + NF]] = AK_VSTORE;
        return set_ty[n, ty_void[]];
    };
    op set[qword[n + NF]] = AK_VLOAD;
    return set_ty[n, et];
}

// view[p, n] (book 3.3.5): a slice rebuilt from raw parts, unsafe only
declare func[check_view(n[ptr], args[ptr])] return[ptr] {
    expr[pt] = check_value[args, 0];
    eval check_value[qword[args + NNEXT], ty_named[TN_I64]];
    if[in_unsafe[] == 0] {
        eval sem_err["S006", n, "view[p, n] is allowed only inside unsafe (book 5.15)"];
    };
    if[qword[pt] != TY_PTR] {
        if[qword[pt] != TY_ERROR] {
            eval sem_err["S006", n, msg_types["view[p, n] needs a ptr[T], not ", pt, "", ty_void[], ""]];
        };
        return set_ty[n, ty_error[]];
    };
    op set[qword[n + NF]] = AK_VIEW;
    return set_ty[n, ty_slice[qword[pt + TA]]];
}

// ── regions (book 5.12) ─────────────────────────────────────────────────

// store[region] Name { ... }
declare func[is_region_store(st[ptr])] return[int] {
    if[st != 0 && qword[st] == N_STORE && qword[st + ND] != 0 && qword[qword[st + ND]] == N_IDENT && node_name_is[qword[st + ND], "region"] == 1] {
        return 1;
    };
    return 0;
}

// S022: every op of a region takes self as noescape (allocation) or as
// inout / own (release), so nothing releases memory behind a live pointer
declare func[check_region_ops(st[ptr])] return[void] {
    mut expr[m] = qword[st + NC];
    limit[][m != 0][] {
        if[qword[m] == N_OPDECL] {
            expr[self_p] = qword[m + NC];
            mut expr[ok] = 0;
            if[self_p != 0] {
                expr[md] = qword[self_p + ND];
                expr[tn] = qword[self_p + NC];
                if[md == KW_NOESCAPE || md == KW_INOUT] {
                    op set[ok] = 1;
                };
                if[tn != 0 && qword[tn] == N_UNARY && (qword[tn + NA] == KW_OWN || qword[tn + NA] == KW_INOUT || qword[tn + NA] == KW_NOESCAPE)] {
                    op set[ok] = 1;
                };
            };
            if[ok == 0] {
                eval sem_err["S022", m, msg_name["Region op '", qword[m + NA], qword[m + NB], "' must take self as noescape ptr (allocation), inout or own (release) (book 5.12)"]];
            };
        };
        op set[m] = qword[m + NNEXT];
    };
}

// is t a region store, or a pointer to one?
declare func[ty_is_region(t[ptr])] return[int] {
    mut expr[x] = t;
    if[x != 0 && qword[x] == TY_PTR] {
        op set[x] = qword[x + TA];
    };
    if[x != 0 && qword[x] == TY_STORE && is_region_store[qword[x + TC]] == 1] {
        return 1;
    };
    return 0;
}

// ── threads (book 5.13) ─────────────────────────────────────────────────

expr[G_unsafe_depth] = 0;   // nesting depth of unsafe { } blocks being checked
expr[G_isolated] = 0;   // checking the body of an isolated closure

// an argument for an `isolated closure` parameter: a closure literal,
// checked as isolated code (S021 for anything else)
declare func[mark_isolated_args(n[ptr], args[ptr], skip[int])] return[void] {
    expr[callee] = qword[n + NA];
    if[callee == 0 || (qword[callee] != N_IDENT && qword[callee] != N_MEMBER) || qword[callee + NE] == 0] {
        return;
    };
    expr[cs] = qword[callee + NE];
    if[(qword[cs] != SK_FUNC && qword[cs] != SK_OP) || qword[cs + SDECL] == 0] {
        return;
    };
    mut expr[dp] = qword[qword[cs + SDECL] + NC];
    if[skip == 1 && dp != 0] {
        op set[dp] = qword[dp + NNEXT];
    };
    mut expr[a] = args;
    limit[][a != 0 && dp != 0][] {
        expr[tn] = qword[dp + NC];
        if[tn != 0 && qword[tn] == N_UNARY && qword[tn + NA] == KW_ISOLATED && (qword[qword[tn + NB]] != N_TYPEFUNC || (qword[qword[tn + NB] + NFLAGS] & F_RAW) != 0)] {
            if[qword[a] == N_CLOSURE] {
                op set[qword[a + NFLAGS]] = qword[a + NFLAGS] | F_ISOLATED;
            } else {
                eval sem_err["S021", a, "An isolated closure parameter takes a closure literal, checked as isolated code (book 5.13)"];
            };
        };
        op set[a] = qword[a + NNEXT];
        op set[dp] = qword[dp + NNEXT];
    };
}

// S021: a spawned closure captures by value only pointer-free values (or
// constants and immutable globals), by move only owned values; never borrow
declare func[check_sendable(c[ptr], mode[int], ct[ptr], os[ptr])] return[void] {
    if[mode == 1] {
        eval sem_err["S021", c, "A spawned closure cannot borrow[...]: data crosses threads only by transfer (book 5.13)"];
        return;
    };
    if[mode == 0 && ty_bearing[ct] == 1] {
        if[os != 0 && (qword[os] == SK_CONST || (qword[os] == SK_GLOBAL && (qword[os + SFLAGS] & SF_MUT) == 0))] {
            return;
        };
        eval sem_err["S021", c, msg_types["value[...] of a ", ct, " shares a pointer with another thread: move[...] an owned value instead (book 5.13)", ty_void[], ""]];
    };
}

// ── comptime types and syntax transforms (book 22.5.1, 22.7) ────────────

// int[...] / i[N] / u[N] / ptr[T] / array[...] / union[...]: a type value
declare func[is_type_value(n[ptr])] return[int] {
    if[n == 0] {
        return 0;
    };
    if[qword[n] == N_APPLY && qword[qword[n + NA]] == N_IDENT] {
        expr[c] = qword[n + NA];
        if[node_name_is[c, "int"] == 1 || node_name_is[c, "i"] == 1 || node_name_is[c, "u"] == 1 || node_name_is[c, "union"] == 1 || node_name_is[c, "Option"] == 1 || node_name_is[c, "Result"] == 1] {
            return 1;
        };
    };
    return is_type_expr[n];
}

// make_store[...] / make_enum[...]
declare func[make_type_callee(n[ptr])] return[int] {
    expr[c] = qword[n + NA];
    if[c != 0 && qword[c] == N_IDENT && (node_name_is[c, "make_store"] == 1 || node_name_is[c, "make_enum"] == 1)] {
        return 1;
    };
    return 0;
}

// an integer that is constant now, or computable by compile-time
// execution (a const whose initializer calls a function) -> G_cv
declare func[const_or_cte(v[ptr])] return[int] {
    if[eval_const[v] == 1] {
        return 1;
    };
    eval check_value[v, ty_named[TN_I64]];
    if[diag_error_count[] == 0 && cte_eval_now[v] == 1] {
        expr[cv] = cte_value[];
        op set[G_cv] = cv;
        return 1;
    };
    return 0;
}

// the flag an attribute name stands for, or 0
declare func[attribute_flag(p[ptr], n[int])] return[int] {
    if[range_is[p, n, "pure"] == 1] { return F_PURE; };
    if[range_is[p, n, "readonly"] == 1] { return F_READONLY; };
    if[range_is[p, n, "isolated"] == 1] { return F_ISOLATED; };
    if[range_is[p, n, "unchecked"] == 1] { return F_UNCHECKED; };
    if[range_is[p, n, "unsafe_ffi"] == 1] { return F_UNSAFE_FFI; };
    if[range_is[p, n, "export"] == 1] { return F_EXPORT; };
    return 0;
}

// a generator of the form
//     expr fn = @syntax[target];  fn.add_attribute[#[a]]; ...  return fn;
// applied to the declaration its argument names; 1 if g is one
declare func[syntax_transform(g[ptr], vargs[ptr])] return[int] {
    if[qword[g + NE] == 0] {
        return 0;
    };
    mut expr[bn] = 0;
    mut expr[bl] = 0;
    mut expr[target] = 0;
    mut expr[st] = qword[qword[g + NE] + NA];
    limit[][st != 0][] {
        expr[iv] = qword[st + ND];
        if[qword[st] == N_BIND && iv != 0 && qword[iv] == N_APPLY && qword[qword[iv + NA]] == N_ATNAME && range_is[qword[qword[iv + NA] + NA], qword[qword[iv + NA] + NB], "@syntax"] == 1 && qword[iv + NB] != 0] {
            // which parameter does @syntax name? its argument names the item
            expr[pn] = qword[iv + NB];
            mut expr[pi] = 0;
            mut expr[p] = qword[g + NC];
            limit[][p != 0][] {
                if[qword[pn] == N_IDENT && mem_eq[qword[p + NA], qword[p + NB], qword[pn + NA], qword[pn + NB]] == 1] {
                    break;
                };
                op set[pi] += 1;
                op set[p] = qword[p + NNEXT];
            };
            mut expr[a] = vargs;
            limit[][a != 0 && pi > 0][pi -= 1] {
                op set[a] = qword[a + NNEXT];
            };
            if[a != 0 && qword[a] == N_IDENT] {
                op set[target] = module_decl[qword[a + NA], qword[a + NB]];
            };
            op set[bn] = qword[st + NA];
            op set[bl] = qword[st + NB];
        };
        op set[st] = qword[st + NNEXT];
    };
    if[bn == 0] {
        return 0;
    };
    if[target == 0] {
        eval sem_err["S062", g, "@syntax[...] in this generator names no declaration of the module"];
        return 1;
    };
    op set[st] = qword[qword[g + NE] + NA];
    limit[][st != 0][] {
        mut expr[x] = st;
        if[qword[st] == N_EXPRSTMT || qword[st] == N_EVAL] {
            op set[x] = qword[st + NA];
        };
        if[x != 0 && qword[x] == N_APPLY && qword[qword[x + NA]] == N_MEMBER] {
            expr[mb] = qword[x + NA];
            expr[obj] = qword[mb + NA];
            if[qword[obj] == N_IDENT && mem_eq[qword[obj + NA], qword[obj + NB], bn, bl] == 1 && range_is[qword[mb + NB], qword[mb + NC], "add_attribute"] == 1] {
                expr[at] = qword[x + NB];
                if[at == 0 || qword[at] != N_ATTR || attribute_flag[qword[at + NA], qword[at + NB]] == 0] {
                    eval sem_err["S006", x, "add_attribute takes an attribute such as #[pure], #[readonly], #[isolated], #[unchecked] (book 22.7)"];
                } else {
                    op set[qword[target + NFLAGS]] = qword[target + NFLAGS] | attribute_flag[qword[at + NA], qword[at + NB]];
                };
            };
        };
        op set[st] = qword[st + NNEXT];
    };
    return 1;
}
