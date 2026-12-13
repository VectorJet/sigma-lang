// features/math/lower — math values in sigIL, flattened to scalars.

use[TY_F32, TY_F64, TY_INT, T_EQEQ, T_MINUS, T_NE, T_PLUS, T_SLASH, T_STAR from defs];
use[cstr_addr, cstr_at from rt];
use[node_e, node_f, node_next, node_ty from node];
use[as_ty from records];
use[ty_bool, ty_f64, ty_i64, ty_signed, ty_size from sigma::compiler::infrastructure::types::database];
use[ty_flat_count, ty_scalar from sigma::compiler::meta::types::mathematical::family];
use[
    check_trap,
    e,
    ei,
    ety,
    ev,
    i2,
    iconv,
    ifield,
    iload,
    imm,
    imm_text,
    ioffset,
    istore,
    ln,
    slot,
    tmp,
    from sigma::compiler::infrastructure::sigil::emit
];
use[union_typed_addr from sigma::compiler::features::unions::lower];
use[gen_simd_binary, gen_simd_builtin from sigma::compiler::core::hooks];
use[gen_arith, gen_expr, gen_value_as from sigma::compiler::core::hooks];
use[apply_args, binary_lhs, binary_operator, binary_rhs from sigma::compiler::features::expressions::ast];

// the address of flat element i of an array value at base
export func flat_at[at0: i64, et: i64, i: i64] return[i64] {
    return union_typed_addr[ioffset[at0, imm[ty_i64[], i *% ty_size[et]]], et];
}

/*
 * Element-wise math as sigIL vectors (book 29.15): vec<T, N> has the
 * layout of [T x N], so a vector or matrix value's memory is read and
 * written as one vector, and sigil maps it onto the target's SIMD
 * registers. Integer + and - keep their overflow trap (R010), tested
 * for every lane at once.
 */

// sigIL vec<et, cnt>
export func vty[et: i64, cnt: i64] {
    e["vec<"];
    ety[et];
    e[", "];
    ei[cnt];
    e[">"];
}

// the address a as ptr(vec<et, cnt>)
export func vptr[a: i64, et: i64, cnt: i64] return[i64] {
    expr d = tmp[];
    ln[];
    ev[d];
    e[" = bitcast ptr(void) "];
    ev[a];
    e[" to ptr("];
    vty[et, cnt];
    e[")\n"];
    return d;
}

export func vload[et: i64, cnt: i64, a: i64] return[i64] {
    expr p = vptr[a, et, cnt];
    expr d = tmp[];
    ln[];
    ev[d];
    e[" = load "];
    vty[et, cnt];
    e[", ptr("];
    vty[et, cnt];
    e[") "];
    ev[p];
    e["\n"];
    return d;
}

export func vstore[et: i64, cnt: i64, v: i64, a: i64] {
    expr p = vptr[a, et, cnt];
    ln[];
    e["store "];
    vty[et, cnt];
    e[" "];
    ev[v];
    e[", ptr("];
    vty[et, cnt];
    e[") "];
    ev[p];
    e["\n"];
}

// %d = op vec<et, cnt> a[, b]: b < 0 for a unary op
export func vop[op_name_text: cstr, et: i64, cnt: i64, a: i64, b: i64] return[i64] {
    expr d = tmp[];
    ln[];
    ev[d];
    e[" = "];
    e[op_name_text];
    e[" "];
    vty[et, cnt];
    e[" "];
    ev[a];
    if[b >= 0] {
        e[", "];
        ev[b];
    };
    e["\n"];
    return d;
}

// %d = any mask<cnt> m
export func vany[cnt: i64, m: i64] return[i64] {
    expr d = tmp[];
    ln[];
    ev[d];
    e[" = any mask<"];
    ei[cnt];
    e["> "];
    ev[m];
    e["\n"];
    return d;
}

// a sigIL lane type: an 8/16/32/64-bit integer, f32 or f64
export func vec_lane_ok[et: i64] return[i64] {
    @unsafe {
        expr k = deref[bitcast[et, rawptr], i64];
        if[k == TY_F32 || k == TY_F64] {
            return 1;
        };
        if[k == TY_INT] {
            expr b = as_ty[et].a;
            if[b == 8 || b == 16 || b == 32 || b == 64] {
                return 1;
            };
        };
        return 0;
    };
}

// element-wise mode m (1 vector op vector, 2 scalar op vector, 3 vector op
// scalar) of operator o on cnt elements of et, as one vector operation:
// float + - * /, integer + - (checked); integer * and / stay per element
func vec_math_ok[o: i64, m: i64, et: i64, cnt: i64] return[i64] {
    @unsafe {
        if[cnt < 2 || cnt > 4096 || vec_lane_ok[et] == 0] {
            return 0;
        };
        expr k = deref[bitcast[et, rawptr], i64];
        if[k == TY_F32 || k == TY_F64] {
            return 1;
        };
        if[m == 1 && (o == T_PLUS || o == T_MINUS)] {
            return 1;
        };
        return 0;
    };
}

export func gen_vec_math[o: i64, m: i64, et: i64, cnt: i64, lv: i64, rv: i64, res: i64] return[i64] {
    mut x: i64 = 0;
    mut y: i64 = 0;
    if[m == 2] {
        set x = vop["splat", et, cnt, lv, 0 -% 1];
    } else {
        set x = vload[et, cnt, lv];
    };
    if[m == 3] {
        set y = vop["splat", et, cnt, rv, 0 -% 1];
    } else {
        set y = vload[et, cnt, rv];
    };
    mut nm: i64 = cstr_addr["add"];
    if[o == T_MINUS] {
        set nm = cstr_addr["sub"];
    } elif[o == T_STAR] {
        set nm = cstr_addr["mul"];
    } elif[o == T_SLASH] {
        set nm = cstr_addr["div"];
    };
    expr r = vop[cstr_at[nm], et, cnt, x, y];
    if[as_ty[et].kind == TY_INT] {
        /*
         * R010 on any lane: signed overflow when the sign of the
         * result differs from both operands' (+) or from the first
         * and agrees with the second (-); unsigned when the sum
         * wrapped below an operand or a difference would be negative
         */
        mut bad: i64 = 0;
        if[ty_signed[et] == 1] {
            mut t1: i64 = 0;
            mut t2: i64 = 0;
            if[o == T_PLUS] {
                set t1 = vop["xor", et, cnt, x, r];
                set t2 = vop["xor", et, cnt, y, r];
            } else {
                set t1 = vop["xor", et, cnt, x, y];
                set t2 = vop["xor", et, cnt, x, r];
            };
            expr both = vop["and", et, cnt, t1, t2];
            expr z    = vop["splat", et, cnt, imm[et, 0], 0 -% 1];
            set bad   = vop["cslt", et, cnt, both, z];
        } elif[o == T_PLUS] {
            set bad = vop["cult", et, cnt, r, x];
        } else {
            set bad = vop["cult", et, cnt, x, y];
        };
        check_trap[vany[cnt, bad], "__sigma_panic_overflow"];
    };
    vstore[et, cnt, r, res];
    return res;
}

// the per-element form: operator o (the scalar rules, traps included) on
// each of cnt elements of et; mode 2 / 3 take a scalar left / right
export func gen_math_lanes[o: i64, mode_: i64, et: i64, cnt: i64, lv: i64, rv: i64, res: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < cnt][i +%= 1] {
        mut x: i64 = lv;
        mut y: i64 = rv;
        if[mode_ != 2] {
            set x = iload[et, flat_at[lv, et, i]];
        };
        if[mode_ != 3] {
            set y = iload[et, flat_at[rv, et, i]];
        };
        istore[et, gen_arith[o, et, x, y], flat_at[res, et, i]];
    };
    return res;
}

export func gen_math_binary[n: i64] return[i64] {
    expr mode_ = node_f[n];
    if[mode_ == 20] {
        // simd / mask (SIMD_F, features/simd)
        return gen_simd_binary[n];
    };
    expr o   = binary_operator[n];
    expr t   = node_ty[n];
    expr l   = binary_lhs[n];
    expr r   = binary_rhs[n];
    expr et  = ty_scalar[t];
    expr res = slot[t];
    expr cnt = ty_flat_count[t];
    if[mode_ == 1 || mode_ == 2 || mode_ == 3] {
        mut lv: i64 = 0;
        mut rv: i64 = 0;
        if[mode_ == 2] {
            set lv = gen_value_as[l, et];
            set rv = gen_expr[r];
        } elif[mode_ == 3] {
            set lv = gen_expr[l];
            set rv = gen_value_as[r, et];
        } else {
            set lv = gen_expr[l];
            set rv = gen_expr[r];
        };
        if[vec_math_ok[o, mode_, et, cnt] == 1] {
            return gen_vec_math[o, mode_, et, cnt, lv, rv, res];
        };
        return gen_math_lanes[o, mode_, et, cnt, lv, rv, res];
    };
    expr a        = gen_expr[l];
    expr b        = gen_expr[r];
    expr lt       = node_ty[l];
    expr rows     = as_ty[lt].b;
    expr inner    = as_ty[as_ty[lt].a].b;
    mut cols: i64 = 1;
    if[mode_ == 4] {
        set cols = as_ty[as_ty[node_ty[r]].a].b;
    };
    mut i: i64 = 0;
    limit[i < rows][i +%= 1] {
        mut j: i64 = 0;
        limit[j < cols][j +%= 1] {
            mut acc: i64 = 0 -% 1;
            mut kk: i64  = 0;
            limit[kk < inner][kk +%= 1] {
                expr x      = iload[et, flat_at[a, et, i *% inner +% kk]];
                mut bi: i64 = kk;
                if[mode_ == 4] {
                    set bi = kk *% cols +% j;
                };
                expr y  = iload[et, flat_at[b, et, bi]];
                expr pr = gen_arith[T_STAR, et, x, y];
                if[acc < 0] {
                    set acc = pr;
                } else {
                    set acc = gen_arith[T_PLUS, et, acc, pr];
                };
            };
            if[acc < 0] {
                set acc = imm[et, 0];
            };
            istore[et, acc, flat_at[res, et, i *% cols +% j]];
        };
    };
    return res;
}

export func gen_math_builtin[n: i64] return[i64] {
    expr which = node_e[n];
    if[which >= 5] {
        return gen_simd_builtin[n];
    };
    expr a  = apply_args[n];
    expr at = node_ty[a];
    expr et = ty_scalar[at];
    expr av = gen_expr[a];
    if[which == 4] {
        // transpose
        expr t     = node_ty[n];
        expr res   = slot[t];
        expr rows  = as_ty[at].b;
        expr cols  = as_ty[as_ty[at].a].b;
        mut i: i64 = 0;
        limit[i < rows][i +%= 1] {
            mut j: i64 = 0;
            limit[j < cols][j +%= 1] {
                istore[et, iload[et, flat_at[av, et, i *% cols +% j]], flat_at[res, et, j *% rows +% i]];
            };
        };
        return res;
    };
    expr cnt = as_ty[at].b;
    if[which == 3] {
        // norm: the square root of v . v
        mut acc: i64 = imm_text[et, "0.0", 3];
        mut i: i64   = 0;
        limit[i < cnt][i +%= 1] {
            expr x  = iload[et, flat_at[av, et, i]];
            set acc = gen_arith[T_PLUS, et, acc, gen_arith[T_STAR, et, x, x]];
        };
        expr d = tmp[];
        ln[];
        ev[d];
        e[" = call f64 @__sigma_sqrt_f64(f64 "];
        ev[acc];
        e[")\n"];
        return d;
    };
    expr bv = gen_expr[node_next[a]];
    if[which == 2] {
        // cross: (a1 b2 - a2 b1, a2 b0 - a0 b2, a0 b1 - a1 b0)
        expr res   = slot[at];
        mut c: i64 = 0;
        limit[c < 3][c +%= 1] {
            expr p  = (c +% 1) % 3;
            expr q  = (c +% 2) % 3;
            expr x1 = gen_arith[T_STAR, et, iload[et, flat_at[av, et, p]], iload[et, flat_at[bv, et, q]]];
            expr x2 = gen_arith[T_STAR, et, iload[et, flat_at[av, et, q]], iload[et, flat_at[bv, et, p]]];
            istore[et, gen_arith[T_MINUS, et, x1, x2], flat_at[res, et, c]];
        };
        return res;
    };
    // dot
    mut acc: i64 = 0 -% 1;
    mut i: i64   = 0;
    limit[i < cnt][i +%= 1] {
        expr pr = gen_arith[T_STAR, et, iload[et, flat_at[av, et, i]], iload[et, flat_at[bv, et, i]]];
        if[acc < 0] {
            set acc = pr;
        } else {
            set acc = gen_arith[T_PLUS, et, acc, pr];
        };
    };
    if[acc < 0] {
        return imm[et, 0];
    };
    return acc;
}

// complex + - * / == != (book 6.x, 7.5); parts are f64 fields 0 and 1
export func gen_complex_binary[n: i64] return[i64] {
    expr o  = binary_operator[n];
    expr l  = binary_lhs[n];
    expr ct = node_ty[l];
    expr f  = ty_f64[];
    expr av = gen_expr[l];
    expr bv = gen_expr[binary_rhs[n]];
    expr a  = iload[f, ifield[ct, av, 0]];
    expr b  = iload[f, ifield[ct, av, 1]];
    expr c  = iload[f, ifield[ct, bv, 0]];
    expr d  = iload[f, ifield[ct, bv, 1]];
    if[o == T_EQEQ || o == T_NE] {
        expr e1   = iconv["zext", ty_bool[], i2["ceq", f, a, c], ty_i64[]];
        expr e2   = iconv["zext", ty_bool[], i2["ceq", f, b, d], ty_i64[]];
        expr both = i2["and", ty_i64[], e1, e2];
        if[o == T_EQEQ] {
            return i2["cne", ty_i64[], both, imm[ty_i64[], 0]];
        };
        return i2["ceq", ty_i64[], both, imm[ty_i64[], 0]];
    };
    mut re: i64 = 0;
    mut im: i64 = 0;
    if[o == T_PLUS] {
        set re = i2["add", f, a, c];
        set im = i2["add", f, b, d];
    } elif[o == T_MINUS] {
        set re = i2["sub", f, a, c];
        set im = i2["sub", f, b, d];
    } elif[o == T_STAR] {
        // (a + bi)(c + di) = (ac - bd) + (ad + bc)i
        set re = i2["sub", f, i2["mul", f, a, c], i2["mul", f, b, d]];
        set im = i2["add", f, i2["mul", f, a, d], i2["mul", f, b, c]];
    } else {
        // (a + bi)/(c + di) = ((ac + bd) + (bc - ad)i) / (c^2 + d^2)
        expr den = i2["add", f, i2["mul", f, c, c], i2["mul", f, d, d]];
        set re   = i2["div", f, i2["add", f, i2["mul", f, a, c], i2["mul", f, b, d]], den];
        set im   = i2["div", f, i2["sub", f, i2["mul", f, b, c], i2["mul", f, a, d]], den];
    };
    expr rs = slot[ct];
    istore[f, re, ifield[ct, rs, 0]];
    istore[f, im, ifield[ct, rs, 1]];
    return rs;
}
