/*
 * features/simd/check — machine vectors simd[T, N] and mask[N] (book 2.2.3a).
 *
 * Both are arrays with a kind of their own (TC = 4 simd, 5 mask): the layout
 * of array[T, N] / array[bool, N], converted only with `as`. Operators work
 * lane by lane; a scalar operand applies to every lane. Checked nodes carry
 * N_F = SIMD_F and N_E = the operand shape (0 two vectors, 1 scalar on the
 * left, 2 scalar on the right) for features/simd/lower.
 */

use[
    AK_MATH,
    TN_BOOL,
    TN_I64,
    TY_ARRAY,
    TY_ERROR,
    TY_F32,
    TY_F64,
    TY_FLIT,
    TY_SLICE,
    TY_ULIT,
    T_AMP,
    T_EQEQ,
    T_GE,
    T_GT,
    T_LE,
    T_LT,
    T_MINUS,
    T_MINUSW,
    T_NE,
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
use[N_ARRAYLIT from syntax];
use[buf_byte, buf_cstr, buf_cstr_copy, buf_int, buf_new, cstr_at from rt];
use[node_a, node_kind, node_next, node_set_e, node_set_f from node];
use[as_ty from records];
use[zork_reason, zork_what from sigma::zork::context];
use[
    assignable,
    ty_array,
    ty_error,
    ty_is_int,
    ty_is_numeric,
    ty_named,
    ty_slice_is_mut,
    ty_void,
    from sigma::compiler::infrastructure::types::database
];
use[ty_math, ty_math_kind, ty_scalar from sigma::compiler::meta::types::mathematical::family];
use[msg_types, node_name_is, sem_actual, sem_err, sem_types from sigma::compiler::infrastructure::sema::report];
use[eval_const, gget_G_cv from sigma::compiler::features::comptime::check];
use[math_len from sigma::compiler::features::math::check];
use[resolve_type from sigma::compiler::features::types::check];
use[check_expr, check_value, concretize, set_ty from sigma::compiler::core::hooks];
use[check_mutable from sigma::compiler::features::bindings::check];
use[vec_lane_ok from sigma::compiler::features::math::lower];
use[binary_lhs, binary_rhs from sigma::compiler::features::expressions::ast];

// the math kinds (TC) of the two machine-vector types, and the node mode
public const SIMD_KIND: i64 = 4;
public const MASK_KIND: i64 = 5;
public const SIMD_F: i64    = 20;

export func is_simd_type[t: i64] return[i64] {
    if[t != 0 && ty_math_kind[t] == SIMD_KIND] {
        return 1;
    };
    return 0;
}

export func is_mask_type[t: i64] return[i64] {
    if[t != 0 && ty_math_kind[t] == MASK_KIND] {
        return 1;
    };
    return 0;
}

export func ty_simd[et: i64, cnt: i64] return[i64] {
    expr nb = buf_new[48];
    buf_cstr[nb, "simd["];
    buf_cstr[nb, cstr_at[as_ty[et].name]];
    buf_cstr[nb, ", "];
    buf_int[nb, cnt];
    buf_byte[nb, 93];
    return ty_math[SIMD_KIND, ty_array[et, cnt], buf_cstr_copy[nb]];
}

export func ty_mask[cnt: i64] return[i64] {
    expr nb = buf_new[32];
    buf_cstr[nb, "mask["];
    buf_int[nb, cnt];
    buf_byte[nb, 93];
    return ty_math[MASK_KIND, ty_array[ty_named[TN_BOOL], cnt], buf_cstr_copy[nb]];
}

// a lane count: a compile-time constant from 1 to 4096 (book 2.2.3a)
func lane_count[n: i64, a: i64] return[i64] {
    if[a == 0 || eval_const[a] == 0 || gget_G_cv[] < 1 || gget_G_cv[] > 4096] {
        zork_what["lane count"];
        sem_err[
            "P031",
            n,
            "A simd or mask lane count must be a compile-time constant from 1 to 4096",
        ];
        return 0 -% 1;
    };
    return gget_G_cv[];
}

// simd[T, N] and mask[N]
export func resolve_simd_type[n: i64, callee: i64, a1: i64] return[i64] {
    if[node_name_is[callee, "mask"] == 1] {
        expr mc = lane_count[n, a1];
        if[mc < 0] {
            return ty_error[];
        };
        return ty_mask[mc];
    };
    expr et = resolve_type[a1];
    if[vec_lane_ok[et] == 0] {
        sem_actual[et];
        sem_err[
            "S007",
            a1,
            msg_types[
                "simd lanes are i8, u8, i16, u16, i32, u32, i64, u64, f32 or f64, not ",
                et,
                "",
                ty_void[],
                "",
            ],
        ];
        return ty_error[];
    };
    expr c = lane_count[n, node_next[a1]];
    if[c < 0] {
        return ty_error[];
    };
    return ty_simd[et, c];
}

// a scalar operand in a lane position: a literal takes the lane type
func scalar_ok[s_n: i64, st: i64, et: i64] return[i64] {
    if[ty_is_numeric[st] == 0] {
        return 0;
    };
    if[as_ty[st].kind == TY_ULIT || as_ty[st].kind == TY_FLIT] {
        concretize[s_n, et];
        return 1;
    };
    return assignable[st, et];
}

func is_cmp[o: i64] return[i64] {
    if[o == T_EQEQ || o == T_NE || o == T_LT || o == T_LE || o == T_GT || o == T_GE] {
        return 1;
    };
    return 0;
}

// the operand shape of two operands of which one is a simd value: 0, 1
// or 2 (see the header), or -1 when they do not fit together
func simd_shape[l: i64, lt: i64, r: i64, rt: i64] return[i64] {
    if[is_simd_type[lt] == 1 && is_simd_type[rt] == 1] {
        if[lt == rt] {
            return 0;
        };
        return 0 -% 1;
    };
    if[is_simd_type[lt] == 1 && scalar_ok[r, rt, ty_scalar[lt]] == 1] {
        return 2;
    };
    if[is_simd_type[rt] == 1 && scalar_ok[l, lt, ty_scalar[rt]] == 1] {
        return 1;
    };
    return 0 -% 1;
}

export func check_simd_binary[n: i64, o: i64, lt: i64, rt: i64] return[i64] {
    expr l = binary_lhs[n];
    expr r = binary_rhs[n];
    if[is_mask_type[lt] == 1 || is_mask_type[rt] == 1] {
        if[lt != rt || (o != T_AMP && o != T_PIPE && o != T_XOR)] {
            sem_types[lt, rt];
            sem_err[
                "S004",
                n,
                msg_types[
                    "Masks combine with & | ^^ on two masks of one size, found ",
                    lt,
                    " and ",
                    rt,
                    "",
                ],
            ];
            return set_ty[n, ty_error[]];
        };
        node_set_f[n, SIMD_F];
        node_set_e[n, 0];
        return set_ty[n, lt];
    };
    expr sh = simd_shape[l, lt, r, rt];
    if[sh < 0] {
        sem_types[lt, rt];
        sem_err[
            "S004",
            n,
            msg_types[
                "This operator needs two simd values of one type, or one and a scalar of its lane type, found ",
                lt,
                " and ",
                rt,
                "",
            ],
        ];
        return set_ty[n, ty_error[]];
    };
    mut vt: i64 = lt;
    if[sh == 1] {
        set vt = rt;
    };
    expr et     = ty_scalar[vt];
    expr isint  = ty_is_int[et];
    mut ok: i64 = 0;
    if[o == T_PLUS || o == T_MINUS || o == T_STAR || o == T_SLASH || is_cmp[o] == 1] {
        set ok = 1;
    };
    if[isint == 1 && (o == T_PERCENT || o == T_PLUSW || o == T_MINUSW || o == T_STARW || o == T_AMP || o == T_PIPE || o == T_XOR || o == T_SHL || o == T_SHR)] {
        set ok = 1;
    };
    if[ok == 0] {
        sem_actual[vt];
        sem_err[
            "S004",
            n,
            msg_types["This operator is not defined on ", vt, " (book 2.2.3a)", ty_void[], ""],
        ];
        return set_ty[n, ty_error[]];
    };
    node_set_f[n, SIMD_F];
    node_set_e[n, sh];
    if[is_cmp[o] == 1] {
        return set_ty[n, ty_mask[math_len[vt]]];
    };
    return set_ty[n, vt];
}

// -v, ~v on simd values; ~m on masks
export func check_simd_unary[n: i64, o: i64, t: i64] return[i64] {
    mut ok: i64 = 0;
    if[is_mask_type[t] == 1 && o == T_TILDE] {
        set ok = 1;
    };
    if[is_simd_type[t] == 1 && (o == T_MINUS || o == T_MINUSW)] {
        set ok = 1;
    };
    if[is_simd_type[t] == 1 && o == T_TILDE && ty_is_int[ty_scalar[t]] == 1] {
        set ok = 1;
    };
    if[ok == 0] {
        sem_actual[t];
        sem_err[
            "S004",
            n,
            msg_types["This unary operator is not defined on ", t, " (book 2.2.3a)", ty_void[], ""],
        ];
        return set_ty[n, ty_error[]];
    };
    node_set_f[n, SIMD_F];
    return set_ty[n, t];
}

// the lane count of a simd[T, N] read or written at a[i] of an array or
// slice of T (load / store): N, or -1 after reporting a mismatch
func mem_lanes[n: i64, vt: i64, a: i64, at: i64, i: i64] return[i64] {
    @unsafe {
        expr ak = deref[bitcast[at, rawptr], i64];
        if[ak != TY_ARRAY && ak != TY_SLICE] {
            sem_actual[at];
            sem_err[
                "S007",
                a,
                msg_types["load / store work on an array or slice, not ", at, "", ty_void[], ""],
            ];
            return 0 -% 1;
        };
        if[as_ty[at].a != ty_scalar[vt]] {
            sem_types[vt, at];
            sem_err[
                "S007",
                a,
                msg_types["load / store need elements of the lane type: ", vt, " and ", at, ""],
            ];
            return 0 -% 1;
        };
        expr it = check_value[i, ty_named[TN_I64]];
        if[ty_is_int[it] == 0] {
            sem_actual[it];
            sem_err[
                "S007",
                i,
                msg_types["A load / store index is an integer, not ", it, "", ty_void[], ""],
            ];
            return 0 -% 1;
        };
        expr cnt = math_len[vt];
        if[ak == TY_ARRAY] {
            expr len = as_ty[at].b;
            if[cnt > len || (eval_const[i] == 1 && (gget_G_cv[] < 0 || gget_G_cv[] > len -% cnt))] {
                zork_what["load / store"];
                sem_err["S007", i, "This load / store reaches past the end of the array"];
                return 0 -% 1;
            };
        };
        return cnt;
    };
}

// select[m, a, b], any[m], all[m], shuffle[a, b, [i, ...]] (which 5..8),
// load[simd[T, N], a, i], store[a, i, v] (9, 10)
// the f32 / f64 element type of an array or slice type, or 0
func float_seq_elem[t: i64] return[i64] {
    @unsafe {
        expr k = deref[bitcast[t, rawptr], i64];
        if[k != TY_ARRAY && k != TY_SLICE] {
            return 0;
        };
        expr et = as_ty[t].a;
        expr ek = deref[bitcast[et, rawptr], i64];
        if[ek != TY_F32 && ek != TY_F64] {
            return 0;
        };
        return et;
    };
}

export func check_simd_builtin[n: i64, which: i64, args: i64] return[i64] {
    @unsafe {
        node_set_f[n, AK_MATH];
        node_set_e[n, which];
        if[which == 6 || which == 7] {
            expr mt = check_value[args, 0];
            if[is_mask_type[mt] == 0 || node_next[args] != 0] {
                sem_actual[mt];
                sem_err[
                    "S007",
                    n,
                    msg_types["any / all take one mask, not ", mt, "", ty_void[], ""],
                ];
                return set_ty[n, ty_error[]];
            };
            return set_ty[n, ty_named[TN_BOOL]];
        };
        if[which == 11] {
            // sum_unordered[xs]: the sum of an f32 / f64 array or slice,
            // added in whatever order is fastest (book 2.2.3a)
            if[args == 0 || node_next[args] != 0] {
                zork_what["sum_unordered"];
                sem_err[
                    "S008",
                    n,
                    "sum_unordered takes one array or slice of f32 or f64: sum_unordered[xs]",
                ];
                return set_ty[n, ty_error[]];
            };
            expr st = check_value[args, 0];
            expr sk = deref[bitcast[st, rawptr], i64];
            if[sk == TY_ERROR] {
                return set_ty[n, ty_error[]];
            };
            mut ek: i64 = 0;
            if[sk == TY_ARRAY || sk == TY_SLICE] {
                set ek = deref[bitcast[as_ty[st].a, rawptr], i64];
            };
            if[ek != TY_F32 && ek != TY_F64] {
                sem_actual[st];
                sem_err[
                    "S007",
                    args,
                    msg_types[
                        "sum_unordered adds an array or slice of f32 or f64, not ",
                        st,
                        "",
                        ty_void[],
                        "",
                    ],
                ];
                return set_ty[n, ty_error[]];
            };
            return set_ty[n, as_ty[st].a];
        };
        if[which == 12] {
            // dot_unordered[xs, ys]: sum of xs[i] * ys[i], in any order
            if[args == 0 || node_next[args] == 0 || node_next[node_next[args]] != 0] {
                zork_what["dot_unordered"];
                sem_err[
                    "S008",
                    n,
                    "dot_unordered takes two arrays or slices of f32 or f64: dot_unordered[xs, ys]",
                ];
                return set_ty[n, ty_error[]];
            };
            expr xt = check_value[args, 0];
            expr yt = check_value[node_next[args], 0];
            if[as_ty[xt].kind == TY_ERROR || as_ty[yt].kind == TY_ERROR] {
                return set_ty[n, ty_error[]];
            };
            expr xe = float_seq_elem[xt];
            if[xe == 0 || float_seq_elem[yt] != xe] {
                sem_actual[yt];
                sem_err[
                    "S007",
                    args,
                    msg_types[
                        "dot_unordered multiplies two arrays or slices of the same f32 or f64 element type, not ",
                        xt,
                        " and ",
                        yt,
                        "",
                    ],
                ];
                return set_ty[n, ty_error[]];
            };
            if[as_ty[xt].kind == TY_ARRAY && as_ty[yt].kind == TY_ARRAY
                && as_ty[xt].b != as_ty[yt].b] {
                sem_actual[yt];
                sem_err[
                    "S007",
                    node_next[args],
                    msg_types["dot_unordered needs two arrays of one length, not ", xt, " and ", yt, ""],
                ];
                return set_ty[n, ty_error[]];
            };
            return set_ty[n, xe];
        };
        expr a = node_next[args];
        if[which == 9] {
            if[a == 0 || node_next[a] == 0 || node_next[node_next[a]] != 0] {
                zork_what["load"];
                sem_err[
                    "S008",
                    n,
                    "load takes a simd type, an array or slice and an index: load[simd[T, N], a, i]",
                ];
                return set_ty[n, ty_error[]];
            };
            expr vt = resolve_type[args];
            if[is_simd_type[vt] == 0] {
                sem_actual[vt];
                sem_err[
                    "S007",
                    args,
                    msg_types["load's first argument is a simd type, not ", vt, "", ty_void[], ""],
                ];
                return set_ty[n, ty_error[]];
            };
            if[mem_lanes[n, vt, a, check_value[a, 0], node_next[a]] < 0] {
                return set_ty[n, ty_error[]];
            };
            return set_ty[n, vt];
        };
        if[which == 10] {
            if[a == 0 || node_next[a] == 0 || node_next[node_next[a]] != 0] {
                zork_what["store"];
                sem_err[
                    "S008",
                    n,
                    "store takes an array or slice, an index and a simd value: store[a, i, v]",
                ];
                return set_ty[n, ty_error[]];
            };
            expr dt = check_value[args, 0];
            expr v  = node_next[a];
            expr vt = check_value[v, 0];
            if[is_simd_type[vt] == 0] {
                sem_actual[vt];
                sem_err[
                    "S007",
                    v,
                    msg_types["store writes a simd value, not ", vt, "", ty_void[], ""],
                ];
                return set_ty[n, ty_error[]];
            };
            if[mem_lanes[n, vt, args, dt, a] < 0] {
                return set_ty[n, ty_error[]];
            };
            if[as_ty[dt].kind == TY_ARRAY] {
                check_mutable[args];
            } elif[ty_slice_is_mut[dt] == 0] {
                zork_what["store"];
                zork_reason["not-mut"];
                sem_err["S009", args, "Cannot write through a read-only slice"];
            };
            return set_ty[n, ty_void[]];
        };
        if[which == 5] {
            expr mt = check_value[args, 0];
            if[a == 0 || node_next[a] == 0 || node_next[node_next[a]] != 0] {
                zork_what["select"];
                sem_err["S008", n, "select takes a mask and two values: select[m, a, b]"];
                return set_ty[n, ty_error[]];
            };
            expr b      = node_next[a];
            expr at     = check_expr[a, 0];
            expr bt     = check_expr[b, at];
            expr sh     = simd_shape[a, at, b, bt];
            mut vt: i64 = at;
            if[sh == 1] {
                set vt = bt;
            };
            if[sh < 0 || is_mask_type[mt] == 0 || math_len[mt] != math_len[vt]] {
                sem_types[mt, vt];
                sem_err[
                    "S007",
                    n,
                    msg_types[
                        "select needs mask[N] and simd values of N lanes, found ",
                        mt,
                        " and ",
                        vt,
                        "",
                    ],
                ];
                return set_ty[n, ty_error[]];
            };
            return set_ty[n, vt];
        };
        // shuffle
        expr at = check_value[args, 0];
        if[a == 0 || node_next[a] == 0 || node_next[node_next[a]] != 0] {
            zork_what["shuffle"];
            sem_err[
                "S008",
                n,
                "shuffle takes two simd values and a list of lanes: shuffle[a, b, [i, ...]]",
            ];
            return set_ty[n, ty_error[]];
        };
        expr bt = check_value[a, at];
        expr ix = node_next[a];
        if[is_simd_type[at] == 0 || at != bt] {
            sem_types[at, bt];
            sem_err[
                "S007",
                n,
                msg_types["shuffle needs two simd values of one type, found ", at, " and ", bt, ""],
            ];
            return set_ty[n, ty_error[]];
        };
        if[node_kind[ix] != N_ARRAYLIT || node_a[ix] == 0] {
            zork_what["shuffle"];
            sem_err["S007", ix, "shuffle's lanes are a list of constants: [i, ...]"];
            return set_ty[n, ty_error[]];
        };
        expr lim     = 2 *% math_len[at];
        mut cnt: i64 = 0;
        mut e: i64   = node_a[ix];
        limit[e != 0] {
            if[eval_const[e] == 0 || gget_G_cv[] < 0 || gget_G_cv[] >= lim] {
                sem_err["S007", e, "A shuffle lane is a constant below twice the lane count"];
                return set_ty[n, ty_error[]];
            };
            set cnt += 1;
            set e = node_next[e];
        };
        if[cnt > 4096] {
            sem_err["S007", ix, "A shuffle picks at most 4096 lanes"];
            return set_ty[n, ty_error[]];
        };
        return set_ty[n, ty_simd[ty_scalar[at], cnt]];
    };
}
