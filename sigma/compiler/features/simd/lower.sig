/*
 * features/simd/lower — simd[T, N] and mask[N] in sigIL (book 2.2.3a, 29.15).
 *
 * A simd value lives in memory as array[T, N] and a mask as array[bool, N]
 * (0 or 1 a lane): an operation loads its operands as vec<T, N>, works on
 * them, and stores the result. sigIL masks have no memory form, so a mask
 * operand becomes mask<N> by comparing its bytes with zero, and a mask
 * result is stored as the bytes select[m, 1, 0]. Integer + - * keep their
 * overflow traps and / % their scalar behaviour (book 6.3): + and - test
 * every lane at once (gen_vec_math), * / % run lane by lane.
 */

use[
    F_NOCHECK,
    F_UNCHECKED,
    OPT_NO_BOUNDS,
    TN_BOOL,
    TN_U8,
    TY_ARRAY,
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
    T_SHL,
    T_SHR,
    T_SLASH,
    T_STAR,
    T_STARW,
    T_TILDE,
    T_XOR,
    from defs
];
use[N_BINARY, N_UNARY from syntax];
use[cstr_addr, cstr_at, opt_on from rt];
use[node_a, node_e, node_f, node_flags, node_kind, node_next, node_ty from node];
use[as_ty from records];
use[
    ty_i64,
    ty_is_float,
    ty_named,
    ty_rawptr,
    ty_signed,
    ty_size,
    ty_str,
    from sigma::compiler::infrastructure::types::database
];
use[ty_scalar from sigma::compiler::meta::types::mathematical::family];
use[eval_const, gget_G_cv from sigma::compiler::features::comptime::check];
use[math_len from sigma::compiler::features::math::check];
use[is_mask_type, is_simd_type, ty_simd from sigma::compiler::features::simd::check];
use[
    check_trap_vals,
    e,
    ei,
    ety,
    ev,
    i2,
    ifield,
    iload,
    imm,
    ioffset,
    istore,
    jmp,
    jnz,
    label,
    ln,
    place_label,
    slot,
    tmp,
    from sigma::compiler::infrastructure::sigil::emit
];
use[gen_math_lanes, gen_vec_math, vload, vop, vstore, vty from sigma::compiler::features::math::lower];
use[cmp_name, gen_addr, gen_expr, gen_value_as, ielem from sigma::compiler::features::expressions::lower];
use[gget_G_curfn from sigma::compiler::core::hooks];
use[
    apply_args,
    binary_lhs,
    binary_operator,
    binary_rhs,
    unary_operand,
    unary_operator,
    from sigma::compiler::features::expressions::ast
];

// %d = select vec<et, cnt> m, a, b
func vsel[et: i64, cnt: i64, m: i64, a: i64, b: i64] return[i64] {
    expr d = tmp[];
    ln[];
    ev[d];
    e[" = select "];
    vty[et, cnt];
    e[" "];
    ev[m];
    e[", "];
    ev[a];
    e[", "];
    ev[b];
    e["\n"];
    return d;
}

// the mask<cnt> held by the mask value at address a
func mask_in[cnt: i64, a: i64] return[i64] {
    expr u8    = ty_named[TN_U8];
    expr bytes = vload[u8, cnt, a];
    expr z     = vop["splat", u8, cnt, imm[u8, 0], 0 -% 1];
    return vop["cne", u8, cnt, bytes, z];
}

// the mask<cnt> of a mask expression without storing it: a simd compare,
// ~ / & / | / ^^ of such, else the stored bytes of a mask value
func mask_of[n: i64, cnt: i64] return[i64] {
    if[node_kind[n] == N_BINARY && node_f[n] == 20] {
        expr o = binary_operator[n];
        expr l = binary_lhs[n];
        expr r = binary_rhs[n];
        if[is_mask_type[node_ty[l]] == 1] {
            mut nm: i64 = cstr_addr["and"];
            if[o == T_PIPE] {
                set nm = cstr_addr["or"];
            } elif[o == T_XOR] {
                set nm = cstr_addr["xor"];
            };
            expr x = mask_of[l, cnt];
            expr y = mask_of[r, cnt];
            return mop[cstr_at[nm], cnt, x, y];
        };
        expr sh     = node_e[n];
        mut vt: i64 = node_ty[l];
        if[sh == 1] {
            set vt = node_ty[r];
        };
        expr et = ty_scalar[vt];
        expr x  = vin[l, et, cnt, flag[sh == 1]];
        expr y  = vin[r, et, cnt, flag[sh == 2]];
        return vop[cmp_name[o, et], et, cnt, x, y];
    };
    if[node_kind[n] == N_UNARY && node_f[n] == 20] {
        return mop["not", cnt, mask_of[unary_operand[n], cnt], 0 -% 1];
    };
    return mask_in[cnt, gen_expr[n]];
}

// %d = op mask<cnt> a[, b]
func mop[op_name_text: cstr, cnt: i64, a: i64, b: i64] return[i64] {
    expr d = tmp[];
    ln[];
    ev[d];
    e[" = "];
    e[op_name_text];
    e[" mask<"];
    ei[cnt];
    e["> "];
    ev[a];
    if[b >= 0] {
        e[", "];
        ev[b];
    };
    e["\n"];
    return d;
}

// store mask<cnt> m as a mask value (bytes 0 / 1); returns its address
func mask_out[cnt: i64, m: i64, mt: i64] return[i64] {
    expr u8  = ty_named[TN_U8];
    expr one = vop["splat", u8, cnt, imm[u8, 1], 0 -% 1];
    expr z   = vop["splat", u8, cnt, imm[u8, 0], 0 -% 1];
    expr res = slot[mt];
    vstore[u8, cnt, vsel[u8, cnt, m, one, z], res];
    return res;
}

// a shuffle lane index (a constant, checked by check_simd_builtin)
func shuffle_lane[el: i64] return[i64] {
    eval_const[el];
    return gget_G_cv[];
}

// 1 when b holds, else 0
func flag[b: bool] return[i64] {
    if[b] {
        return 1;
    };
    return 0;
}

// an operand as vec<et, cnt>: a simd value (an address) is loaded, a scalar
// is splatted
func vin[n: i64, et: i64, cnt: i64, scalar: i64] return[i64] {
    if[scalar == 1] {
        return vop["splat", et, cnt, gen_value_as[n, et], 0 -% 1];
    };
    return vload[et, cnt, gen_expr[n]];
}

export func gen_simd_binary[n: i64] return[i64] {
    expr o  = binary_operator[n];
    expr t  = node_ty[n];
    expr l  = binary_lhs[n];
    expr r  = binary_rhs[n];
    expr sh = node_e[n];
    if[is_mask_type[node_ty[l]] == 1] {
        // & | ^^ on the bytes: 0 / 1 lanes stay 0 / 1
        expr u8     = ty_named[TN_U8];
        expr mc     = math_len[t];
        expr x      = vload[u8, mc, gen_expr[l]];
        expr y      = vload[u8, mc, gen_expr[r]];
        mut nm: i64 = cstr_addr["and"];
        if[o == T_PIPE] {
            set nm = cstr_addr["or"];
        } elif[o == T_XOR] {
            set nm = cstr_addr["xor"];
        };
        expr res = slot[t];
        vstore[u8, mc, vop[cstr_at[nm], u8, mc, x, y], res];
        return res;
    };
    mut vt: i64 = node_ty[l];
    if[sh == 1] {
        set vt = node_ty[r];
    };
    expr et  = ty_scalar[vt];
    expr cnt = math_len[vt];
    if[o == T_EQEQ || o == T_NE || o == T_LT || o == T_LE || o == T_GT || o == T_GE] {
        expr x = vin[l, et, cnt, flag[sh == 1]];
        expr y = vin[r, et, cnt, flag[sh == 2]];
        return mask_out[cnt, vop[cmp_name[o, et], et, cnt, x, y], t];
    };
    // the scalar-capable helpers take addresses or scalars per side
    mut lv: i64 = 0;
    mut rv: i64 = 0;
    if[sh == 1] {
        set lv = gen_value_as[l, et];
    } else {
        set lv = gen_expr[l];
    };
    if[sh == 2] {
        set rv = gen_value_as[r, et];
    } else {
        set rv = gen_expr[r];
    };
    expr res   = slot[t];
    expr mode_ = sh +% 1;
    expr fl    = ty_is_float[et];
    if[o == T_PLUS || o == T_MINUS || (fl == 1 && (o == T_STAR || o == T_SLASH))] {
        return gen_vec_math[o, mode_, et, cnt, lv, rv, res];
    };
    if[o == T_STAR || o == T_SLASH || o == T_PERCENT] {
        // checked multiply, division traps: the scalar rules per lane
        return gen_math_lanes[o, mode_, et, cnt, lv, rv, res];
    };
    mut x: i64 = 0;
    mut y: i64 = 0;
    if[sh == 1] {
        set x = vop["splat", et, cnt, lv, 0 -% 1];
    } else {
        set x = vload[et, cnt, lv];
    };
    if[sh == 2] {
        set y = vop["splat", et, cnt, rv, 0 -% 1];
    } else {
        set y = vload[et, cnt, rv];
    };
    mut nm: i64 = cstr_addr["add"];
    if[o == T_MINUSW] {
        set nm = cstr_addr["sub"];
    } elif[o == T_STARW] {
        set nm = cstr_addr["mul"];
    } elif[o == T_AMP] {
        set nm = cstr_addr["and"];
    } elif[o == T_PIPE] {
        set nm = cstr_addr["or"];
    } elif[o == T_XOR] {
        set nm = cstr_addr["xor"];
    } elif[o == T_SHL] {
        set nm = cstr_addr["shl"];
    } elif[o == T_SHR] {
        if[ty_signed[et] == 1] {
            set nm = cstr_addr["sar"];
        } else {
            set nm = cstr_addr["shr"];
        };
    };
    vstore[et, cnt, vop[cstr_at[nm], et, cnt, x, y], res];
    return res;
}

export func gen_simd_unary[n: i64] return[i64] {
    expr o = unary_operator[n];
    expr t = node_ty[n];
    expr a = unary_operand[n];
    if[is_mask_type[t] == 1] {
        // ~m: flip the 0 / 1 bytes
        expr u8  = ty_named[TN_U8];
        expr mc  = math_len[t];
        expr x   = vload[u8, mc, gen_expr[a]];
        expr one = vop["splat", u8, mc, imm[u8, 1], 0 -% 1];
        expr res = slot[t];
        vstore[u8, mc, vop["xor", u8, mc, x, one], res];
        return res;
    };
    expr et  = ty_scalar[t];
    expr cnt = math_len[t];
    expr res = slot[t];
    if[o == T_TILDE] {
        vstore[et, cnt, vop["not", et, cnt, vload[et, cnt, gen_expr[a]], 0 -% 1], res];
        return res;
    };
    if[ty_is_float[et] == 1 || o == T_MINUSW] {
        vstore[et, cnt, vop["neg", et, cnt, vload[et, cnt, gen_expr[a]], 0 -% 1], res];
        return res;
    };
    // checked -v = 0 - v (R010 on the most negative lane)
    return gen_vec_math[T_MINUS, 2, et, cnt, imm[et, 0], gen_expr[a], res];
}

// the address of a[i] for cnt lanes from there: R001 unless i + cnt fits
// the array's or slice's length (a constant index into an array was
// checked by sema)
func lanes_addr[n: i64, a_n: i64, i_n: i64, cnt: i64] return[i64] {
    expr at      = node_ty[a_n];
    expr i64t    = ty_i64[];
    expr iv      = gen_value_as[i_n, i64t];
    mut chk: i64 = 1;
    if[(node_flags[n] & F_NOCHECK) != 0 || opt_on[OPT_NO_BOUNDS] == 1 || (gget_G_curfn[] != 0 && (node_flags[gget_G_curfn[]] & F_UNCHECKED) != 0)] {
        set chk = 0;
    };
    if[as_ty[at].kind == TY_ARRAY] {
        expr ba = gen_addr[a_n];
        if[chk == 1 && eval_const[i_n] == 0] {
            // the array holds at least cnt elements (sema)
            expr alen = as_ty[at].b;
            expr last = imm[i64t, alen -% cnt];
            check_trap_vals[i2["cugt", i64t, iv, last], 1, iv, imm[i64t, alen]];
        };
        return ielem[at, ba, iv];
    };
    expr sa  = gen_expr[a_n];
    expr len = iload[i64t, ifield[ty_str[], sa, 1]];
    if[chk == 1] {
        // i > len - cnt, or len < cnt (where len - cnt wraps)
        expr last = i2["sub", i64t, len, imm[i64t, cnt]];
        expr past = i2["cugt", i64t, iv, last];
        expr shrt = i2["cult", i64t, len, imm[i64t, cnt]];
        check_trap_vals[i2["or", ty_named[TN_BOOL], past, shrt], 1, iv, len];
    };
    expr data = iload[ty_rawptr[], ifield[ty_str[], sa, 0]];
    expr esz  = ty_size[as_ty[at].a];
    return ioffset[data, i2["mul", i64t, iv, imm[i64t, esz]]];
}

/*
 * sum_unordered[xs] (book 2.2.3a): 32 bytes at a time into a vector of
 * partial sums (two registers on 16-byte SIMD, so two independent add
 * chains), the lanes added pairwise, then the elements left over in
 * order. The result depends on the length, not on the target: every
 * target adds the same values in the same order.
 * the address a + off (bytes) as ptr(t)
 */
func tat[t: i64, a: i64, off: i64] return[i64] {
    expr p = ioffset[a, off];
    expr d = tmp[];
    ln[];
    ev[d];
    e[" = bitcast ptr(u8) "];
    ev[p];
    e[" to ptr("];
    ety[t];
    e[")\n"];
    return d;
}

// the data pointer and length of an array or slice: two slots' worth
func seq_parts[a_n: i64, out: i64] {
    @unsafe {
        expr at   = node_ty[a_n];
        expr i64t = ty_i64[];
        if[as_ty[at].kind == TY_ARRAY] {
            set deref[bitcast[out, rawptr], i64]      = ioffset[gen_addr[a_n], imm[i64t, 0]];
            set deref[bitcast[out +% 8, rawptr], i64] = imm[i64t, as_ty[at].b];
        } else {
            expr sa                                   = gen_expr[a_n];
            set deref[bitcast[out +% 8, rawptr], i64] = iload[i64t, ifield[ty_str[], sa, 1]];
            set deref[bitcast[out, rawptr], i64]      = iload[ty_rawptr[], ifield[ty_str[], sa, 0]];
        };
    };
}

// sum_unordered[xs] (b_n 0) and dot_unordered[xs, ys]: the terms are
// xs[i], or xs[i] * ys[i] (a multiply, then an add: no fused
// multiply-add, which only some targets have)
func gen_sum_unordered[a_n: i64, b_n: i64] return[i64] {
    @unsafe {
        expr at   = node_ty[a_n];
        expr et   = as_ty[at].a;
        expr esz  = ty_size[et];
        expr cnt  = 32 / esz;
        expr i64t = ty_i64[];
        mut pa: array[i64, 2];
        mut pb: array[i64, 2];
        seq_parts[a_n, bitcast[addr[pa], i64]];
        expr data     = pa[0];
        expr len      = pa[1];
        mut datb: i64 = 0;
        if[b_n != 0] {
            seq_parts[b_n, bitcast[addr[pb], i64]];
            set datb = pb[0];
            // the lengths agree, or R001 (index: ys's length, length: xs's)
            check_trap_vals[i2["cne", i64t, pb[1], len], 1, pb[1], len];
        };
        // the partial sums start at +0.0 (all bits zero), written through
        // the scratch slot so acc is only ever accessed whole
        expr acc  = slot[ty_simd[et, cnt]];
        expr part = slot[ty_simd[et, cnt]];
        limit[k = 0][k < 4][k += 1] {
            istore[i64t, imm[i64t, 0], tat[i64t, part, imm[i64t, k * 8]]];
        };
        vstore[et, cnt, vload[et, cnt, part], acc];
        expr ix = slot[i64t];
        istore[i64t, imm[i64t, 0], ix];
        expr lv = label[];
        expr lb = label[];
        expr lt = label[];
        jmp[lv];
        place_label[lv];
        expr i  = iload[i64t, ix];
        expr ic = i2["add", i64t, i, imm[i64t, cnt]];
        jnz[i2["cule", i64t, ic, len], lb, lt];
        place_label[lb];
        expr off   = i2["mul", i64t, i, imm[i64t, esz]];
        mut x: i64 = vload[et, cnt, ioffset[data, off]];
        if[b_n != 0] {
            set x = vop["mul", et, cnt, x, vload[et, cnt, ioffset[datb, off]]];
        };
        expr s = vop["add", et, cnt, vload[et, cnt, acc], x];
        vstore[et, cnt, s, acc];
        istore[i64t, ic, ix];
        jmp[lv];
        place_label[lt];
        // lanes pairwise: (l0 + l1) + (l2 + l3) ...
        mut w: i64 = cnt;
        // one whole-vector copy: acc itself is only ever accessed whole,
        // so it stays in registers through the loop
        vstore[et, cnt, vload[et, cnt, acc], part];
        limit[w > 1] {
            limit[k = 0][k < w / 2][k += 1] {
                expr l0 = iload[et, tat[et, part, imm[i64t, 2 * k * esz]]];
                expr l1 = iload[et, tat[et, part, imm[i64t, (2 * k + 1) * esz]]];
                istore[et, i2["add", et, l0, l1], tat[et, part, imm[i64t, k * esz]]];
            };
            set w = w / 2;
        };
        // the rest, in order
        expr sum = slot[et];
        istore[et, iload[et, tat[et, part, imm[i64t, 0]]], sum];
        expr lr  = label[];
        expr lrb = label[];
        expr lx  = label[];
        jmp[lr];
        place_label[lr];
        expr j = iload[i64t, ix];
        jnz[i2["cult", i64t, j, len], lrb, lx];
        place_label[lrb];
        expr joff  = i2["mul", i64t, j, imm[i64t, esz]];
        mut y: i64 = iload[et, tat[et, data, joff]];
        if[b_n != 0] {
            set y = i2["mul", et, y, iload[et, tat[et, datb, joff]]];
        };
        istore[et, i2["add", et, iload[et, sum], y], sum];
        istore[i64t, i2["add", i64t, j, imm[i64t, 1]], ix];
        jmp[lr];
        place_label[lx];
        return iload[et, sum];
    };
}

// select / any / all / shuffle / load / store (which 5..10)
export func gen_simd_builtin[n: i64] return[i64] {
    expr which = node_e[n];
    expr args  = apply_args[n];
    expr t     = node_ty[n];
    if[which == 6 || which == 7] {
        expr mt = node_ty[args];
        expr mc = math_len[mt];
        expr m  = mask_of[args, mc];
        expr d  = tmp[];
        ln[];
        ev[d];
        if[which == 6] {
            e[" = any mask<"];
        } else {
            e[" = all mask<"];
        };
        ei[mc];
        e["> "];
        ev[m];
        e["\n"];
        return d;
    };
    if[which == 11] {
        return gen_sum_unordered[args, 0];
    };
    if[which == 12] {
        return gen_sum_unordered[args, node_next[args]];
    };
    if[which == 9] {
        // load[simd[T, N], a, i]: one vector load into the value's slot
        expr cnt = math_len[t];
        expr a   = node_next[args];
        expr src = lanes_addr[n, a, node_next[a], cnt];
        expr res = slot[t];
        vstore[ty_scalar[t], cnt, vload[ty_scalar[t], cnt, src], res];
        return res;
    };
    if[which == 10] {
        // store[a, i, v]: the value first, then the checked address
        expr i_n = node_next[args];
        expr v_n = node_next[i_n];
        expr vt  = node_ty[v_n];
        expr cnt = math_len[vt];
        expr x   = vload[ty_scalar[vt], cnt, gen_expr[v_n]];
        vstore[ty_scalar[vt], cnt, x, lanes_addr[n, args, i_n, cnt]];
        return 0;
    };
    expr et = ty_scalar[t];
    if[which == 5] {
        expr cnt = math_len[t];
        expr a   = node_next[args];
        expr b   = node_next[a];
        expr m   = mask_of[args, cnt];
        expr x   = vin[a, et, cnt, 1 -% is_simd_type[node_ty[a]]];
        expr y   = vin[b, et, cnt, 1 -% is_simd_type[node_ty[b]]];
        expr res = slot[t];
        vstore[et, cnt, vsel[et, cnt, m, x, y], res];
        return res;
    };
    // shuffle[a, b, [i, ...]]
    expr at  = node_ty[args];
    expr cnt = math_len[at];
    expr b   = node_next[args];
    expr ix  = node_next[b];
    expr x   = vload[et, cnt, gen_expr[args]];
    expr y   = vload[et, cnt, gen_expr[b]];
    expr d   = tmp[];
    ln[];
    ev[d];
    e[" = shuffle "];
    vty[et, cnt];
    e[" "];
    ev[x];
    e[", "];
    ev[y];
    e[", ["];
    mut el: i64 = node_a[ix];
    limit[el != 0] {
        ei[shuffle_lane[el]];
        if[node_next[el] != 0] {
            e[", "];
        };
        set el = node_next[el];
    };
    e["]\n"];
    expr res = slot[t];
    vstore[et, math_len[t], d, res];
    return res;
}

// v[k] for a simd value and a constant k: one lane of a vector load, so the
// value's slot is only ever accessed whole (and sigil keeps it in a
// register); R if the index is not a constant lane
export func gen_simd_lane[n: i64, base_n: i64, idx_n: i64] return[i64] {
    expr bt = node_ty[base_n];
    if[is_simd_type[bt] == 0 || eval_const[idx_n] == 0] {
        return 0 -% 1;
    };
    expr k   = gget_G_cv[];
    expr cnt = math_len[bt];
    if[k < 0 || k >= cnt] {
        return 0 -% 1;
    };
    expr et = ty_scalar[bt];
    expr v  = vload[et, cnt, gen_expr[base_n]];
    expr d  = tmp[];
    ln[];
    ev[d];
    e[" = extract "];
    vty[et, cnt];
    e[" "];
    ev[v];
    e[", "];
    ei[k];
    e["\n"];
    return d;
}
