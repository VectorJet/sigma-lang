/*
 * features/declarations/resolve — the declaration passes of semantic analysis.
 *
 * Pass 1 (sem_collect) registers every module-level name; pass 2 (sem_resolve)
 * resolves the types and signatures of what was registered. Constants are
 * resolved on demand (resolve_const) and module members found through the
 * export table (module_member).
 */

use[
    F_EFFECT,
    F_IFACE,
    F_MUT,
    F_PROFILE_DECL,
    SF_GENERIC,
    SF_MUT,
    SK_CONST,
    SK_FUNC,
    SK_GLOBAL,
    SK_IFACE,
    SK_NS,
    SK_OP,
    SK_STORE,
    SK_TYPE,
    TN_SYM,
    TN_TYPE,
    TY_BOOL,
    TY_CHAR,
    TY_F32,
    TY_F64,
    TY_IFACE,
    TY_STORE,
    TY_STR,
    TY_SYM,
    TY_TUPLE,
    from defs
];
use[
    N_BIND,
    N_CONST,
    N_CONSTRAINT,
    N_ERRSET,
    N_FUNC,
    N_IDENT,
    N_INT,
    N_MEMBER,
    N_OPDECL,
    N_STORE,
    N_TYPEDEF,
    from syntax
];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_mem,
    buf_new,
    byte_at,
    cstr_at,
    fe_cstr_of,
    fe_perm_begin,
    fe_perm_end,
    range_is,
    from rt
];
use[
    node_a,
    node_b,
    node_c,
    node_d,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_pos,
    node_set_symbol,
    node_set_ty,
    node_symbol,
    from node
];
use[as_sym, as_ty, sym_h, sym_none, sym_some, symbol, ty_h from records];
use[zork_edit, zork_reason, zork_suggestion, zork_symbol from sigma::zork::context];
use[zork_error_count from sigma::zork::zork];
use[use_same_cycle from sigma::compiler::features::use::resolve];
use[
    assignable,
    ty_cons,
    ty_error,
    ty_i64,
    ty_iface,
    ty_int,
    ty_is_int,
    ty_named,
    ty_store,
    from sigma::compiler::infrastructure::types::database
];
use[
    cur_module,
    global_add,
    member_hidden,
    module_export,
    module_private_has,
    module_suggest,
    scope_mark,
    set_cur_module,
    suggest_skip,
    sym_new,
    from sigma::compiler::infrastructure::types::scope
];
use[sema_module_prefixed, sema_module_sym from sigma::compiler::infrastructure::sema::modules];
use[msg_name, msg_types, sem_err, sem_types from sigma::compiler::infrastructure::sema::report];
use[check_region_ops, is_region_store from sigma::compiler::features::ownership::check];
use[eval_const, gget_G_cv from sigma::compiler::features::comptime::check];
use[
    constraint_named,
    gget_G_constraints,
    gset_G_constraints,
    iface_impl_add,
    implement_interface,
    from sigma::compiler::features::generics::check
];
use[alias_type, resolve_type from sigma::compiler::features::types::check];
use[check_value, gget_G_fn_mark, gset_G_fn_mark, lit_int_value from sigma::compiler::core::hooks];
use[func_signature, gget_G_fn, gget_G_main, gset_G_fn, gset_G_main from sigma::compiler::core::hooks];
use[enum_type_new, is_enum_store from sigma::compiler::features::enums::model];
use[sym_build, sym_simplify from sigma::compiler::features::comptime::symbolic];
use[cte_const_now, cte_defer, cte_needs from sigma::compiler::core::hooks];
use[int_text, smap_get, smap_new, smap_put from util];
use[bind_init, bind_name, bind_name_len, bind_type from sigma::compiler::features::bindings::ast];
use[
    const_init,
    const_name,
    const_name_len,
    const_type,
    errset_name,
    errset_name_len,
    store_constraint,
    store_members,
    store_name,
    store_name_len,
    typedef_name,
    typedef_name_len,
    from sigma::compiler::features::declarations::ast
];
use[ast_int_text, int_text_len from sigma::compiler::features::expressions::ast];
use[func_generics, func_name, func_name_len from sigma::compiler::features::functions::ast];
use[effect_declared from sigma::compiler::features::effects::check];

// a public member of another module (book 18.5): an entry of its export
// table, which may be a re-exported namespace (lib::console::print)
export func module_member[ns: i64, name: i64, nlen: i64, at: i64] return[i64] {
    expr m = module_export[as_sym[ns].aux, cstr_at[name], nlen];
    if[!sym_some[m] && module_private_has[as_sym[ns].aux, name, nlen] == 1] {
        // a private declaration its interface names but leaves out
        sem_err["C040", at, msg_name["Module member '", name, nlen, "' is not public"]];
        return 0;
    };
    if[!sym_some[m]] {
        expr sg = module_suggest[as_sym[ns].aux, name, nlen];
        if[sg != 0] {
            expr sname = as_sym[sg].name;
            expr slen  = as_sym[sg].len;
            zork_symbol[cstr_at[name], nlen];
            zork_suggestion[sname, slen];
            zork_reason["no-member"];
            expr qp = node_pos[at];
            expr sb = buf_new[slen +% 1];
            buf_mem[sb, sname, slen];
            zork_edit[qp, qp +% nlen, cstr_at[buf_cstr_copy[sb]], 0];
            sem_err[
                "C029",
                at,
                msg_name[
                    "Module has no member '",
                    name,
                    nlen,
                    msg_name["'; did you mean '", sname, slen, "'?"],
                ],
            ];
            return 0;
        };
        sem_err["C029", at, msg_name["Module has no member '", name, nlen, "'"]];
        return 0;
    };
    if[m.kind == SK_NS] {
        return sym_h[m];
    };
    if[member_hidden[node_flags[m.decl], m.module] == 1] {
        sem_err["C040", at, msg_name["Module member '", name, nlen, "' is not public"]];
    };
    return sym_h[m];
}

// pass 1
export func sem_collect[n: i64] {
    expr k             = node_kind[n];
    mut s: ptr[symbol] = sym_none[];
    if[k == N_FUNC] {
        set s = sym_new[SK_FUNC, func_name[n], func_name_len[n], 0, n];
        if[func_generics[n] != 0] {
            set s.flags = SF_GENERIC;
        };
    } elif[k == N_STORE && node_f[n] != 0] {
        // a generic store: instantiated on use (book 16.2.5)
        set s       = sym_new[SK_STORE, store_name[n], store_name_len[n], 0, n];
        set s.flags = SF_GENERIC;
        set s.ty    = as_ty[ty_named[TN_TYPE]];
    } elif[k == N_STORE && is_enum_store[n] == 1] {
        // store[enum] (book 14.1): a tagged union of its variants
        set s    = sym_new[SK_STORE, store_name[n], store_name_len[n], 0, n];
        set s.ty = as_ty[enum_type_new[n, fe_cstr_of[store_name[n], store_name_len[n]]]];
        node_set_ty[n, ty_h[s.ty]];
    } elif[k == N_ERRSET] {
        // errset (book 23.4.1): a store[enum] of tag-only variants
        set s    = sym_new[SK_STORE, errset_name[n], errset_name_len[n], 0, n];
        set s.ty = as_ty[enum_type_new[n, fe_cstr_of[errset_name[n], errset_name_len[n]]]];
        node_set_ty[n, ty_h[s.ty]];
    } elif[k == N_STORE] {
        set s    = sym_new[SK_STORE, store_name[n], store_name_len[n], 0, n];
        set s.ty = as_ty[ty_store[n, store_name[n], store_name_len[n]]];
        if[sema_module_prefixed[cur_module[]] == 1] {
            // a store of another module: its sigIL type name says so
            expr sb = buf_new[32];
            buf_cstr[sb, "@S."];
            buf_cstr[sb, sema_module_sym[cur_module[]]];
            buf_byte[sb, 46];
            buf_mem[sb, store_name[n], store_name_len[n]];
            set s.ty.sigil = buf_cstr_copy[sb];
        };
        node_set_ty[n, ty_h[s.ty]];
    } elif[k == N_CONST] {
        set s = sym_new[SK_CONST, const_name[n], const_name_len[n], 0, n];
    } elif[k == N_CONSTRAINT] {
        // bounds and store[Iface] find it by name; a constraint is not a
        // type or a value, an interface is a type (book 17.13): a member
        // of its module, so it imports and exports like a store
        gset_G_constraints[ty_cons[n, gget_G_constraints[]]];
        if[(node_flags[n] & (F_IFACE | F_EFFECT)) == 0] {
            return;
        };
        set s    = sym_new[SK_IFACE, store_name[n], store_name_len[n], 0, n];
        set s.ty = as_ty[ty_iface[n, store_name[n], store_name_len[n]]];
        if[(node_flags[n] & F_EFFECT) != 0] {
            effect_declared[n];
        };
        node_set_ty[n, ty_h[s.ty]];
    } elif[k == N_BIND] {
        set s = sym_new[SK_GLOBAL, bind_name[n], bind_name_len[n], 0, n];
        if[(node_flags[n] & F_MUT) != 0] {
            set s.flags = SF_MUT;
        };
    } elif[k == N_TYPEDEF] {
        set s = sym_new[SK_TYPE, typedef_name[n], typedef_name_len[n], 0, n];
        if[node_f[n] != 0] {
            // type Pair[T] = ...: expanded at each use (book 16.2.6)
            set s.flags = SF_GENERIC;
        };
    } else {
        return;
    };
    node_set_symbol[n, s];
    expr old = global_add[s];
    if[sym_some[old]] {
        if[k == N_FUNC && old.kind == SK_FUNC] {
            if[range_is[func_name[n], func_name_len[n], "main"] == 1] {
                sem_err["C023", n, "Duplicate definition of main"];
            } else {
                sem_err[
                    "C023",
                    n,
                    msg_name["Duplicate function '", func_name[n], func_name_len[n], "'"],
                ];
            };
        } else {
            sem_err[
                "D024",
                n,
                msg_name["Duplicate declaration of '", node_a[n], node_b[n], "'"],
            ];
        };
    };
    if[k == N_FUNC && range_is[node_a[n], node_b[n], "main"] == 1] {
        if[gget_G_main[] == 0] {
            gset_G_main[sym_h[s]];
        } elif[!sym_some[old]] {
            sem_err["C023", n, "Duplicate definition of main (another module defines it)"];
        };
    };
}

// pass 2
export func sem_resolve[n: i64] {
    expr k = node_kind[n];
    expr s = node_symbol[n];
    if[k == N_FUNC] {
        set s.ty = as_ty[func_signature[n, 0]];
    } elif[k == N_STORE] {
        if[is_region_store[n] == 1] {
            check_region_ops[n];
        };
        if[store_constraint[n] != 0 && node_kind[store_constraint[n]] == N_IDENT && constraint_named[node_a[node_d[n]], node_b[node_d[n]]] != 0] {
            expr ci = constraint_named[node_a[node_d[n]], node_b[node_d[n]]];
            implement_interface[n, ci];
            if[(node_flags[ci] & F_IFACE) != 0] {
                iface_impl_add[n, ci];
            };
        } elif[store_constraint[n] != 0 && node_kind[store_constraint[n]] == N_MEMBER] {
            // store[mod::Iface]: an interface of another module
            expr it = resolve_type[store_constraint[n]];
            if[as_ty[it].kind == TY_IFACE] {
                expr ci = as_ty[it].c;
                implement_interface[n, ci];
                iface_impl_add[n, ci];
            };
        };
        // op signatures (enum stores may have ops and consts too)
        mut m: i64 = store_members[n];
        limit[m != 0] {
            if[node_kind[m] == N_OPDECL || node_kind[m] == N_FUNC] {
                expr os      = sym_new[SK_OP, func_name[m], func_name_len[m], 0, m];
                set os.owner = n;
                set os.ty    = as_ty[func_signature[m, n]];
                node_set_symbol[m, os];
            };
            if[node_kind[m] == N_CONST] {
                expr cs      = sym_new[SK_CONST, const_name[m], const_name_len[m], 0, m];
                set cs.owner = n;
                node_set_symbol[m, cs];
                resolve_const[m, cs];
            };
            set m = node_next[m];
        };
    } elif[k == N_CONSTRAINT && (node_flags[n] & (F_IFACE | F_EFFECT)) != 0] {
        // an interface's ops: called through an interface value (book 17.13)
        mut m: i64 = store_members[n];
        limit[m != 0] {
            if[node_kind[m] == N_OPDECL] {
                expr os      = sym_new[SK_OP, func_name[m], func_name_len[m], 0, m];
                set os.owner = n;
                set os.ty    = as_ty[func_signature[m, n]];
                node_set_symbol[m, os];
            };
            set m = node_next[m];
        };
    } elif[k == N_CONST] {
        if[ty_h[s.ty] == 0] {
            // (not already resolved on demand)
            resolve_const[n, s];
        };
    } elif[k == N_BIND && node_c[n] != 0 && node_c[n] != 0 && as_ty[resolve_type[node_c[n]]].kind == TY_SYM] {
        // a module-level formula (book 21.4)
        set s.ty = as_ty[ty_named[TN_SYM]];
        node_set_ty[n, ty_named[TN_SYM]];
        if[bind_init[n] != 0] {
            gset_G_fn_mark[scope_mark[]];
            suggest_skip[s];
            set s.value = sym_simplify[sym_build[bind_init[n]]];
            suggest_skip[sym_none[]];
        };
    } elif[k == N_BIND] {
        // a global: its type from the annotation or the initializer
        mut t: i64 = 0;
        if[bind_type[n] != 0] {
            set t = resolve_type[bind_type[n]];
        };
        if[bind_init[n] != 0] {
            gset_G_fn_mark[scope_mark[]];
            suggest_skip[s];
            expr vt = check_value[bind_init[n], t];
            suggest_skip[sym_none[]];
            if[t == 0] {
                set t = vt;
            } elif[assignable[vt, t] == 0] {
                sem_types[t, vt];
                sem_err[
                    "S005",
                    bind_init[n],
                    msg_types["Initializer of type ", vt, " is not assignable to ", t, ""],
                ];
            };
        };
        if[t == 0] {
            zork_reason["global-no-type"];
            sem_err["S006", n, "A global needs a type or an initializer"];
            set t = ty_error[];
        };
        set s.ty = as_ty[t];
        node_set_ty[n, t];
    } elif[k == N_TYPEDEF] {
        // a use earlier in the file may have resolved it already; a
        // generic alias has no type of its own until it is applied
        if[(s.flags & SF_GENERIC) == 0] {
            alias_type[s, n];
        };
    };
}

/*
 * a 64-bit constant whose initializer is a plain decimal literal of at
 * most 18 digits: its value is known and in range without exact (bigint)
 * arithmetic. Interfaces are mostly such constants (std's platform tables
 * hold thousands), and every importing unit resolves them all.
 */
func const_small_lit[n: i64, s: i64, t: i64] return[i64] {
    expr init = const_init[n];
    if[init == 0 || node_kind[init] != N_INT || (t != ty_int[64, 1] && t != ty_int[64, 0])] {
        return 0;
    };
    expr p     = ast_int_text[init];
    expr len   = int_text_len[init];
    mut i: i64 = 0;
    if[len < 1 || len > 18] {
        return 0;
    };
    limit[i < len][i +%= 1] {
        expr c = byte_at[p, i];
        if[c < 48 || c > 57] {
            return 0;
        };
    };
    set as_sym[s].value = lit_int_value[p, len];
    set as_sym[s].known = 1;
    return 1;
}

mut G_declnow: i64 = 0; // resolve_decl_now: the declarations being resolved out of order

/*
 * another module's constant, or the function of a module this one imports
 * in a cycle, read before its module's own pass reached it
 * (modules in an import cycle, book 18.6): resolved now, in its own module
 * and outside any function -> 1, or 0 when it is already being resolved
 * (a constant that depends on itself)
 */
export func resolve_decl_now[s: i64] return[i64] {
    expr d = as_sym[s].decl;
    if[d == 0 || (node_kind[d] != N_CONST && node_kind[d] != N_FUNC)] {
        return 0;
    };
    if[node_kind[d] == N_FUNC && ((as_sym[s].flags & SF_GENERIC) != 0 || use_same_cycle[as_sym[s].module, cur_module[]] == 0)] {
        // a function's signature waits for its module's pass, unless that
        // module and this one import each other
        return 0;
    };
    if[G_declnow == 0] {
        fe_perm_begin[];
        set G_declnow = smap_new[];
        fe_perm_end[];
    };
    expr key = int_text[s];
    if[smap_get[G_declnow, key] != 0] {
        return 0;
    };
    smap_put[G_declnow, key, 1];
    expr sv_mod = cur_module[];
    expr sv_fn  = gget_G_fn[];
    set_cur_module[as_sym[s].module];
    gset_G_fn[0];
    if[node_kind[d] == N_CONST] {
        resolve_const[d, as_sym[s]];
    } else {
        set as_sym[s].ty = as_ty[func_signature[d, 0]];
    };
    gset_G_fn[sv_fn];
    set_cur_module[sv_mod];
    smap_put[G_declnow, key, 2];
    return 1;
}

// is s being resolved out of order right now (it depends on itself)?
export func decl_resolving[s: i64] return[i64] {
    if[G_declnow == 0] {
        return 0;
    };
    return (smap_get[G_declnow, int_text[s]] == 1) as i64;
}

export func resolve_const[n: i64, s: ptr[symbol]] {
    if[(node_flags[n] & F_PROFILE_DECL) != 0] {
        // profile name = [...] (book 17.9.3): its entries are profile
        // names, not an expression; @profile[...] reads them
        set s.ty = as_ty[ty_i64[]];
        node_set_ty[n, ty_i64[]];
        return;
    };
    mut t: i64 = 0;
    if[const_type[n] != 0] {
        set t = resolve_type[const_type[n]];
    };
    // a module constant sees no locals; a local one keeps its function's
    expr save_mark = gget_G_fn_mark[];
    if[gget_G_fn[] == 0] {
        gset_G_fn_mark[scope_mark[]];
    };
    expr vt = check_value[const_init[n], t];
    gset_G_fn_mark[save_mark];
    if[t == 0] {
        set t = vt;
    } elif[assignable[vt, t] == 0] {
        sem_types[t, vt];
        sem_err[
            "S005",
            const_init[n],
            msg_types["Constant of type ", vt, " is not assignable to ", t, ""],
        ];
    };
    set s.ty = as_ty[t];
    node_set_ty[n, t];
    if[const_small_lit[n, sym_h[s], t] == 1] {
        // a plain literal: known without exact arithmetic
    } elif[(ty_is_int[t] == 1 || as_ty[t].kind == TY_BOOL || as_ty[t].kind == TY_CHAR) && cte_needs[const_init[n]] == 0 && zork_error_count[] == 0 && cte_const_now[n, s] == 1] {
        // computed exactly (book 21.1); calls wait until bodies are checked
    } elif[ty_is_int[t] == 1 || as_ty[t].kind == TY_BOOL || as_ty[t].kind == TY_CHAR] {
        if[eval_const[const_init[n]] == 1] {
            set s.value = gget_G_cv[];
            set s.known = 1;
        } else {
            // calls, comptime blocks, or constants computed that way: run
            // once every body is checked (ch. 21)
            cte_defer[1, n, s];
        };
    } elif[cte_needs[const_init[n]] == 1 || (t != 0 && (as_ty[t].kind == TY_F64 || as_ty[t].kind == TY_F32 || as_ty[t].kind == TY_STR || as_ty[t].kind == TY_STORE || as_ty[t].kind == TY_TUPLE))] {
        // a float, str or store constant (book 21.1): folded to a literal
        cte_defer[1, n, s];
    };
}
