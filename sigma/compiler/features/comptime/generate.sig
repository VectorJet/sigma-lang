/*
 * features/comptime/generate — generators that run (book 22.4, 22.8, 22.9).
 *
 * A generator is a comptime func returning code (expr). Its body is
 * checked like any function, with @ast { ... } blocks as opaque code
 * values, and then executed by the evaluator: it may compute, branch and
 * loop, and what it returns is spliced where it was called. A generic
 * generator runs as an instance, its type parameters bound to the types
 * of the call.
 */

use[
    AK_CODE,
    CODE_DECLS,
    CODE_EXPR,
    CODE_INPLACE,
    CODE_STMTS,
    F_MACRO,
    F_PATH,
    F_QUOTE,
    PH_SEMANTIC,
    SK_ALIAS,
    SK_FUNC,
    SK_PARAM,
    SK_STORE,
    SK_TYPE,
    TN_BOOL,
    TN_I64,
    TN_STR,
    TN_TYPE,
    TY_CODE,
    TY_STORE,
    from defs
];
use[N_APPLY, N_ARRAYLIT, N_ATNAME, N_ATTR, N_BLOCK, N_FIELD, N_FUNC, N_IDENT, N_MEMBER from syntax];
use[buf_cstr, buf_cstr_copy, buf_mem, buf_new, cstr_at, fe_alloc, range_is from rt];
use[
    node_a,
    node_b,
    node_c,
    node_copy,
    node_d,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_set_a,
    node_set_c,
    node_set_d,
    node_set_e,
    node_set_f,
    node_set_next,
    node_set_src,
    node_set_symbol,
    node_set_ty,
    node_symbol,
    node_ty,
    from node
];
use[as_sym, as_ty, sym_none, sym_some, symbol from records];
use[zork_fix, zork_reason, zork_ref from sigma::zork::context];
use[zork_error_count from sigma::zork::zork];
use[quote_clone from sigma::compiler::features::comptime::quote];
use[list_append from sigma::compiler::infrastructure::parser::cursor];
use[ty_array, ty_code, ty_error, ty_named, ty_void from sigma::compiler::infrastructure::types::database];
use[cur_module, lookup, module_export, set_cur_module, sym_new from sigma::compiler::infrastructure::types::scope];
use[sema_ensure_checked, sema_pass_item from sigma::compiler::core::hooks];
use[msg_name, msg_types, sem_actual, sem_err from sigma::compiler::infrastructure::sema::report];
use[ctx_provenance from sigma::compiler::infrastructure::context::inject];
use[attribute_flag, is_type_value, module_decl from sigma::compiler::features::comptime::check];
use[concrete_type from sigma::compiler::meta::ladder::concrete];
use[bind_generics, gbind_find, gget_G_gbinds, gset_G_gbinds, type_args from sigma::compiler::features::generics::check];
use[resolve_type from sigma::compiler::features::types::check];
use[check_expr, gget_G_fn_mark, path_namespace, set_ty from sigma::compiler::core::hooks];
use[count_args, func_signature from sigma::compiler::core::hooks];
use[cte_generate, cte_result, cv_code_cat, cv_code_node from sigma::compiler::core::hooks];
use[
    apply_args,
    apply_callee,
    member_name,
    member_name_len,
    member_object,
    from sigma::compiler::features::expressions::ast
];

mut G_gen_checking: i64 = 0;

// 1 while a generator's body is being checked for running
export func gen_checking[] return[i64] {
    return G_gen_checking;
}

// is declaration g a generator (a comptime func returning code)? Known
// from the declaration itself, before its signature is made
export func gen_is_generator[g: i64] return[i64] {
    if[g == 0 || node_kind[g] != N_FUNC || node_e[g] == 0] {
        return 0;
    };
    if[(node_flags[g] & F_MACRO) != 0] {
        return 1;
    };
    expr r = node_d[g];
    if[r != 0 && node_kind[r] == N_IDENT && (range_is[node_a[r], node_b[r], "expr"] == 1 || range_is[node_a[r], node_b[r], "code"] == 1)] {
        return 1;
    };
    return 0;
}

// is a generator's parameter type written as code (expr / code / item /
// stmt, or nothing)?
export func gen_is_code_type[tn: i64] return[i64] {
    if[tn == 0] {
        return 1;
    };
    if[node_kind[tn] != N_IDENT] {
        return 0;
    };
    if[range_is[node_a[tn], node_b[tn], "expr"] == 1 || range_is[node_a[tn], node_b[tn], "code"] == 1] {
        return 1;
    };
    if[range_is[node_a[tn], node_b[tn], "parser"] == 1] {
        // a procedural form's cursor (22.17.1)
        return 1;
    };
    if[range_is[node_a[tn], node_b[tn], "item"] == 1 || range_is[node_a[tn], node_b[tn], "stmt"] == 1] {
        return 1;
    };
    return 0;
}

// check generator fn's body so the evaluator can run it (once)
export func gen_check[fn: i64] {
    mut p: i64 = node_c[fn];
    limit[p != 0] {
        if[node_ty[p] != 0] {
            // typed for this call already (a repetition)
        } elif[gen_is_code_type[node_c[p]] == 1] {
            node_set_ty[p, ty_code[]];
        } else {
            node_set_ty[p, resolve_type[node_c[p]]];
        };
        set p = node_next[p];
    };
    // the caller's checking state is kept (sema_ensure_checked); a
    // generic generator's instance sees its type parameters bound
    expr save          = G_gen_checking;
    expr save_binds    = gget_G_gbinds[];
    set G_gen_checking = 1;
    if[node_f[fn] != 0] {
        gset_G_gbinds[node_f[fn]];
    };
    sema_ensure_checked[fn];
    gset_G_gbinds[save_binds];
    set G_gen_checking = save;
}

/*
 * the instance for a call of generator g that runs while another one does
 * (book 22.15.4): its arguments are values by now, so a parameter given a
 * type (tys[i] != 0) is bound to it as a generic, and the other values
 * move down vals in the order of the value parameters left. 0 when it
 * failed (already reported)
 */
export func gen_value_instance[g: i64, vals: i64, tys: i64] return[i64] {
    @unsafe {
        expr before = zork_error_count[];
        expr clone  = quote_clone[g, 0, 0, 0];
        // gen[T] with only generics: the arguments are theirs
        if[node_f[clone] != 0 && node_c[clone] == 0] {
            mut gp: i64 = node_f[clone];
            mut gi: i64 = 0;
            limit[gp != 0] {
                node_set_ty[gp, deref[bitcast[tys +% gi *% 8, rawptr], i64]];
                set gi += 1;
                set gp = node_next[gp];
            };
        } else {
            expr ghead                             = fe_alloc[8];
            expr vhead                             = fe_alloc[8];
            set deref[bitcast[ghead, rawptr], i64] = node_f[clone];
            mut p: i64                             = node_c[clone];
            mut i: i64                             = 0;
            mut j: i64                             = 0;
            limit[p != 0] {
                expr pn = node_next[p];
                expr ty = deref[bitcast[tys +% i *% 8, rawptr], i64];
                node_set_next[p, 0];
                if[ty != 0 && gen_is_type_param[p] == 1] {
                    node_set_ty[p, ty];
                    list_append[ghead, p];
                } else {
                    expr v                                          = deref[bitcast[vals +% i *% 8, rawptr], i64];
                    set deref[bitcast[vals +% j *% 8, rawptr], i64] = v;
                    set j += 1;
                    list_append[vhead, p];
                };
                set p = pn;
                set i += 1;
            };
            node_set_f[clone, deref[bitcast[ghead, rawptr], i64]];
            node_set_c[clone, deref[bitcast[vhead, rawptr], i64]];
        };
        expr gs   = node_symbol[g];
        expr isym = sym_new[SK_FUNC, node_a[clone], node_b[clone], 0, clone];
        if[sym_some[gs]] {
            set isym.module = gs.module;
        };
        node_set_symbol[clone, isym];
        expr save_binds = gget_G_gbinds[];
        gset_G_gbinds[node_f[clone]];
        set isym.ty = as_ty[func_signature[clone, 0]];
        gset_G_gbinds[save_binds];
        gen_check[clone];
        if[zork_error_count[] != before] {
            return 0;
        };
        return clone;
    };
}

// may parameter p of a generator be a type parameter (`: type`, or
// untyped when its argument names a type)?
export func gen_is_type_param[p: i64] return[i64] {
    expr tn = node_c[p];
    if[tn == 0] {
        return 1;
    };
    if[node_kind[tn] == N_IDENT && range_is[node_a[tn], node_b[tn], "type"] == 1] {
        return 1;
    };
    return 0;
}

/*
 * an instance of generator g for one call (book 22.8): a fresh copy whose
 * generics are bound to the call's type arguments targs, and whose type
 * parameters written among the value parameters (gen[T], gen[T: type])
 * are bound to the types their arguments name and become generics too.
 * G_gen_vargs gets the arguments left for the value parameters.
 */
export func gen_make_instance[g: i64, call: i64, targs: i64, vargs: i64] return[i64] {
    @unsafe {
        expr clone = quote_clone[g, 0, 0, 0];
        if[node_f[clone] != 0] {
            mut ta: i64 = targs;
            mut va: i64 = vargs;
            if[ta == 0 && node_c[clone] == 0] {
                // gen[T] with only generics: the one argument list is theirs
                set ta = va;
                set va = 0;
            };
            if[bind_generics[clone, type_args[ta], call] == 0] {
                return 0;
            };
            set G_gen_vargs = va;
        } else {
            set G_gen_vargs = vargs;
        };
        // value parameters that are types: generics bound to their types
        expr ghead                             = fe_alloc[8];
        expr vhead                             = fe_alloc[8];
        expr ahead                             = fe_alloc[8];
        set deref[bitcast[ghead, rawptr], i64] = node_f[clone];
        mut p: i64                             = node_c[clone];
        mut a: i64                             = G_gen_vargs;
        limit[p != 0] {
            expr pn     = node_next[p];
            mut an: i64 = 0;
            if[a != 0] {
                set an = node_next[a];
            };
            node_set_next[p, 0];
            if[a != 0] {
                node_set_next[a, 0];
            };
            if[a != 0 && node_kind[a] == N_ARRAYLIT && (node_flags[a] & F_QUOTE) != 0] {
                // a repetition of an extension (22.17): array[code, n]
                node_set_ty[p, ty_array[ty_code[], count_args[node_a[a]]]];
                list_append[vhead, p];
                list_append[ahead, a];
            } elif[a != 0 && gen_is_type_param[p] == 1 && (node_c[p] != 0 || is_type_value[a] == 1)] {
                node_set_ty[p, concrete_type[resolve_type[a], a, "A type argument"]];
                list_append[ghead, p];
            } else {
                list_append[vhead, p];
                list_append[ahead, a];
            };
            set p = pn;
            set a = an;
        };
        node_set_f[clone, deref[bitcast[ghead, rawptr], i64]];
        node_set_c[clone, deref[bitcast[vhead, rawptr], i64]];
        set G_gen_vargs = deref[bitcast[ahead, rawptr], i64];
        expr gs         = node_symbol[g];
        expr isym       = sym_new[SK_FUNC, node_a[clone], node_b[clone], 0, clone];
        if[sym_some[gs]] {
            set isym.module = gs.module;
        };
        node_set_symbol[clone, isym];
        expr save_binds = gget_G_gbinds[];
        gset_G_gbinds[node_f[clone]];
        set isym.ty = as_ty[func_signature[clone, 0]];
        gset_G_gbinds[save_binds];
        // the signature leaves a generator's parameters untyped: a
        // repetition's array type is this call's own
        mut rp: i64 = node_c[clone];
        mut ra: i64 = G_gen_vargs;
        limit[rp != 0 && ra != 0] {
            if[node_kind[ra] == N_ARRAYLIT && (node_flags[ra] & F_QUOTE) != 0] {
                node_set_ty[rp, ty_array[ty_code[], count_args[node_a[ra]]]];
            } else {
                node_set_ty[rp, 0];
            };
            set rp = node_next[rp];
            set ra = node_next[ra];
        };
        return clone;
    };
}

mut G_gen_vargs: i64  = 0;
mut G_gen_derive: i64 = 0; // 1: the call is a derive (its provenance says so)

export func gset_G_gen_derive[v: i64] {
    set G_gen_derive = v;
}

/*
 * the code a call of generator g makes (book 22.8): an instance for the
 * call, checked, and run on its value arguments. The node (a list for
 * declarations), or 0 when it failed (already reported). G_gen_cat gets
 * the code's category (1 expression, 2 declarations, 3 statements).
 */
export func gen_call_code[g: i64, call: i64, targs: i64, vargs: i64] return[i64] {
    set G_gen_cat = 0;
    // the code a generator makes is checked where it lands (splice_call),
    // so a generator that makes a call of itself never ends on its own. Expansion
    // nests this deep at most (it overflowed sigc's stack before)
    if[G_gen_depth >= MAX_GEN_DEPTH] {
        zork_ref["22.15"];
        sem_err[
            "S053",
            call,
            msg_name[
                "Generator '",
                node_a[g],
                node_b[g],
                "' expands into more nested generator calls than the limit (256)",
            ],
        ];
        return 0;
    };
    return gen_call_code_at[g, call, targs, vargs];
}

const MAX_GEN_DEPTH: i64 = 256;
mut G_gen_depth: i64     = 0;

// code a generator made is being checked (splice_call): the calls of
// generators in it nest one level deeper
export func gen_nest[d: i64] {
    set G_gen_depth +%= d;
}

func gen_call_code_at[g: i64, call: i64, targs: i64, vargs: i64] return[i64] {
    // the module the code is for: @decls[] and @syntax read it, even
    // while the generator is checked in its own module
    expr save_target = G_gen_target;
    set G_gen_target = cur_module[];
    expr made        = gen_call_code_in[g, call, targs, vargs];
    set G_gen_target = save_target;
    return made;
}

mut G_gen_target: i64 = 0;

// the module a running generator's code is for
export func gen_target_module[] return[i64] {
    return G_gen_target;
}

func gen_call_code_in[g: i64, call: i64, targs: i64, vargs: i64] return[i64] {
    expr before = zork_error_count[];
    expr fn     = gen_make_instance[g, call, targs, vargs];
    if[fn == 0 || zork_error_count[] != before] {
        return 0;
    };
    expr args = G_gen_vargs;
    gen_check[fn];
    if[zork_error_count[] != before] {
        return 0;
    };
    mut who: cstr = "generator '";
    if[G_gen_derive == 1] {
        set who = "derive '";
    };
    expr prov = ctx_provenance[msg_name[who, node_a[g], node_b[g], "'"], call, PH_SEMANTIC];
    if[cte_generate[fn, args, prov, call] == 0] {
        return 0;
    };
    expr v = cte_result[];
    if[cv_code_cat[v] == 0] {
        zork_ref["22.15"];
        sem_err[
            "S062",
            call,
            msg_name["Generator '", node_a[g], node_b[g], "' returned a value that is not code"],
        ];
        return 0;
    };
    set G_gen_cat = cv_code_cat[v];
    if[G_gen_cat == CODE_DECLS] {
        // declarations belong to the module they land in: its name
        // prefixes their symbols, and their free names resolve there.
        // Their inner nodes keep the generator's source, for positions
        mut d: i64 = cv_code_node[v];
        limit[d != 0] {
            node_set_src[d, cur_module[]];
            set d = node_next[d];
        };
    };
    if[G_gen_cat == CODE_INPLACE] {
        // @syntax[x] returned: x itself was changed, in place
        set G_gen_cat = CODE_DECLS;
        return 0;
    };
    return cv_code_node[v];
}

mut G_gen_cat: i64 = 0;

export func gget_G_gen_cat[] return[i64] {
    return G_gen_cat;
}

// ── code values: @syntax, fields and methods (book 22.7) ────────────────

// @syntax[x] in a generator: x (a parameter holding a declaration's name,
// or the name itself) as code
export func check_syntax_value[n: i64, args: i64] return[i64] {
    if[args == 0 || node_next[args] != 0] {
        zork_ref["22.15"];
        sem_err["S062", n, "@syntax takes one declaration"];
        return set_ty[n, ty_error[]];
    };
    if[node_kind[args] == N_IDENT] {
        expr s = lookup[node_a[args], node_b[args], gget_G_fn_mark[]];
        if[sym_some[s] && s.kind == SK_PARAM] {
            check_expr[args, 0];
        };
    };
    node_set_f[n, AK_CODE];
    return set_ty[n, ty_code[]];
}

// the fields of a code value: kind, name (str); a field's type (a type value),
// offset and size (i64)
export func check_code_field[n: i64, name: i64, nlen: i64] return[i64] {
    if[range_is[name, nlen, "kind"] == 1 || range_is[name, nlen, "name"] == 1] {
        node_set_f[n, AK_CODE];
        return set_ty[n, ty_named[TN_STR]];
    };
    if[range_is[name, nlen, "type"] == 1] {
        // a field's type is a type value (22.15.6): t == num, t.family
        node_set_f[n, AK_CODE];
        return set_ty[n, ty_named[TN_TYPE]];
    };
    if[range_is[name, nlen, "offset"] == 1 || range_is[name, nlen, "size"] == 1] {
        node_set_f[n, AK_CODE];
        return set_ty[n, ty_named[TN_I64]];
    };
    zork_ref["22.7"];
    sem_err[
        "S006",
        n,
        msg_name[
            "A code value has no field '",
            name,
            nlen,
            "' (it has kind, name, type, offset, size, add_attribute)",
        ],
    ];
    return set_ty[n, ty_error[]];
}

// is call n a method call on a code value?
export func is_code_method_call[n: i64] return[i64] {
    expr mb = apply_callee[n];
    expr ot = check_expr[member_object[mb], 0];
    if[ot != 0 && as_ty[ot].kind == TY_CODE] {
        return 1;
    };
    return 0;
}

// c.add_attribute[#[a]]: the declaration c refers to gets attribute a
export func check_code_method[n: i64] return[i64] {
    expr mb = apply_callee[n];
    expr at = apply_args[n];
    expr mk = parser_method_kind[member_name[mb], member_name_len[mb]];
    if[mk != 0] {
        // a parser cursor's method (22.17.1)
        mut a: i64 = at;
        limit[a != 0] {
            check_expr[a, ty_named[TN_STR]];
            set a = node_next[a];
        };
        node_set_f[n, AK_CODE];
        if[mk == 1] {
            return set_ty[n, ty_code[]];
        };
        if[mk == 2] {
            return set_ty[n, ty_named[TN_BOOL]];
        };
        return set_ty[n, ty_void[]];
    };
    if[range_is[member_name[mb], member_name_len[mb], "add_attribute"] == 0] {
        zork_ref["22.7"];
        sem_err[
            "S006",
            n,
            msg_name[
                "A code value has no method '",
                member_name[mb],
                member_name_len[mb],
                "' (it has add_attribute)",
            ],
        ];
        return set_ty[n, ty_error[]];
    };
    if[at == 0 || node_kind[at] != N_ATTR || attribute_flag[node_a[at], node_b[at]] == 0] {
        zork_ref["22.7"];
        zork_reason["attribute-arg"];
        sem_err[
            "S006",
            n,
            "add_attribute takes an attribute such as #[pure], #[readonly], #[isolated], #[unchecked]",
        ];
        return set_ty[n, ty_error[]];
    };
    node_set_f[n, AK_CODE];
    return set_ty[n, ty_void[]];
}

// ── splicing into a body (book 22.15.3) ─────────────────────────────────

// the generator declaration a call names (gen[...], gen[T][...],
// @insert[gen[...]]), or 0. G_gen_targs / G_gen_call get its type
// arguments and the call itself
export func gen_call_target[x: i64] return[i64] {
    if[x == 0 || node_kind[x] != N_APPLY] {
        return 0;
    };
    mut callee: i64 = apply_callee[x];
    if[node_kind[callee] == N_ATNAME && range_is[node_a[callee], node_b[callee], "@insert"] == 1] {
        return gen_call_target[apply_args[x]];
    };
    set G_gen_targs = 0;
    set G_gen_call  = x;
    if[node_kind[callee] == N_APPLY] {
        set G_gen_targs = apply_args[callee];
        set callee      = apply_callee[callee];
    };
    return gen_resolve[callee];
}

mut G_gen_targs: i64 = 0;
mut G_gen_call: i64  = 0;

/*
 * a statement that is a generator call: the generator runs once, and its
 * statements replace the statement (1: s is now the first of them, to be
 * checked again); an expression takes the call's place in it (0: check s
 * as it is now). Declarations here are S109.
 */
export func gen_stmt_splice[s: i64] return[i64] {
    @unsafe {
        expr x = node_a[s];
        expr g = gen_call_target[x];
        if[g == 0] {
            return 0;
        };
        expr call  = G_gen_call;
        expr made  = gen_call_code[g, call, G_gen_targs, apply_args[call]];
        expr cat   = G_gen_cat;
        expr after = node_next[s];
        if[cat == CODE_EXPR] {
            // an expression: it is the statement's expression
            node_set_a[s, cstr_at[made]];
            return 0;
        };
        if[cat == CODE_DECLS && made != 0] {
            zork_ref["22.15"];
            sem_err[
                "S109",
                call,
                msg_name["Generator '", node_a[g], node_b[g], "' made declarations where statements go"],
            ];
        };
        if[cat != CODE_STMTS || made == 0] {
            // nothing (failed and reported, or a declaration changed in
            // place): an empty block stands in
            set deref[bitcast[s, rawptr], i64] = N_BLOCK;
            node_set_a[s, cstr_at[0]];
            return 1;
        };
        mut last: i64 = made;
        limit[node_next[last] != 0] {
            set last = node_next[last];
        };
        expr second = node_next[made];
        node_copy[s, made];
        if[second == 0] {
            node_set_next[s, after];
        } else {
            node_set_next[s, second];
            node_set_next[last, after];
        };
        return 1;
    };
}

// @fields[T] (book 22.15.5): an array of code values, one per field of
// store T, each referring to the field (its name, type, offset, size)
export func check_fields_value[n: i64, args: i64] return[i64] {
    expr t = resolve_type[args];
    if[as_ty[t].kind != TY_STORE || as_ty[t].c == 0] {
        sem_actual[t];
        zork_ref["22.15"];
        sem_err[
            "S007",
            args,
            msg_types["@fields needs a store, not ", t, "", ty_void[], ""],
        ];
        return set_ty[n, ty_error[]];
    };
    expr d       = as_ty[t].c;
    mut cnt: i64 = 0;
    mut m: i64   = node_c[d];
    limit[m != 0] {
        if[node_kind[m] == N_FIELD] {
            set cnt += 1;
        };
        set m = node_next[m];
    };
    node_set_e[n, d];
    node_set_f[n, AK_CODE];
    return set_ty[n, ty_array[ty_code[], cnt]];
}

// syntax ... => G; (book 22.17): G is a generator of the module
export func ext_check_decl[x: i64] {
    expr gn = node_e[x];
    if[gn == 0] {
        return;
    };
    expr g = module_decl[node_a[gn], node_b[gn]];
    if[gen_is_generator[g] == 0] {
        zork_ref["22.17"];
        sem_err[
            "S062",
            gn,
            msg_name[
                "syntax ... => '",
                node_a[gn],
                node_b[gn],
                "': the form expands through a generator of this module",
            ],
        ];
    };
}

/*
 * the generator declaration callee names (book 22.15): g in this module,
 * g imported with use[g from m] (followed through the alias), or m::g
 * (an imported module's export, whose interface keeps the body); 0 when
 * it names no generator. Imports are known from pass 2 on.
 */
export func gen_resolve[callee: i64] return[i64] {
    mut s: ptr[symbol] = sym_none[];
    if[node_kind[callee] == N_IDENT] {
        expr d = module_decl[node_a[callee], node_b[callee]];
        if[gen_is_generator[d] == 1] {
            return d;
        };
        set s = lookup[node_a[callee], node_b[callee], gget_G_fn_mark[]];
    } elif[node_kind[callee] == N_MEMBER && (node_flags[callee] & F_PATH) != 0] {
        expr ns = path_namespace[member_object[callee]];
        if[ns != 0] {
            set s = module_export[
                as_sym[ns].aux,
                cstr_at[member_name[callee]],
                member_name_len[callee],
            ];
        };
    };
    limit[sym_some[s] && s.kind == SK_ALIAS] {
        set s = as_sym[s.aux];
    };
    if[!sym_some[s] || s.kind != SK_FUNC] {
        return 0;
    };
    expr g = s.decl;
    if[gen_is_generator[g] == 1] {
        return g;
    };
    return 0;
}

// is callee (or the callee of gen[T][...]) a path or an imported name, so
// that its generator is known only once imports are (pass 2)?
export func gen_callee_is_foreign[call: i64] return[i64] {
    mut c: i64 = apply_callee[call];
    if[node_kind[c] == N_APPLY] {
        set c = apply_callee[c];
    };
    if[node_kind[c] == N_MEMBER] {
        return 1;
    };
    if[node_kind[c] == N_IDENT && gen_is_generator[module_decl[node_a[c], node_b[c]]] == 0] {
        return 1;
    };
    return 0;
}

// declarations injected during pass 4, before the pass reaches them:
// passes 1-3 for the n of them (pass 4 then reaches them, and pass 5
// checks them with the rest)
export func gen_catch_up[items: i64, n: i64] {
    expr m         = cur_module[];
    mut which: i64 = 1;
    limit[which <= 3][which +%= 1] {
        mut x: i64 = items;
        mut i: i64 = 0;
        limit[x != 0 && i < n][i +%= 1] {
            set_cur_module[m];
            sema_pass_item[x, which, m];
            set x = node_next[x];
        };
    };
    set_cur_module[m];
}

// the text a callee is written with (g, or the member name of m::g)
export func gen_callee_text[c: i64] return[i64] {
    if[node_kind[c] == N_MEMBER] {
        return member_name[c];
    };
    return node_a[c];
}

export func gen_callee_len[c: i64] return[i64] {
    if[node_kind[c] == N_MEMBER] {
        return member_name_len[c];
    };
    return node_b[c];
}

/*
 * the methods of a parser cursor (book 22.17.1): 1 those that parse and
 * return code (ident expr block type stmt), 2 the tests (at at_word
 * done), 3 those that consume a token (expect expect_word); 0 otherwise
 */
export func parser_method_kind[p: i64, n: i64] return[i64] {
    if[range_is[p, n, "ident"] == 1 || range_is[p, n, "expr"] == 1 || range_is[p, n, "block"] == 1] {
        return 1;
    };
    if[range_is[p, n, "type"] == 1 || range_is[p, n, "stmt"] == 1] {
        return 1;
    };
    if[range_is[p, n, "at"] == 1 || range_is[p, n, "at_word"] == 1 || range_is[p, n, "done"] == 1] {
        return 2;
    };
    if[range_is[p, n, "expect"] == 1 || range_is[p, n, "expect_word"] == 1] {
        return 3;
    };
    return 0;
}

// ── type values and type construction (book 22.15.6) ────────────────────

// does expression n name a type (a type name, a generic parameter, or a
// type constructor such as int[...], ptr[T], array[T, n])?
export func gen_is_type_expr[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    expr k = node_kind[n];
    if[k == N_IDENT] {
        expr s = lookup[node_a[n], node_b[n], gget_G_fn_mark[]];
        if[sym_some[s] && s.kind != SK_STORE && s.kind != SK_TYPE] {
            return 0;
        };
        if[gbind_find[node_a[n], node_b[n]] != 0] {
            return 1;
        };
        if[range_is[node_a[n], node_b[n], "num"] == 1 || range_is[node_a[n], node_b[n], "word"] == 1] {
            return 1;
        };
    };
    if[k == N_APPLY && node_f[n] != 0] {
        // already checked as something else
        return 0;
    };
    return is_type_value[n];
}

// a type as a value: a name is resolved now; a constructed type when the
// generator runs, its arguments the generator's values then
export func check_type_value[n: i64] return[i64] {
    // the resolved type is kept in d (e is a symbol for other passes)
    if[node_kind[n] == N_IDENT] {
        node_set_d[n, resolve_type[n]];
    } else {
        node_set_d[n, 0];
    };
    node_set_f[n, AK_CODE];
    return set_ty[n, ty_named[TN_TYPE]];
}

// t.name / .kind / .family (str), .size / .align / .bits / .len (i64),
// .signed, .elem (a type)
export func check_type_field[n: i64, name: i64, nlen: i64] return[i64] {
    node_set_f[n, AK_CODE];
    if[range_is[name, nlen, "name"] == 1 || range_is[name, nlen, "kind"] == 1 || range_is[name, nlen, "family"] == 1] {
        return set_ty[n, ty_named[TN_STR]];
    };
    if[range_is[name, nlen, "size"] == 1 || range_is[name, nlen, "align"] == 1 || range_is[name, nlen, "bits"] == 1 || range_is[name, nlen, "len"] == 1] {
        return set_ty[n, ty_named[TN_I64]];
    };
    if[range_is[name, nlen, "elem"] == 1] {
        return set_ty[n, ty_named[TN_TYPE]];
    };
    if[range_is[name, nlen, "signed"] == 1] {
        return set_ty[n, ty_named[TN_BOOL]];
    };
    zork_ref["22.15.6"];
    sem_err[
        "S006",
        n,
        msg_name[
            "A type value has no field '",
            name,
            nlen,
            "' (it has name, kind, family, size, align, bits, signed, elem, len)",
        ],
    ];
    return set_ty[n, ty_error[]];
}

// @field[name, T]: name a str (or a name's code), T a type value or code
export func check_field_value[n: i64, args: i64] return[i64] {
    if[args == 0 || node_next[args] == 0 || node_next[node_next[args]] != 0] {
        zork_ref["22.15"];
        sem_err["S062", n, "@field takes a name and a type: @field[\"x\", i64]"];
        return set_ty[n, ty_error[]];
    };
    check_expr[args, ty_named[TN_STR]];
    check_expr[node_next[args], 0];
    node_set_f[n, AK_CODE];
    return set_ty[n, ty_code[]];
}

// make_store[name, fields] (fields: @field code joined with ++) /
// make_enum[name, names] (names: an array of str, or names' code)
export func check_make_value[n: i64] return[i64] {
    expr a = apply_args[n];
    if[a == 0 || node_next[a] == 0 || node_next[node_next[a]] != 0] {
        zork_ref["22.15"];
        sem_err["S062", n, "make_store / make_enum in a generator take a name and their members"];
        return set_ty[n, ty_error[]];
    };
    check_expr[a, ty_named[TN_STR]];
    check_expr[node_next[a], 0];
    node_set_f[n, AK_CODE];
    return set_ty[n, ty_code[]];
}

// S111: make_store / make_enum written without the @ of compile-time Sigma
export func old_make_name[c: i64] {
    expr b = buf_new[64];
    buf_cstr[b, "Write @"];
    buf_mem[b, node_a[c], node_b[c]];
    buf_cstr[b, ": the type constructors of compile-time Sigma are spelled with @."];
    zork_ref["22.5.1"];
    zork_fix[cstr_at[buf_cstr_copy[b]]];
    sem_err["S111", c, msg_name["'", node_a[c], node_b[c], "' is written with its @"]];
}
