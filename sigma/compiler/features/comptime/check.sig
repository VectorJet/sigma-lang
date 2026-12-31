/*
 * features/comptime/check — `comptime`, generators and syntax transforms (book ch. 14).
 *
 * Compile-time blocks and constants, generators that splice declarations,
 * derives, tuples and string names built at compile time, attribute flags.
 */

use[
    CODE_DECLS,
    CODE_EXPR,
    F_EXPORT,
    F_ISOLATED,
    F_MUT,
    F_PURE,
    F_RAW,
    F_READONLY,
    F_UNCHECKED,
    F_UNSAFE_FFI,
    PH_SEMANTIC,
    SK_CONST,
    SUB_CODE,
    TN_I64,
    TY_BOOL,
    TY_CHAR,
    TY_ULIT,
    TY_VOID,
    T_AMP,
    T_ANDAND,
    T_BANG,
    T_CARET,
    T_EQEQ,
    T_GE,
    T_GT,
    T_LE,
    T_LT,
    T_MINUS,
    T_MINUSW,
    T_NE,
    T_OROR,
    T_PERCENT,
    T_PIPE,
    T_PLUS,
    T_PLUSW,
    T_SHL,
    T_SHR,
    T_SLASH,
    T_STAR,
    T_STARW,
    T_TILDE,
    T_XOR,
    from defs
];
use[
    N_APPLY,
    N_AS,
    N_ATNAME,
    N_BINARY,
    N_BIND,
    N_BLOCKEXPR,
    N_BOOL,
    N_BYTE,
    N_CHAR,
    N_CONST,
    N_EXPRSTMT,
    N_FIELD,
    N_FUNC,
    N_IDENT,
    N_INT,
    N_MEMBER,
    N_RETURN,
    N_STORE,
    N_STR,
    N_TUPLE,
    N_TYPEDEF,
    N_UNARY,
    N_VARIANT,
    from syntax
];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_data,
    buf_int,
    buf_len,
    buf_mem,
    buf_new,
    byte_at,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_len,
    fe_alloc,
    mem_eq,
    range_is,
    read_file,
    str_of,
    from rt
];
use[
    node_a,
    node_b,
    node_binding,
    node_c,
    node_clone,
    node_con,
    node_copy,
    node_d,
    node_e,
    node_flags,
    node_kind,
    node_next,
    node_set_a,
    node_set_b,
    node_set_c,
    node_set_con,
    node_set_d,
    node_set_e,
    node_set_f,
    node_set_flags,
    node_set_next,
    node_set_ty,
    from node
];
use[as_subst, as_sym, as_ty, subst_at, subst_new, sym_none, sym_some from records];
use[zork_source_path from sigma::zork::sources];
use[zork_reason, zork_ref from sigma::zork::context];
use[zork_error_count from sigma::zork::zork];
use[quote_clone, quote_clone_list from sigma::compiler::features::comptime::quote];
use[list_append from sigma::compiler::infrastructure::parser::cursor];
use[ty_error, ty_is_int, ty_named from sigma::compiler::infrastructure::types::database];
use[cur_module, lookup, scope_mark, scope_reset from sigma::compiler::infrastructure::types::scope];
use[
    check_block_stmts,
    gget_G_fn_ret,
    gget_G_loop,
    gset_G_fn_ret,
    gset_G_loop,
    from sigma::compiler::core::hooks
];
use[sema_module_prog from sigma::compiler::infrastructure::sema::modules];
use[ident_text, ident_text_len, msg_name, node_name_is, sem_err from sigma::compiler::infrastructure::sema::report];
use[ctx_inject_after, ctx_provenance from sigma::compiler::infrastructure::context::inject];
use[mk_node from sigma::compiler::core::hooks];
use[
    gen_call_code,
    gen_callee_is_foreign,
    gen_callee_len,
    gen_callee_text,
    gen_catch_up,
    gen_is_generator,
    gen_nest,
    gen_resolve,
    gget_G_gen_cat,
    gset_G_gen_derive,
    old_make_name,
    from sigma::compiler::core::hooks
];
use[
    bool_int,
    char_lit_value,
    check_expr,
    check_value,
    fold_int_text,
    gget_G_fn_mark,
    is_type_expr,
    lit_fits_u64,
    lit_int_value,
    lit_is_wide,
    set_ty,
    from sigma::compiler::core::hooks
];
use[count_args, gget_G_fn, gset_G_fn from sigma::compiler::core::hooks];
use[gen_checking from sigma::compiler::core::hooks];
use[AK_GENCALL, AK_INSERT from defs];
use[node_f, node_span0, node_span1, node_spant, node_src from node];
use[TOK_SIZE, T_IDENT from defs];
use[N_USE from syntax];
use[as_tok, tok_txt from records];
use[use_alias, use_item_alias, use_items, use_path from sigma::compiler::features::use::ast];
use[assignable from sigma::compiler::infrastructure::types::database];
use[msg_types, sem_types from sigma::compiler::infrastructure::sema::report];
use[resolve_type from sigma::compiler::features::types::check];
use[gen_is_code_type, gen_is_type_param from sigma::compiler::features::comptime::generate];
use[ty_code from sigma::compiler::infrastructure::types::database];
use[sem_collect, sem_resolve from sigma::compiler::core::hooks];
use[cte_defer, cte_eval_now, cte_value_big from sigma::compiler::core::hooks];
use[fe_note_input, module_root_dir from sigma::compiler::driver::toml];
use[bind_init from sigma::compiler::features::bindings::ast];
use[
    const_init,
    const_set_init,
    const_set_type,
    store_name,
    store_name_len,
    typedef_name,
    typedef_name_len,
    typedef_type,
    from sigma::compiler::features::declarations::ast
];
use[
    apply_args,
    apply_callee,
    ast_int_text,
    binary_lhs,
    binary_operator,
    binary_rhs,
    ident_name,
    ident_name_len,
    int_text_len,
    tuple_elements,
    unary_operand,
    unary_operator,
    from sigma::compiler::features::expressions::ast
];
use[func_ret from sigma::compiler::features::functions::ast];

mut G_cv: i64 = 0; // eval_const result value

// comptime { ... } (book 22.1): checked as a body of its own whose return
// is the block's value; run by the CTE interpreter after checking
export func check_comptime[n: i64, want: i64] return[i64] {
    mut rt: i64 = want;
    if[rt == 0 || (ty_is_int[rt] == 0 && as_ty[rt].kind != TY_BOOL && as_ty[rt].kind != TY_CHAR && as_ty[rt].kind != TY_VOID)] {
        set rt = ty_named[TN_I64];
    };
    if[as_ty[rt].kind == TY_ULIT] {
        set rt = ty_named[TN_I64];
    };
    expr save_fn   = gget_G_fn[];
    expr save_ret  = gget_G_fn_ret[];
    expr save_loop = gget_G_loop[];
    expr mark      = scope_mark[];
    gset_G_fn[n];
    gset_G_fn_ret[rt];
    gset_G_loop[0];
    check_block_stmts[node_a[node_a[n]], 1];
    scope_reset[mark];
    gset_G_fn[save_fn];
    gset_G_fn_ret[save_ret];
    gset_G_loop[save_loop];
    if[as_ty[rt].kind == TY_VOID] {
        cte_defer[3, n, sym_none[]];
    } elif[save_fn != 0] {
        // inside a function: folded to a literal after checking
        cte_defer[2, n, sym_none[]];
    };
    return set_ty[n, rt];
}

// who a comptime block's spliced value comes from: a generator call names
// the generator, anything else is the block itself
func injector_name[v: i64] return[cstr] {
    if[node_kind[v] == N_APPLY] {
        mut callee: i64 = apply_callee[v];
        if[node_kind[callee] == N_APPLY] {
            set callee = apply_callee[callee];
        };
        if[node_kind[callee] == N_IDENT] {
            return msg_name["generator '", ident_name[callee], ident_name_len[callee], "'"];
        };
    };
    return "a comptime block";
}

/*
 * a top-level comptime block (book 21.7, 22.4-22.8): its consts are the
 * module's; @ast declarations it returns or a generator call it makes are
 * spliced into the module after the block; `type X = @make_store[F]` and
 * `@make_enum[V]` build stores from compile-time tuples
 */
export func comptime_consts[n: i64, which: i64] {
    @unsafe {
        mut tail: i64 = n;
        mut st: i64   = node_a[node_a[n]];
        limit[st != 0] {
            expr k = node_kind[st];
            if[k == N_CONST && which == 1 && node_c[st] == 0 && is_type_value[node_d[st]] == 1] {
                // const MyInt = int[signed=0, width=W] (book 22.5.1): a type
                set deref[bitcast[st, rawptr], i64] = N_TYPEDEF;
                const_set_type[st, node_d[st]];
                const_set_init[st, 0];
                sem_collect[st];
            } elif[k == N_TYPEDEF && which == 1 && (node_c[st] == 0 || node_kind[node_c[st]] != N_APPLY || make_type_callee[node_c[st]] == 0)] {
                sem_collect[st];
            } elif[k == N_CONST] {
                if[const_init[st] == 0 || node_kind[const_init[st]] != N_TUPLE] {
                    if[which == 1] {
                        sem_collect[st];
                    } else {
                        sem_resolve[st];
                    };
                };
            } elif[which == 4 && (k == N_RETURN || k == N_EXPRSTMT) && node_a[st] != 0 && node_kind[node_a[st]] == N_APPLY && gen_waits_for_imports[node_a[st]] == 1] {
                // an imported generator (pass 4): what it makes is
                // collected, laid out and resolved here; pass 5 checks it
                expr fitems = generator_items[node_a[st]];
                expr fcount = count_args[fitems];
                if[fitems != 0] {
                    set tail = ctx_inject_after[
                        tail,
                        fitems,
                        ctx_provenance[injector_name[node_a[st]], st, PH_SEMANTIC],
                    ];
                    gen_catch_up[fitems, fcount];
                };
            } elif[which == 1] {
                if[k == N_TYPEDEF && node_c[st] != 0 && node_kind[node_c[st]] == N_APPLY && make_type_callee[node_c[st]] == 1] {
                    expr made = make_type_decl[st, n];
                    if[made != 0] {
                        set tail = ctx_inject_after[
                            tail,
                            made,
                            ctx_provenance["a comptime type constructor", st, PH_SEMANTIC],
                        ];
                    };
                } elif[k == N_BIND] {
                    // expr x = @ast { ... }: used by a later return
                } elif[(k == N_RETURN || k == N_EXPRSTMT) && node_a[st] != 0 && node_kind[node_a[st]] == N_APPLY && gen_waits_for_imports[node_a[st]] == 1] {
                    // an imported generator: its declaration is known once
                    // imports are, so it runs at pass 4 (below)
                } elif[(k == N_RETURN || k == N_EXPRSTMT) && node_a[st] != 0] {
                    expr items = ast_value_items[node_a[st], n];
                    if[items != 0] {
                        set tail = ctx_inject_after[
                            tail,
                            items,
                            ctx_provenance[injector_name[node_a[st]], st, PH_SEMANTIC],
                        ];
                    };
                } else {
                    zork_reason["comptime-block"];
                    sem_err[
                        "S006",
                        st,
                        "A top-level comptime block holds consts, @make_store / @make_enum types, and @ast declarations or generator calls",
                    ];
                };
            };
            set st = node_next[st];
        };
    };
}

// the declarations a comptime value denotes: an @ast { decls } block, a
// binding of one, or a generator call (book 22.4, 22.8)
export func ast_value_items[v: i64, blk: i64] return[i64] {
    expr k = node_kind[v];
    if[k == N_BLOCKEXPR && (node_flags[v] & F_RAW) != 0] {
        return quote_clone_list[node_a[v], 0, 0, 0];
    };
    if[k == N_IDENT] {
        mut st: i64 = node_a[node_a[blk]];
        limit[st != 0] {
            if[node_kind[st] == N_BIND && mem_eq[node_a[st], node_b[st], cstr_at[ident_name[v]], ident_name_len[v]] == 1 && node_d[st] != 0] {
                return ast_value_items[bind_init[st], blk];
            };
            set st = node_next[st];
        };
    };
    if[k == N_APPLY] {
        return generator_items[v];
    };
    sem_err["S062", v, "A comptime block splices @ast { declarations } or a generator's result"];
    return 0;
}

// the module-level declaration named (p, n) in the current module
export func module_decl[p: i64, n: i64] return[i64] {
    mut it: i64 = node_a[sema_module_prog[cur_module[]]];
    limit[it != 0] {
        if[(node_kind[it] == N_FUNC || node_kind[it] == N_STORE) && mem_eq[node_a[it], node_b[it], cstr_at[p], n] == 1] {
            return it;
        };
        set it = node_next[it];
    };
    return 0;
}

// gen[T...][args...] / gen[args...] as a comptime statement: the
// generator's declarations, its parameters substituted (book 22.8)
export func generator_items[call: i64] return[i64] {
    mut callee: i64 = apply_callee[call];
    mut targs: i64  = 0;
    expr vargs      = apply_args[call];
    if[node_kind[callee] == N_APPLY] {
        set targs  = apply_args[callee];
        set callee = apply_callee[callee];
    };
    if[node_kind[callee] != N_IDENT && node_kind[callee] != N_MEMBER] {
        sem_err["S062", call, "A generator is called by name"];
        return 0;
    };
    expr g = gen_resolve[callee];
    if[gen_is_generator[g] == 0] {
        sem_err[
            "S062",
            call,
            msg_name[
                "'",
                gen_callee_text[callee],
                gen_callee_len[callee],
                "' is not a generator returning @ast { declarations }",
            ],
        ];
        return 0;
    };
    expr made = gen_call_code[g, call, targs, vargs];
    if[made != 0 && gget_G_gen_cat[] != CODE_DECLS] {
        zork_ref["22.15.3"];
        sem_err[
            "S109",
            call,
            msg_name["Generator '", node_a[g], node_b[g], "' made an expression where declarations go"],
        ];
        return 0;
    };
    return made;
}

/*
 * does store st name something a use declaration of its module brings in?
 * Such a type is known only once imports are bound (pass 2), so a
 * generator reflecting on st waits, as an imported generator does
 */
func store_names_import[st: i64] return[i64] {
    if[st == 0 || node_kind[st] != N_STORE || node_spant[st] == 0] {
        return 0;
    };
    expr toks  = node_spant[st];
    mut k: i64 = node_span0[st];
    limit[k < node_span1[st]][k +%= 1] {
        expr t = toks +% k *% TOK_SIZE;
        if[as_tok[t].kind == T_IDENT && is_import_name[tok_txt[t], as_tok[t].len] == 1] {
            return 1;
        };
    };
    return 0;
}

// is (p, n) a name a use declaration of the current module binds?
func is_import_name[p: i64, n: i64] return[i64] {
    mut it: i64 = node_a[sema_module_prog[cur_module[]]];
    limit[it != 0] {
        if[node_kind[it] == N_USE && use_items[it] == 0] {
            mut nm: i64 = use_path[it];
            limit[node_next[nm] != 0] {
                set nm = node_next[nm];
            };
            if[use_alias[it] != 0] {
                set nm = use_alias[it];
            };
            if[mem_eq[node_a[nm], node_b[nm], cstr_at[p], n] == 1] {
                return 1;
            };
        } elif[node_kind[it] == N_USE] {
            mut x: i64 = use_items[it];
            limit[x != 0] {
                mut nm2: i64 = x;
                if[use_item_alias[x] != 0] {
                    set nm2 = use_item_alias[x];
                };
                if[mem_eq[node_a[nm2], node_b[nm2], cstr_at[p], n] == 1] {
                    return 1;
                };
                set x = node_next[x];
            };
        };
        set it = node_next[it];
    };
    return 0;
}

// is a or any argument after it a store of this module that names imports?
func args_name_import[a: i64] return[i64] {
    mut x: i64 = a;
    limit[x != 0] {
        if[node_kind[x] == N_IDENT && store_names_import[module_decl[node_a[x], node_b[x]]] == 1] {
            return 1;
        };
        set x = node_next[x];
    };
    return 0;
}

// must the generator call of a comptime block wait for pass 4?
func gen_waits_for_imports[call: i64] return[i64] {
    if[gen_callee_is_foreign[call] == 1] {
        return 1;
    };
    if[node_kind[apply_callee[call]] == N_APPLY && args_name_import[apply_args[apply_callee[call]]] == 1] {
        return 1;
    };
    return args_name_import[apply_args[call]];
}

// must the derive[...] of store st wait for pass 4?
export func derives_wait[st: i64] return[i64] {
    mut gi: i64 = node_con[st];
    limit[gi != 0] {
        if[node_kind[gi] != N_IDENT || gen_is_generator[module_decl[node_a[gi], node_b[gi]]] == 0] {
            return 1;
        };
        set gi = node_next[gi];
    };
    return store_names_import[st];
}

// derive[G, ...] on a store: each generator called with the store
export func run_derives[st: i64, late: i64] {
    @unsafe {
        mut tail: i64 = st;
        mut gi: i64   = node_con[st];
        limit[gi != 0] {
            expr g = gen_resolve[gi];
            if[g == 0] {
                sem_err[
                    "S062",
                    gi,
                    msg_name[
                        "derive: '",
                        gen_callee_text[gi],
                        gen_callee_len[gi],
                        "' is not a generator returning @ast { declarations }",
                    ],
                ];
            } else {
                // G[T] called with the store (book 22.8)
                expr tn                             = node_clone[gi];
                set deref[bitcast[tn, rawptr], i64] = N_IDENT;
                node_set_a[tn, cstr_at[store_name[st]]];
                node_set_b[tn, cstr_at[store_name_len[st]]];
                node_set_c[tn, 0];
                node_set_next[tn, 0];
                node_set_con[tn, 0];
                gset_G_gen_derive[1];
                expr items = gen_call_code[g, gi, 0, tn];
                gset_G_gen_derive[0];
                if[items != 0 && gget_G_gen_cat[] != CODE_DECLS] {
                    zork_ref["22.15.3"];
                    sem_err[
                        "S109",
                        gi,
                        msg_name[
                            "derive: '",
                            gen_callee_text[gi],
                            gen_callee_len[gi],
                            "' made an expression where declarations go",
                        ],
                    ];
                } elif[items != 0] {
                    expr count = count_args[items];
                    set tail = ctx_inject_after[
                        tail,
                        items,
                        ctx_provenance[
                            msg_name["derive '", gen_callee_text[gi], gen_callee_len[gi], "'"],
                            gi,
                            PH_SEMANTIC,
                        ],
                    ];
                    if[late == 1] {
                        gen_catch_up[items, count];
                    };
                };
            };
            set gi = node_next[gi];
        };
    };
}

// the tuple a @make_store / @make_enum argument names: a literal or a
// const of this comptime block
export func comptime_tuple[a: i64, blk: i64] return[i64] {
    if[a != 0 && node_kind[a] == N_TUPLE] {
        return a;
    };
    if[a != 0 && node_kind[a] == N_IDENT] {
        mut st: i64 = node_a[node_a[blk]];
        limit[st != 0] {
            if[node_kind[st] == N_CONST && mem_eq[node_a[st], node_b[st], cstr_at[ident_name[a]], ident_name_len[a]] == 1] {
                return comptime_tuple[const_init[st], blk];
            };
            set st = node_next[st];
        };
    };
    return 0;
}

// a name from a string literal node, or 0 when it is not one
export func str_name[x: i64, out_len: i64] return[i64] {
    @unsafe {
        if[x == 0 || node_kind[x] != N_STR || node_b[x] < 3] {
            return 0;
        };
        set deref[bitcast[out_len, rawptr], i64] = node_b[x] -% 2;
        return node_a[x] +% 1;
    };
}

// type X = @make_store[(("x", f32), ...)] / @make_enum[("A", "B")] (book
// 22.5.1, 22.8): the store declaration those tuples describe
export func make_type_decl[td: i64, blk: i64] return[i64] {
    @unsafe {
        expr ap        = typedef_type[td];
        expr mk        = node_a[ap];
        mut which: i64 = 0;
        if[node_kind[mk] == N_ATNAME && range_is[node_a[mk], node_b[mk], "@make_store"] == 1] {
            set which = 1;
        } elif[node_kind[mk] == N_ATNAME && range_is[node_a[mk], node_b[mk], "@make_enum"] == 1] {
            set which = 2;
        } elif[node_kind[mk] == N_IDENT && (node_name_is[mk, "make_store"] == 1 || node_name_is[mk, "make_enum"] == 1)] {
            old_make_name[mk];
            return 0;
        };
        if[which == 0] {
            zork_reason["comptime-construction"];
            sem_err["S006", td, "A comptime type is built with @make_store[...] or @make_enum[...]"];
            return 0;
        };
        expr tup = comptime_tuple[node_b[ap], blk];
        if[tup == 0] {
            zork_reason["comptime-construction"];
            sem_err["S006", ap, "@make_store / @make_enum take a compile-time tuple"];
            return 0;
        };
        expr stn = mk_node[N_STORE, td];
        node_set_a[stn, cstr_at[typedef_name[td]]];
        node_set_b[stn, cstr_at[typedef_name_len[td]]];
        expr head  = fe_alloc[8];
        expr lenb  = fe_alloc[8];
        mut e: i64 = node_a[tup];
        limit[e != 0] {
            if[which == 1] {
                // ("name", Type)
                mut nm: i64 = 0;
                mut ty: i64 = 0;
                if[node_kind[e] == N_TUPLE && node_a[e] != 0] {
                    set nm = str_name[tuple_elements[e], lenb];
                    set ty = node_next[node_a[e]];
                };
                if[nm == 0 || ty == 0] {
                    zork_reason["comptime-member"];
                    sem_err["S006", e, "@make_store fields are (\"name\", Type) pairs"];
                    return 0;
                };
                expr f = mk_node[N_FIELD, e];
                node_set_a[f, cstr_at[nm]];
                node_set_b[f, cstr_at[deref[bitcast[lenb, rawptr], i64]]];
                node_set_c[f, ty];
                node_set_flags[f, F_MUT];
                list_append[head, f];
            } else {
                expr vn: cstr = cstr_at[str_name[e, lenb]];
                if[vn == null] {
                    zork_reason["comptime-member"];
                    sem_err["S006", e, "@make_enum variants are names in quotes"];
                    return 0;
                };
                expr vv = mk_node[N_VARIANT, e];
                node_set_a[vv, vn];
                node_set_b[vv, cstr_at[deref[bitcast[lenb, rawptr], i64]]];
                list_append[head, vv];
            };
            set e = node_next[e];
        };
        node_set_c[stn, deref[bitcast[head, rawptr], i64]];
        return stn;
    };
}

// @syntax[item].kind / .name / .parameters / .return_type (book 22.7): the
// structure of a named declaration, folded during checking
export func check_syntax_field[n: i64, obj: i64, name: i64, nlen: i64] return[i64] {
    expr arg = node_b[obj];
    if[arg == 0 || node_kind[arg] != N_IDENT] {
        zork_reason["syntax-target"];
        sem_err["S006", obj, "@syntax names a declaration in scope"];
        return set_ty[n, ty_error[]];
    };
    expr d = module_decl[node_a[arg], node_b[arg]];
    if[d == 0] {
        sem_err[
            "C020",
            arg,
            msg_name["@syntax: no declaration named '", node_a[arg], node_b[arg], "'"],
        ];
        return set_ty[n, ty_error[]];
    };
    if[range_is[name, nlen, "kind"] == 1] {
        mut kn: cstr = "function";
        if[node_kind[d] == N_STORE] {
            set kn = "store";
        };
        make_str_lit[n, kn, cstr_len[kn]];
        return check_expr[n, 0];
    };
    if[range_is[name, nlen, "name"] == 1] {
        make_str_lit[n, cstr_at[node_a[d]], node_b[d]];
        return check_expr[n, 0];
    };
    if[range_is[name, nlen, "parameters"] == 1 || range_is[name, nlen, "members"] == 1] {
        mut cnt: i64 = 0;
        mut p: i64   = node_c[d];
        limit[p != 0] {
            set cnt += 1;
            set p = node_next[p];
        };
        expr b = buf_new[16];
        buf_int[b, cnt];
        fold_int_text[n, cstr_at[buf_cstr_copy[b]], 0];
        return check_expr[n, 0];
    };
    if[range_is[name, nlen, "return_type"] == 1 && node_kind[d] == N_FUNC] {
        mut rn: cstr = "void";
        mut rl: i64  = 4;
        expr rt      = func_ret[d];
        if[rt != 0 && node_kind[rt] == N_IDENT] {
            set rn = cstr_at[ident_name[rt]];
            set rl = ident_name_len[rt];
        };
        make_str_lit[n, rn, rl];
        return check_expr[n, 0];
    };
    sem_err[
        "C029",
        n,
        msg_name["@syntax has kind, name, parameters, members, return_type; not '", name, nlen, "'"],
    ];
    return set_ty[n, ty_error[]];
}

// is s a type constructor a comptime argument may name?
func is_type_ctor_name[s: str] return[i64] {
    return match s {
        "int" => 1,
        "i" => 1,
        "u" => 1,
        "union" => 1,
        "Option" => 1,
        "Result" => 1,
        _ => 0,
    };
}

// int[...] / i[N] / u[N] / ptr[T] / array[...] / union[...]: a type value
export func is_type_value[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    if[node_kind[n] == N_APPLY && node_kind[node_a[n]] == N_IDENT] {
        expr c = apply_callee[n];
        if[is_type_ctor_name[str_of[ident_text[c], ident_text_len[c]]] == 1] {
            return 1;
        };
    };
    return is_type_expr[n];
}

// @make_store[...] / @make_enum[...]
export func make_type_callee[n: i64] return[i64] {
    expr c = node_a[n];
    if[c != 0 && node_kind[c] == N_ATNAME && (range_is[node_a[c], node_b[c], "@make_store"] == 1 || range_is[node_a[c], node_b[c], "@make_enum"] == 1)] {
        return 1;
    };
    if[c != 0 && node_kind[c] == N_IDENT && (node_name_is[c, "make_store"] == 1 || node_name_is[c, "make_enum"] == 1)] {
        // the old spelling: reported by make_type_decl (S111)
        return 1;
    };
    return 0;
}

// an integer width (book 1.x: u[2^1000] is an ordinary type): v evaluated
// exactly at compile time, as a bigint; 0 when it is not a compile-time
// integer
export func width_big[v: i64] return[i64] {
    // only errors in v itself stop the fold: an unrelated earlier error
    // (say in a generator) must not make every int[...] width fail
    expr before = zork_error_count[];
    check_value[v, ty_named[TN_I64]];
    if[zork_error_count[] == before && cte_eval_now[v] == 1] {
        return cte_value_big[];
    };
    return 0;
}

// the flag an attribute name stands for, or 0
export func attribute_flag[p: i64, n: i64] return[i64] {
    if[range_is[p, n, "pure"] == 1] { return F_PURE; };
    if[range_is[p, n, "readonly"] == 1] { return F_READONLY; };
    if[range_is[p, n, "isolated"] == 1] { return F_ISOLATED; };
    if[range_is[p, n, "unchecked"] == 1] { return F_UNCHECKED; };
    if[range_is[p, n, "unsafe_ffi"] == 1] { return F_UNSAFE_FFI; };
    if[range_is[p, n, "export"] == 1] { return F_EXPORT; };
    return 0;
}

// eval_const(n) -> 1 and G_cv = value when n folds to an integer
/*
 * eval_const folds in 64-bit two's complement, without the type. These say
 * whether the result is not the exact value: G_cv_sov for a signed reading
 * (an overflow of i64), G_cv_uov for an unsigned one (a carry, a borrow, a
 * product past 2^64, or a signed-only operation on a value of 2^63 or
 * more). The lowering folds only an exact value that fits its type; any
 * other literal expression is computed by the checked operators (book 6.3).
 * A caller clears both first (eval_const_exact).
 */
mut G_cv_sov: i64 = 0;
mut G_cv_uov: i64 = 0;
// a literal of 2^63 or more took part: as an i64 it reads negative, so the
// signed overflow test says nothing (0 - 9223372036854775808 is MIN, exact)
mut G_cv_big: i64 = 0;
// the fold cannot give the unsigned value (a signed /, % or >> of a value
// of 2^63 or more): not an overflow, only not foldable here
mut G_cv_unk: i64 = 0;

// fold n for an int type of width w: 1 the exact value (in G_cv), 0 it
// overflows or does not fit, 2 this fold cannot tell (compute it instead)
export func eval_const_exact[n: i64, signed: i64, w: i64] return[i64] {
    set G_cv_sov = 0;
    set G_cv_uov = 0;
    set G_cv_big = 0;
    set G_cv_unk = 0;
    if[eval_const[n] == 0] {
        return 2;
    };
    if[signed == 0 && G_cv_unk == 1] {
        return 2;
    };
    if[signed == 1] {
        if[G_cv_sov == 1 && G_cv_big == 0] {
            return 0;
        };
        if[w < 64] {
            expr half = 1 << (w -% 1);
            return bool_int[G_cv >= 0 -% half && G_cv < half];
        };
        return 1;
    };
    if[G_cv_uov == 1] {
        return 0;
    };
    if[w < 64] {
        return bool_int[G_cv >= 0 && G_cv < (1 << w)];
    };
    return 1;
}

// l * r modulo 2^64, noting a signed and an unsigned overflow
func cv_mul[l: i64, r: i64] return[i64] {
    expr p = l *% r;
    if[l != 0] {
        if[l == 0 -% 1] {
            if[r == (0 -% 4611686018427387904) -% 4611686018427387904] {
                set G_cv_sov = 1;
            };
        } elif[p / l != r || (p == (0 -% 4611686018427387904) -% 4611686018427387904 && r == 0 -% 1)] {
            set G_cv_sov = 1;
        };
        expr ul = l as[truncate, u64];
        expr ur = r as[truncate, u64];
        if[ur > 18446744073709551615 / ul] {
            set G_cv_uov = 1;
        };
    };
    return p;
}

export func eval_const[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    expr k = node_kind[n];
    if[k == N_INT] {
        if[lit_is_wide[ast_int_text[n], int_text_len[n]] == 1 && lit_fits_u64[ast_int_text[n], int_text_len[n]] == 0] {
            return 0;
        };
        set G_cv = lit_int_value[ast_int_text[n], int_text_len[n]];
        if[G_cv < 0] {
            set G_cv_big = 1;
        };
        return 1;
    };
    if[k == N_BOOL] {
        set G_cv = node_a[n];
        return 1;
    };
    if[k == N_CHAR || k == N_BYTE] {
        set G_cv = char_lit_value[n];
        return 1;
    };
    if[k == N_IDENT] {
        expr s = lookup[ident_name[n], ident_name_len[n], gget_G_fn_mark[]];
        if[sym_some[s] && s.kind == SK_CONST && s.known == 1] {
            set G_cv = s.value;
            return 1;
        };
        return 0;
    };
    if[k == N_MEMBER] {
        expr s = node_binding[n];
        if[sym_some[s] && s.kind == SK_CONST && s.known == 1] {
            set G_cv = s.value;
            return 1;
        };
        return 0;
    };
    if[k == N_UNARY] {
        if[eval_const[unary_operand[n]] == 0] {
            return 0;
        };
        expr o = unary_operator[n];
        if[o == T_MINUS || o == T_MINUSW] {
            if[o == T_MINUS] {
                if[G_cv == (0 -% 4611686018427387904) -% 4611686018427387904] {
                    set G_cv_sov = 1;
                };
                if[G_cv != 0] {
                    set G_cv_uov = 1;
                };
            };
            set G_cv = 0 -% G_cv;
            return 1;
        };
        if[o == T_TILDE] {
            set G_cv = 0 -% G_cv -% 1;
            return 1;
        };
        if[o == T_BANG] {
            if[G_cv == 0] {
                set G_cv = 1;
            } else {
                set G_cv = 0;
            };
            return 1;
        };
        return 0;
    };
    if[k == N_AS] {
        return eval_const[node_a[n]];
    };
    if[k == N_BINARY] {
        if[eval_const[binary_lhs[n]] == 0] {
            return 0;
        };
        expr l = G_cv;
        if[eval_const[binary_rhs[n]] == 0] {
            return 0;
        };
        expr r    = G_cv;
        expr o    = binary_operator[n];
        expr umin = (0 -% 4611686018427387904) -% 4611686018427387904;
        if[o == T_PLUSW] { set G_cv = l +% r; return 1; };
        if[o == T_MINUSW] { set G_cv = l -% r; return 1; };
        if[o == T_STARW] { set G_cv = l *% r; return 1; };
        if[o == T_PLUS] {
            expr sum = l +% r;
            if[((l ^^ sum) & (r ^^ sum)) < 0] {
                set G_cv_sov = 1;
            };
            if[(sum ^^ umin) < (l ^^ umin)] {
                set G_cv_uov = 1;
            };
            set G_cv = sum;
            return 1;
        };
        if[o == T_MINUS] {
            expr dif = l -% r;
            if[((l ^^ r) & (l ^^ dif)) < 0] {
                set G_cv_sov = 1;
            };
            if[(l ^^ umin) < (r ^^ umin)] {
                set G_cv_uov = 1;
            };
            set G_cv = dif;
            return 1;
        };
        if[o == T_STAR] { set G_cv = cv_mul[l, r]; return 1; };
        if[o == T_SLASH || o == T_PERCENT] {
            if[r == 0] {
                sem_err["P031", n, "Compile-time evaluation failed: division by zero"];
                set G_cv = 0;
                return 1;
            };
            // signed division: not the unsigned quotient of values of
            // 2^63 or more; MIN / -1 does not fit (and would trap here)
            if[l < 0 || r < 0] {
                set G_cv_unk = 1;
            };
            if[l == umin && r == 0 -% 1] {
                set G_cv_sov = 1;
                set G_cv     = 0;
                return 1;
            };
            if[o == T_SLASH] {
                set G_cv = l / r;
            } else {
                set G_cv = l % r;
            };
            return 1;
        };
        if[o == T_AMP] { set G_cv = l & r; return 1; };
        if[o == T_PIPE] { set G_cv = l | r; return 1; };
        if[o == T_XOR] { set G_cv = l ^^ r; return 1; };
        if[o == T_SHL] { set G_cv = l << r; return 1; };
        if[o == T_SHR] {
            if[l < 0] {
                set G_cv_unk = 1;
            };
            set G_cv = l >> r;
            return 1;
        };
        if[o == T_CARET] {
            // square and multiply: the same product modulo 2^64 as
            // multiplying e times, in at most 64 steps (a loop of e
            // steps hung on 1 ^ 4294967296). e <= 0 gives 1, as before
            mut acc: i64 = 1;
            mut b: i64   = l;
            mut e: i64   = r;
            limit[e > 0] {
                if[(e & 1) == 1] {
                    set acc = cv_mul[acc, b];
                };
                set e = e >> 1;
                if[e > 0] {
                    set b = cv_mul[b, b];
                };
            };
            set G_cv = acc;
            return 1;
        };
        if[o == T_EQEQ] { set G_cv = bool_int[l == r]; return 1; };
        if[o == T_NE] { set G_cv = bool_int[l != r]; return 1; };
        if[o == T_ANDAND] { set G_cv = bool_int[l != 0 && r != 0]; return 1; };
        if[o == T_OROR] { set G_cv = bool_int[l != 0 || r != 0]; return 1; };
        if[o == T_LT] { set G_cv = bool_int[l < r]; return 1; };
        if[o == T_LE] { set G_cv = bool_int[l <= r]; return 1; };
        if[o == T_GT] { set G_cv = bool_int[l > r]; return 1; };
        if[o == T_GE] { set G_cv = bool_int[l >= r]; return 1; };
        return 0;
    };
    return 0;
}

export func make_str_lit[n: i64, p_text: cstr, len: i64] {
    expr p = cstr_addr[p_text];
    @unsafe {
        expr b = buf_new[len +% 16];
        buf_byte[b, 34];
        mut i: i64 = 0;
        limit[i < len][i +%= 1] {
            expr c = byte_at[p, i];
            if[c >= 32 && c <= 126 && c != 34 && c != 92] {
                buf_byte[b, c];
            } else {
                buf_cstr[b, "\\x"];
                buf_byte[b, hex_digit[c >> 4]];
                buf_byte[b, hex_digit[c & 15]];
            };
        };
        buf_byte[b, 34];
        expr nxt                           = node_next[n];
        set deref[bitcast[n, rawptr], i64] = N_STR;
        node_set_a[n, cstr_at[buf_cstr_copy[b]]];
        node_set_b[n, cstr_at[buf_len[b]]];
        node_set_c[n, 0];
        node_set_d[n, 0];
        node_set_e[n, 0];
        node_set_f[n, 0];
        node_set_ty[n, 0];
        node_set_flags[n, 0];
        node_set_next[n, nxt];
    };
}

export func hex_digit[v: i64] return[i64] {
    if[v < 10] {
        return 48 +% v;
    };
    return 87 +% v;
}

// 1 when path p (n bytes) is absolute or has a '..' segment
func embed_path_escapes[p: i64, n: i64] return[i64] {
    if[n > 0 && byte_of[p] == '/' as i64] {
        return 1;
    };
    mut st: i64 = 0;
    mut i: i64  = 0;
    limit[i <= n][i +%= 1] {
        if[i == n || byte_at[p, i] == '/' as i64] {
            if[i -% st == 2 && byte_at[p, st] == '.' as i64 && byte_of[p +% st +% 1] == '.' as i64] {
                return 1;
            };
            set st = i +% 1;
        };
    };
    return 0;
}

// @embedFile["path"] (book 22.3): the file's bytes as a str, the path
// taken relative to the project root (the SIGMA.toml directory, else the
// root module's directory); D039 when missing
export func check_embed[n: i64, args: i64, want: i64] return[i64] {
    if[args == 0 || node_kind[args] != N_STR || node_b[args] < 2] {
        zork_reason["embed-path"];
        sem_err["S006", n, "@embedFile takes a string literal path"];
        return set_ty[n, ty_error[]];
    };
    expr rel = buf_new[128];
    buf_mem[rel, node_a[args] +% 1, node_b[args] -% 2];
    // the path stays inside the project: building a package must not
    // copy files from elsewhere on the machine (keys, ~/.ssh) into the
    // program. No absolute path, no '..' segment (as Zig's @embedFile)
    if[embed_path_escapes[buf_data[rel], buf_len[rel]] == 1] {
        zork_ref["22.3"];
        zork_reason["embed-path"];
        sem_err[
            "S006",
            args,
            "@embedFile takes a path inside the project: no leading '/' and no '..' segment",
        ];
        return set_ty[n, ty_error[]];
    };
    // the file's own project first: a module of another one (the toolchain's,
    // in a project's nit.sig) embeds its own files
    mut full         = buf_new[256];
    expr own_root    = module_root_dir[zork_source_path[node_src[args]]];
    expr proot: cstr = cstr_at[module_root_dir[zork_source_path[0]]];
    if[byte_at[node_a[args], 1] != '/' as i64 && proot != null] {
        buf_cstr[full, proot];
    } elif[byte_at[node_a[args], 1] != '/' as i64] {
        expr root    = zork_source_path[0];
        mut cut: i64 = 0 -% 1;
        mut i: i64   = 0;
        limit[byte_at[root, i] != 0][i +%= 1] {
            if[byte_at[root, i] == '/' as i64] {
                set cut = i;
            };
        };
        if[cut >= 0] {
            buf_mem[full, root, cut +% 1];
        };
    };
    buf_mem[full, buf_data[rel], buf_len[rel]];
    mut fpath = buf_cstr_copy[full];
    mut fb    = 0;
    if[own_root != 0 && byte_at[node_a[args], 1] != '/' as i64] {
        expr mine = buf_new[256];
        buf_cstr[mine, cstr_at[own_root]];
        buf_mem[mine, buf_data[rel], buf_len[rel]];
        expr opath = buf_cstr_copy[mine];
        set fb     = read_file[opath];
        if[fb != 0] {
            set full  = mine;
            set fpath = opath;
        };
    };
    if[fb == 0] {
        set fb = read_file[fpath];
    };
    if[fb != 0] {
        fe_note_input[fpath];
    };
    if[fb == 0] {
        sem_err[
            "D039",
            args,
            msg_name["@embedFile: file not found: ", buf_data[full], buf_len[full], ""],
        ];
        return set_ty[n, ty_error[]];
    };
    make_str_lit[n, cstr_at[buf_data[fb]], buf_len[fb]];
    return check_expr[n, want];
}

// a call of a generator: its @ast expression, the parameters replaced by
// the argument expressions, takes the call's place and is checked there
// (book 22.4, 22.9); S062 when the generator returns no @ast expression
export func splice_call[n: i64, fn: i64, want: i64] return[i64] {
    // inside a generator the call's arguments are that generator's own
    // values: it runs when the generator does and gives its code
    expr outer = gget_G_fn[];
    if[gen_checking[] == 1 && node_f[n] != AK_INSERT && outer != 0 && gen_is_generator[outer] == 1] {
        return check_gen_value[n, fn];
    };
    expr made = gen_call_code[fn, n, 0, apply_args[n]];
    if[made == 0] {
        return set_ty[n, ty_error[]];
    };
    if[gget_G_gen_cat[] != CODE_EXPR] {
        zork_ref["22.15.3"];
        sem_err[
            "S109",
            n,
            msg_name[
                "Generator '",
                node_a[fn],
                node_b[fn],
                "' made declarations where an expression goes",
            ],
        ];
        return set_ty[n, ty_error[]];
    };
    expr nx = node_next[n];
    node_copy[n, made];
    node_set_next[n, nx];
    gen_nest[1];
    expr r = check_expr[n, want];
    gen_nest[0 -% 1];
    return r;
}

// a generator called for its code inside a generator (book 22.15.4):
// checked like a call, run by the evaluator (cte_gen_call)
func check_gen_value[n: i64, fn: i64] return[i64] {
    mut p: i64 = node_c[fn];
    if[p == 0] {
        set p = node_f[fn];
    };
    expr np = count_args[p];
    expr na = count_args[apply_args[n]];
    if[na != np] {
        expr m = buf_new[64];
        buf_cstr[m, "Expected "];
        buf_int[m, np];
        buf_cstr[m, " arguments, found "];
        buf_int[m, na];
        sem_err["S008", n, cstr_at[buf_cstr_copy[m]]];
        return set_ty[n, ty_error[]];
    };
    mut a: i64 = apply_args[n];
    limit[a != 0] {
        expr tn = node_c[p];
        if[node_c[fn] != 0 && node_f[fn] == 0 && gen_is_type_param[p] == 0 && gen_is_code_type[tn] == 0] {
            expr pt = resolve_type[tn];
            expr at = check_value[a, pt];
            if[pt != 0 && assignable[at, pt] == 0] {
                sem_types[pt, at];
                sem_err[
                    "S007",
                    a,
                    msg_types["Argument of type ", at, " does not match parameter type ", pt, ""],
                ];
            };
        } else {
            check_expr[a, 0];
        };
        set a = node_next[a];
        set p = node_next[p];
    };
    node_set_f[n, AK_GENCALL];
    node_set_e[n, fn];
    return set_ty[n, ty_code[]];
}

// a substitution (comptime/quote) giving each parameter its argument's
// code
export func code_sub[params: i64, args: i64] return[i64] {
    expr sub    = subst_new[count_args[args] +% 1];
    mut i: i64  = 0;
    mut pm: i64 = params;
    mut a: i64  = args;
    limit[pm != 0 && a != 0] {
        expr e                = subst_at[sub, i];
        set as_subst[e].name  = node_a[pm];
        set as_subst[e].len   = node_b[pm];
        set as_subst[e].kind  = SUB_CODE;
        set as_subst[e].value = a;
        set i += 1;
        set pm = node_next[pm];
        set a  = node_next[a];
    };
    return sub;
}

// a fresh, unchecked copy of expression n with parameters substituted
export func ast_subst[n: i64, params: i64, args: i64] return[i64] {
    return quote_clone[n, code_sub[params, args], count_args[args], 0];
}

// shared state: reads of G_cv from other modules
export func gget_G_cv[] return[i64] {
    return G_cv;
}

export func gset_G_cv[v: i64] {
    set G_cv = v;
}
