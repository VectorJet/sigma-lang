// features/bindings/lower — binding storage and assignment in sigIL.

use[
    AK_FIELD,
    Q_BACKEND_PTR_BYTES,
    TY_ANY,
    TY_ARRAY,
    TY_BOOL,
    TY_CLOSURE,
    TY_ERROR,
    TY_F32,
    TY_F64,
    TY_FLIT,
    TY_IFACE,
    TY_SLICE,
    TY_STORE,
    TY_STR,
    TY_TUPLE,
    TY_ULIT,
    TY_UNION,
    T_ASSIGN_OFS,
    T_EQ,
    from defs
];
use[N_FIELD, N_MEMBER from syntax];
use[buf_cstr, buf_int from rt];
use[node_binding, node_c, node_d, node_e, node_f, node_kind, node_next, node_symbol, node_ty from node];
use[as_sym, as_ty, ty_h from records];
use[
    ty_i64,
    ty_int,
    ty_is_agg,
    ty_rawptr,
    ty_set_psz,
    ty_sig,
    ty_size,
    ty_str,
    from sigma::compiler::infrastructure::types::database
];
use[ctx_ask from sigma::compiler::infrastructure::context::ask];
use[is_bitfield_store from sigma::compiler::features::declarations::layout];
use[
    e,
    ei,
    ev,
    i2,
    ifield,
    iload,
    imm,
    imm_text,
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
use[gset_G_target from sigma::compiler::features::asm::lower];
use[vec_lane_ok, vload, vstore from sigma::compiler::features::math::lower];
use[
    gen_addr,
    gen_arith,
    gen_field_base,
    gen_memcpy,
    gen_value_as,
    ielem,
    from sigma::compiler::core::hooks
];
use[gget_G_ab from sigma::compiler::core::hooks];
use[bf_get_addr, bf_set_addr from sigma::compiler::core::hooks];
use[set_operator, set_place, set_value from sigma::compiler::features::bindings::ast];
use[field_default from sigma::compiler::features::declarations::ast];

// declare a local's slot (entry block)
export func declare_local[s: i64] {
    expr t = ty_h[as_sym[s].ty];
    buf_cstr[gget_G_ab[], "    %v"];
    buf_int[gget_G_ab[], as_sym[s].id];
    buf_cstr[gget_G_ab[], " = alloca "];
    if[as_ty[t].kind == TY_ULIT || as_ty[t].kind == TY_ERROR] {
        buf_cstr[gget_G_ab[], "i64"];
    } elif[as_ty[t].kind == TY_FLIT] {
        buf_cstr[gget_G_ab[], "f64"];
    } else {
        buf_cstr[gget_G_ab[], ty_sig[t]];
    };
    buf_cstr[gget_G_ab[], "\n"];
}

// initialize the storage at dst (of type t) from expression v
export func gen_init[dst: i64, t: i64, v: i64] {
    if[ty_is_agg[t] == 1] {
        expr src = gen_value_as[v, t];
        gen_copy[dst, src, t];
        return;
    };
    expr h = gen_value_as[v, t];
    istore[t, h, dst];
}

// zero the storage at dst
export func gen_zero[dst: i64, t: i64] {
    @unsafe {
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_UNION || k == TY_TUPLE || k == TY_CLOSURE || k == TY_IFACE] {
            expr byte_dst = tmp[];
            ln[];
            ev[byte_dst];
            e[" = bitcast ptr(void) "];
            ev[dst];
            e[" to ptr(u8)\n"];
            ln[];
            e["call void @__sigma_memzero(ptr(u8) "];
            ev[byte_dst];
            e[", i64 "];
            ei[ty_size[t]];
            e[")\n"];
            return;
        };
        if[k == TY_STORE] {
            if[is_bitfield_store[as_ty[t].c] == 1] {
                // the backing integer; defaults set their bits afterwards
                mut bits: i64 = as_ty[t].a;
                if[bits < 1] {
                    set bits = 8;
                };
                if[bits <= 64] {
                    expr bt = ty_int[bits, 0];
                    istore[bt, imm[bt, 0], dst];
                } else {
                    expr byte_dst = tmp[];
                    ln[];
                    ev[byte_dst];
                    e[" = bitcast ptr(void) "];
                    ev[dst];
                    e[" to ptr(u8)\n"];
                    ln[];
                    e["call void @__sigma_memzero(ptr(u8) "];
                    ev[byte_dst];
                    e[", i64 "];
                    ei[ty_size[t]];
                    e[")\n"];
                };
                expr st    = as_ty[t].c;
                mut m: i64 = node_c[st];
                limit[m != 0] {
                    if[node_kind[m] == N_FIELD && node_d[m] != 0] {
                        expr ft = node_ty[m];
                        expr df = gen_value_as[field_default[m], ft];
                        bf_set_addr[dst, t, node_symbol[m], df];
                    };
                    set m = node_next[m];
                };
                return;
            };
            expr st      = as_ty[t].c;
            mut idx: i64 = 0;
            mut m: i64   = node_c[st];
            limit[m != 0] {
                if[node_kind[m] == N_FIELD] {
                    expr f  = ifield[t, dst, idx];
                    expr ft = node_ty[m];
                    if[field_default[m] != 0] {
                        // the field's default (book 14.2.3)
                        gen_init[f, ft, field_default[m]];
                    } else {
                        gen_zero[f, ft];
                    };
                    set idx += 1;
                };
                set m = node_next[m];
            };
            return;
        };
        if[k == TY_ARRAY] {
            expr et  = as_ty[t].a;
            expr cnt = as_ty[t].b;
            if[cnt <= 16] {
                mut i: i64 = 0;
                limit[i < cnt][i +%= 1] {
                    expr ih = imm[ty_i64[], i];
                    expr ep = ielem[t, dst, ih];
                    gen_zero[ep, et];
                };
                return;
            };
            // a loop for long arrays
            expr ctr = slot[ty_i64[]];
            istore[ty_i64[], imm[ty_i64[], 0], ctr];
            expr lh = label[];
            expr lb = label[];
            expr lx = label[];
            place_label[lh];
            expr iv = iload[ty_i64[], ctr];
            expr c  = i2["cslt", ty_i64[], iv, imm[ty_i64[], cnt]];
            jnz[c, lb, lx];
            place_label[lb];
            expr ep = ielem[t, dst, iv];
            gen_zero[ep, et];
            istore[ty_i64[], i2["add", ty_i64[], iv, imm[ty_i64[], 1]], ctr];
            jmp[lh];
            place_label[lx];
            return;
        };
        if[k == TY_SLICE] {
            gen_zero[dst, ty_str[]];
            return;
        };
        if[k == TY_ANY] {
            istore[ty_i64[], imm[ty_i64[], 0], ifield[t, dst, 0]];
            istore[ty_rawptr[], imm[ty_rawptr[], 0], ifield[t, dst, 1]];
            return;
        };
        if[k == TY_STR] {
            istore[ty_rawptr[], imm[ty_rawptr[], 0], ifield[t, dst, 0]];
            istore[ty_i64[], imm[ty_i64[], 0], ifield[t, dst, 1]];
            return;
        };
        if[k == TY_F32 || k == TY_F64] {
            istore[t, imm_text[t, "0.0", 3], dst];
            return;
        };
        istore[t, imm[t, 0], dst];
    };
}

// copy an aggregate of type t from src to dst, field by field
export func gen_copy[dst: i64, src: i64, t: i64] {
    @unsafe {
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_UNION || k == TY_TUPLE || k == TY_CLOSURE || k == TY_ANY || k == TY_IFACE] {
            gen_memcpy[dst, src, ty_size[t]];
            return;
        };
        if[k == TY_STORE] {
            if[is_bitfield_store[as_ty[t].c] == 1] {
                // one backing integer (its limbs for widths above 64)
                mut bits: i64 = as_ty[t].a;
                if[bits < 1] {
                    set bits = 8;
                };
                if[bits <= 64] {
                    expr bt = ty_int[bits, 0];
                    istore[bt, iload[bt, src], dst];
                } else {
                    gen_memcpy[dst, src, ty_size[t]];
                };
                return;
            };
            expr st      = as_ty[t].c;
            mut idx: i64 = 0;
            mut m: i64   = node_c[st];
            limit[m != 0] {
                if[node_kind[m] == N_FIELD] {
                    expr ft = node_ty[m];
                    expr df = ifield[t, dst, idx];
                    expr sf = ifield[t, src, idx];
                    if[ty_is_agg[ft] == 1] {
                        gen_copy[df, sf, ft];
                    } else {
                        istore[ft, iload[ft, sf], df];
                    };
                    set idx += 1;
                };
                set m = node_next[m];
            };
            return;
        };
        if[k == TY_SLICE] {
            gen_copy[dst, src, ty_str[]];
            return;
        };
        if[k == TY_STR] {
            istore[ty_rawptr[], iload[ty_rawptr[], ifield[t, src, 0]], ifield[t, dst, 0]];
            istore[ty_i64[], iload[ty_i64[], ifield[t, src, 1]], ifield[t, dst, 1]];
            return;
        };
        if[k == TY_ARRAY] {
            expr et  = as_ty[t].a;
            expr cnt = as_ty[t].b;
            if[cnt >= 2 && ty_size[t] <= 256 && (vec_lane_ok[et] == 1 || as_ty[et].kind == TY_BOOL)] {
                // a small array of numbers (or bools: bytes) is one sigIL
                // vector load and store (book 29.15), not a loop
                mut vt: i64 = et;
                if[as_ty[et].kind == TY_BOOL] {
                    set vt = ty_int[8, 0];
                };
                vstore[vt, cnt, vload[vt, cnt, src], dst];
                return;
            };
            expr ctr = slot[ty_i64[]];
            istore[ty_i64[], imm[ty_i64[], 0], ctr];
            expr lh = label[];
            expr lb = label[];
            expr lx = label[];
            place_label[lh];
            expr iv = iload[ty_i64[], ctr];
            expr c  = i2["cslt", ty_i64[], iv, imm[ty_i64[], cnt]];
            jnz[c, lb, lx];
            place_label[lb];
            expr dp = ielem[t, dst, iv];
            expr sp = ielem[t, src, iv];
            if[ty_is_agg[et] == 1] {
                gen_copy[dp, sp, et];
            } else {
                istore[et, iload[et, sp], dp];
            };
            istore[ty_i64[], i2["add", ty_i64[], iv, imm[ty_i64[], 1]], ctr];
            jmp[lh];
            place_label[lx];
            return;
        };
        istore[t, iload[t, src], dst];
    };
}

// set place = v / set place op= v (the value is evaluated first, 10.3)
export func gen_set[s: i64] {
    expr place = set_place[s];
    expr pt    = node_ty[place];
    expr o     = set_operator[s];
    if[node_kind[place] == N_MEMBER && node_f[place] == AK_FIELD && node_e[place] != 0] {
        // a bitfield field: update its bits in the backing integer
        expr bf = node_binding[place];
        expr bt = node_ty[bf.owner];
        if[is_bitfield_store[bf.owner] == 1] {
            expr ba = gen_field_base[place];
            if[o == T_EQ] {
                bf_set_addr[ba, bt, as_sym[node_e[place]], gen_value_as[set_value[s], pt]];
                return;
            };
            expr cur = bf_get_addr[ba, bt, as_sym[node_e[place]]];
            expr v   = gen_value_as[set_value[s], pt];
            bf_set_addr[ba, bt, as_sym[node_e[place]], gen_arith[o -% T_ASSIGN_OFS, pt, cur, v]];
            return;
        };
    };
    if[o == T_EQ] {
        if[ty_is_agg[pt] == 1] {
            expr src = gen_value_as[set_value[s], pt];
            expr dst = gen_addr[place];
            gen_copy[dst, src, pt];
            return;
        };
        expr v   = gen_value_as[set_value[s], pt];
        expr dst = gen_addr[place];
        istore[pt, v, dst];
        return;
    };
    expr v   = gen_value_as[set_value[s], pt];
    expr dst = gen_addr[place];
    expr cur = iload[pt, dst];
    expr r   = gen_arith[o -% T_ASSIGN_OFS, pt, cur, v];
    istore[pt, r, dst];
}

export func gen_set_target[t: i64] {
    gset_G_target[t];
    // the pointer width is the backend's: ask it (context/ask), before
    // any sigIL exists
    expr psz = ctx_ask[Q_BACKEND_PTR_BYTES, 0, 0, 0];
    if[psz == 4 || psz == 8] {
        ty_set_psz[psz];
    };
}
