/*
 * features/functions/check — signatures, calls and the entry point.
 *
 * Builds a function's signature, checks its body (check_function), infers
 * return types, matches call arguments to parameters (check_apply and friends),
 * and applies the rules for `main` (book 18.4).
 */

use[
    AK_CALL,
    AK_DROP,
    AK_FUNCREF,
    AK_IN,
    AK_INDEX,
    AK_LEN,
    AK_MODREF,
    AK_OLD,
    AK_OPCALL,
    AK_OUT,
    AK_PANIC,
    AK_PRINT,
    AK_RTCALL,
    AK_SCAN,
    AK_SIZEOF,
    AK_SWAP,
    AK_TAKE,
    AK_TYPEAPP,
    AK_VARIANT,
    F_CALLEE,
    F_COMPTIME,
    F_EFFECT,
    F_FOREIGN,
    F_INTERNC,
    F_ISOLATED,
    F_MACRO,
    F_NOCHECK,
    F_PATH,
    F_PURE,
    F_RAW,
    F_RAWBODY,
    F_UNSAFE,
    F_UNSAFE_FFI,
    F_VARIADIC,
    OPT_LIBRARY,
    PH_SEMANTIC,
    SF_BYREF,
    SF_CHECKED,
    SF_GENERIC,
    SK_FUNC,
    SK_LOCAL,
    SK_OP,
    SK_PARAM,
    SK_STORE,
    SLEN,
    SNAME,
    TN_BOOL,
    TN_I64,
    TN_NS,
    TN_NULL,
    TN_RAWPTR,
    TN_STR,
    TN_TYPE,
    TN_U64,
    TN_U8,
    TN_ULIT,
    TOK_SIZE,
    TYPE_SIZE,
    TY_ARRAY,
    TY_BOOL,
    TY_CHAR,
    TY_CLOSURE,
    TY_CSTR,
    TY_ERROR,
    TY_FUNC,
    TY_INT,
    TY_META,
    TY_PTR,
    TY_RAWPTR,
    TY_SLICE,
    TY_STORE,
    TY_STR,
    TY_TUPLE,
    TY_TYPE,
    TY_UNION,
    TY_VOID,
    T_COLON,
    T_IDENT,
    T_LBRACE,
    T_LBRACK,
    from defs
];
use[KW_RETURN, N_APPLY, N_ATNAME, N_FUNC, N_IDENT, N_MEMBER, N_NAMEDARG, N_OPDECL, N_RANGE from syntax];
use[buf_cstr, buf_cstr_copy, buf_int, buf_mem, buf_new, cstr_at, fe_alloc, fe_copy, opt_on, range_is, str_of from rt];
use[
    node_a,
    node_b,
    node_binding,
    node_c,
    node_clone,
    node_con,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_pos,
    node_set_b,
    node_set_binding,
    node_set_e,
    node_set_f,
    node_set_flags,
    node_set_next,
    node_set_ty,
    node_src,
    node_symbol,
    node_toki,
    node_tokn,
    node_toks,
    node_ty,
    from node
];
use[as_sym, as_tok, as_ty, sym_h, sym_none, sym_some, ty_h from records];
use[
    zork_callee,
    zork_choices,
    zork_edit,
    zork_expected,
    zork_param,
    zork_reason,
    zork_ref,
    zork_suggestion,
    from sigma::zork::context
];
use[zork_source_indent, zork_source_line from sigma::zork::render];
use[zork_error_count from sigma::zork::zork];
use[
    assignable,
    ty_code,
    ty_cons,
    ty_default,
    ty_error,
    ty_func_eff,
    ty_is_int,
    ty_name,
    ty_named,
    ty_void,
    from sigma::compiler::infrastructure::types::database
];
use[meta_member from sigma::compiler::meta::types::family];
use[union_find_named, union_find_type from sigma::compiler::infrastructure::types::unions];
use[
    global_find,
    lookup,
    scope_fit_count,
    scope_fit_get,
    scope_mark,
    scope_reset,
    from sigma::compiler::infrastructure::types::scope
];
use[
    check_block_stmts,
    gget_G_fn_ret,
    gset_G_fn_ret,
    gset_G_loop,
    gset_G_ret_deduced,
    from sigma::compiler::infrastructure::sema::statements
];
use[gget_G_in_post, gget_G_nslot, gset_G_nslot, sema_ensure_checked from sigma::compiler::core::hooks];
use[gget_G_modmode, gget_G_unit from sigma::compiler::infrastructure::sema::modules];
use[
    msg_name,
    msg_types,
    node_name_is,
    sem_actual,
    sem_err,
    sem_types,
    sem_warn,
    from sigma::compiler::infrastructure::sema::report
];
use[
    ctx_depth,
    ctx_enter_named,
    ctx_enter_part,
    ctx_enter_part_named,
    ctx_leave,
    from sigma::compiler::infrastructure::context::scope
];
use[
    check_bitcast,
    check_view,
    check_volatile,
    in_unsafe,
    mark_isolated_args,
    ty_bearing,
    from sigma::compiler::features::ownership::check
];
use[raw_body from sigma::compiler::features::asm::check];
use[
    check_contracts,
    gset_G_nsafe,
    index_proven,
    pre_range_facts,
    refine_signature,
    refsym_add,
    rt_refine_code,
    from sigma::compiler::features::contracts::check
];
use[eval_const, gget_G_cv, splice_call from sigma::compiler::features::comptime::check];
use[
    check_code_method,
    gen_checking,
    gen_is_generator,
    gen_resolve,
    is_code_method_call,
    old_make_name,
    from sigma::compiler::features::comptime::generate
];
use[concrete_type from sigma::compiler::meta::ladder::concrete];
use[check_typeof from sigma::compiler::meta::ladder::typeof];
use[
    bound_op_named,
    check_constraint_call,
    generic_callee,
    generic_store_of,
    gget_G_gbinds,
    infer_type_args,
    instantiate_func,
    instantiate_store,
    need_cap,
    type_args,
    from sigma::compiler::features::generics::check
];
use[check_math_builtin from sigma::compiler::features::math::check];
use[check_simd_builtin from sigma::compiler::features::simd::check];
use[int_name_bits, resolve_type from sigma::compiler::features::types::check];
use[zork_lang_call, zork_lang_frame from sigma::compiler::features::zork::check];
use[check_printable, check_scannable from sigma::compiler::features::io::check];
use[
    check_expr,
    check_instance,
    check_intrinsic,
    check_slicing,
    check_value,
    concretize,
    gget_G_fn_mark,
    gget_G_isolated,
    gset_G_fn_mark,
    is_namespace_store_op,
    is_type_expr,
    set_ty,
    from sigma::compiler::features::expressions::check
];
use[check_infer_set, count_types, result_infer_set from sigma::compiler::features::errors::check];
use[check_variant_args from sigma::compiler::features::match::check];
use[block_terminates from sigma::compiler::features::controlflow::check];
use[check_mutable, is_place, new_local from sigma::compiler::features::bindings::check];
use[safety_check_fn from sigma::compiler::features::ownership::safety];
use[profile_check_fn from sigma::compiler::features::profiles::check];
use[profile_bits from sigma::compiler::features::profiles::bits];
use[cte_defer from sigma::compiler::core::hooks];
use[store_members from sigma::compiler::features::declarations::ast];
use[
    apply_args,
    apply_callee,
    apply_set_args,
    apply_set_callee,
    ident_name,
    ident_name_len,
    from sigma::compiler::features::expressions::ast
];
use[
    func_body,
    func_name,
    func_name_len,
    func_params,
    func_ret,
    func_set_params,
    from sigma::compiler::features::functions::ast
];
use[effect_declares, effect_uses_symbol from sigma::compiler::features::effects::infer];

mut G_zork: i64          = 0;
mut G_main: i64          = 0; // the main function symbol
mut G_fn: i64            = 0; // the function or op being checked
mut G_implicit_main: i64 = 0; // no main: the program is a no-op (book 18.4)

export func sema_implicit_main[] return[i64] {
    return G_implicit_main;
}

export func sema_fn_mark[] return[i64] {
    return gget_G_fn_mark[];
}

// main (book 18.4): return[i64] or none; no parameters or (argc, argv);
// not in a functional module (S051); a program without main is valid and
// does nothing: the entry wrapper alone returns 0
export func check_main[] {
    @unsafe {
        if[gget_G_main[] == 0] {
            if[deref[bitcast[gget_G_modmode[], rawptr], i64] != 2 && opt_on[OPT_LIBRARY] == 0 && gget_G_unit[] != 1] {
                set G_implicit_main = 1;
            };
            return;
        };
        expr fn = as_sym[gget_G_main[]].decl;
        if[deref[bitcast[gget_G_modmode[] +% node_src[fn] *% 8, rawptr], i64] == 2] {
            sem_err["S051", fn, "main cannot be defined in a functional module"];
        };
        expr rt = node_ty[fn];
        if[as_ty[rt].kind != TY_VOID && rt != ty_named[TN_I64]] {
            sem_actual[rt];
            zork_reason["main-signature"];
            sem_err[
                "S006",
                fn,
                msg_types["main returns i64 or nothing, not ", rt, "", ty_void[], ""],
            ];
        };
        mut np: i64 = 0;
        mut p: i64  = node_c[fn];
        limit[p != 0] {
            set np += 1;
            set p = node_next[p];
        };
        if[np != 0 && np != 2] {
            zork_reason["main-signature"];
            sem_err["S006", fn, "main takes no parameters or [argc: i64, argv: rawptr[cstr]]"];
        };
        if[np == 2] {
            // the parameters' types are on their symbols (signatures are resolved by now)
            expr s0 = node_binding[node_c[fn]];
            expr s1 = node_binding[node_next[node_c[fn]]];
            if[sym_some[s0] && ty_h[s0.ty] != ty_named[TN_I64]] {
                zork_reason["main-signature"];
                sem_err["S006", fn, "main's first parameter is argc: i64"];
            };
            if[sym_some[s1] && s1.ty.kind != TY_RAWPTR && s1.ty.kind != TY_PTR] {
                zork_reason["main-signature"];
                sem_err["S006", fn, "main's second parameter is argv: rawptr[cstr]"];
            };
        }
    };
}

// is s int, float, bool, str ... written where a parameter name goes?
func is_builtin_scalar_word[s: str] return[i64] {
    return match s {
        "int" => 1,
        "float" => 1,
        "bool" => 1,
        "str" => 1,
        _ => 0,
    };
}

// func_signature(decl, owner store) -> TY_FUNC; parameter symbols are made
// when the body is checked
export func func_signature[n: i64, owner: i64] return[i64] {
    @unsafe {
        // @profile[...] names (book 17.9.3): resolved with the signature
        profile_bits[n];
        mut ret: i64 = ty_void[];
        if[gen_is_generator[n] == 1] {
            // return[expr]: a generator whose @ast result is spliced (22.4)
            node_set_flags[n, node_flags[n] | F_MACRO];
            set ret = ty_code[];
        } elif[func_ret[n] != 0] {
            set ret = resolve_type[func_ret[n]];
        };
        expr head     = fe_alloc[8];
        mut tail: i64 = 0;
        // `...` (C variadics only, book 26.4) ends the list: unlink it
        mut variadic: i64 = 0;
        mut prev: i64     = 0;
        mut vp: i64       = func_params[n];
        limit[vp != 0] {
            if[(node_flags[vp] & F_RAW) != 0 && node_c[vp] == 0 && node_b[vp] == 0] {
                set variadic = 1;
                if[prev == 0] {
                    func_set_params[n, node_next[vp]];
                } else {
                    node_set_next[prev, node_next[vp]];
                };
            } else {
                set prev = vp;
            };
            set vp = node_next[vp];
        };
        if[(node_flags[n] & F_VARIADIC) != 0] {
            set variadic = 1;
        };
        refine_signature[n];
        mut p: i64 = func_params[n];
        limit[p != 0] {
            mut pt: i64 = ty_error[];
            if[(node_flags[n] & F_MACRO) != 0] {
                // a generator's parameters are names for splicing (book 22.8)
            } elif[node_c[p] != 0] {
                set pt = concrete_type[resolve_type[node_c[p]], p, "A parameter"];
            } elif[int_name_bits[node_a[p], node_b[p]] > 0 || is_builtin_scalar_word[str_of[node_a[p], node_b[p]]] == 1] {
                // pred nonneg[i64]: a type where the parameter's name goes
                zork_reason["param-form"];
                sem_err[
                    "S006",
                    p,
                    msg_name[
                        "Parameter '",
                        node_a[p],
                        node_b[p],
                        "' is a type, not a name: parameters are written name: T (pred nonneg[x: i64] = x >= 0)",
                    ],
                ];
            } else {
                zork_reason["param-form"];
                sem_err["S006", p, msg_name["Parameter '", node_a[p], node_b[p], "' needs a type"]];
            };
            node_set_ty[p, pt];
            expr cell = ty_cons[pt, 0];
            if[tail == 0] {
                set deref[bitcast[head, rawptr], i64] = cell;
            } else {
                set as_ty[tail].b = cell;
            };
            set tail = cell;
            set p    = node_next[p];
        };
        node_set_ty[n, ret];
        if[variadic == 1] {
            if[(node_flags[n] & F_FOREIGN) == 0] {
                zork_ref["26.4"];
                sem_err["S059", n, "Only foreign C functions can be variadic"];
            };
            node_set_flags[n, node_flags[n] | F_VARIADIC];
            // its own copy: TB = 1 marks the variadic tail
            expr vt = fe_alloc[TYPE_SIZE];
            fe_copy[vt, ty_func_eff[deref[bitcast[head, rawptr], i64], ret, 0], TYPE_SIZE];
            set as_ty[vt].b = 1;
            return vt;
        };
        mut eff: i64 = 0;
        if[(node_flags[n] & F_PURE) != 0] {
            set eff = 1;
        } elif[(node_flags[n] & F_ISOLATED) != 0] {
            set eff = 3;
        };
        return ty_func_eff[deref[bitcast[head, rawptr], i64], ret, eff];
    };
}

// check the arguments of a call against a TY_FUNC parameter list
// (skip = 1 when the first parameter is the store instance)
// check_call_args: the construct is on the sema context stack for Zork while checked
export func check_call_args[n: i64, fty: i64, args: i64, skip: i64] {
    mut pd: i64 = ctx_depth[];
    expr cal    = apply_callee[n];
    if[cal != 0 && node_kind[cal] == N_IDENT] {
        set pd = ctx_enter_part_named[
            PH_SEMANTIC,
            "an argument of the call to",
            ident_name[cal],
            ident_name_len[cal],
        ];
    } else {
        set pd = ctx_enter_part[PH_SEMANTIC, "an argument of the call"];
    };
    check_call_args_in[n, fty, args, skip];
    ctx_leave[pd];
}

/*
 * the locals that fit a parameter of type want, for Zork (ZIL's GWIM: with
 * one key held, UNLOCK DOOR says "(with the brass key)"). One fits: it is the
 * suggestion, and when the argument a is a name, an edit swaps it in. Two or
 * three: their names are the choices. None, or more: nothing is said.
 */
func zork_fitting[a: i64, want: i64] {
    expr n = scope_fit_count[want];
    if[n == 1] {
        expr s  = scope_fit_get[0];
        expr sp = deref_i64[s +% SNAME];
        expr sl = deref_i64[s +% SLEN];
        zork_suggestion[sp, sl];
        if[a != 0 && node_kind[a] == N_IDENT] {
            expr sb = buf_new[sl +% 1];
            buf_mem[sb, sp, sl];
            zork_edit[node_pos[a], node_pos[a] +% node_b[a], cstr_at[buf_cstr_copy[sb]], 1];
        };
        return;
    };
    if[n < 2 || n > 3] {
        return;
    };
    expr b     = buf_new[64];
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        if[i > 0 && i == n -% 1] {
            buf_cstr[b, " or "];
        } elif[i > 0] {
            buf_cstr[b, ", "];
        };
        // in the order they were declared (the scope lists innermost first)
        expr s = scope_fit_get[n -% 1 -% i];
        buf_cstr[b, "'"];
        buf_mem[b, deref_i64[s +% SNAME], deref_i64[s +% SLEN]];
        buf_cstr[b, "'"];
    };
    zork_choices[buf_cstr_copy[b]];
}

func deref_i64[p: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p, rawptr], i64];
    };
}

// the call whose argument is being checked: its declaration and parameter
mut G_arg_fd: i64 = 0;
mut G_arg_pd: i64 = 0;

// a reporter checking a call's argument (S009 for a read-only value passed
// as a mut slice) names the call: callee, parameter and its frame
export func zork_arg_context[] {
    if[G_arg_fd == 0] {
        return;
    };
    zork_callee[node_a[G_arg_fd], node_b[G_arg_fd]];
    if[G_arg_pd != 0] {
        zork_param[node_a[G_arg_pd], node_b[G_arg_pd]];
        zork_lang_frame[G_arg_fd, node_a[G_arg_pd], node_b[G_arg_pd]];
    };
}

// the function declaration a call names, or 0 (a call through a value)
func call_decl[n: i64] return[i64] {
    expr cal = apply_callee[n];
    if[cal == 0 || (node_kind[cal] != N_IDENT && node_kind[cal] != N_MEMBER)] {
        return 0;
    };
    expr s = node_binding[cal];
    if[!sym_some[s] || (s.kind != SK_FUNC && s.kind != SK_OP)] {
        return 0;
    };
    expr d = s.decl;
    if[d == 0 || node_kind[d] != N_FUNC] {
        return 0;
    };
    return d;
}

func check_call_args_in[n: i64, fty: i64, args: i64, skip: i64] {
    @unsafe {
        mark_isolated_args[n, args, skip];
        mut p: i64 = as_ty[fty].a;
        if[skip == 1 && p != 0] {
            set p = as_ty[p].b;
        };
        // the declaration's parameters, for Zork's frame: names and roles
        expr fd     = call_decl[n];
        mut pd: i64 = 0;
        if[fd != 0] {
            set pd = func_params[fd];
            if[skip == 1 && pd != 0] {
                set pd = node_next[pd];
            };
        };
        mut a: i64  = args;
        mut na: i64 = 0;
        mut np: i64 = 0;
        limit[a != 0] {
            mut pt: i64 = 0;
            if[p != 0] {
                set pt = as_ty[p].a;
            };
            // a report inside the argument may name the call (zork_arg_context)
            expr save_fd = G_arg_fd;
            expr save_pd = G_arg_pd;
            set G_arg_fd = fd;
            set G_arg_pd = pd;
            expr at      = check_value[a, pt];
            set G_arg_fd = save_fd;
            set G_arg_pd = save_pd;
            if[pt != 0 && assignable[at, pt] == 0] {
                sem_types[pt, at];
                if[fd != 0] {
                    zork_callee[node_a[fd], node_b[fd]];
                    if[pd != 0] {
                        zork_param[node_a[pd], node_b[pd]];
                        zork_lang_frame[fd, node_a[pd], node_b[pd]];
                    };
                };
                zork_reason["arg-type"];
                zork_fitting[a, pt];
                sem_err[
                    "S007",
                    a,
                    msg_types["Argument of type ", at, " does not match parameter type ", pt, ""],
                ];
            };
            set na += 1;
            if[p != 0] {
                set p = as_ty[p].b;
            };
            if[pd != 0] {
                set pd = node_next[pd];
            };
            set a = node_next[a];
        };
        mut q: i64 = as_ty[fty].a;
        limit[q != 0] {
            set np += 1;
            set q = as_ty[q].b;
        };
        if[skip == 1 && np > 0] {
            set np -= 1;
        };
        if[as_ty[fty].b == 1 && na >= np] {
            // C variadic: the extra arguments travel in integer registers
            mut xa: i64 = args;
            mut xi: i64 = 0;
            limit[xa != 0] {
                if[xi >= np && node_ty[xa] != 0] {
                    expr xt = ty_default[node_ty[xa]];
                    if[node_ty[xa] != xt] {
                        concretize[xa, xt];
                    };
                    expr xk = deref[bitcast[xt, rawptr], i64];
                    if[xk != TY_INT && xk != TY_BOOL && xk != TY_CHAR && xk != TY_PTR && xk != TY_RAWPTR && xk != TY_CSTR && xk != TY_ERROR] {
                        sem_err[
                            "S059",
                            xa,
                            msg_types[
                                "A variadic C argument must be an integer or a pointer, not ",
                                xt,
                                "",
                                ty_void[],
                                "",
                            ],
                        ];
                    };
                };
                set xi += 1;
                set xa = node_next[xa];
            };
            return;
        };
        if[na < np && fd != 0] {
            // ZIL's ORPHAN: name what is missing ("What do you want to unlock
            // the door with?"), from the first parameter with no argument
            mut mp: i64 = func_params[fd];
            mut mt: i64 = as_ty[fty].a;
            if[skip == 1 && mp != 0 && mt != 0] {
                set mp = node_next[mp];
                set mt = as_ty[mt].b;
            };
            mut k: i64 = 0;
            limit[k < na && mp != 0 && mt != 0][k +%= 1] {
                set mp = node_next[mp];
                set mt = as_ty[mt].b;
            };
            if[mp != 0 && mt != 0] {
                expr mty = as_ty[mt].a;
                zork_callee[node_a[fd], node_b[fd]];
                zork_param[node_a[mp], node_b[mp]];
                zork_lang_frame[fd, node_a[mp], node_b[mp]];
                zork_expected[ty_name[mty]];
                zork_fitting[0, mty];
                zork_reason["arity-missing"];
            };
        };
        if[na != np] {
            expr m = buf_new[64];
            buf_cstr[m, "Expected "];
            buf_int[m, np];
            buf_cstr[m, " arguments, found "];
            buf_int[m, na];
            sem_err["S008", n, cstr_at[buf_cstr_copy[m]]];
        };
    };
}

export func check_apply[n: i64, want: i64] return[i64] {
    @unsafe {
        expr callee = apply_callee[n];
        expr args   = apply_args[n];
        node_set_flags[callee, node_flags[callee] | F_CALLEE];
        if[node_kind[callee] == N_IDENT && (node_name_is[callee, "make_store"] == 1 || node_name_is[callee, "make_enum"] == 1) && !sym_some[lookup[node_a[callee], node_b[callee], gget_G_fn_mark[]]]] {
            // the old spelling (book 22.15.6, S111)
            old_make_name[callee];
            return set_ty[n, ty_error[]];
        };
        if[(node_kind[callee] == N_MEMBER && (node_flags[callee] & F_PATH) != 0) || node_kind[callee] == N_IDENT] {
            // a generator of this or another module (book 22.15)
            expr xg = gen_resolve[callee];
            if[xg != 0] {
                return splice_call[n, xg, want];
            };
        };
        if[gen_checking[] == 1 && node_kind[callee] == N_MEMBER && is_code_method_call[n] == 1] {
            // fn.add_attribute[#[pure]] on a code value (book 22.7)
            return check_code_method[n];
        };
        if[node_kind[callee] == N_IDENT && node_name_is[callee, "typeof"] == 1 && args != 0 && !sym_some[lookup[node_a[callee], node_b[callee], gget_G_fn_mark[]]]] {
            return check_typeof[n, args];
        };
        if[node_kind[callee] == N_IDENT] {
            expr gs = lookup[ident_name[callee], ident_name_len[callee], gget_G_fn_mark[]];
            if[sym_some[gs] && gs.kind == SK_FUNC && gs.decl != 0 && (node_flags[gs.decl] & F_MACRO) != 0] {
                return splice_call[n, gs.decl, want];
            };
            if[!sym_some[gs] && args != 0 && gget_G_gbinds[] != 0 && bound_op_named[callee, count_args[args]] != 0] {
                // add[a, b] under T: Addable (book 16.2.2): the instance's op
                return check_constraint_call[n, want];
            };
        };
        // @widthOf[T], @minVal[T], @maxVal[T], @fits[T][x], @compileLog[...]
        if[node_kind[callee] == N_ATNAME || (node_kind[callee] == N_APPLY && node_kind[node_a[callee]] == N_ATNAME)] {
            expr folded = check_intrinsic[n, want];
            if[folded != 0] {
                return folded;
            };
        };
        if[node_kind[callee] == N_IDENT && args != 0 && !sym_some[lookup[node_a[callee], node_b[callee], gget_G_fn_mark[]]]] {
            if[node_name_is[callee, "volatile_load"] == 1 && node_next[args] == 0] {
                return check_volatile[n, args, 0];
            };
            if[node_name_is[callee, "volatile_store"] == 1 && node_next[args] != 0 && node_next[node_next[args]] == 0] {
                return check_volatile[n, args, 1];
            };
        };
        if[node_kind[callee] == N_IDENT && args != 0 && node_next[args] != 0 && node_next[node_next[args]] == 0 && !sym_some[lookup[node_a[callee], node_b[callee], gget_G_fn_mark[]]]] {
            if[node_name_is[callee, "bitcast"] == 1] {
                return check_bitcast[n, args];
            };
            if[node_name_is[callee, "view"] == 1] {
                return check_view[n, args];
            };
        };
        // old[expr] (book 17.7): the value before the body ran
        if[node_name_is[callee, "old"] == 1 && !sym_some[lookup[node_a[callee], node_b[callee], gget_G_fn_mark[]]] && args != 0] {
            expr ot = check_value[args, want];
            if[gget_G_in_post[] == 0] {
                sem_err["S082", n, "old[...] is only meaningful in a postcondition"];
                return set_ty[n, ot];
            };
            node_set_binding[n, new_local[SK_LOCAL, "old", 3, ot, n, 0]];
            node_set_f[n, AK_OLD];
            return set_ty[n, ot];
        };
        // take[place] / swap[place, v] (book 5.10): move out of memory
        if[node_name_is[callee, "drop"] == 1 && !sym_some[lookup[node_a[callee], node_b[callee], gget_G_fn_mark[]]] && args != 0] {
            // drop[c] (book 31.1.1): give an owned closure's environment back
            expr ct = check_value[args, 0];
            if[node_next[args] != 0] {
                sem_err["S008", n, "drop takes one owned closure"];
            };
            if[as_ty[ct].kind != TY_CLOSURE && as_ty[ct].kind != TY_ERROR] {
                sem_actual[ct];
                sem_err[
                    "S007",
                    args,
                    msg_types["drop takes an owned closure, not ", ct, "", ty_void[], ""],
                ];
            };
            node_set_f[n, AK_DROP];
            return set_ty[n, ty_void[]];
        };
        if[(node_name_is[callee, "take"] == 1 || node_name_is[callee, "swap"] == 1) && !sym_some[lookup[node_a[callee], node_b[callee], gget_G_fn_mark[]]] && args != 0] {
            expr pt = check_value[args, 0];
            if[is_place[args] == 0] {
                zork_reason["place-required"];
                sem_err["S006", args, "take / swap need a place (a field, element, or deref target)"];
            } else {
                check_mutable[args];
            };
            if[node_name_is[callee, "take"] == 1] {
                if[node_next[args] != 0] {
                    sem_err["S008", n, "take takes one place"];
                };
                // what remains is null: the place must have a null
                if[as_ty[pt].kind != TY_PTR && as_ty[pt].kind != TY_RAWPTR && (as_ty[pt].kind != TY_UNION || union_find_type[pt, ty_named[TN_NULL]] == 0) && as_ty[pt].kind != TY_ERROR] {
                    sem_actual[pt];
                    sem_err[
                        "S007",
                        args,
                        msg_types[
                            "take leaves null behind, so the place's type must allow null, not ",
                            pt,
                            "",
                            ty_void[],
                            "",
                        ],
                    ];
                };
                node_set_f[n, AK_TAKE];
            } else {
                expr nv = node_next[args];
                if[nv == 0 || node_next[nv] != 0] {
                    sem_err["S008", n, "swap takes a place and a value"];
                    return set_ty[n, ty_error[]];
                };
                expr vt = check_value[nv, pt];
                if[assignable[vt, pt] == 0] {
                    sem_types[pt, vt];
                    zork_reason["swap-type"];
                    sem_err[
                        "S007",
                        nv,
                        msg_types["swap stores a ", vt, " into a place of type ", pt, ""],
                    ];
                };
                node_set_f[n, AK_SWAP];
            };
            return set_ty[n, pt];
        };
        if[node_kind[callee] == N_IDENT && args != 0 && rt_refine_code[callee] != 0] {
            // __sigma_is_prime[n] / __sigma_is_ascii[s] ...: runtime helpers
            expr rk = rt_refine_code[callee];
            if[rk == 5] {
                // __sigma_mkstr[p, n]: a str viewing n bytes at p (zork glue)
                check_value[args, ty_named[TN_RAWPTR]];
                if[node_next[args] != 0] {
                    check_value[node_next[args], ty_named[TN_I64]];
                };
                node_set_f[n, AK_RTCALL];
                node_set_e[n, rk];
                return set_ty[n, ty_named[TN_STR]];
            };
            if[rk == 1] {
                check_value[args, ty_named[TN_I64]];
            } else {
                check_value[args, ty_named[TN_STR]];
            };
            node_set_f[n, AK_RTCALL];
            node_set_e[n, rk];
            return set_ty[n, ty_named[TN_BOOL]];
        };
        // dot / cross / norm / transpose on mathematical types (book 2.2.3)
        if[node_kind[callee] == N_IDENT && args != 0 && !sym_some[lookup[node_a[callee], node_b[callee], gget_G_fn_mark[]]]] {
            mut mw: i64 = 0;
            if[node_name_is[callee, "dot"] == 1] { set mw = 1; };
            if[node_name_is[callee, "cross"] == 1] { set mw = 2; };
            if[node_name_is[callee, "norm"] == 1] { set mw = 3; };
            if[node_name_is[callee, "transpose"] == 1] { set mw = 4; };
            if[node_name_is[callee, "select"] == 1] { set mw = 5; };
            if[node_name_is[callee, "any"] == 1] { set mw = 6; };
            if[node_name_is[callee, "all"] == 1] { set mw = 7; };
            if[node_name_is[callee, "shuffle"] == 1] { set mw = 8; };
            if[node_name_is[callee, "load"] == 1] { set mw = 9; };
            if[node_name_is[callee, "store"] == 1] { set mw = 10; };
            if[node_name_is[callee, "sum_unordered"] == 1] { set mw = 11; };
            if[node_name_is[callee, "dot_unordered"] == 1] { set mw = 12; };
            if[mw >= 5] {
                // machine-vector builtins (book 2.2.3a)
                return check_simd_builtin[n, mw, args];
            };
            if[mw != 0] {
                return check_math_builtin[n, mw, args];
            };
        };
        // panic[msg] (R012)
        if[node_name_is[callee, "panic"] == 1 && !sym_some[lookup[node_a[callee], node_b[callee], gget_G_fn_mark[]]]] {
            if[args != 0] {
                expr pmt = check_value[args, ty_named[TN_STR]];
                if[as_ty[pmt].kind != TY_STR && as_ty[pmt].kind != TY_ERROR] {
                    sem_err["S007", args, "panic takes a str message"];
                };
            };
            node_set_f[n, AK_PANIC];
            return set_ty[n, ty_void[]];
        };
        // sizeof(T) / sizeof[T]
        if[node_name_is[callee, "len"] == 1 && args != 0 && node_next[args] == 0 && !sym_some[lookup[node_a[callee], node_b[callee], gget_G_fn_mark[]]]] {
            // len[x]: the length of an array, slice, or str (book 10.8.1)
            expr lt = check_value[args, 0];
            expr lk = deref[bitcast[lt, rawptr], i64];
            if[lk != TY_ARRAY && lk != TY_SLICE && lk != TY_STR] {
                if[lk != TY_ERROR] {
                    sem_actual[lt];
                    sem_err[
                        "S007",
                        args,
                        msg_types["len[] needs an array, slice, or str, not ", lt, "", ty_void[], ""],
                    ];
                };
                return set_ty[n, ty_error[]];
            };
            apply_set_callee[n, args];
            node_set_f[n, AK_LEN];
            if[lk == TY_ARRAY] {
                return set_ty[n, ty_named[TN_ULIT]];
            };
            return set_ty[n, ty_named[TN_U64]];
        };
        if[node_name_is[callee, "require_sendable"] == 1] {
            // require_sendable(T): T may cross threads, so it holds no address (book 5.13, S021).
            // Evaluates like sizeof(T); call it as a statement in a generic body.
            expr rt = resolve_type[args];
            if[ty_bearing[rt] == 1] {
                zork_ref["5.13"];
                sem_err[
                    "S021",
                    n,
                    msg_types[
                        "",
                        rt,
                        " is not sendable: it holds an address, so it cannot be shared between threads",
                        ty_void[],
                        "",
                    ],
                ];
            };
            node_set_f[n, AK_SIZEOF];
            node_set_e[n, rt];
            return set_ty[n, ty_named[TN_U64]];
        };
        if[node_name_is[callee, "sizeof"] == 1] {
            expr st = resolve_type[args];
            node_set_f[n, AK_SIZEOF];
            node_set_e[n, st];
            return set_ty[n, ty_named[TN_U64]];
        };
        // Ok[x] / Err[e] / Variant[...] taking their union from the expected type
        if[node_kind[callee] == N_IDENT && want != 0 && as_ty[want].kind == TY_UNION && !sym_some[lookup[node_a[callee], node_b[callee], gget_G_fn_mark[]]]] {
            expr cv = union_find_named[want, ident_name[callee], ident_name_len[callee]];
            if[cv != 0] {
                node_set_e[callee, cv];
                node_set_f[callee, AK_VARIANT];
                node_set_ty[callee, want];
                return check_variant_args[n, cv, want];
            };
        };
        if[node_kind[callee] == N_IDENT && (node_name_is[callee, "Ok"] == 1 || node_name_is[callee, "Err"] == 1) && !sym_some[lookup[node_a[callee], node_b[callee], gget_G_fn_mark[]]]] {
            zork_reason["result-context"];
            sem_err[
                "S006",
                n,
                "Ok[...] / Err[...] need an expected Result type (annotate the binding or return type)",
            ];
            check_args_loose[args];
            return set_ty[n, ty_error[]];
        };
        // a generic function: f[T][args] (explicit) or f[args] (inferred)
        expr gfs = generic_callee[callee];
        if[gfs != 0] {
            expr inferred = infer_type_args[gfs, args, n];
            if[inferred == 0] {
                check_args_loose[args];
                return set_ty[n, ty_error[]];
            };
            expr isym = instantiate_func[gfs, inferred, n];
            if[isym == 0] {
                return set_ty[n, ty_error[]];
            };
            node_set_e[callee, isym];
            effect_uses_symbol[isym, callee];
            node_set_ty[callee, ty_h[as_sym[isym].ty]];
            if[node_kind[callee] == N_MEMBER] {
                node_set_f[callee, AK_MODREF];
            };
        };
        if[node_kind[callee] == N_APPLY && node_a[callee] != 0 && node_kind[node_a[callee]] == N_MEMBER] {
            expr mgs = generic_store_of[apply_callee[callee]];
            if[mgs != 0] {
                // module.box[T][field = v]: a generic store of an imported module
                expr mist = instantiate_store[mgs, type_args[apply_args[callee]], callee];
                if[mist == 0] {
                    check_args_loose[args];
                    return set_ty[n, ty_error[]];
                };
                node_set_e[callee, mist];
                node_set_ty[callee, ty_named[TN_TYPE]];
                return check_instance[n, mist];
            };
        };
        if[node_kind[callee] == N_APPLY && node_a[callee] != 0 && (node_kind[node_a[callee]] == N_IDENT || node_kind[node_a[callee]] == N_MEMBER)] {
            // f[T][args] or module::f[T][args]
            mut egs: i64 = 0;
            if[node_kind[node_a[callee]] == N_IDENT] {
                set egs = sym_h[lookup[node_a[node_a[callee]], node_b[node_a[callee]], gget_G_fn_mark[]]];
            } else {
                set egs = generic_callee[node_a[callee]];
            };
            if[egs != 0 && as_sym[egs].kind == SK_FUNC && (as_sym[egs].flags & SF_GENERIC) != 0] {
                // f[T][args]: explicit type arguments
                expr eisym = instantiate_func[egs, type_args[apply_args[callee]], callee];
                if[eisym == 0] {
                    check_args_loose[args];
                    return set_ty[n, ty_error[]];
                };
                node_set_e[callee, eisym];
                effect_uses_symbol[eisym, callee];
                node_set_f[callee, AK_FUNCREF];
                node_set_ty[callee, ty_h[as_sym[eisym].ty]];
                check_call_args[n, ty_h[as_sym[eisym].ty], args, 0];
                node_set_f[n, AK_CALL];
                return set_ty[n, as_sym[eisym].ty.c];
            };
            if[egs != 0 && as_sym[egs].kind == SK_STORE && (as_sym[egs].flags & SF_GENERIC) != 0] {
                // box[T][field = v]: an instance of the store instance
                expr sist = instantiate_store[egs, type_args[apply_args[callee]], callee];
                if[sist == 0] {
                    check_args_loose[args];
                    return set_ty[n, ty_error[]];
                };
                node_set_e[callee, sist];
                node_set_ty[callee, ty_named[TN_TYPE]];
                return check_instance[n, sist];
            };
        };
        mut ct: i64 = 0;
        if[gfs != 0] {
            set ct = node_ty[callee];
        } else {
            set ct = check_expr[callee, 0];
        };
        expr ck = deref[bitcast[ct, rawptr], i64];
        if[node_kind[callee] == N_MEMBER && node_f[callee] == AK_VARIANT] {
            return check_variant_args[n, node_e[callee], ct];
        };
        if[ck == TY_ERROR] {
            check_args_loose[args];
            return set_ty[n, ty_error[]];
        };
        // io.out[x] / io.out[T][x] / io.print[a, b, ...] / io.in[place] / io.scan[p, q, ...]
        if[node_kind[callee] == N_MEMBER && (node_f[callee] == AK_OUT || node_f[callee] == AK_PRINT || node_f[callee] == AK_IN || node_f[callee] == AK_SCAN)] {
            expr iok = node_f[callee];
            if[args != 0 && node_next[args] == 0 && is_type_expr[args] == 1 && iok == AK_OUT] {
                // io.out[T]: a type argument; the next [x] applies it
                node_set_f[n, AK_TYPEAPP];
                node_set_e[n, resolve_type[args]];
                return set_ty[n, ty_named[TN_NS]];
            };
            if[args == 0] {
                sem_err["S008", n, "io needs at least one value"];
                return set_ty[n, ty_error[]];
            };
            if[node_next[args] != 0 && (iok == AK_OUT || iok == AK_IN)] {
                sem_err[
                    "S008",
                    n,
                    "io.out and io.in take exactly one value (io.print and io.scan take any number)",
                ];
                return set_ty[n, ty_error[]];
            };
            mut ia: i64 = args;
            limit[ia != 0] {
                expr vt = check_value[ia, 0];
                if[iok == AK_OUT || iok == AK_PRINT] {
                    check_printable[ia, vt];
                } else {
                    check_scannable[ia, vt];
                };
                set ia = node_next[ia];
            };
            node_set_f[n, iok];
            if[iok == AK_IN || iok == AK_SCAN] {
                return set_ty[n, ty_named[TN_BOOL]];
            };
            return set_ty[n, ty_void[]];
        };
        if[node_kind[callee] == N_APPLY && node_f[callee] == AK_TYPEAPP] {
            expr want_t = node_e[callee];
            if[args == 0 || node_next[args] != 0] {
                sem_err["S008", n, "io.out takes exactly one value"];
                return set_ty[n, ty_error[]];
            };
            expr vt = check_value[args, want_t];
            if[assignable[vt, want_t] == 0] {
                sem_types[want_t, vt];
                zork_reason["io-out-type"];
                sem_err[
                    "S007",
                    args,
                    msg_types["io.out[", want_t, "] got a value of type ", vt, ""],
                ];
            };
            check_printable[args, want_t];
            node_set_f[n, AK_OUT];
            node_set_e[n, want_t];
            return set_ty[n, ty_void[]];
        };
        // Store[field = v, ...]: an instance
        if[ck == TY_TYPE && (node_kind[callee] == N_IDENT || node_kind[callee] == N_MEMBER) && node_e[callee] != 0 && node_binding[callee].kind == SK_STORE && node_binding[callee].ty.kind == TY_STORE] {
            return check_instance[n, node_e[callee]];
        };
        // a function call
        if[ck == TY_FUNC && result_infer_set[as_ty[ct].c] != 0] {
            // the callee's T!_ set is complete once its body is checked
            expr irs = node_binding[callee];
            if[sym_some[irs] && (irs.kind == SK_FUNC || irs.kind == SK_OP) && irs.decl != 0] {
                sema_ensure_checked[irs.decl];
            };
        };
        if[ck == TY_FUNC && as_ty[as_ty[ct].c].kind == TY_META] {
            // return[num]: the body decides the concrete type (book 1.2)
            expr rs = node_binding[callee];
            if[sym_some[rs] && (rs.kind == SK_FUNC || rs.kind == SK_OP) && rs.decl != 0] {
                sema_ensure_checked[rs.decl];
                set ct = ty_h[rs.ty];
                node_set_ty[callee, ct];
            };
            if[as_ty[as_ty[ct].c].kind == TY_META] {
                sem_err[
                    "S047",
                    n,
                    "The return type of this call is not known yet (a recursive call before any return?)",
                ];
                check_args_loose[args];
                return set_ty[n, ty_error[]];
            };
        };
        if[ck == TY_FUNC] {
            need_cap[callee, 3, n];
            mut skip: i64 = 0;
            if[node_kind[callee] == N_MEMBER && node_f[callee] == AK_OPCALL] {
                set skip = 1;
            };
            if[node_kind[callee] == N_MEMBER && node_f[callee] == AK_FUNCREF && is_namespace_store_op[node_e[callee]] == 1 && count_args[args] +% 1 == count_types[as_ty[ct].a]] {
                // Store.op[args] on a store with no fields: the instance is implicit
                set skip = 1;
                node_set_flags[n, node_flags[n] | F_RAW];
            };
            check_call_args[n, ct, args, skip];
            node_set_f[n, AK_CALL];
            expr cfs = node_binding[callee];
            if[(node_kind[callee] == N_IDENT || node_kind[callee] == N_MEMBER) && sym_some[cfs] && (cfs.kind == SK_FUNC || cfs.kind == SK_OP) && cfs.decl != 0 && (node_flags[cfs.decl] & F_UNSAFE) != 0 && in_unsafe[] == 0] {
                // calling an unsafe function is itself an unsafe-boundary act (book 5.15)
                zork_ref["5.15"];
                zork_reason["unsafe-context"];
                sem_err[
                    "S006",
                    n,
                    msg_name[
                        "Call to unsafe '",
                        node_a[cfs.decl],
                        node_b[cfs.decl],
                        "' outside an unsafe function or @unsafe { } block",
                    ],
                ];
            };
            expr cfs = node_binding[callee];
            if[(node_kind[callee] == N_IDENT || node_kind[callee] == N_MEMBER) && sym_some[cfs] && (cfs.kind == SK_FUNC || cfs.kind == SK_OP) && cfs.decl != 0 && node_con[cfs.decl] != 0] {
                // @zork deprecated[...] on the callee (book 23.21)
                zork_lang_call[n, cfs.decl];
            };
            if[((node_kind[callee] == N_IDENT || node_kind[callee] == N_MEMBER) && sym_some[cfs] && cfs.kind == SK_FUNC && cfs.decl != 0 && (node_flags[cfs.decl] & F_FOREIGN) != 0) && ((node_flags[cfs.decl] & F_INTERNC) == 0 && (gget_G_fn[] == 0 || (node_flags[gget_G_fn[]] & F_UNSAFE_FFI) == 0))] {
                zork_ref["26.9"];
                sem_warn[
                    "W028",
                    n,
                    "Unsafe FFI call: mark the calling function #[unsafe_ffi] once its foreign calls are verified",
                ];
            };
            if[gget_G_isolated[] == 1 && sym_some[cfs] && cfs.kind == SK_FUNC && cfs.decl != 0 && (node_flags[cfs.decl] & (F_ISOLATED | F_PURE | F_FOREIGN)) == 0] {
                zork_ref["5.13 17.9.1"];
                sem_err[
                    "S054",
                    n,
                    msg_name[
                        "Isolated code calls '",
                        node_a[cfs.decl],
                        node_b[cfs.decl],
                        "', which is neither isolated nor pure: declare it isolated func or pure func",
                    ],
                ];
            };
            // a comptime func is always evaluated at compile time (book
            // 22.2); inside a generator it runs when the generator does,
            // on the generator's values
            if[((node_kind[callee] == N_IDENT || node_kind[callee] == N_MEMBER) && sym_some[cfs] && cfs.kind == SK_FUNC && cfs.decl != 0 && (node_flags[cfs.decl] & F_COMPTIME) != 0) && (gen_checking[] == 0)] {
                cte_defer[4, n, sym_none[]];
            };
            if[(node_kind[callee] == N_IDENT || node_kind[callee] == N_MEMBER) && sym_some[cfs] && cfs.kind == SK_FUNC && cfs.decl != 0 && node_con[cfs.decl] != 0] {
                // a precondition provably false here is S081 (book 17.12)
                cte_defer[5, n, sym_none[]];
            };
            return set_ty[n, as_ty[ct].c];
        };
        if[ck == TY_CLOSURE] {
            need_cap[callee, 3, n];
            // invoking a closure (book 13.16.5): through its environment
            check_call_args[n, ct, args, 0];
            node_set_f[n, AK_CALL];
            return set_ty[n, as_ty[ct].c];
        };
        if[ck == TY_TUPLE && (args == 0 || node_kind[args] != N_NAMEDARG)] {
            // t[i]: a constant index picks a slot and its type (book 2.2.2)
            if[args == 0 || node_next[args] != 0] {
                sem_err["C027", n, "A tuple is indexed by exactly one constant index"];
                return set_ty[n, ty_error[]];
            };
            check_value[args, ty_named[TN_I64]];
            if[eval_const[args] == 0] {
                sem_err[
                    "C027",
                    args,
                    "A tuple index must be a compile-time constant: each slot has its own type",
                ];
                return set_ty[n, ty_error[]];
            };
            expr ti    = gget_G_cv[];
            mut m: i64 = as_ty[ct].a;
            mut i: i64 = 0;
            limit[m != 0 && i < ti] {
                set m = as_ty[m].b;
                set i += 1;
            };
            if[ti < 0 || m == 0] {
                sem_err[
                    "S093",
                    args,
                    msg_types["This index is outside the tuple ", ct, "", ty_void[], ""],
                ];
                return set_ty[n, ty_error[]];
            };
            node_set_f[n, AK_INDEX];
            node_set_flags[n, node_flags[n] | F_NOCHECK];
            return set_ty[n, as_ty[m].a];
        };
        // indexing
        if[(ck == TY_ARRAY || ck == TY_SLICE) && args != 0 && node_next[args] != 0 && node_kind[args] != N_RANGE] {
            // a[i, j, ...] is a[i][j]... (book 2.2.2)
            expr inner = node_clone[n];
            expr first = node_clone[args];
            node_set_next[first, 0];
            node_set_b[inner, cstr_at[first]];
            node_set_next[inner, 0];
            apply_set_callee[n, inner];
            apply_set_args[n, node_next[args]];
            return check_apply[n, want];
        };
        if[ck == TY_ARRAY || ck == TY_PTR || ck == TY_STR || ck == TY_CSTR || ck == TY_SLICE] {
            need_cap[callee, 2, n];
            if[args == 0 || node_next[args] != 0] {
                sem_err["C027", n, "Indexing takes exactly one index"];
                return set_ty[n, ty_error[]];
            };
            if[node_kind[args] == N_RANGE] {
                return check_slicing[n, ct, args];
            };
            expr it = check_value[args, ty_named[TN_I64]];
            if[ty_is_int[it] == 0 && as_ty[it].kind != TY_ERROR] {
                sem_err[
                    "C027",
                    args,
                    msg_types["An index must be an integer, not ", it, "", ty_void[], ""],
                ];
            };
            node_set_f[n, AK_INDEX];
            if[index_proven[callee, args, ct] == 1] {
                node_set_flags[n, node_flags[n] | F_NOCHECK];
            };
            if[ck == TY_ARRAY || ck == TY_PTR || ck == TY_SLICE] {
                return set_ty[n, as_ty[ct].a];
            };
            return set_ty[n, ty_named[TN_U8]];
        };
        if[ck == TY_TYPE] {
            // `expr buf = array[u8, 256];`: a type written where a value goes
            type_as_value_hint[n];
            check_args_loose[args];
            return set_ty[n, ty_error[]];
        };
        zork_reason["not-callable"];
        sem_err[
            "C018",
            n,
            msg_types["This value of type ", ct, " cannot be called or indexed", ty_void[], ""],
        ];
        check_args_loose[args];
        return set_ty[n, ty_error[]];
    };
}

// C018 for a type used as a value. When the line is a binding
// `... name = T[...];`, the `= try:` row is the same line declaring the type.
func type_as_value_hint[n: i64] {
    @unsafe {
        expr src    = node_src[n];
        expr lineno = node_pos[n] >> 24;
        expr line   = zork_source_line[src, lineno];
        if[line != 0 && (range_is[line, 5, "expr "] == 1 || range_is[line, 4, "mut "] == 1)] {
            mut i: i64 = 0;
            limit[deref[bitcast[line +% i, rawptr], u8] != 0 && range_is[line +% i, 3, " = "] == 0][i +%= 1] {};
            if[deref[bitcast[line +% i, rawptr], u8] != 0] {
                expr col   = zork_source_indent[src, lineno] +% i +% 1;
                expr start = (lineno << 24) | col;
                if[range_is[line +% i +% 3, 7, "array[]"] == 1] {
                    // no element type or length yet: show a whole one
                    mut e: i64 = 0;
                    limit[deref[bitcast[line +% e, rawptr], u8] != 0][e +%= 1] {};
                    expr tail = (lineno << 24) | (zork_source_indent[src, lineno] +% e +% 1);
                    zork_edit[start, tail, ": array[u8, 256];   // 256 bytes", 0];
                } else {
                    zork_edit[start, start +% 3, ": ", 0];
                };
            };
        };
        zork_ref["2.2.2"];
        zork_reason["type-as-value"];
        sem_err["C018", n, "A type is used as a value"];
    };
}

export func check_args_loose[args: i64] {
    mut a: i64 = args;
    limit[a != 0] {
        if[node_kind[a] != N_NAMEDARG && node_kind[a] != N_RANGE] {
            check_value[a, 0];
        };
        set a = node_next[a];
    };
}

// check_function(decl, owner store or 0)
// check_function: the construct is on the sema context stack for Zork while checked
export func check_function[fn: i64, owner: i64] {
    mut pd: i64 = ctx_depth[];
    if[owner != 0] {
        set pd = ctx_enter_named[PH_SEMANTIC, "the operation", func_name[fn], func_name_len[fn]];
    } else {
        set pd = ctx_enter_named[PH_SEMANTIC, "the function", func_name[fn], func_name_len[fn]];
    };
    check_function_in[fn, owner];
    ctx_leave[pd];
}

func check_function_in[fn: i64, owner: i64] {
    @unsafe {
        if[(node_flags[fn] & F_MACRO) != 0 && gen_checking[] == 0] {
            // a generator: checked when it runs (comptime/generate), its
            // results where they land (book 22.9)
            return;
        };
        expr fsym = node_symbol[fn];
        if[sym_some[fsym]] {
            if[(fsym.flags & SF_CHECKED) != 0] {
                return;
            };
            set fsym.flags = fsym.flags | SF_CHECKED;
        };
        expr mark = scope_mark[];
        gset_G_fn[fn];
        if[(node_flags[fn] & F_EFFECT) != 0] {
            effect_declares[];
        };
        gset_G_fn_ret[node_ty[fn]];
        gset_G_fn_mark[mark];
        gset_G_loop[0];
        gset_G_nslot[0];
        mut p: i64 = func_params[fn];
        limit[p != 0] {
            expr pt = node_ty[p];
            expr ps = new_local[SK_PARAM, cstr_at[node_a[p]], node_b[p], pt, p, 0];
            if[node_con[p] != 0 && deref[bitcast[node_con[p], rawptr], i64] == 0 -% 77] {
                // a refined parameter: its precondition proves it in the body
                refsym_add[sym_h[ps], node_con[p]];
            };
            if[as_ty[pt].kind == TY_STORE] {
                // a store parameter is the caller's instance (book 15.1):
                // its fields are reached through the address it holds
                set ps.flags = SF_BYREF;
            };
            node_set_binding[p, ps];
            set p = node_next[p];
        };
        expr body = func_body[fn];
        check_contracts[fn];
        gset_G_nsafe[0];
        pre_range_facts[fn];
        expr raw_ = raw_body[fn];
        if[raw_ != 0] {
            // = @sigil { ... } (book 25.3): the body is sigIL, not checked here
            // (an @asm body is the target's assembly, book 15.8)
            node_set_flags[fn, node_flags[fn] | F_RAWBODY];
            expr fs0 = node_symbol[fn];
            if[sym_some[fs0]] {
                set fs0.aux = gget_G_nslot[];
            };
            scope_reset[mark];
            gset_G_fn[0];
            return;
        };
        expr errs0 = zork_error_count[];
        check_block_stmts[node_a[body], 1];
        // memory safety (book ch. 5)
        if[zork_error_count[] == 0] {
            safety_check_fn[fn];
        };
        // resource profiles (book 17.9.3): unless this body had errors
        if[zork_error_count[] == errs0] {
            profile_check_fn[fn];
        };
        // S057: a non-void function must not fall off its end
        if[(as_ty[gget_G_fn_ret[]].kind != TY_VOID && as_ty[gget_G_fn_ret[]].kind != TY_ERROR && block_terminates[body] == 0) && (range_is[func_name[fn], func_name_len[fn], "main"] == 0)] {
            sem_err[
                "S057",
                fn,
                msg_name[
                    "Function '",
                    func_name[fn],
                    func_name_len[fn],
                    "' can reach its end without returning a value",
                ],
            ];
        };
        check_infer_set[fn];
        // record the slot count for codegen (aux of the function symbol)
        expr fs = node_symbol[fn];
        if[sym_some[fs]] {
            set fs.aux = gget_G_nslot[];
        };
        scope_reset[mark];
        gset_G_fn[0];
    };
}

export func count_args[a: i64] return[i64] {
    mut n: i64 = 0;
    mut x: i64 = a;
    limit[x != 0] {
        set n += 1;
        set x = node_next[x];
    };
    return n;
}

// the token of a named result (return[out: T]), or 0
export func named_result[fn: i64] return[i64] {
    expr toks = node_toks[fn];
    if[toks == 0] {
        return 0;
    };
    // scan the declaration's tokens for `return [ IDENT :`
    mut i: i64 = node_toki[fn];
    expr n     = node_tokn[fn];
    limit[i +% 3 < n][i +%= 1] {
        expr t = toks +% i *% TOK_SIZE;
        if[as_tok[t].kind == T_LBRACE] {
            return 0;
        };
        if[as_tok[t].kind == KW_RETURN && as_tok[t +% TOK_SIZE].kind == T_LBRACK && as_tok[t +% 2 *% TOK_SIZE].kind == T_IDENT && as_tok[t +% 3 *% TOK_SIZE].kind == T_COLON] {
            return t +% 2 *% TOK_SIZE;
        };
    };
    return 0;
}

export func sema_main_decl[] return[i64] {
    if[gget_G_main[] == 0] {
        return 0;
    };
    return as_sym[gget_G_main[]].decl;
}

// return[num] (book 1.2 rule 2): the first value returned fixes the
// concrete type, which must belong to the meta-type; later returns must
// agree (S047 otherwise)
export func deduce_return[v: i64] {
    @unsafe {
        expr mt = gget_G_fn_ret[];
        expr vt = check_value[v, 0];
        expr ct = ty_default[vt];
        if[deref[bitcast[vt, rawptr], i64] != deref[bitcast[ct, rawptr], i64]] {
            concretize[v, ct];
        };
        // ct may be poison: sem_types marks the report, and sem_err drops the
        // return-type follow-on (the poisoning policy in sema/report.sig)
        if[meta_member[ct, mt] == 0] {
            sem_types[mt, ct];
            zork_reason["meta-return"];
            sem_err[
                "S006",
                v,
                msg_types["Return value of type ", ct, " is not a member of ", mt, ""],
            ];
            return;
        };
        // the function now returns ct: its declaration and symbol say so
        gset_G_fn_ret[ct];
        gset_G_ret_deduced[gget_G_fn[]];
        if[gget_G_fn[] != 0 && (node_kind[gget_G_fn[]] == N_FUNC || node_kind[gget_G_fn[]] == N_OPDECL)] {
            node_set_ty[gget_G_fn[], ct];
            expr fs = node_symbol[gget_G_fn[]];
            if[sym_some[fs] && ty_h[fs.ty] != 0 && fs.ty.kind == TY_FUNC] {
                set fs.ty = as_ty[ty_func_eff[fs.ty.a, ct, 0]];
            };
        };
    };
}

// one handler per program, with op handle[self, e: Error]
export func check_zork_handler[st: i64] {
    if[G_zork != 0] {
        zork_ref["23.9"];
        zork_reason["zork-handler"];
        sem_err["S006", st, "A program has at most one zork handler"];
        return;
    };
    set G_zork = st;
    mut m: i64 = store_members[st];
    limit[m != 0] {
        if[node_kind[m] == N_OPDECL && range_is[node_a[m], node_b[m], "handle"] == 1 && count_args[node_c[m]] == 2] {
            return;
        };
        set m = node_next[m];
    };
    zork_ref["23.9"];
    zork_reason["zork-handler"];
    sem_err["S006", st, "A zork handler declares op handle[self: Handler, e: Error]"];
}

// for gen: the glue function the runtime's panic path calls, or 0
export func sema_zork_entry[] return[i64] {
    if[G_zork == 0] {
        return 0;
    };
    expr s = global_find["__sigma_zork_entry", 18];
    if[!sym_some[s] || s.kind != SK_FUNC] {
        return 0;
    };
    return s.decl;
}

// shared state: reads of G_zork from other modules
export func gget_G_zork[] return[i64] {
    return G_zork;
}

// shared state: reads of G_main from other modules
export func gget_G_main[] return[i64] {
    return G_main;
}

export func gset_G_main[v: i64] {
    set G_main = v;
}

// shared state: reads of G_fn from other modules
export func gget_G_fn[] return[i64] {
    return G_fn;
}

export func gset_G_fn[v: i64] {
    set G_fn = v;
}
