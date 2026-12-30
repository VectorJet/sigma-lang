// features/ownership/check — unsafe, volatile, views and regions (book ch. 15).

use[
    AK_BITCAST,
    AK_VIEW,
    AK_VLOAD,
    AK_VSTORE,
    F_ISOLATED,
    F_RAW,
    F_UNSAFE,
    OPT_UNSAFE_PTRS,
    SF_MUT,
    SK_CONST,
    SK_FUNC,
    SK_GLOBAL,
    SK_OP,
    TN_I64,
    TY_ANY,
    TY_ARRAY,
    TY_BOOL,
    TY_CHAR,
    TY_CLOSURE,
    TY_CSTR,
    TY_ERROR,
    TY_F32,
    TY_F64,
    TY_FUNC,
    TY_IFACE,
    TY_INT,
    TY_PTR,
    TY_RAWPTR,
    TY_SLICE,
    TY_STORE,
    TY_STR,
    TY_TUPLE,
    TY_UNION,
    from defs
];
use[
    KW_INOUT,
    KW_ISOLATED,
    KW_NOESCAPE,
    KW_OWN,
    N_CLOSURE,
    N_FIELD,
    N_IDENT,
    N_MEMBER,
    N_OPDECL,
    N_STORE,
    N_TYPEFUNC,
    N_UNARY,
    from syntax
];
use[opt_on from rt];
use[
    node_a,
    node_b,
    node_binding,
    node_c,
    node_d,
    node_e,
    node_flags,
    node_kind,
    node_next,
    node_set_e,
    node_set_f,
    node_set_flags,
    node_ty,
    from node
];
use[as_sym, as_ty from records];
use[zork_reason, zork_ref from sigma::zork::context];
use[
    assignable,
    ty_default,
    ty_error,
    ty_mut_slice,
    ty_named,
    ty_size,
    ty_void,
    from sigma::compiler::infrastructure::types::database
];
use[gget_G_unsafe_depth, unsafe_block_used from sigma::compiler::core::hooks];
use[
    msg_name,
    msg_types,
    node_name_is,
    sem_actual,
    sem_err,
    sem_types,
    from sigma::compiler::infrastructure::sema::report
];
use[resolve_type from sigma::compiler::features::types::check];
use[check_value, set_ty from sigma::compiler::core::hooks];
use[gget_G_fn from sigma::compiler::core::hooks];
use[store_constraint, store_members from sigma::compiler::features::declarations::ast];
use[apply_callee from sigma::compiler::features::expressions::ast];
use[func_name, func_name_len, func_params from sigma::compiler::features::functions::ast];

// inside an unsafe function (or closure), or under -C unsafe-pointers
export func in_unsafe[] return[i64] {
    // a block inside an unsafe function grants nothing it did not have
    if[gget_G_unsafe_depth[] > 0 && (gget_G_fn[] == 0 || (node_flags[gget_G_fn[]] & F_UNSAFE) == 0)] {
        unsafe_block_used[];
    };
    if[opt_on[OPT_UNSAFE_PTRS] == 1] {
        return 1;
    };
    if[gget_G_unsafe_depth[] > 0] {
        return 1;
    };
    if[gget_G_fn[] != 0 && (node_flags[gget_G_fn[]] & F_UNSAFE) != 0] {
        return 1;
    };
    return 0;
}

// does a value of type t carry an address (book 5.8)?
export func ty_bearing[t: i64] return[i64] {
    @unsafe {
        if[t == 0] {
            return 0;
        };
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_PTR || k == TY_RAWPTR || k == TY_SLICE || k == TY_STR || k == TY_CSTR || k == TY_CLOSURE || k == TY_FUNC || k == TY_ANY || k == TY_IFACE] {
            return 1;
        };
        if[k == TY_ARRAY] {
            return ty_bearing[as_ty[t].a];
        };
        if[k == TY_STORE] {
            mut m: i64 = node_c[as_ty[t].c];
            limit[m != 0] {
                if[node_kind[m] == N_FIELD && ty_bearing[node_ty[m]] == 1] {
                    return 1;
                };
                set m = node_next[m];
            };
            return 0;
        };
        if[k == TY_UNION || k == TY_TUPLE] {
            return 1;
        };
        return 0;
    };
}

export func bitcastable[t: i64] return[i64] {
    @unsafe {
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_INT || k == TY_F32 || k == TY_F64 || k == TY_PTR || k == TY_RAWPTR || k == TY_CSTR || k == TY_BOOL || k == TY_CHAR || k == TY_FUNC] {
            return 1;
        };
        return 0;
    };
}

/*
 * i64 is the address integer of the library: on a target whose pointers are
 * narrower than 64 bits (arm32), bitcast between an 8-byte integer and a
 * pointer is an address conversion (truncate / zero-extend) rather than an
 * error (book 7.9)
 */
export func bitcast_addr[a: i64, b: i64] return[i64] {
    @unsafe {
        expr ka = deref[bitcast[a, rawptr], i64];
        expr kb = deref[bitcast[b, rawptr], i64];
        expr pa = ka == TY_PTR || ka == TY_RAWPTR || ka == TY_CSTR || ka == TY_FUNC;
        expr pb = kb == TY_PTR || kb == TY_RAWPTR || kb == TY_CSTR || kb == TY_FUNC;
        if[ka == TY_INT && ty_size[a] == 8 && pb && ty_size[b] < 8] {
            return 1;
        };
        if[kb == TY_INT && ty_size[b] == 8 && pa && ty_size[a] < 8] {
            return 1;
        };
        return 0;
    };
}

// bitcast[v, T] (book 7.9): same size, no check, unsafe only
export func check_bitcast[n: i64, args: i64] return[i64] {
    expr vt = ty_default[check_value[args, 0]];
    expr dt = resolve_type[node_next[args]];
    if[in_unsafe[] == 0] {
        zork_ref["5.15 7.9"];
        zork_reason["unsafe-context"];
        sem_err["S006", n, "bitcast is allowed only inside unsafe"];
    };
    if[as_ty[vt].kind == TY_ERROR || as_ty[dt].kind == TY_ERROR] {
        return set_ty[n, ty_error[]];
    };
    if[bitcastable[vt] == 0 || bitcastable[dt] == 0 || (ty_size[vt] != ty_size[dt] && bitcast_addr[vt, dt] == 0)] {
        zork_reason["bitcast-size"];
        sem_err[
            "S006",
            n,
            msg_types["bitcast needs scalar types of the same size: ", vt, " and ", dt, ""],
        ];
        return set_ty[n, ty_error[]];
    };
    node_set_f[n, AK_BITCAST];
    node_set_e[n, dt];
    return set_ty[n, dt];
}

// volatile_load[p] / volatile_store[p, v]: one hardware-register access of an
// 8/16/32/64-bit integer or pointer through p; sigil keeps every one of them
// (never merged, forwarded, reordered or dropped). Unsafe only.
export func check_volatile[n: i64, args: i64, st: i64] return[i64] {
    expr pt = check_value[args, 0];
    if[in_unsafe[] == 0] {
        zork_ref["5.15"];
        zork_reason["unsafe-context"];
        sem_err["S006", n, "volatile_load / volatile_store are allowed only inside unsafe"];
    };
    if[as_ty[pt].kind != TY_PTR] {
        if[as_ty[pt].kind != TY_ERROR] {
            sem_actual[pt];
            zork_reason["pointer-required"];
            sem_err[
                "S006",
                n,
                msg_types["volatile access needs a ptr[T], not ", pt, "", ty_void[], ""],
            ];
        };
        return set_ty[n, ty_error[]];
    };
    expr et     = as_ty[pt].a;
    mut ok: i64 = 0;
    if[as_ty[et].kind == TY_PTR || as_ty[et].kind == TY_RAWPTR] {
        set ok = 1;
    } elif[as_ty[et].kind == TY_INT && (as_ty[et].a == 8 || as_ty[et].a == 16 || as_ty[et].a == 32 || as_ty[et].a == 64)] {
        set ok = 1;
    };
    if[ok == 0] {
        if[as_ty[et].kind != TY_ERROR] {
            sem_actual[et];
            sem_err[
                "S007",
                n,
                msg_types[
                    "volatile access needs an 8/16/32/64-bit integer or a pointer, not ",
                    et,
                    "",
                    ty_void[],
                    "",
                ],
            ];
        };
        return set_ty[n, ty_error[]];
    };
    if[st == 1] {
        expr vt = check_value[node_next[args], et];
        if[assignable[vt, et] == 0] {
            sem_types[et, vt];
            sem_err[
                "S007",
                n,
                msg_types["volatile_store stores a ", vt, " into a ", et, ""],
            ];
        };
        node_set_f[n, AK_VSTORE];
        return set_ty[n, ty_void[]];
    };
    node_set_f[n, AK_VLOAD];
    return set_ty[n, et];
}

// view[p, n] (book 3.3.5): a slice rebuilt from raw parts, unsafe only
export func check_view[n: i64, args: i64] return[i64] {
    expr pt = check_value[args, 0];
    check_value[node_next[args], ty_named[TN_I64]];
    if[in_unsafe[] == 0] {
        zork_ref["5.15"];
        zork_reason["unsafe-context"];
        sem_err["S006", n, "view[p, n] is allowed only inside unsafe"];
    };
    if[as_ty[pt].kind != TY_PTR] {
        if[as_ty[pt].kind != TY_ERROR] {
            sem_actual[pt];
            zork_reason["pointer-required"];
            sem_err[
                "S006",
                n,
                msg_types["view[p, n] needs a ptr[T], not ", pt, "", ty_void[], ""],
            ];
        };
        return set_ty[n, ty_error[]];
    };
    node_set_f[n, AK_VIEW];
    return set_ty[n, ty_mut_slice[as_ty[pt].a]];
}

// store[region] Name { ... }
export func is_region_store[st: i64] return[i64] {
    if[st != 0 && node_kind[st] == N_STORE && store_constraint[st] != 0 && node_kind[store_constraint[st]] == N_IDENT && node_name_is[store_constraint[st], "region"] == 1] {
        return 1;
    };
    return 0;
}

// S022: every op of a region takes self as noescape (allocation) or as
// inout / own (release), so nothing releases memory behind a live pointer
export func check_region_ops[st: i64] {
    mut m: i64 = store_members[st];
    limit[m != 0] {
        if[node_kind[m] == N_OPDECL] {
            expr self_p = func_params[m];
            mut ok: i64 = 0;
            if[self_p != 0] {
                expr md = node_d[self_p];
                expr tn = node_c[self_p];
                if[md == KW_NOESCAPE || md == KW_INOUT] {
                    set ok = 1;
                };
                if[tn != 0 && node_kind[tn] == N_UNARY && (node_a[tn] == KW_OWN || node_a[tn] == KW_INOUT || node_a[tn] == KW_NOESCAPE)] {
                    set ok = 1;
                };
            };
            if[ok == 0] {
                zork_ref["5.12"];
                sem_err[
                    "S022",
                    m,
                    msg_name[
                        "Region op '",
                        func_name[m],
                        func_name_len[m],
                        "' must take self as noescape ptr (allocation), inout or own (release)",
                    ],
                ];
            };
        };
        set m = node_next[m];
    };
}

// is t a region store, or a pointer to one?
export func ty_is_region[t: i64] return[i64] {
    mut x: i64 = t;
    if[x != 0 && as_ty[x].kind == TY_PTR] {
        set x = as_ty[x].a;
    };
    if[x != 0 && as_ty[x].kind == TY_STORE && is_region_store[as_ty[x].c] == 1] {
        return 1;
    };
    return 0;
}

// an argument for an `isolated closure` parameter: a closure literal,
// checked as isolated code (S021 for anything else)
export func mark_isolated_args[n: i64, args: i64, skip: i64] {
    expr callee = apply_callee[n];
    if[callee == 0 || (node_kind[callee] != N_IDENT && node_kind[callee] != N_MEMBER) || node_e[callee] == 0] {
        return;
    };
    expr cs = node_binding[callee];
    if[(cs.kind != SK_FUNC && cs.kind != SK_OP) || cs.decl == 0] {
        return;
    };
    mut dp: i64 = node_c[cs.decl];
    if[skip == 1 && dp != 0] {
        set dp = node_next[dp];
    };
    mut a: i64 = args;
    limit[a != 0 && dp != 0] {
        expr tn = node_c[dp];
        if[tn != 0 && node_kind[tn] == N_UNARY && node_a[tn] == KW_ISOLATED && (node_kind[node_b[tn]] != N_TYPEFUNC || (node_flags[node_b[tn]] & F_RAW) != 0)] {
            if[node_kind[a] == N_CLOSURE] {
                node_set_flags[a, node_flags[a] | F_ISOLATED];
            } else {
                zork_ref["5.13"];
                sem_err[
                    "S021",
                    a,
                    "An isolated closure parameter takes a closure literal, checked as isolated code",
                ];
            };
        };
        set a  = node_next[a];
        set dp = node_next[dp];
    };
}

// S021: a spawned closure captures by value only pointer-free values (or
// constants and immutable globals), by move only owned values; never borrow
export func check_sendable[c: i64, mode_: i64, ct: i64, os: i64] {
    if[mode_ == 1] {
        zork_ref["5.13"];
        sem_err[
            "S021",
            c,
            "A spawned closure cannot borrow[...]: data crosses threads only by transfer",
        ];
        return;
    };
    if[mode_ == 0 && ty_bearing[ct] == 1] {
        if[os != 0 && (as_sym[os].kind == SK_CONST || (as_sym[os].kind == SK_GLOBAL && (as_sym[os].flags & SF_MUT) == 0))] {
            return;
        };
        zork_ref["5.13"];
        sem_err[
            "S021",
            c,
            msg_types[
                "value[...] of a ",
                ct,
                " shares a pointer with another thread: move[...] an owned value instead",
                ty_void[],
                "",
            ],
        ];
    };
}
