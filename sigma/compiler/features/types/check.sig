// features/types/check — resolving a type expression to a type, and the built-in
// integer and type names.

use[
    F_ISOLATED,
    F_PATH,
    F_RAW,
    SF_GENERIC,
    SK_IFACE,
    SK_NS,
    SK_STORE,
    SK_TYPE,
    TN_ANY,
    TN_BOOL,
    TN_CHAR,
    TN_CSTR,
    TN_F32,
    TN_F64,
    TN_I64,
    TN_NULL,
    TN_RAWPTR,
    TN_STR,
    TN_SYM,
    TN_U8,
    TY_SLICE,
    TY_UNION,
    T_BANG,
    T_STAR,
    from defs
];
use[
    KW_ISOLATED,
    KW_MUT,
    N_APPLY,
    N_BINARY,
    N_IDENT,
    N_MEMBER,
    N_NAMEDARG,
    N_TRY,
    N_TUPLE,
    N_TYPEFUNC,
    N_TYPEUNION,
    N_UNARY,
    N_WILD,
    from syntax
];
use[byte_at, byte_of, cstr_at, fe_alloc, range_is, str_of from rt];
use[
    node_a,
    node_b,
    node_c,
    node_clone,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_set_b,
    node_set_flags,
    node_set_next,
    node_set_ty,
    from node
];
use[as_sym, as_ty, sym_h, sym_some, symbol, ty_h from records];
use[zork_reason, zork_ref, zork_symbol, zork_what from sigma::zork::context];
use[zork_error_count from sigma::zork::zork];
use[
    ty_array,
    ty_closure,
    ty_cons,
    ty_error,
    ty_func_eff,
    ty_int,
    ty_int_big,
    ty_mut_slice,
    ty_named,
    ty_ptr,
    ty_slice,
    ty_void,
    from sigma::compiler::infrastructure::types::database
];
use[meta_family_named, ty_meta from sigma::compiler::meta::types::family];
use[
    ty_infer_set,
    ty_result,
    ty_tuple,
    ty_union_of,
    union_find_named,
    from sigma::compiler::infrastructure::types::unions
];
use[global_find from sigma::compiler::infrastructure::types::scope];
use[ident_text, ident_text_len, msg_name, node_name_is, sem_err from sigma::compiler::infrastructure::sema::report];
use[refinement_of from sigma::compiler::features::contracts::check];
use[eval_const, gget_G_cv, gset_G_cv, width_big from sigma::compiler::features::comptime::check];
use[concrete_type from sigma::compiler::meta::ladder::concrete];
use[
    gbind_find,
    generic_store_of,
    gget_G_gbinds,
    gset_G_gbinds,
    instantiate_store,
    type_args,
    from sigma::compiler::core::hooks
];
use[resolve_math_type from sigma::compiler::features::math::check];
use[resolve_simd_type from sigma::compiler::core::hooks];
use[check_value, is_type_expr, path_namespace, path_text from sigma::compiler::core::hooks];
use[module_member from sigma::compiler::core::hooks];
use[bi_from, bi_is_zero, bi_sign, bi_to_i64 from bigint];
use[cte_eval_now, cte_value from sigma::compiler::core::hooks];
use[try_operand from sigma::compiler::features::errors::ast];
use[
    apply_args,
    apply_callee,
    binary_lhs,
    binary_rhs,
    ident_name,
    ident_name_len,
    namedarg_name,
    namedarg_name_len,
    namedarg_value,
    unary_operand,
    from sigma::compiler::features::expressions::ast
];
use[typefunc_ret, typeunion_member from sigma::compiler::features::types::ast];
use[F_EFFECT from defs];

export func list_append_ty[hp: i64, t: i64] {
    @unsafe {
        expr c = ty_cons[t, 0];
        if[deref[bitcast[hp, rawptr], i64] == 0] {
            set deref[bitcast[hp, rawptr], i64] = c;
            return;
        };
        mut x: i64 = deref[bitcast[hp, rawptr], i64];
        limit[as_ty[x].b != 0] {
            set x = as_ty[x].b;
        };
        set as_ty[x].b = c;
    };
}

// iN / uN spelled as an identifier -> width, else 0
export func int_name_bits[p: i64, n: i64] return[i64] {
    if[n < 2] {
        return 0;
    };
    expr c = byte_of[p];
    if[c != 105 && c != 117] {
        return 0;
    };
    mut v: i64 = 0;
    mut k: i64 = 1;
    limit[k < n][k +%= 1] {
        expr d = byte_at[p, k];
        if[d < 48 || d > 57] {
            return 0;
        };
        set v = v *% 10 +% d -% 48;
        if[v > 16777216] {
            return 0 -% 1;
        };
    };
    if[byte_at[p, 1] == '0' as i64] {
        return 0;
    };
    return v;
}

// STYPE of an alias while its right side is being resolved (cycle detection)
const ALIAS_RESOLVING: i64 = 0 -% 1;

// the type an alias symbol stands for, resolving it on first use. Reaching
// an alias again while its own right side is resolved is a cycle: an alias
// is a transparent synonym (book 2.3.2), so it would be an infinite type.
export func alias_type[s: ptr[symbol], at: i64] return[i64] {
    expr cur = ty_h[s.ty];
    if[cur == ALIAS_RESOLVING] {
        zork_symbol[cstr_at[s.name], s.len];
        sem_err[
            "S101",
            at,
            msg_name[
                "Type alias '",
                s.name,
                s.len,
                "' refers to itself; a recursive type must be a store",
            ],
        ];
        return ty_error[];
    };
    if[cur != 0] {
        return cur;
    };
    if[(s.flags & SF_GENERIC) != 0] {
        zork_symbol[cstr_at[s.name], s.len];
        zork_what["type alias"];
        sem_err[
            "S049",
            at,
            msg_name[
                "Generic type alias '",
                s.name,
                s.len,
                "' needs type arguments",
            ],
        ];
        return ty_error[];
    };
    set s.ty = as_ty[ALIAS_RESOLVING];
    expr rt  = resolve_type[node_c[s.decl]];
    set s.ty = as_ty[rt];
    return rt;
}

func resolve_ident_type[n: i64] return[i64] {
    expr p    = ident_name[n];
    expr len  = ident_name_len[n];
    expr bits = int_name_bits[p, len];
    if[bits < 0] {
        sem_err["S039", n, "Integer width exceeds the compiler's resources"];
        return ty_error[];
    };
    if[bits > 0] {
        if[byte_of[p] == 'i' as i64] {
            return ty_int[bits, 1];
        };
        return ty_int[bits, 0];
    };
    if[range_is[p, len, "int"] == 1] { return ty_named[TN_I64]; };
    if[range_is[p, len, "float"] == 1 || range_is[p, len, "f64"] == 1] { return ty_named[TN_F64]; };
    if[range_is[p, len, "f32"] == 1] { return ty_named[TN_F32]; };
    if[range_is[p, len, "byte"] == 1] { return ty_named[TN_U8]; };
    if[range_is[p, len, "bool"] == 1] { return ty_named[TN_BOOL]; };
    if[range_is[p, len, "bit"] == 1] { return ty_int[1, 0]; };
    if[range_is[p, len, "char"] == 1] { return ty_named[TN_CHAR]; };
    if[range_is[p, len, "str"] == 1] { return ty_named[TN_STR]; };
    if[range_is[p, len, "cstr"] == 1] { return ty_named[TN_CSTR]; };
    if[range_is[p, len, "void"] == 1] { return ty_void[]; };
    if[range_is[p, len, "any"] == 1] { return ty_named[TN_ANY]; };
    if[range_is[p, len, "rawptr"] == 1 || range_is[p, len, "voidptr"] == 1] { return ty_named[TN_RAWPTR]; };
    if[range_is[p, len, "null"] == 1] { return ty_named[TN_NULL]; };
    if[range_is[p, len, "sym"] == 1] { return ty_named[TN_SYM]; };
    expr gb = gbind_find[p, len];
    if[gb != 0] {
        return gb;
    };
    expr mf = meta_family_named[p, len];
    if[mf != 0 && !sym_some[global_find[cstr_at[p], len]]] {
        return ty_meta[mf];
    };
    expr s = global_find[cstr_at[p], len];
    if[sym_some[s] && s.kind == SK_STORE && (s.flags & SF_GENERIC) != 0] {
        zork_symbol[cstr_at[p], len];
        zork_what["generic store"];
        sem_err["S049", n, msg_name["Generic store '", p, len, "' needs type arguments"]];
        return ty_error[];
    };
    if[sym_some[s] && (s.kind == SK_STORE || s.kind == SK_IFACE)] {
        if[s.kind == SK_IFACE && (node_flags[s.decl] & F_EFFECT) != 0] {
            return effect_not_type[n, p, len];
        };
        return ty_h[s.ty];
    };
    if[sym_some[s] && s.kind == SK_TYPE] {
        return alias_type[s, n];
    };
    zork_symbol[cstr_at[p], len];
    zork_what["type"];
    sem_err["C051", n, msg_name["Unknown type '", p, len, "'"]];
    return ty_error[];
}

// an effect has no values: its operations go to the handler in scope
func effect_not_type[n: i64, p: i64, len: i64] return[i64] {
    zork_ref["17.9.4"];
    zork_symbol[cstr_at[p], len];
    zork_what["effect"];
    sem_err[
        "C051",
        n,
        msg_name["'", p, len, "' is an effect, not a type: list it in effect[...], or perform its operations"],
    ];
    return ty_error[];
}

func resolve_member_type[n: i64] return[i64] {
    // module::Type
    expr nso = path_namespace[node_a[n]];
    if[nso != 0 && (node_flags[n] & F_PATH) == 0] {
        sem_err[
            "C063",
            n,
            msg_name[
                "A module type is written with '::': write '",
                0,
                0,
                msg_name[path_text[node_a[n]], node_b[n], node_c[n], "'"],
            ],
        ];
        return ty_error[];
    };
    if[nso != 0 && as_sym[nso].kind == SK_NS] {
        expr tm = module_member[nso, node_b[n], node_c[n], n];
        if[tm != 0 && (as_sym[tm].kind == SK_STORE || as_sym[tm].kind == SK_TYPE || as_sym[tm].kind == SK_IFACE)] {
            if[as_sym[tm].kind == SK_TYPE] {
                return alias_type[as_sym[tm], n];
            };
            if[as_sym[tm].kind == SK_IFACE && (node_flags[as_sym[tm].decl] & F_EFFECT) != 0] {
                return effect_not_type[n, node_b[n], node_c[n]];
            };
            return ty_h[as_sym[tm].ty];
        };
    };
    if[nso == 0 && node_kind[node_a[n]] == N_IDENT && is_type_expr[node_a[n]] == 1] {
        // tok.Num: a variant names a value of its enum, not a type
        expr ut = resolve_type[node_a[n]];
        if[as_ty[ut].kind == TY_UNION && union_find_named[ut, node_b[n], node_c[n]] != 0] {
            zork_reason["variant-not-type"];
            zork_symbol[cstr_at[node_b[n]], node_c[n]];
            zork_what["variant"];
            sem_err[
                "S006",
                n,
                msg_name[
                    "Variant '",
                    node_b[n],
                    node_c[n],
                    "' is not a type: every variant has its enum's type, so name the enum",
                ],
            ];
            return ty_error[];
        };
    };
    zork_what["type"];
    sem_err["C051", n, "Unknown type"];
    return ty_error[];
}

func resolve_apply_store[n: i64, callee: i64, a1: i64] return[i64] {
    mut mgt: i64 = generic_store_of[callee];
    if[node_kind[callee] == N_IDENT && gbind_find[node_a[callee], node_b[callee]] == 0] {
        expr gss = global_find[cstr_at[ident_name[callee]], ident_name_len[callee]];
        if[sym_some[gss] && gss.kind == SK_STORE && (gss.flags & SF_GENERIC) != 0] {
            set mgt = sym_h[gss];
        };
    };
    if[mgt == 0] {
        return 0;
    };
    expr ist = instantiate_store[mgt, type_args[a1], n];
    if[ist == 0] {
        return ty_error[];
    };
    return ty_h[as_sym[ist].ty];
}

func resolve_apply_pointer[n: i64, callee: i64, a1: i64] return[i64] {
    if[node_name_is[callee, "ptr"] == 1 || node_name_is[callee, "rawptr"] == 1] {
        if[a1 == 0] {
            return ty_named[TN_RAWPTR];
        };
        return ty_ptr[concrete_type[resolve_type[a1], a1, "A pointee"]];
    };
    if[node_kind[callee] == N_APPLY && node_name_is[node_a[callee], "ptr"] == 1] {
        return ty_ptr[resolve_type[apply_args[callee]]];
    };
    if[(node_name_is[callee, "simd"] == 1 || node_name_is[callee, "mask"] == 1) && a1 != 0] {
        // machine vectors (book 2.2.3a)
        return resolve_simd_type[n, callee, a1];
    };
    if[(node_name_is[callee, "vector"] == 1 || node_name_is[callee, "matrix"] == 1 || node_name_is[callee, "tensor"] == 1) && a1 != 0] {
        return resolve_math_type[n, callee, a1];
    };
    if[refinement_of[n] != 0] {
        return resolve_type[a1];
    };
    if[node_name_is[callee, "slice"] == 1 && a1 != 0] {
        return ty_slice[concrete_type[resolve_type[a1], a1, "A slice element"]];
    };
    if[node_name_is[callee, "rawslice"] == 1 && a1 != 0] {
        return ty_ptr[concrete_type[resolve_type[a1], a1, "A pointee"]];
    };
    return 0;
}

func resolve_array_length[n: i64, dim: i64] return[i64] {
    mut done: i64 = eval_const[dim];
    if[done == 0] {
        check_value[dim, ty_named[TN_I64]];
        if[zork_error_count[] == 0 && cte_eval_now[dim] == 1] {
            gset_G_cv[cte_value[]];
            set done = 1;
        };
    };
    if[done == 0 || gget_G_cv[] < 0] {
        zork_what["array length"];
        sem_err["P031", dim, "An array dimension must be a non-negative compile-time constant"];
        return 0 -% 1;
    };
    return gget_G_cv[];
}

func resolve_apply_array[n: i64, callee: i64, a1: i64] return[i64] {
    guard[node_name_is[callee, "array"] == 1] else { return 0; };
    if[a1 == 0 || node_next[a1] == 0] {
        zork_reason["array-type-args"];
        zork_what["array type"];
        sem_err["S006", n, "array[T, N] needs an element type and a length"];
        return ty_error[];
    };
    expr et = concrete_type[resolve_type[a1], a1, "An array element"];
    expr d1 = resolve_array_length[n, node_next[a1]];
    if[d1 < 0] {
        return ty_error[];
    };
    if[node_next[node_next[a1]] != 0] {
        expr inner = node_clone[n];
        expr ia    = node_clone[a1];
        node_set_next[ia, node_next[node_next[a1]]];
        node_set_b[inner, cstr_at[ia]];
        return ty_array[resolve_type[inner], d1];
    };
    return ty_array[et, d1];
}

func resolve_apply_width[n: i64, callee: i64, a1: i64] return[i64] {
    if[node_name_is[callee, "u"] == 1 || node_name_is[callee, "i"] == 1] {
        // exact at any size: the width is an arbitrary-precision value, not an i64
        expr w = width_big[a1];
        if[w == 0 || bi_sign[w] == 1 || bi_is_zero[w] == 1] {
            zork_what["integer width"];
            sem_err["S069", n, "An integer width must be a positive compile-time constant"];
            return ty_error[];
        };
        return ty_int_big[w, node_name_is[callee, "i"]];
    };
    return 0;
}

func resolve_apply_union[callee: i64, a1: i64] return[i64] {
    @unsafe {
        if[node_name_is[callee, "union"] == 1] {
            expr uh     = fe_alloc[8];
            mut ua: i64 = a1;
            limit[ua != 0] {
                list_append_ty[uh, resolve_type[ua]];
                set ua = node_next[ua];
            };
            return ty_union_of[deref[bitcast[uh, rawptr], i64]];
        };
        if[node_name_is[callee, "Option"] == 1 && a1 != 0] {
            expr oh = fe_alloc[8];
            list_append_ty[oh, resolve_type[a1]];
            list_append_ty[oh, ty_named[TN_NULL]];
            return ty_union_of[deref[bitcast[oh, rawptr], i64]];
        };
        if[node_name_is[callee, "Result"] == 1 && a1 != 0 && node_next[a1] != 0] {
            return ty_result[resolve_type[a1], resolve_type[node_next[a1]]];
        };
        return 0;
    };
}

func resolve_apply_int_spec[n: i64, callee: i64, a1: i64] return[i64] {
    guard[node_name_is[callee, "int"] == 1] else { return 0; };
    mut sg: i64  = 1;
    mut w: i64   = bi_from[64];
    mut a: i64   = a1;
    mut pos: i64 = 0;
    limit[a != 0] {
        mut v: i64     = a;
        mut which: i64 = pos;
        if[node_kind[a] == N_NAMEDARG] {
            set v     = namedarg_value[a];
            set which = range_is[namedarg_name[a], namedarg_name_len[a], "width"];
        };
        expr bv = width_big[v];
        if[bv == 0] {
            sem_err["P031", v, "int[signed, width] needs compile-time arguments"];
            return ty_error[];
        };
        if[which == 0] {
            set sg = bi_to_i64[bv];
        } else {
            set w = bv;
        };
        set pos += 1;
        set a = node_next[a];
    };
    if[bi_sign[w] == 1 || bi_is_zero[w] == 1] {
        zork_what["integer width"];
        sem_err["S069", n, "An integer width must be positive"];
        return ty_error[];
    };
    return ty_int_big[w, sg];
}

/*
 * Name[args] for a generic alias (book 16.2.6): its parameters are bound to
 * the arguments while its right side is resolved, so the alias expands at
 * the use site. Aliases are structural, so nothing is cached per instance.
 * SAUX counts expansions in progress: a generic alias reached again from its
 * own right side would expand forever (S101).
 */
func resolve_apply_alias[n: i64, callee: i64, a1: i64] return[i64] {
    if[node_kind[callee] != N_IDENT || gbind_find[node_a[callee], node_b[callee]] != 0] {
        return 0;
    };
    expr s = global_find[cstr_at[ident_name[callee]], ident_name_len[callee]];
    if[!sym_some[s] || s.kind != SK_TYPE || (s.flags & SF_GENERIC) == 0] {
        return 0;
    };
    if[s.aux > 0] {
        zork_symbol[cstr_at[s.name], s.len];
        sem_err[
            "S101",
            n,
            msg_name[
                "Type alias '",
                s.name,
                s.len,
                "' refers to itself; a recursive type must be a store",
            ],
        ];
        return ty_error[];
    };
    expr d = s.decl;
    // count parameters and arguments
    mut np: i64 = 0;
    mut x: i64  = node_f[d];
    limit[x != 0] {
        set np += 1;
        set x = node_next[x];
    };
    mut na: i64 = 0;
    set x       = a1;
    limit[x != 0] {
        set na += 1;
        set x = node_next[x];
    };
    if[np != na] {
        zork_what["type arguments"];
        sem_err["S008", n, "Wrong number of type arguments"];
        return ty_error[];
    };
    // bindings: a copy of each parameter carrying its argument's type,
    // in front of the bindings already in scope
    expr save     = gget_G_gbinds[];
    mut head: i64 = 0;
    mut last: i64 = 0;
    mut p: i64    = node_f[d];
    mut a: i64    = a1;
    limit[p != 0] {
        expr b = node_clone[p];
        node_set_ty[b, concrete_type[resolve_type[a], a, "A type argument"]];
        node_set_next[b, 0];
        if[last == 0] {
            set head = b;
        } else {
            node_set_next[last, b];
        };
        set last = b;
        set p    = node_next[p];
        set a    = node_next[a];
    };
    node_set_next[last, save];
    gset_G_gbinds[head];
    set s.aux = s.aux + 1;
    expr t    = resolve_type[node_c[d]];
    set s.aux = s.aux - 1;
    gset_G_gbinds[save];
    return t;
}

func resolve_apply_type[n: i64] return[i64] {
    expr callee       = apply_callee[n];
    expr a1           = apply_args[n];
    mut resolved: i64 = resolve_apply_alias[n, callee, a1];
    if[resolved != 0] { return resolved; };
    set resolved = resolve_apply_store[n, callee, a1];
    if[resolved != 0] { return resolved; };
    set resolved = resolve_apply_pointer[n, callee, a1];
    if[resolved != 0] { return resolved; };
    set resolved = resolve_apply_array[n, callee, a1];
    if[resolved != 0] { return resolved; };
    set resolved = resolve_apply_width[n, callee, a1];
    if[resolved != 0] { return resolved; };
    set resolved = resolve_apply_union[callee, a1];
    if[resolved != 0] { return resolved; };
    return resolve_apply_int_spec[n, callee, a1];
}

export func resolve_type[n: i64] return[i64] {
    @unsafe {
        if[n == 0] {
            return ty_void[];
        };
        expr k = node_kind[n];
        if[k == N_IDENT] {
            return resolve_ident_type[n];
        };
        if[k == N_MEMBER && (node_kind[node_a[n]] == N_IDENT || (node_flags[n] & F_PATH) != 0)] {
            return resolve_member_type[n];
        };
        if[k == N_UNARY && node_a[n] == T_STAR] {
            return ty_ptr[resolve_type[unary_operand[n]]];
        };
        if[k == N_UNARY && node_a[n] == KW_ISOLATED && node_b[n] != 0 && node_kind[node_b[n]] == N_TYPEFUNC && (node_flags[node_b[n]] & F_RAW) == 0] {
            // isolated func[P...] return[R]: a function pointer to isolated code
            node_set_flags[node_b[n], node_flags[node_b[n]] | F_ISOLATED];
            return resolve_type[unary_operand[n]];
        };
        if[k == N_UNARY && node_a[n] == KW_MUT] {
            // mut slice[T]: a view that writes (book 2.2.4); mut over
            // anything else is a modifier only
            expr inner = resolve_type[unary_operand[n]];
            if[as_ty[inner].kind == TY_SLICE] {
                return ty_mut_slice[as_ty[inner].a];
            };
            return inner;
        };
        if[k == N_UNARY] {
            // own / mut / noescape / inout / isolated: modifiers over the type
            return resolve_type[unary_operand[n]];
        };
        if[k == N_APPLY] {
            expr resolved = resolve_apply_type[n];
            if[resolved != 0] {
                return resolved;
            };
        };
        if[k == N_TUPLE || (k == N_APPLY && node_kind[apply_callee[n]] == N_IDENT && node_name_is[apply_callee[n], "tuple"] == 1 && gbind_find[node_a[apply_callee[n]], node_b[apply_callee[n]]] == 0)] {
            // tuple[T1, T2, ...] or (T1, T2, ...): a heterogeneous fixed
            // collection laid out like a store of the same fields (book 2.2.2)
            mut m: i64 = 0;
            if[k == N_TUPLE] {
                set m = node_a[n];
            } else {
                set m = apply_args[n];
            };
            if[m == 0] {
                zork_what["tuple type"];
                sem_err["C051", n, "A tuple type needs its member types"];
                return ty_error[];
            };
            expr head = fe_alloc[8];
            limit[m != 0] {
                list_append_ty[head, concrete_type[resolve_type[m], m, "A tuple member"]];
                set m = node_next[m];
            };
            return ty_tuple[deref[bitcast[head, rawptr], i64]];
        };
        if[k == N_TYPEUNION] {
            expr uh     = fe_alloc[8];
            mut um: i64 = typeunion_member[n];
            limit[um != 0] {
                list_append_ty[uh, resolve_type[um]];
                set um = node_next[um];
            };
            return ty_union_of[deref[bitcast[uh, rawptr], i64]];
        };
        if[k == N_BINARY && node_a[n] == T_BANG] {
            // T!E = Result[T, E] (book 23.4.2)
            expr okt = resolve_type[binary_lhs[n]];
            expr en  = binary_rhs[n];
            if[node_kind[en] == N_WILD || node_name_is[en, "_"] == 1] {
                // T!_ (book 23.4.3): the body decides the error set
                return ty_result[okt, ty_infer_set[]];
            };
            return ty_result[okt, resolve_type[en]];
        };
        if[k == N_TRY && (node_flags[n] & F_RAW) != 0] {
            // T? = T | null
            expr oh = fe_alloc[8];
            list_append_ty[oh, resolve_type[try_operand[n]]];
            list_append_ty[oh, ty_named[TN_NULL]];
            return ty_union_of[deref[bitcast[oh, rawptr], i64]];
        };
        if[k == N_APPLY && node_name_is[node_a[n], "closure"] == 1] {
            return ty_error[];
        };
        if[k == N_TYPEFUNC] {
            expr head     = fe_alloc[8];
            mut tail: i64 = 0;
            mut p: i64    = node_a[n];
            limit[p != 0] {
                expr cell = ty_cons[resolve_type[p], 0];
                if[tail == 0] {
                    set deref[bitcast[head, rawptr], i64] = cell;
                } else {
                    set as_ty[tail].b = cell;
                };
                set tail = cell;
                set p    = node_next[p];
            };
            mut rt: i64 = ty_void[];
            if[typefunc_ret[n] != 0] {
                set rt = resolve_type[typefunc_ret[n]];
            };
            if[(node_flags[n] & F_RAW) != 0] {
                return ty_closure[deref[bitcast[head, rawptr], i64], rt];
            };
            if[(node_flags[n] & F_ISOLATED) != 0] {
                return ty_func_eff[deref[bitcast[head, rawptr], i64], rt, 3];
            };
            return ty_func_eff[deref[bitcast[head, rawptr], i64], rt, 0];
        }; zork_what["type"];
        sem_err["C051", n, "Unknown or unsupported type"];
        return ty_error[];
    };
}

export func is_builtin_type_name[n: i64] return[i64] {
    return match str_of[ident_text[n], ident_text_len[n]] {
        "int" => 1,
        "float" => 1,
        "f32" => 1,
        "f64" => 1,
        "byte" => 1,
        "bool" => 1,
        "char" => 1,
        "str" => 1,
        "cstr" => 1,
        // the type words that are names, not keywords (book Appendix B.3):
        // a type where no value of that name is in scope
        "bit" => 1,
        "complex" => 1,
        "any" => 1,
        "rawptr" => 1,
        "voidptr" => 1,
        "sym" => 1,
        "ptr" => 1,
        "array" => 1,
        "slice" => 1,
        "rawslice" => 1,
        "matrix" => 1,
        "tensor" => 1,
        "tuple" => 1,
        "raw" => 1,
        _ => 0,
    };
}
