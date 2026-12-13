// features/io/lower — one runtime call per printable or scannable type.

use[
    NODE_SIZE,
    TY_BOOL,
    TY_CHAR,
    TY_CSTR,
    TY_F32,
    TY_F64,
    TY_INT,
    TY_PTR,
    TY_RAWPTR,
    TY_SLICE,
    TY_STORE,
    TY_STR,
    from defs
];
use[N_STR from syntax];
use[buf_byte, buf_cstr, buf_cstr_copy, buf_len, buf_new, cstr_addr, cstr_at, fe_alloc from rt];
use[node_set_a, node_set_b, node_set_ty, node_ty from node];
use[as_ty from records];
use[
    ty_array,
    ty_cstr,
    ty_f64,
    ty_i64,
    ty_int,
    ty_rawptr,
    ty_str,
    ty_u8,
    from sigma::compiler::infrastructure::types::database
];
use[ty_is_complex from sigma::compiler::meta::types::num::family];
use[
    call_void1,
    e,
    ev,
    i2,
    iconv,
    ifield,
    iload,
    imm,
    imm_text,
    ioffset,
    istore,
    jmp,
    jnz,
    label,
    ln,
    place_label,
    slot,
    tmp,
    widen_i64,
    from sigma::compiler::infrastructure::sigil::emit
];
use[gen_addr, gen_expr, gen_string from sigma::compiler::features::expressions::lower];

// io.in[place]: the runtime reads one token into an i64 (or f64) scratch
// slot and answers 1 when it parsed; the slot's value is narrowed into the
// place. Returns the success flag as a bool-width handle's i64 (1 / 0).
export func gen_in_one[p: i64] return[i64] {
    @unsafe {
        expr t      = node_ty[p];
        expr k      = deref[bitcast[t, rawptr], i64];
        expr dst    = gen_addr[p];
        mut sl: i64 = slot[ty_i64[]];
        if[k == TY_F32 || k == TY_F64] {
            set sl = slot[ty_f64[]];
        };
        expr r      = tmp[];
        mut fn: i64 = cstr_addr["__sigma_in_i64"];
        if[k == TY_BOOL] {
            set fn = cstr_addr["__sigma_in_bool"];
        };
        if[k == TY_CHAR] {
            set fn = cstr_addr["__sigma_in_char"];
        };
        if[k == TY_F32 || k == TY_F64] {
            set fn = cstr_addr["__sigma_in_f64"];
        };
        ln[];
        ev[r];
        e[" = call i64 @"];
        e[cstr_at[fn]];
        e["(ptr(void) "];
        ev[sl];
        e[")\n"];
        if[k == TY_F64] {
            istore[t, iload[ty_f64[], sl], dst];
        } elif[k == TY_F32] {
            istore[t, iconv["ftrunc", ty_f64[], iload[ty_f64[], sl], t], dst];
        } else {
            expr v = iload[ty_i64[], sl];
            if[k == TY_INT && as_ty[t].a == 64] {
                istore[t, v, dst];
            } elif[k == TY_BOOL] {
                istore[t, iconv["trunc", ty_i64[], v, t], dst];
            } else {
                istore[t, iconv["trunc", ty_i64[], v, t], dst];
            };
        };
        return r;
    };
}

// io.out[x]: one runtime call per printable type
export func gen_out[v: i64] {
    @unsafe {
        expr t = node_ty[v];
        expr k = deref[bitcast[t, rawptr], i64];
        expr h = gen_expr[v];
        if[k == TY_STR || k == TY_SLICE] {
            expr data  = iload[ty_rawptr[], ifield[ty_str[], h, 0]];
            expr len   = iload[ty_i64[], ifield[ty_str[], h, 1]];
            expr data8 = tmp[];
            ln[];
            ev[data8];
            e[" = bitcast ptr(void) "];
            ev[data];
            e[" to ptr(u8)\n"];
            ln[];
            e["call void @__sigma_out_str(ptr(u8) "];
            ev[data8];
            e[", i64 "];
            ev[len];
            e[")\n"];
            return;
        };
        if[k == TY_CSTR] {
            call_void1["__sigma_out_cstr", ty_cstr[], h];
            return;
        };
        if[k == TY_BOOL] {
            call_void1["__sigma_out_bool", ty_i64[], widen_i64[h, t]];
            return;
        };
        if[k == TY_CHAR] {
            call_void1["__sigma_out_char", ty_i64[], widen_i64[h, t]];
            return;
        };
        if[k == TY_F32] {
            call_void1["__sigma_out_f64", ty_f64[], iconv["fext", t, h, ty_f64[]]];
            return;
        };
        if[k == TY_F64] {
            call_void1["__sigma_out_f64", ty_f64[], h];
            return;
        };
        if[k == TY_PTR || k == TY_RAWPTR] {
            call_void1["__sigma_out_hex", ty_i64[], h];
            return;
        };
        if[k == TY_INT && as_ty[t].a > 64] {
            gen_out_wide[h, t];
            return;
        };
        if[k == TY_STORE && ty_is_complex[t] == 1] {
            gen_out_complex[h, t];
            return;
        };
        if[k == TY_INT && as_ty[t].b == 0] {
            call_void1["__sigma_out_u64", ty_i64[], widen_i64[h, t]];
            return;
        };
        call_void1["__sigma_out_i64", ty_i64[], widen_i64[h, t]];
    };
}

// a literal str's bytes on stdout
export func out_lit[txt_text: cstr] {
    @unsafe {
        expr sn = fe_alloc[NODE_SIZE];
        expr q  = buf_new[16];
        buf_byte[q, 34];
        buf_cstr[q, txt_text];
        buf_byte[q, 34];
        set deref[bitcast[sn, rawptr], i64] = N_STR;
        node_set_a[sn, cstr_at[buf_cstr_copy[q]]];
        node_set_b[sn, cstr_at[buf_len[q]]];
        node_set_ty[sn, ty_str[]];
        expr sv  = gen_string[sn, ty_str[]];
        expr dp  = iload[ty_rawptr[], ifield[ty_str[], sv, 0]];
        expr dl  = iload[ty_i64[], ifield[ty_str[], sv, 1]];
        expr dp8 = tmp[];
        ln[];
        ev[dp8];
        e[" = bitcast ptr(void) "];
        ev[dp];
        e[" to ptr(u8)\n"];
        ln[];
        e["call void @__sigma_out_str(ptr(u8) "];
        ev[dp8];
        e[", i64 "];
        ev[dl];
        e[")\n"];
    };
}

// an integer wider than 64 bits in decimal: digits by repeated division
// in its own width (sigil's limb band, book 29.14)
export func gen_out_wide[h: i64, t: i64] {
    expr bits = as_ty[t].a;
    expr ut   = ty_int[bits, 0];
    expr msl  = slot[ut];
    if[as_ty[t].b == 1] {
        expr neg = i2["cslt", t, h, imm[t, 0]];
        expr ln_ = label[];
        expr lp  = label[];
        expr lj  = label[];
        jnz[neg, ln_, lp];
        place_label[ln_];
        out_lit["-"];
        expr mag = i2["sub", t, imm[t, 0], h];
        istore[ut, iconv["bitcast", t, mag, ut], msl];
        jmp[lj];
        place_label[lp];
        istore[ut, iconv["bitcast", t, h, ut], msl];
        jmp[lj];
        place_label[lj];
    } else {
        istore[ut, h, msl];
    };
    expr cap = bits / 3 +% 2;
    expr bt  = ty_array[ty_u8[], cap];
    expr bsl = slot[bt];
    expr psl = slot[ty_i64[]];
    istore[ty_i64[], imm[ty_i64[], cap], psl];
    expr lloop = label[];
    expr ldone = label[];
    jmp[lloop];
    place_label[lloop];
    expr mv  = iload[ut, msl];
    expr q   = i2["udiv", ut, mv, imm[ut, 10]];
    expr r   = i2["urem", ut, mv, imm[ut, 10]];
    expr d   = iconv["trunc", ut, r, ty_u8[]];
    expr ch  = i2["add", ty_u8[], d, imm[ty_u8[], 48]];
    expr pos = i2["sub", ty_i64[], iload[ty_i64[], psl], imm[ty_i64[], 1]];
    istore[ty_i64[], pos, psl];
    istore[ty_u8[], ch, ioffset[bsl, pos]];
    istore[ut, q, msl];
    jnz[i2["cne", ut, q, imm[ut, 0]], lloop, ldone];
    place_label[ldone];
    expr fp  = iload[ty_i64[], psl];
    expr dp  = ioffset[bsl, fp];
    expr dl  = i2["sub", ty_i64[], imm[ty_i64[], cap], fp];
    expr dp8 = tmp[];
    ln[];
    ev[dp8];
    e[" = bitcast ptr(void) "];
    ev[dp];
    e[" to ptr(u8)\n"];
    ln[];
    e["call void @__sigma_out_str(ptr(u8) "];
    ev[dp8];
    e[", i64 "];
    ev[dl];
    e[")\n"];
}

// complex as a+bi / a-bi
export func gen_out_complex[h: i64, t: i64] {
    expr re = iload[ty_f64[], ifield[t, h, 0]];
    expr im = iload[ty_f64[], ifield[t, h, 1]];
    call_void1["__sigma_out_f64", ty_f64[], re];
    expr lp = label[];
    expr lj = label[];
    jnz[i2["csge", ty_f64[], im, imm_text[ty_f64[], "0.0", 3]], lp, lj];
    place_label[lp];
    out_lit["+"];
    jmp[lj];
    place_label[lj];
    call_void1["__sigma_out_f64", ty_f64[], im];
    out_lit["i"];
}
