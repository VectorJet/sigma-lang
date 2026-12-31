/*
 * features/generics/check — generics, constraints and interfaces (book ch. 13, 19).
 *
 * Inference by unification, instantiation of functions and stores with
 * mangled names, bounds (`T: Num`), constraint operators and interface
 * implementation checks.
 */

use[profile_copy from sigma::compiler::features::profiles::bits];
use[
    F_PATH,
    MF_AGGREGATE,
    MF_ARRAY,
    MF_CALLABLE,
    MF_CONTAINER,
    MF_MATH,
    MF_NUM,
    MF_OPTYPE,
    MF_STRUCTYPE,
    SF_GENERIC,
    SK_FUNC,
    SK_LOCAL,
    SK_PARAM,
    SK_STORE,
    SK_TYPE,
    TY_ARRAY,
    TY_BOOL,
    TY_CHAR,
    TY_CLOSURE,
    TY_ERROR,
    TY_FLIT,
    TY_FUNC,
    TY_PTR,
    TY_SLICE,
    TY_STORE,
    TY_STR,
    TY_TUPLE,
    TY_ULIT,
    TY_UNION,
    T_ANDAND,
    T_BANG,
    T_EQEQ,
    T_GE,
    T_GT,
    T_LE,
    T_LT,
    T_MINUS,
    T_NE,
    T_OROR,
    T_PERCENT,
    T_PLUS,
    T_SLASH,
    T_STAR,
    from defs
];
use[
    KW_MUT,
    N_APPLY,
    N_ATNAME,
    N_BINARY,
    N_BIND,
    N_BOOL,
    N_FUNC,
    N_IDENT,
    N_MEMBER,
    N_OPDECL,
    N_PARAM,
    N_STORE,
    N_TUPLE,
    N_TYPEFUNC,
    N_TYPEUNION,
    N_UNARY,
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
    fe_alloc,
    mem_eq,
    range_is,
    from rt
];
use[
    node_a,
    node_b,
    node_binding,
    node_c,
    node_clone,
    node_con,
    node_con_at,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_set_a,
    node_set_b,
    node_set_c,
    node_set_e,
    node_set_f,
    node_set_next,
    node_set_symbol,
    node_set_ty,
    node_src,
    node_symbol,
    node_ty,
    from node
];
use[as_sym, as_ty, as_variant, sym_h, sym_some, symbol from records];
use[zork_ref from sigma::zork::context];
use[zork_error_count from sigma::zork::zork];
use[reparse_decl from sigma::compiler::infrastructure::parser::program];
use[list_append from sigma::compiler::infrastructure::parser::cursor];
use[
    ty_cons,
    ty_default,
    ty_error,
    ty_is_numeric,
    ty_list_eq,
    ty_name,
    ty_store,
    ty_void,
    from sigma::compiler::infrastructure::types::database
];
use[ty_is_complex from sigma::compiler::meta::types::num::family];
use[meta_family_named, meta_member, ty_meta from sigma::compiler::meta::types::family];
use[
    cur_module,
    global_find,
    lookup,
    module_export,
    set_cur_module,
    sym_new,
    from sigma::compiler::infrastructure::types::scope
];
use[msg_name, msg_types, node_name_is, sem_err from sigma::compiler::infrastructure::sema::report];
use[mk_node from sigma::compiler::features::contracts::check];
use[concrete_type from sigma::compiler::meta::ladder::concrete];
use[list_append_ty, resolve_type from sigma::compiler::features::types::check];
use[
    check_expr,
    check_private_member,
    gget_G_fn_mark,
    path_namespace,
    set_ty,
    from sigma::compiler::core::hooks
];
use[check_apply, check_function, count_args, func_signature from sigma::compiler::core::hooks];
use[store_layout from sigma::compiler::features::declarations::layout];
use[sem_resolve from sigma::compiler::core::hooks];
use[store_members from sigma::compiler::features::declarations::ast];
use[
    apply_args,
    apply_callee,
    apply_set_args,
    apply_set_callee,
    binary_lhs,
    binary_operator,
    binary_rhs,
    ident_name,
    ident_name_len,
    member_name,
    member_name_len,
    member_object,
    unary_operand,
    unary_operator,
    from sigma::compiler::features::expressions::ast
];
use[func_name, func_name_len, func_params from sigma::compiler::features::functions::ast];
use[typefunc_ret, typeunion_member from sigma::compiler::features::types::ast];

mut G_constraints: i64 = 0;
mut G_con_call: i64    = 0; // checking add[a, b] rewritten to a.add[b]
mut G_instlist: i64    = 0; // TY_LIST of every instance record, for codegen
mut G_ninst: i64       = 0;
mut G_pending: i64     = 0; // TY_LIST of instance records whose bodies await checking
mut G_insts: i64       = 0; // instance records (see instantiate)
// generics (book 16.2): bindings in scope, instances, bodies to check
mut G_gbinds: i64 = 0;      // N_PARAM list of the instance being resolved (NTY = bound type)

export func is_generic_decl[it: i64] return[i64] {
    if[((node_kind[it] == N_FUNC || node_kind[it] == N_STORE) && node_f[it] != 0 && sym_some[node_symbol[it]]) && ((node_symbol[it].flags & SF_GENERIC) != 0)] {
        return 1;
    };
    return 0;
}

// a bound generic parameter's type, or 0
export func gbind_find[p: i64, n: i64] return[i64] {
    mut x: i64 = G_gbinds;
    limit[x != 0] {
        if[mem_eq[node_a[x], node_b[x], cstr_at[p], n] == 1] {
            return node_ty[x];
        };
        set x = node_next[x];
    };
    return 0;
}

// a list of type argument nodes -> TY_LIST of types
export func type_args[a: i64] return[i64] {
    @unsafe {
        expr head  = fe_alloc[8];
        mut x: i64 = a;
        limit[x != 0] {
            list_append_ty[head, concrete_type[resolve_type[x], x, "A type argument"]];
            set x = node_next[x];
        };
        return deref[bitcast[head, rawptr], i64];
    };
}

// the generic function symbol a callee names (f / module.f), or 0
export func generic_callee[c: i64] return[i64] {
    mut g: i64 = 0;
    if[node_kind[c] == N_IDENT] {
        set g = sym_h[lookup[ident_name[c], ident_name_len[c], gget_G_fn_mark[]]];
    };
    if[node_kind[c] == N_MEMBER && (node_flags[c] & F_PATH) != 0] {
        // module::f: a generic function of an imported module
        expr ns = path_namespace[member_object[c]];
        if[ns != 0] {
            set g = sym_h[module_export[as_sym[ns].aux, cstr_at[member_name[c]], member_name_len[c]]];
            if[g != 0 && as_sym[g].kind == SK_FUNC && (as_sym[g].flags & SF_GENERIC) != 0] {
                check_private_member[g, c];
            };
        };
    };
    if[g != 0 && as_sym[g].kind == SK_FUNC && (as_sym[g].flags & SF_GENERIC) != 0] {
        return g;
    };
    return 0;
}

// module.S for a generic store S of an imported module, or 0
export func generic_store_of[c: i64] return[i64] {
    if[node_kind[c] != N_MEMBER || (node_flags[c] & F_PATH) == 0] {
        return 0;
    };
    expr ns = path_namespace[node_a[c]];
    if[ns == 0] {
        return 0;
    };
    expr g = module_export[as_sym[ns].aux, cstr_at[node_b[c]], node_c[c]];
    if[sym_some[g] && g.kind == SK_STORE && (g.flags & SF_GENERIC) != 0] {
        check_private_member[sym_h[g], c];
        return sym_h[g];
    };
    return 0;
}

// bind generic parameter names in a type syntax node to an argument type
export func unify[tn: i64, at: i64, gparams: i64, binds: i64] {
    @unsafe {
        if[tn == 0 || at == 0] {
            return;
        };
        if[node_kind[tn] == N_IDENT] {
            mut g: i64 = gparams;
            mut i: i64 = 0;
            limit[g != 0] {
                if[mem_eq[node_a[g], node_b[g], cstr_at[ident_name[tn]], ident_name_len[tn]] == 1] {
                    // a literal binds T only until a typed argument does:
                    // min[0, x_i32] is T = i32, min[0, 1.5] is T = f64.
                    // infer_type_args defaults what is left (book 4.4)
                    expr cur = deref[bitcast[binds +% i *% 8, rawptr], i64];
                    expr ak  = deref[bitcast[at, rawptr], i64];
                    if[cur == 0] {
                        set deref[bitcast[binds +% i *% 8, rawptr], i64] = at;
                    } else {
                        expr ck = deref[bitcast[cur, rawptr], i64];
                        if[(ck == TY_ULIT && ak != TY_ULIT) || (ck == TY_FLIT && ak != TY_ULIT && ak != TY_FLIT)] {
                            set deref[bitcast[binds +% i *% 8, rawptr], i64] = at;
                        };
                    };
                    return;
                };
                set i += 1;
                set g = node_next[g];
            };
            return;
        };
        if[node_kind[tn] == N_APPLY && node_b[tn] != 0 && node_kind[apply_callee[tn]] == N_IDENT && gparam_index[apply_callee[tn], gparams] < 0] {
            // Box[T] for a generic alias (book 16.2.6): match the alias's right
            // side to learn its own parameters, then each argument against them
            expr al = global_find[cstr_at[ident_name[apply_callee[tn]]], ident_name_len[apply_callee[tn]]];
            if[sym_some[al] && al.kind == SK_TYPE && (al.flags & SF_GENERIC) != 0 && al.aux == 0] {
                expr ad     = al.decl;
                mut np: i64 = 0;
                mut q: i64  = node_f[ad];
                limit[q != 0] {
                    set np += 1;
                    set q = node_next[q];
                };
                expr abinds = fe_alloc[(np +% 1) *% 8];
                mut j: i64  = 0;
                limit[j < np] {
                    set deref[bitcast[abinds +% j *% 8, rawptr], i64] = 0;
                    set j += 1;
                };
                set al.aux = 1;
                unify[node_c[ad], at, node_f[ad], abinds];
                set al.aux   = 0;
                mut arg: i64 = apply_args[tn];
                set j        = 0;
                limit[arg != 0 && j < np] {
                    expr bt = deref[bitcast[abinds +% j *% 8, rawptr], i64];
                    if[bt != 0] {
                        unify[arg, bt, gparams, binds];
                    };
                    set arg = node_next[arg];
                    set j += 1;
                };
                return;
            };
        };
        if[node_kind[tn] == N_UNARY && node_a[tn] == KW_MUT && as_ty[at].kind == TY_SLICE] {
            // mut slice[T] against a slice: T from the element
            unify[unary_operand[tn], at, gparams, binds];
            return;
        };
        if[node_kind[tn] == N_APPLY && node_b[tn] != 0] {
            expr atk = deref[bitcast[at, rawptr], i64];
            if[(node_name_is[apply_callee[tn], "ptr"] == 1 && atk == TY_PTR) || (node_name_is[apply_callee[tn], "array"] == 1 && atk == TY_ARRAY) || (node_name_is[apply_callee[tn], "slice"] == 1 && atk == TY_SLICE)] {
                unify[apply_args[tn], as_ty[at].a, gparams, binds];
            };
        };
        if[as_ty[at].kind == TY_TUPLE && (node_kind[tn] == N_TUPLE || (node_kind[tn] == N_APPLY && node_name_is[apply_callee[tn], "tuple"] == 1))] {
            // tuple[A, B] / (A, B) against a tuple: slot by slot
            mut tm: i64 = 0;
            if[node_kind[tn] == N_TUPLE] {
                set tm = node_a[tn];
            } else {
                set tm = apply_args[tn];
            };
            mut am: i64 = as_ty[at].a;
            limit[tm != 0 && am != 0] {
                unify[tm, as_ty[am].a, gparams, binds];
                set tm = node_next[tm];
                set am = as_ty[am].b;
            };
            return;
        };
        if[node_kind[tn] == N_UNARY && node_a[tn] == T_STAR && as_ty[at].kind == TY_PTR] {
            unify[unary_operand[tn], as_ty[at].a, gparams, binds];
        };
        if[node_kind[tn] == N_APPLY && node_name_is[node_a[tn], "Result"] == 1 && node_b[tn] != 0 && as_ty[at].kind == TY_UNION && as_ty[at].c == 1] {
            // Result[T, E] against a result: Ok's payload, then Err's
            expr okv = as_ty[at].a;
            unify[apply_args[tn], as_variant[okv].payload, gparams, binds];
            if[node_next[node_b[tn]] != 0 && as_variant[okv].next != 0] {
                unify[
                    node_next[node_b[tn]],
                    as_variant[as_variant[okv].next].payload,
                    gparams,
                    binds,
                ];
            };
        };
        if[node_kind[tn] == N_UNARY && node_a[tn] != T_STAR && unary_operand[tn] != 0] {
            // own / noescape / isolated ... T: the modifier's type
            unify[unary_operand[tn], at, gparams, binds];
            return;
        };
        if[node_kind[tn] == N_BINARY && binary_operator[tn] == T_BANG && as_ty[at].kind == TY_UNION && as_ty[at].c == 1] {
            // T!E against a result: Ok's payload, then Err's
            expr okv = as_ty[at].a;
            unify[binary_lhs[tn], as_variant[okv].payload, gparams, binds];
            if[as_variant[okv].next != 0] {
                unify[
                    binary_rhs[tn],
                    as_variant[as_variant[okv].next].payload,
                    gparams,
                    binds,
                ];
            };
            return;
        };
        if[node_kind[tn] == N_TYPEFUNC && (as_ty[at].kind == TY_CLOSURE || as_ty[at].kind == TY_FUNC)] {
            // closure[...] return[R] / func[...] return[R]: params, then R
            mut pn: i64 = node_a[tn];
            mut pt: i64 = as_ty[at].a;
            limit[pn != 0 && pt != 0] {
                unify[pn, as_ty[pt].a, gparams, binds];
                set pn = node_next[pn];
                set pt = as_ty[pt].b;
            };
            if[typefunc_ret[tn] != 0] {
                unify[typefunc_ret[tn], as_ty[at].c, gparams, binds];
            };
            return;
        };
        if[node_kind[tn] == N_TYPEUNION && as_ty[at].kind == TY_UNION] {
            // T | null against a union: T takes what the other alternatives
            // leave (book 16.2.4)
            mut galt: i64 = 0;
            mut alt: i64  = typeunion_member[tn];
            limit[alt != 0] {
                if[node_kind[alt] == N_IDENT && gparam_index[alt, gparams] >= 0] {
                    set galt = alt;
                };
                set alt = node_next[alt];
            };
            if[galt == 0] {
                return;
            };
            mut left: i64  = 0;
            mut nleft: i64 = 0;
            mut v: i64     = as_ty[at].a;
            limit[v != 0] {
                mut covered: i64 = 0;
                set alt          = typeunion_member[tn];
                limit[alt != 0] {
                    if[alt != galt && as_variant[v].payload != 0 && resolve_type[alt] == as_variant[v].payload] {
                        set covered = 1;
                    };
                    set alt = node_next[alt];
                };
                if[covered == 0] {
                    set left = as_variant[v].payload;
                    set nleft += 1;
                };
                set v = as_variant[v].next;
            };
            if[nleft == 1 && left != 0] {
                unify[galt, left, gparams, binds];
            };
        };
    };
}

// the position of generic parameter n in gparams, or -1
export func gparam_index[n: i64, gparams: i64] return[i64] {
    mut g: i64 = gparams;
    mut i: i64 = 0;
    limit[g != 0] {
        if[mem_eq[node_a[g], node_b[g], cstr_at[node_a[n]], node_b[n]] == 1] {
            return i;
        };
        set i += 1;
        set g = node_next[g];
    };
    return 0 -% 1;
}

// infer_type_args(generic symbol, args, at) -> TY_LIST, or 0 (reported)
export func infer_type_args[gs: i64, args: i64, at: i64] return[i64] {
    @unsafe {
        expr d       = as_sym[gs].decl;
        expr gparams = node_f[d];
        expr ng      = count_args[gparams];
        expr binds   = fe_alloc[ng *% 8 +% 8];
        mut p: i64   = node_c[d];
        mut a: i64   = args;
        limit[p != 0 && a != 0] {
            expr atype = check_expr[a, 0];
            unify[node_c[p], atype, gparams, binds];
            set p = node_next[p];
            set a = node_next[a];
        };
        expr head  = fe_alloc[8];
        mut i: i64 = 0;
        mut g: i64 = gparams;
        limit[i < ng][i +%= 1] {
            if[deref[bitcast[binds +% i *% 8, rawptr], i64] == 0] {
                sem_err[
                    "S047",
                    at,
                    msg_name[
                        "Cannot infer the type parameter '",
                        node_a[g],
                        node_b[g],
                        "': give it explicitly, f[T][args]",
                    ],
                ];
                return 0;
            };
            list_append_ty[head, ty_default[deref[bitcast[binds +% i *% 8, rawptr], i64]]];
            set g = node_next[g];
        };
        return deref[bitcast[head, rawptr], i64];
    };
}

// bind a clone's generic parameters to tyargs, checking their bounds
// (book 16.2.2: num, word, ...); 0 on an arity or bound error
export func bind_generics[clone: i64, tyargs: i64, at: i64] return[i64] {
    expr before = zork_error_count[];
    mut g: i64  = node_f[clone];
    mut t: i64  = tyargs;
    limit[g != 0 && t != 0] {
        expr ty = as_ty[t].a;
        node_set_ty[g, ty];
        check_bound[node_c[g], ty, at];
        mut xb: i64 = node_con[g];
        limit[xb != 0] {
            check_bound[xb, ty, at];
            set xb = node_next[xb];
        };
        set g = node_next[g];
        set t = as_ty[t].b;
    };
    if[g != 0 || t != 0] {
        sem_err["S008", at, "Wrong number of type arguments"];
        return 0;
    };
    if[zork_error_count[] != before] {
        // a violated bound: no instance, so its body is not checked
        // against a type it was never meant for (one S050, at the call)
        return 0;
    };
    return 1;
}

// an instance record: +0 generic decl  +8 type args  +16 clone
//   +24 instance symbol  +32 owner (store clone for ops)  +40 next
export func inst_find[d: i64, tyargs: i64] return[i64] {
    @unsafe {
        mut r: i64 = G_insts;
        limit[r != 0] {
            if[deref[bitcast[r, rawptr], i64] == d && ty_list_eq[deref[bitcast[r +% 8, rawptr], i64], tyargs] == 1] {
                return r;
            };
            set r = deref[bitcast[r +% 40, rawptr], i64];
        };
        return 0;
    };
}

// the first type argument of the generic store instance t, or 0
export func inst_store_arg[t: i64] return[i64] {
    @unsafe {
        mut r: i64 = G_insts;
        limit[r != 0] {
            expr clone = deref[bitcast[r +% 16, rawptr], i64];
            expr args  = deref[bitcast[r +% 8, rawptr], i64];
            if[node_kind[clone] == N_STORE && node_ty[clone] == t && args != 0] {
                return as_ty[args].a;
            };
            set r = deref[bitcast[r +% 40, rawptr], i64];
        };
        return 0;
    };
}

export func inst_new[d: i64, tyargs: i64, clone: i64, isym: ptr[symbol], owner: i64] return[i64] {
    @unsafe {
        expr r                                   = fe_alloc[48];
        set deref[bitcast[r, rawptr], i64]       = d;
        set deref[bitcast[r +% 8, rawptr], i64]  = tyargs;
        set deref[bitcast[r +% 16, rawptr], i64] = clone;
        set deref[bitcast[r +% 24, rawptr], i64] = sym_h[isym];
        set deref[bitcast[r +% 32, rawptr], i64] = owner;
        set deref[bitcast[r +% 40, rawptr], i64] = G_insts;
        set G_insts                              = r;
        set G_instlist                           = ty_cons[r, G_instlist];
        return r;
    };
}

// rename an instance: <name>.g<n> (its own symbol in the output)
// an instance's name depends only on the generic and its type arguments
// (book 28.10.5): box[i64] is box.g.i64 in every module that makes it
export func inst_rename[clone: i64, tyargs: i64] {
    set G_ninst += 1;
    expr b = buf_new[32];
    buf_mem[b, node_a[clone], node_b[clone]];
    buf_cstr[b, ".g"];
    mut t: i64 = tyargs;
    limit[t != 0] {
        buf_byte[b, 46];
        mangle_type[b, as_ty[t].a];
        set t = as_ty[t].b;
    };
    node_set_a[clone, cstr_at[buf_data[b]]];
    node_set_b[clone, cstr_at[buf_len[b]]];
}

// a type's name in sigIL symbol characters: a store by its sigIL type
// (which names its module), [ ] , as _L _R _C, '_' doubled
export func mangle_type[b: i64, t: i64] {
    mut nm: i64 = cstr_addr[ty_name[t]];
    if[t != 0 && as_ty[t].kind == TY_STORE && as_ty[t].sigil != 0] {
        set nm = as_ty[t].sigil +% 1;
    };
    mut i: i64 = 0;
    limit[byte_at[nm, i] != 0][i +%= 1] {
        expr c = byte_at[nm, i];
        if[(c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122)] {
            buf_byte[b, c];
        } elif[c == 46] {
            buf_cstr[b, "_D"];
        } elif[c == 95] {
            buf_cstr[b, "__"];
        } elif[c == 91] {
            buf_cstr[b, "_L"];
        } elif[c == 93] {
            buf_cstr[b, "_R"];
        } elif[c == 44] {
            buf_cstr[b, "_C"];
        } elif[c != 32] {
            buf_cstr[b, "_X"];
            buf_int[b, c];
        };
    };
}

export func sema_instances[] return[i64] {
    return G_instlist;
}

// instantiate_func(generic symbol, type args, at) -> instance symbol
export func instantiate_func[gs: i64, tyargs: i64, at: i64] return[i64] {
    @unsafe {
        expr d   = as_sym[gs].decl;
        expr old = inst_find[d, tyargs];
        if[old != 0] {
            return deref[bitcast[old +% 24, rawptr], i64];
        };
        expr clone = reparse_decl[d];
        if[bind_generics[clone, tyargs, at] == 0] {
            return 0;
        };
        inst_rename[clone, tyargs];
        profile_copy[d, clone];
        expr isym        = sym_new[SK_FUNC, node_a[clone], node_b[clone], 0, clone];
        set isym.module  = as_sym[gs].module;
        set isym.because = at;
        node_set_symbol[clone, isym];
        expr rec     = inst_new[d, tyargs, clone, isym, 0];
        expr saveb   = G_gbinds;
        expr savem   = cur_module[];
        set G_gbinds = node_f[clone];
        set_cur_module[as_sym[gs].module];
        set isym.ty = as_ty[func_signature[clone, 0]];
        set_cur_module[savem];
        set G_gbinds  = saveb;
        set G_pending = ty_cons[rec, G_pending];
        return sym_h[isym];
    };
}

// instantiate_store(generic store symbol, type args, at) -> instance
// store symbol: its own layout and ops
export func instantiate_store[gs: i64, tyargs: i64, at: i64] return[i64] {
    @unsafe {
        expr d   = as_sym[gs].decl;
        expr old = inst_find[d, tyargs];
        if[old != 0] {
            return deref[bitcast[old +% 24, rawptr], i64];
        };
        expr clone = reparse_decl[d];
        if[bind_generics[clone, tyargs, at] == 0] {
            return 0;
        };
        // the instance's name says its arguments: box[i64]
        expr nb = buf_new[32];
        buf_mem[nb, node_a[clone], node_b[clone]];
        buf_byte[nb, 91];
        mut t: i64 = tyargs;
        limit[t != 0] {
            buf_cstr[nb, ty_name[as_ty[t].a]];
            set t = as_ty[t].b;
            if[t != 0] {
                buf_cstr[nb, ", "];
            };
        };
        buf_byte[nb, 93];
        expr shown = buf_cstr_copy[nb];
        inst_rename[clone, tyargs];
        expr isym        = sym_new[SK_STORE, node_a[clone], node_b[clone], 0, clone];
        set isym.module  = as_sym[gs].module;
        set isym.because = at;
        node_set_symbol[clone, isym];
        expr ty            = ty_store[clone, node_a[clone], node_b[clone]];
        set as_ty[ty].name = shown;
        set isym.ty        = as_ty[ty];
        node_set_ty[clone, ty];
        inst_new[d, tyargs, clone, isym, 0];
        expr saveb   = G_gbinds;
        expr savem   = cur_module[];
        set G_gbinds = node_f[clone];
        set_cur_module[as_sym[gs].module];
        store_layout[clone];
        sem_resolve[clone];
        set_cur_module[savem];
        set G_gbinds = saveb;
        // its ops are checked like instance bodies
        mut m: i64 = node_c[clone];
        limit[m != 0] {
            if[(node_kind[m] == N_OPDECL || node_kind[m] == N_FUNC) && node_e[m] != 0 && sym_some[node_symbol[m]]] {
                expr orec                                   = fe_alloc[48];
                set deref[bitcast[orec +% 16, rawptr], i64] = m;
                set deref[bitcast[orec +% 24, rawptr], i64] = sym_h[node_symbol[m]];
                set deref[bitcast[orec +% 32, rawptr], i64] = clone;
                set G_pending                               = ty_cons[orec, G_pending];
                set G_instlist                              = ty_cons[orec, G_instlist];
            };
            set m = node_next[m];
        };
        return sym_h[isym];
    };
}

// check the bodies of instances (more may appear while checking)
export func check_pending_instances[] {
    @unsafe {
        limit[G_pending != 0] {
            expr cell     = G_pending;
            set G_pending = as_ty[cell].b;
            expr rec      = as_ty[cell].a;
            expr clone    = deref[bitcast[rec +% 16, rawptr], i64];
            expr owner    = deref[bitcast[rec +% 32, rawptr], i64];
            if[node_e[clone] != 0] {
                expr saveb = G_gbinds;
                if[owner != 0] {
                    set G_gbinds = node_f[owner];
                } else {
                    set G_gbinds = node_f[clone];
                };
                set_cur_module[node_src[clone]];
                check_function[clone, owner];
                set G_gbinds = saveb;
            };
        };
        set_cur_module[0];
    };
}

// one generic bound against the bound type (S050); a name that is not a
// meta-type is a user constraint, satisfied at instantiation
export func check_bound[bound: i64, ty: i64, at: i64] {
    if[bound == 0 || as_ty[ty].kind == TY_ERROR] {
        return;
    };
    if[node_kind[bound] == N_IDENT && constraint_named[node_a[bound], node_b[bound]] != 0] {
        check_constraint[constraint_named[ident_name[bound], ident_name_len[bound]], ty, at];
        return;
    };
    if[node_kind[bound] != N_IDENT || meta_family_named[node_a[bound], node_b[bound]] == 0] {
        return;
    };
    expr m = ty_meta[meta_family_named[node_a[bound], node_b[bound]]];
    if[meta_member[ty, m] == 0] {
        sem_err[
            "S050",
            at,
            msg_types["Type parameter bound violated: ", ty, " is not a member of ", m, ""],
        ];
    };
}

// the generic parameter (an N_PARAM of the instance) whose name is the
// declared type of binding x, or 0
export func generic_param_of[x: i64] return[i64] {
    if[G_gbinds == 0 || x == 0 || node_kind[x] != N_IDENT] {
        return 0;
    };
    expr s = node_binding[x];
    if[!sym_some[s] || (s.kind != SK_LOCAL && s.kind != SK_PARAM)] {
        return 0;
    };
    expr d = s.decl;
    if[d == 0 || (node_kind[d] != N_PARAM && node_kind[d] != N_BIND)] {
        return 0;
    };
    expr tn = node_c[d];
    if[tn == 0 || node_kind[tn] != N_IDENT] {
        return 0;
    };
    mut g: i64 = G_gbinds;
    limit[g != 0] {
        if[mem_eq[node_a[g], node_b[g], cstr_at[node_a[tn]], node_b[tn]] == 1] {
            return g;
        };
        set g = node_next[g];
    };
    return 0;
}

// does bound node b grant capability cap (1 arithmetic and ordering,
// 2 indexing, 3 calling, 4 field access)? A user constraint (not a
// meta-type name) is taken to grant what its instances provide.
export func bound_grants[b: i64, cap: i64] return[i64] {
    if[b == 0 || node_kind[b] != N_IDENT] {
        return 1;
    };
    expr cd = constraint_named[node_a[b], node_b[b]];
    if[cd != 0] {
        // a user constraint grants the operators its ops name
        if[cap == 1 && constraint_has_operator[cd] == 1] {
            return 1;
        };
        return 0;
    };
    expr f = meta_family_named[node_a[b], node_b[b]];
    if[f == 0] {
        return 1;
    };
    if[cap == 1 && f == MF_NUM] { return 1; };
    if[cap == 2 && (f == MF_CONTAINER || f == MF_ARRAY || f == MF_MATH)] { return 1; };
    if[cap == 3 && f == MF_CALLABLE] { return 1; };
    if[cap == 4 && (f == MF_AGGREGATE || f == MF_STRUCTYPE || f == MF_OPTYPE)] { return 1; };
    return 0;
}

// @hasOp[T, "name"] grants (book 21.7): inside `if[@hasOp[T, "x"]] { }`
// the instance may use T's ops and fields; the instance is checked against
// the concrete type, so a wrong name still fails there.
mut G_hasop: i64 = 0; // fe_alloc'd cells [g, next]

// the generic parameter an `@hasOp[T, ...]` condition names, or 0
export func hasop_param[c: i64] return[i64] {
    if[G_gbinds == 0 || c == 0 || node_kind[c] != N_APPLY || node_kind[node_a[c]] != N_ATNAME || range_is[node_a[node_a[c]], node_b[node_a[c]], "@hasOp"] == 0] {
        return 0;
    };
    expr t = apply_args[c];
    if[t == 0 || node_kind[t] != N_IDENT] {
        return 0;
    };
    mut g: i64 = G_gbinds;
    limit[g != 0] {
        if[mem_eq[node_a[g], node_b[g], cstr_at[node_a[t]], node_b[t]] == 1] {
            return g;
        };
        set g = node_next[g];
    };
    return 0;
}

// every generic parameter an `@hasOp[T, ...]` names in condition c, through
// `!`, `&&` and `||`: a list of fe_alloc'd cells [g, next], or 0
export func hasop_params[c: i64] return[i64] {
    @unsafe {
        if[c == 0] {
            return 0;
        };
        if[node_kind[c] == N_UNARY && unary_operator[c] == T_BANG] {
            return hasop_params[unary_operand[c]];
        };
        if[node_kind[c] == N_BINARY && (binary_operator[c] == T_ANDAND || binary_operator[c] == T_OROR)] {
            expr l = hasop_params[binary_lhs[c]];
            expr r = hasop_params[binary_rhs[c]];
            if[l == 0] {
                return r;
            };
            mut t: i64 = l;
            limit[deref[bitcast[t +% 8, rawptr], i64] != 0] {
                set t = deref[bitcast[t +% 8, rawptr], i64];
            };
            set deref[bitcast[t +% 8, rawptr], i64] = r;
            return l;
        };
        expr g = hasop_param[c];
        if[g == 0] {
            return 0;
        };
        expr cell                                  = fe_alloc[16];
        set deref[bitcast[cell, rawptr], i64]      = g;
        set deref[bitcast[cell +% 8, rawptr], i64] = 0;
        return cell;
    };
}

/*
 * what checked condition c is known to be in this instance: checking turns
 * each `@hasOp[T, ...]` into a bool literal, and the literals propagate
 * through `!`, `&&` and `||`: 1 true, 2 false, 0 when it still depends on a
 * run-time value (`@hasOp[T, "x"] && n > 0` is false for a T without x,
 * unknown with it)
 */
export func hasop_fold[c: i64] return[i64] {
    if[c == 0] {
        return 0;
    };
    if[node_kind[c] == N_BOOL] {
        if[node_a[c] != 0] {
            return 1;
        };
        return 2;
    };
    if[node_kind[c] == N_UNARY && unary_operator[c] == T_BANG] {
        expr v = hasop_fold[unary_operand[c]];
        if[v == 0] {
            return 0;
        };
        return 3 - v;
    };
    if[node_kind[c] == N_BINARY && binary_operator[c] == T_ANDAND] {
        expr l = hasop_fold[binary_lhs[c]];
        expr r = hasop_fold[binary_rhs[c]];
        if[l == 2 || r == 2] {
            return 2;
        };
        if[l == 1 && r == 1] {
            return 1;
        };
        return 0;
    };
    if[node_kind[c] == N_BINARY && binary_operator[c] == T_OROR] {
        expr l = hasop_fold[binary_lhs[c]];
        expr r = hasop_fold[binary_rhs[c]];
        if[l == 1 || r == 1] {
            return 1;
        };
        if[l == 2 && r == 2] {
            return 2;
        };
        return 0;
    };
    return 0;
}

// the @hasOp atoms of unchecked condition c: cells [param, next, node]
export func hasop_atoms[c: i64] return[i64] {
    @unsafe {
        if[c == 0] {
            return 0;
        };
        if[node_kind[c] == N_UNARY && unary_operator[c] == T_BANG] {
            return hasop_atoms[unary_operand[c]];
        };
        if[node_kind[c] == N_BINARY && (binary_operator[c] == T_ANDAND || binary_operator[c] == T_OROR)] {
            expr l = hasop_atoms[binary_lhs[c]];
            expr r = hasop_atoms[binary_rhs[c]];
            if[l == 0] {
                return r;
            };
            mut t: i64 = l;
            limit[deref[bitcast[t +% 8, rawptr], i64] != 0] {
                set t = deref[bitcast[t +% 8, rawptr], i64];
            };
            set deref[bitcast[t +% 8, rawptr], i64] = r;
            return l;
        };
        expr g = hasop_param[c];
        if[g == 0] {
            return 0;
        };
        expr cell                                   = fe_alloc[24];
        set deref[bitcast[cell, rawptr], i64]       = g;
        set deref[bitcast[cell +% 8, rawptr], i64]  = 0;
        set deref[bitcast[cell +% 16, rawptr], i64] = c;
        return cell;
    };
}

// after checking: the atoms of list l that came out true (their ops exist
// in this instance, so either branch may use them), as a hasop_params list
export func hasop_true_params[l: i64] return[i64] {
    @unsafe {
        mut out: i64 = 0;
        mut c: i64   = l;
        limit[c != 0] {
            expr nd = deref[bitcast[c +% 16, rawptr], i64];
            if[node_kind[nd] == N_BOOL && node_a[nd] != 0] {
                expr cell                                  = fe_alloc[16];
                set deref[bitcast[cell, rawptr], i64]      = deref[bitcast[c, rawptr], i64];
                set deref[bitcast[cell +% 8, rawptr], i64] = out;
                set out                                    = cell;
            };
            set c = deref[bitcast[c +% 8, rawptr], i64];
        };
        return out;
    };
}

// grant each parameter of a hasop_params list; hasop_pop_all undoes it
export func hasop_push_all[l: i64] {
    @unsafe {
        mut c: i64 = l;
        limit[c != 0] {
            hasop_push[deref[bitcast[c, rawptr], i64]];
            set c = deref[bitcast[c +% 8, rawptr], i64];
        };
    };
}

export func hasop_pop_all[l: i64] {
    @unsafe {
        mut c: i64 = l;
        limit[c != 0] {
            hasop_pop[];
            set c = deref[bitcast[c +% 8, rawptr], i64];
        };
    };
}

export func hasop_push[g: i64] {
    @unsafe {
        expr cell                                  = fe_alloc[16];
        set deref[bitcast[cell, rawptr], i64]      = g;
        set deref[bitcast[cell +% 8, rawptr], i64] = G_hasop;
        set G_hasop                                = cell;
    };
}

export func hasop_pop[] {
    @unsafe {
        set G_hasop = deref[bitcast[G_hasop +% 8, rawptr], i64];
    };
}

func hasop_granted[g: i64] return[i64] {
    @unsafe {
        mut c: i64 = G_hasop;
        limit[c != 0] {
            if[deref[bitcast[c, rawptr], i64] == g] {
                return 1;
            };
            set c = deref[bitcast[c +% 8, rawptr], i64];
        };
        return 0;
    };
}

// S050 when operand x has a generic type whose bounds do not grant cap
export func need_cap[x: i64, cap: i64, at: i64] {
    expr g = generic_param_of[x];
    if[g == 0 || (cap == 4 && G_con_call == 1) || ((cap == 3 || cap == 4) && hasop_granted[g] == 1)] {
        return;
    };
    if[node_c[g] != 0 && bound_grants[node_c[g], cap] == 1] {
        return;
    };
    mut xb: i64 = node_con[g];
    limit[xb != 0] {
        if[bound_grants[xb, cap] == 1] {
            return;
        };
        set xb = node_next[xb];
    };
    mut what: i64 = cstr_addr["arithmetic and ordering need a num bound"];
    if[cap == 2] { set what = cstr_addr["indexing needs a container or array bound"]; };
    if[cap == 3] { set what = cstr_addr["calling needs a callable bound"]; };
    if[cap == 4] { set what = cstr_addr["field access needs an aggregate bound"]; };
    mut gname: i64 = node_a[g];
    mut glen: i64  = node_b[g];
    if[node_c[g] != 0 && node_kind[node_c[g]] == N_IDENT && glen >= 3 && byte_of[gname] == '_' as i64 && byte_at[gname, 1] == '_' as i64] {
        // an implicit generic: name the parameter's meta-type instead
        set gname = node_a[node_c[g]];
        set glen  = node_b[node_c[g]];
    };
    expr b = buf_new[96];
    buf_cstr[b, "Type parameter bound violated: "];
    buf_mem[b, gname, glen];
    buf_cstr[b, " does not allow this ("];
    buf_cstr[b, cstr_at[what]];
    buf_cstr[b, ", book 16.2.2)"];
    sem_err["S050", at, cstr_at[buf_cstr_copy[b]]];
}

export func constraint_named[p: i64, n: i64] return[i64] {
    mut l: i64 = gget_G_constraints[];
    limit[l != 0] {
        expr c = as_ty[l].a;
        if[mem_eq[node_a[c], node_b[c], cstr_at[p], n] == 1] {
            return c;
        };
        set l = as_ty[l].b;
    };
    return 0;
}

// the operator an op name stands for on primitives, or 0
export func op_operator[p: i64, n: i64] return[i64] {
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

export func constraint_has_operator[c: i64] return[i64] {
    mut m: i64 = node_c[c];
    limit[m != 0] {
        if[node_kind[m] == N_OPDECL && op_operator[node_a[m], node_b[m]] != 0] {
            return 1;
        };
        set m = node_next[m];
    };
    return 0;
}

// does primitive type t provide the operator behind op name p?
export func prim_has_op[p: i64, n: i64, t: i64] return[i64] {
    @unsafe {
        expr o = op_operator[p, n];
        if[o == 0] {
            return 0;
        };
        expr k = deref[bitcast[t, rawptr], i64];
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
    };
}

// the op of store declaration sd named p / n with `arity` parameters
export func store_op_named[sd: i64, p: i64, n: i64, arity: i64] return[i64] {
    mut m: i64 = store_members[sd];
    limit[m != 0] {
        if[(node_kind[m] == N_OPDECL || node_kind[m] == N_FUNC) && mem_eq[node_a[m], node_b[m], cstr_at[p], n] == 1 && count_args[node_c[m]] == arity] {
            return m;
        };
        set m = node_next[m];
    };
    return 0;
}

export func constraint_miss[c: i64, ty: i64, m: i64, at: i64] {
    expr b = buf_new[96];
    buf_cstr[b, "Type parameter bound violated: "];
    buf_cstr[b, ty_name[ty]];
    buf_cstr[b, " does not satisfy "];
    buf_mem[b, node_a[c], node_b[c]];
    buf_cstr[b, " (no op "];
    buf_mem[b, node_a[m], node_b[m]];
    buf_cstr[b, ", book 16.2.2)"];
    sem_err["S050", at, cstr_at[buf_cstr_copy[b]]];
}

// S050 unless ty provides every op of constraint c
export func check_constraint[c: i64, ty: i64, at: i64] {
    mut m: i64 = node_c[c];
    limit[m != 0] {
        if[node_kind[m] == N_OPDECL] {
            mut ok: i64 = 0;
            if[as_ty[ty].kind == TY_STORE] {
                if[store_op_named[as_ty[ty].c, func_name[m], func_name_len[m], count_args[func_params[m]]] != 0] {
                    set ok = 1;
                };
            } else {
                set ok = prim_has_op[func_name[m], func_name_len[m], ty];
            };
            if[ok == 0] {
                constraint_miss[c, ty, m, at];
                return;
            };
        };
        set m = node_next[m];
    };
}

// does one bound node name a constraint with op `callee` of this arity?
export func bound_has_op[b: i64, callee: i64, arity: i64] return[i64] {
    if[b == 0 || node_kind[b] != N_IDENT] {
        return 0;
    };
    expr c = constraint_named[node_a[b], node_b[b]];
    if[c == 0] {
        return 0;
    };
    mut m: i64 = node_c[c];
    limit[m != 0] {
        if[node_kind[m] == N_OPDECL && mem_eq[node_a[m], node_b[m], cstr_at[node_a[callee]], node_b[callee]] == 1 && count_args[node_c[m]] == arity] {
            return 1;
        };
        set m = node_next[m];
    };
    return 0;
}

// the generic parameter whose bounds provide op `callee`, or 0
export func bound_op_named[callee: i64, arity: i64] return[i64] {
    mut g: i64 = G_gbinds;
    limit[g != 0] {
        if[bound_has_op[node_c[g], callee, arity] == 1] {
            return g;
        };
        mut xb: i64 = node_con[g];
        limit[xb != 0] {
            if[bound_has_op[xb, callee, arity] == 1] {
                return g;
            };
            set xb = node_next[xb];
        };
        set g = node_next[g];
    };
    return 0;
}

// name[a, rest...] -> a.name[rest...] on a store, or the operator
export func check_constraint_call[n: i64, want: i64] return[i64] {
    @unsafe {
        expr callee = apply_callee[n];
        expr a0     = apply_args[n];
        expr at0    = check_expr[a0, 0];
        if[as_ty[at0].kind == TY_STORE] {
            expr mb = mk_node[N_MEMBER, callee];
            node_set_a[mb, cstr_at[a0]];
            node_set_b[mb, cstr_at[node_a[callee]]];
            node_set_c[mb, node_b[callee]];
            apply_set_callee[n, mb];
            apply_set_args[n, node_next[a0]];
            node_set_next[a0, 0];
            // the op the bound promised: not a field access needing aggregate
            set G_con_call = 1;
            expr rt        = check_apply[n, want];
            set G_con_call = 0;
            return rt;
        };
        expr o  = op_operator[node_a[callee], node_b[callee]];
        expr a1 = node_next[a0];
        if[o == 0 || prim_has_op[node_a[callee], node_b[callee], ty_default[at0]] == 0] {
            zork_ref["16.2.2"];
            sem_err[
                "S050",
                n,
                msg_types[
                    "Type parameter bound violated: ",
                    at0,
                    " has no such operation",
                    ty_void[],
                    "",
                ],
            ];
            return set_ty[n, ty_error[]];
        };
        node_set_next[a0, 0];
        if[a1 == 0] {
            set deref[bitcast[n, rawptr], i64] = N_UNARY;
            apply_set_callee[n, o];
            apply_set_args[n, a0];
        } else {
            set deref[bitcast[n, rawptr], i64] = N_BINARY;
            apply_set_callee[n, o];
            apply_set_args[n, a0];
            node_set_c[n, a1];
        };
        node_set_e[n, 0];
        node_set_f[n, 0];
        return check_expr[n, want];
    };
}

// store[Iface] Impl: every interface op is provided; the impl's ops take
// the interface's contracts (book 17.13)
export func implement_interface[sd: i64, c: i64] {
    mut m: i64 = node_c[c];
    limit[m != 0] {
        if[node_kind[m] == N_OPDECL] {
            expr im = store_op_named[sd, func_name[m], func_name_len[m], count_args[func_params[m]]];
            if[im == 0] {
                constraint_miss[c, node_ty[sd], m, sd];
            } else {
                mut cl: i64 = node_con[m];
                limit[cl != 0] {
                    expr cp = node_clone[cl];
                    node_set_next[cp, 0];
                    list_append[node_con_at[im], cp];
                    set cl = node_next[cl];
                };
            };
        };
        set m = node_next[m];
    };
}

// ── interface implementations (book 17.13) ─────────────────────────────
// store[Iface] S: the pairs (S, Iface), so a ptr[S] converts to an Iface
// value and S's module emits the op table.

mut G_impls: i64 = 0;

export func iface_impl_add[sd: i64, iface: i64] {
    @unsafe {
        expr cell                                  = fe_alloc[16];
        set deref[bitcast[cell, rawptr], i64]      = sd;
        set deref[bitcast[cell +% 8, rawptr], i64] = iface;
        set G_impls                                = ty_cons[cell, G_impls];
    };
}

// the interface store declaration sd implements, or 0
export func store_iface_of[sd: i64] return[i64] {
    @unsafe {
        mut l: i64 = G_impls;
        limit[l != 0] {
            expr cell = as_ty[l].a;
            if[deref[bitcast[cell, rawptr], i64] == sd] {
                return deref[bitcast[cell +% 8, rawptr], i64];
            };
            set l = as_ty[l].b;
        };
        return 0;
    };
}

// the position of op m in interface iface (its table slot), or -1
export func iface_op_index[iface: i64, m: i64] return[i64] {
    mut i: i64 = 0;
    mut o: i64 = node_c[iface];
    limit[o != 0] {
        if[node_kind[o] == N_OPDECL] {
            if[o == m] {
                return i;
            };
            set i +%= 1;
        };
        set o = node_next[o];
    };
    return 0 -% 1;
}

// shared state: reads of G_constraints from other modules
export func gget_G_constraints[] return[i64] {
    return G_constraints;
}

export func gset_G_constraints[v: i64] {
    set G_constraints = v;
}

// shared state: reads of G_gbinds from other modules
export func gget_G_gbinds[] return[i64] {
    return G_gbinds;
}

export func gset_G_gbinds[v: i64] {
    set G_gbinds = v;
}
