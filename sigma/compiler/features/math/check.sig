/*
 * features/math/check — matrix, tensor and complex types (book ch. 8, 22).
 *
 * Element-wise and matrix arithmetic, math builtins, complex numbers promoted
 * from scalars.
 */

use[AK_MATH, F_MUT, F_RAW, TN_F64, TY_FLIT, TY_ULIT, T_EQ, T_MINUS, T_PLUS, T_SLASH, T_STAR from defs];
use[N_APPLY, N_ARRAYLIT, N_AS, N_FIELD, N_FLOAT, N_IDENT, N_NAMEDARG, N_STORE from syntax];
use[buf_byte, buf_cstr, buf_cstr_copy, buf_int, buf_mem, buf_new, cstr_at, fe_alloc, range_is from rt];
use[
    node_a,
    node_b,
    node_c,
    node_kind,
    node_next,
    node_set_a,
    node_set_b,
    node_set_c,
    node_set_d,
    node_set_e,
    node_set_f,
    node_set_flags,
    node_set_next,
    from node
];
use[as_ty from records];
use[zork_reason, zork_what from sigma::zork::context];
use[
    assignable,
    ty_array,
    ty_error,
    ty_is_numeric,
    ty_named,
    ty_void,
    from sigma::compiler::infrastructure::types::database
];
use[ty_math, ty_math_kind, ty_scalar from sigma::compiler::meta::types::mathematical::family];
use[gget_G_modprog from sigma::compiler::core::hooks];
use[msg_types, node_name_is, sem_actual, sem_err, sem_types from sigma::compiler::infrastructure::sema::report];
use[mk_ident, mk_node from sigma::compiler::features::contracts::check];
use[eval_const, gget_G_cv from sigma::compiler::features::comptime::check];
use[check_simd_binary from sigma::compiler::core::hooks];
use[resolve_type from sigma::compiler::core::hooks];
use[check_expr, check_value, concretize, set_ty from sigma::compiler::core::hooks];
use[count_args from sigma::compiler::core::hooks];
use[
    as_operand,
    as_set_operand,
    as_set_type,
    binary_lhs,
    binary_rhs,
    namedarg_value,
    from sigma::compiler::features::expressions::ast
];

// vector[T, N], matrix[T, R, C], tensor[T, rank=R, dims=[...], variance=..]
export func resolve_math_type[n: i64, callee: i64, a1: i64] return[i64] {
    @unsafe {
        expr et = resolve_type[a1];
        if[ty_is_numeric[et] == 0] {
            sem_actual[et];
            sem_err[
                "S007",
                a1,
                msg_types["A mathematical type holds numbers, not ", et, "", ty_void[], ""],
            ];
            return ty_error[];
        };
        expr nb = buf_new[48];
        buf_mem[nb, node_a[callee], node_b[callee]];
        buf_byte[nb, 91];
        buf_cstr[nb, cstr_at[as_ty[et].name]];
        mut layout: i64 = et;
        if[node_name_is[callee, "tensor"] == 1] {
            mut rank: i64 = 0 -% 1;
            mut dims: i64 = 0;
            mut varn: i64 = 0;
            mut a: i64    = node_next[a1];
            limit[a != 0] {
                if[node_kind[a] == N_NAMEDARG && range_is[node_a[a], node_b[a], "rank"] == 1 && eval_const[node_c[a]] == 1] {
                    set rank = gget_G_cv[];
                } elif[node_kind[a] == N_NAMEDARG && range_is[node_a[a], node_b[a], "dims"] == 1] {
                    set dims = namedarg_value[a];
                } elif[node_kind[a] == N_NAMEDARG && range_is[node_a[a], node_b[a], "variance"] == 1] {
                    // the transformation law is part of the type (book 2.2.3)
                    expr vn = namedarg_value[a];
                    if[vn != 0 && node_kind[vn] == N_IDENT && range_is[node_a[vn], node_b[vn], "covariant"] == 1] {
                        set varn = 1;
                    } elif[vn != 0 && node_kind[vn] == N_IDENT && range_is[node_a[vn], node_b[vn], "contravariant"] == 1] {
                        set varn = 2;
                    } elif[vn != 0 && node_kind[vn] == N_IDENT && range_is[node_a[vn], node_b[vn], "mixed"] == 1] {
                        set varn = 3;
                    } else {
                        zork_reason["variance"];
                        zork_what["variance"];
                        sem_err["S006", a, "variance is covariant, contravariant, or mixed"];
                    };
                };
                set a = node_next[a];
            };
            if[dims == 0 || node_kind[dims] != N_ARRAYLIT] {
                zork_reason["tensor-shape"];
                zork_what["tensor"];
                sem_err["S006", n, "tensor needs dims=[d1, d2, ...]"];
                return ty_error[];
            };
            // the dimensions innermost first, then nested outward
            mut cnt: i64 = 0;
            expr vals    = fe_alloc[(count_args[node_a[dims]] +% 1) *% 8];
            mut d: i64   = node_a[dims];
            limit[d != 0] {
                if[eval_const[d] == 0 || gget_G_cv[] < 0] {
                    zork_what["tensor dimension"];
                    sem_err[
                        "P031",
                        d,
                        "A tensor dimension must be a non-negative compile-time constant",
                    ];
                    return ty_error[];
                };
                set deref[bitcast[vals +% cnt *% 8, rawptr], i64] = gget_G_cv[];
                set cnt += 1;
                set d = node_next[d];
            };
            if[rank >= 0 && rank != cnt] {
                zork_reason["tensor-shape"];
                zork_what["tensor"];
                sem_err["S006", n, "tensor rank must equal the number of dims"];
                return ty_error[];
            };
            mut i: i64 = cnt -% 1;
            limit[i >= 0][i -%= 1] {
                set layout = ty_array[layout, deref[bitcast[vals +% i *% 8, rawptr], i64]];
                buf_cstr[nb, ", "];
            };
            set i = 0;
            limit[i < cnt][i +%= 1] {
                buf_int[nb, deref[bitcast[vals +% i *% 8, rawptr], i64]];
                if[i +% 1 < cnt] {
                    buf_cstr[nb, "x"];
                };
            };
            if[varn == 1] { buf_cstr[nb, ", covariant"]; };
            if[varn == 2] { buf_cstr[nb, ", contravariant"]; };
            if[varn == 3] { buf_cstr[nb, ", mixed"]; };
            buf_byte[nb, 93];
            return ty_math[3 +% 16 *% varn, layout, buf_cstr_copy[nb]];
        };
        expr d1n = node_next[a1];
        if[d1n == 0 || eval_const[d1n] == 0 || gget_G_cv[] < 0] {
            zork_what["vector / matrix dimension"];
            sem_err[
                "P031",
                n,
                "A vector or matrix dimension must be a non-negative compile-time constant",
            ];
            return ty_error[];
        };
        expr d1 = gget_G_cv[];
        buf_cstr[nb, ", "];
        buf_int[nb, d1];
        if[node_name_is[callee, "vector"] == 1] {
            buf_byte[nb, 93];
            return ty_math[1, ty_array[et, d1], buf_cstr_copy[nb]];
        };
        expr d2n = node_next[d1n];
        if[d2n == 0 || eval_const[d2n] == 0 || gget_G_cv[] < 0] {
            zork_what["matrix"];
            sem_err["P031", n, "matrix[T, R, C] needs a row and a column count"];
            return ty_error[];
        };
        buf_cstr[nb, ", "];
        buf_int[nb, gget_G_cv[]];
        buf_byte[nb, 93];
        return ty_math[2, ty_array[ty_array[et, gget_G_cv[]], d1], buf_cstr_copy[nb]];
    };
}

// a vector's or simd type's lane count, a matrix's row count: the length of
// the math type's outer array
export func math_len[t: i64] return[i64] {
    return as_ty[t].b;
}

export func mat_cols[t: i64] return[i64] {
    return as_ty[as_ty[t].a].b;
}

// a scalar operand takes the element type
export func math_scalar_ok[s_n: i64, st: i64, et: i64] return[i64] {
    if[ty_is_numeric[st] == 0] {
        return 0;
    };
    if[as_ty[st].kind == TY_ULIT || as_ty[st].kind == TY_FLIT] {
        concretize[s_n, et];
        return 1;
    };
    if[assignable[st, et] == 1] {
        return 1;
    };
    return 0;
}

// NF modes: 1 elementwise, 2 scalar op math, 3 math op scalar, 4 matrix *
// matrix, 5 matrix * vector
export func check_math_binary[n: i64, o: i64, lt: i64, rt: i64] return[i64] {
    expr l  = binary_lhs[n];
    expr r  = binary_rhs[n];
    expr lk = ty_math_kind[lt];
    expr rk = ty_math_kind[rt];
    if[lk == 4 || lk == 5 || rk == 4 || rk == 5] {
        // simd / mask (book 2.2.3a)
        return check_simd_binary[n, o, lt, rt];
    };
    if[o != T_PLUS && o != T_MINUS && o != T_STAR && o != T_SLASH] {
        sem_types[lt, rt];
        sem_err[
            "S004",
            n,
            msg_types["This operator is not defined on ", lt, " and ", rt, ""],
        ];
        return set_ty[n, ty_error[]];
    };
    if[lk != 0 && rk != 0] {
        if[(o == T_PLUS || o == T_MINUS) && lt == rt] {
            node_set_f[n, 1];
            return set_ty[n, lt];
        };
        if[o == T_STAR && lk == 2 && rk == 2 && mat_cols[lt] == math_len[rt] && ty_scalar[lt] == ty_scalar[rt]] {
            node_set_f[n, 4];
            expr rb = buf_new[48];
            buf_cstr[rb, "matrix["];
            buf_cstr[rb, cstr_at[as_ty[ty_scalar[lt]].name]];
            buf_cstr[rb, ", "];
            buf_int[rb, math_len[lt]];
            buf_cstr[rb, ", "];
            buf_int[rb, mat_cols[rt]];
            buf_byte[rb, 93];
            return set_ty[
                n,
                ty_math[2, ty_array[ty_array[ty_scalar[lt], mat_cols[rt]], math_len[lt]], buf_cstr_copy[rb]],
            ];
        };
        if[o == T_STAR && lk == 2 && rk == 1 && mat_cols[lt] == as_ty[rt].b && ty_scalar[lt] == ty_scalar[rt]] {
            node_set_f[n, 5];
            expr vb = buf_new[48];
            buf_cstr[vb, "vector["];
            buf_cstr[vb, cstr_at[as_ty[ty_scalar[lt]].name]];
            buf_cstr[vb, ", "];
            buf_int[vb, math_len[lt]];
            buf_byte[vb, 93];
            return set_ty[n, ty_math[1, ty_array[ty_scalar[lt], math_len[lt]], buf_cstr_copy[vb]]];
        };
        if[o == T_STAR && lk == 1 && rk == 1] {
            zork_what["vector * vector"];
            sem_err["S007", n, "vector * vector is not defined: use dot[v, w] or cross[v, w]"];
            return set_ty[n, ty_error[]];
        };
        sem_types[lt, rt];
        sem_err["S007", n, msg_types["The shapes do not match: ", lt, " and ", rt, ""]];
        return set_ty[n, ty_error[]];
    };
    if[lk == 0 && o == T_STAR && math_scalar_ok[l, lt, ty_scalar[rt]] == 1] {
        node_set_f[n, 2];
        return set_ty[n, rt];
    };
    if[rk == 0 && (o == T_STAR || o == T_SLASH) && math_scalar_ok[r, rt, ty_scalar[lt]] == 1] {
        node_set_f[n, 3];
        return set_ty[n, lt];
    };
    sem_types[lt, rt];
    sem_err["S007", n, msg_types["This operator is not defined on ", lt, " and ", rt, ""]];
    return set_ty[n, ty_error[]];
}

export func check_math_builtin[n: i64, which: i64, args: i64] return[i64] {
    expr a  = args;
    expr at = check_value[a, 0];
    expr k  = ty_math_kind[at];
    node_set_f[n, AK_MATH];
    node_set_e[n, which];
    if[which == 1 || which == 2] {
        expr b = node_next[a];
        if[b == 0] {
            zork_what["dot / cross"];
            sem_err["S008", n, "dot / cross take two vectors"];
            return set_ty[n, ty_error[]];
        };
        expr bt = check_value[b, at];
        if[k != 1 || bt != at] {
            sem_types[at, bt];
            sem_err[
                "S007",
                n,
                msg_types["dot / cross need two vectors of one type, found ", at, " and ", bt, ""],
            ];
            return set_ty[n, ty_error[]];
        };
        if[which == 2] {
            if[as_ty[at].b != 3] {
                zork_what["cross"];
                sem_err["S007", n, "cross is defined for 3-dimensional vectors"];
                return set_ty[n, ty_error[]];
            };
            return set_ty[n, at];
        };
        return set_ty[n, ty_scalar[at]];
    };
    if[which == 3] {
        if[k != 1 || ty_scalar[at] != ty_named[TN_F64]] {
            sem_actual[at];
            sem_err[
                "S007",
                n,
                msg_types["norm needs a vector of f64, not ", at, "", ty_void[], ""],
            ];
            return set_ty[n, ty_error[]];
        };
        return set_ty[n, ty_named[TN_F64]];
    };
    if[k != 2] {
        sem_actual[at];
        sem_err[
            "S007",
            n,
            msg_types["transpose needs a matrix, not ", at, "", ty_void[], ""],
        ];
        return set_ty[n, ty_error[]];
    };
    expr tb = buf_new[48];
    buf_cstr[tb, "matrix["];
    buf_cstr[tb, cstr_at[as_ty[ty_scalar[at]].name]];
    buf_cstr[tb, ", "];
    buf_int[tb, mat_cols[at]];
    buf_cstr[tb, ", "];
    buf_int[tb, math_len[at]];
    buf_byte[tb, 93];
    return set_ty[n, ty_math[2, ty_array[ty_array[ty_scalar[at], math_len[at]], mat_cols[at]], buf_cstr_copy[tb]]];
}

// store complex { mut re: f64; mut im: f64; } in the root module, before
// any declaration is collected; F_RAW marks it as the built-in one
export func inject_complex[] {
    @unsafe {
        expr prog = deref[bitcast[gget_G_modprog[], rawptr], i64];
        expr st   = mk_node[N_STORE, 0];
        node_set_a[st, "complex"];
        node_set_b[st, cstr_at[7]];
        node_set_flags[st, F_RAW];
        expr fr = mk_node[N_FIELD, 0];
        node_set_a[fr, "re"];
        node_set_b[fr, cstr_at[2]];
        node_set_c[fr, mk_ident["f64", 3, 0]];
        node_set_flags[fr, F_MUT];
        expr fi = mk_node[N_FIELD, 0];
        node_set_a[fi, "im"];
        node_set_b[fi, cstr_at[2]];
        node_set_c[fi, mk_ident["f64", 3, 0]];
        node_set_flags[fi, F_MUT];
        node_set_next[fr, fi];
        node_set_c[st, fr];
        node_set_next[st, node_a[prog]];
        node_set_a[prog, cstr_at[st]];
    };
}

// x as complex = complex[re = x as f64, im = 0.0] (book 7.5)
export func complex_from_scalar[n: i64] return[i64] {
    @unsafe {
        expr src: cstr = cstr_at[as_operand[n]];
        expr cv        = mk_node[N_AS, n];
        node_set_a[cv, src];
        node_set_b[cv, cstr_at[mk_ident["f64", 3, n]]];
        expr a1 = mk_node[N_NAMEDARG, n];
        node_set_a[a1, "re"];
        node_set_b[a1, cstr_at[2]];
        node_set_c[a1, cv];
        node_set_d[a1, T_EQ];
        expr zero = mk_node[N_FLOAT, n];
        node_set_a[zero, "0.0"];
        node_set_b[zero, cstr_at[3]];
        expr a2 = mk_node[N_NAMEDARG, n];
        node_set_a[a2, "im"];
        node_set_b[a2, cstr_at[2]];
        node_set_c[a2, zero];
        node_set_d[a2, T_EQ];
        node_set_next[a1, a2];
        expr nxt                           = node_next[n];
        set deref[bitcast[n, rawptr], i64] = N_APPLY;
        as_set_operand[n, mk_ident["complex", 7, n]];
        as_set_type[n, a1];
        node_set_c[n, 0];
        node_set_e[n, 0];
        node_set_f[n, 0];
        node_set_flags[n, 0];
        node_set_next[n, nxt];
        return check_expr[n, 0];
    };
}
