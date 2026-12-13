/*
 * features/declarations/lower — declarations in sigIL.
 *
 * Globals are zeroed static storage (a constant initializer is stored directly,
 * anything else is run at the start of main); stores become sigIL types.
 */

use[F_FOREIGN, F_PACKED, F_RAW, F_UNION, TY_ARRAY, TY_PTR, TY_STORE from defs];
use[N_ARRAYLIT, N_FIELD from syntax];
use[buf_byte, buf_cstr, buf_cstr_copy, buf_int, buf_mem, buf_new, cstr_at from rt];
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
    node_set_flags,
    node_src,
    node_symbol,
    node_ty,
    from node
];
use[as_sym, as_ty, symbol, ty_h from records];
use[
    ty_bits,
    ty_int,
    ty_is_int,
    ty_sig,
    ty_signed,
    ty_size,
    ty_u64,
    from sigma::compiler::infrastructure::types::database
];
use[sema_const_value, sema_module_prefixed, sema_module_sym from sigma::compiler::infrastructure::sema::modules];
use[eval_const, eval_const_exact from sigma::compiler::features::comptime::check];
use[arraylit_elements from sigma::compiler::features::expressions::ast];
use[bitfield_field_bits, is_bitfield_store from sigma::compiler::features::declarations::layout];
use[enum_scalar_type from sigma::compiler::features::enums::model];
use[gget_G_data, gget_G_types, gset_G_uses_c from sigma::compiler::core::hooks];
use[i2, iconv, iload, imm, istore from sigma::compiler::infrastructure::sigil::emit];
use[gen_field_base from sigma::compiler::features::expressions::lower];

export func gen_store_types[l: i64] {
    if[l == 0] {
        return;
    };
    gen_store_types[as_ty[l].b];
    expr st = as_ty[l].a;
    expr t  = node_ty[st];
    if[is_bitfield_store[st] == 1] {
        // a bitfield is its backing integer (book 5.2, 14.1)
        mut bits: i64 = as_ty[t].a;
        if[bits < 1] {
            set bits = 8;
        };
        expr bt = ty_int[bits, 0];
        buf_cstr[gget_G_types[], "type "];
        buf_cstr[gget_G_types[], ty_sig[t]];
        buf_cstr[gget_G_types[], " = "];
        buf_cstr[gget_G_types[], ty_sig[bt]];
        buf_cstr[gget_G_types[], ";\n"];
        return;
    };
    buf_cstr[gget_G_types[], "type "];
    buf_cstr[gget_G_types[], ty_sig[t]];
    buf_cstr[gget_G_types[], " = "];
    if[(node_flags[st] & F_UNION) != 0] {
        // every field at offset 0: a C union (book 26.4.3)
        buf_cstr[gget_G_types[], "overlap "];
    } elif[(node_flags[st] & F_PACKED) != 0] {
        // no padding between the fields (book 26.5)
        buf_cstr[gget_G_types[], "packed "];
    };
    buf_cstr[gget_G_types[], "{"];
    mut first: i64 = 1;
    mut m: i64     = node_c[st];
    limit[m != 0] {
        if[node_kind[m] == N_FIELD] {
            if[first == 0] {
                buf_cstr[gget_G_types[], ","];
            };
            buf_cstr[gget_G_types[], " "];
            expr fty = node_ty[m];
            if[as_ty[fty].kind == TY_PTR && as_ty[as_ty[fty].a].kind == TY_STORE] {
                // a pointer to a store (itself, or one defined later): sigil
                // types cannot refer forward, and every pointer is one word
                buf_cstr[gget_G_types[], "ptr(void)"];
            } else {
                buf_cstr[gget_G_types[], ty_sig[fty]];
            };
            set first = 0;
        };
        set m = node_next[m];
    };
    if[first == 1] {
        // an empty store still needs a field for sigil
        buf_cstr[gget_G_types[], " u8"];
    };
    buf_cstr[gget_G_types[], " };\n"];
}

// the sigIL symbol of a global variable
export func global_sym[s: ptr[symbol]] return[i64] {
    expr b = buf_new[32];
    if[(node_flags[s.decl] & F_FOREIGN) != 0] {
        // a C library's global keeps its C name (book 26.4.3), and using
        // it means the program links the C library
        gset_G_uses_c[1];
        buf_mem[
            b,
            node_a[s.decl],
            node_b[s.decl],
        ];
        return buf_cstr_copy[b];
    };
    buf_cstr[b, "g."];
    if[sema_module_prefixed[node_src[s.decl]] == 1] {
        buf_cstr[b, sema_module_sym[node_src[s.decl]]];
        buf_byte[b, 46];
    };
    buf_mem[
        b,
        node_a[s.decl],
        node_b[s.decl],
    ];
    return buf_cstr_copy[b];
}

// a global: zeroed static storage; a constant initializer is stored
// directly, anything else at the start of main
export func gen_global[n: i64] {
    expr s = node_symbol[n];
    expr t = ty_h[s.ty];
    buf_cstr[gget_G_data[], "data @"];
    buf_cstr[gget_G_data[], cstr_at[global_sym[s]]];
    buf_cstr[gget_G_data[], " = { "];
    if[node_d[n] != 0 && global_array_static[n] == 0 && global_is_static[n] == 1 && eval_const[node_d[n]] == 1] {
        buf_cstr[gget_G_data[], ty_sig[t]];
        buf_byte[gget_G_data[], 32];
        buf_int[gget_G_data[], sema_const_value[]];
        node_set_flags[n, node_flags[n] | F_RAW];
    } elif[node_d[n] != 0 && global_array_static[n] == 1] {
        // a table of integer literals: the values themselves
        expr et = as_ty[t].a;
        mut x   = arraylit_elements[node_d[n]];
        limit[x != 0][x = node_next[x]] {
            eval_const_exact[x, ty_signed[et], ty_bits[et]];
            buf_cstr[gget_G_data[], ty_sig[et]];
            buf_byte[gget_G_data[], 32];
            buf_int[gget_G_data[], sema_const_value[]];
            if[node_next[x] != 0] {
                buf_cstr[gget_G_data[], ", "];
            };
        };
        node_set_flags[n, node_flags[n] | F_RAW];
    } else {
        buf_cstr[gget_G_data[], "skip "];
        mut sz: i64 = ty_size[t];
        if[sz < 1] {
            set sz = 1;
        };
        buf_int[gget_G_data[], sz];
    };
    buf_cstr[gget_G_data[], " }\n"];
}

// a global whose initializer is a compile-time integer lives in .data, and
// so does an array of integers given as a literal of compile-time values
export func global_is_static[n: i64] return[i64] {
    expr t = ty_h[node_symbol[n].ty];
    if[(ty_is_int[t] == 1 || enum_scalar_type[t] != 0) && ty_bits[t] <= 64 && eval_const[node_d[n]] == 1] {
        return 1;
    };
    return global_array_static[n];
}

// an integer array initialized by a literal whose every element is a
// compile-time value that fits the element type: written as data, not
// stored element by element at the start of main (std's CRC and hash tables)
func global_array_static[n: i64] return[i64] {
    expr t = ty_h[node_symbol[n].ty];
    expr d = node_d[n];
    if[as_ty[t].kind != TY_ARRAY || d == 0 || node_kind[d] != N_ARRAYLIT] {
        return 0;
    };
    expr et = as_ty[t].a;
    if[ty_is_int[et] != 1 || ty_bits[et] > 64 || ty_bits[et] < 8] {
        return 0;
    };
    mut k: i64 = 0;
    mut x      = arraylit_elements[d];
    limit[x != 0][x = node_next[x]] {
        if[eval_const_exact[x, ty_signed[et], ty_bits[et]] != 1] {
            return 0;
        };
        set k += 1;
    };
    return (k == as_ty[t].b) as i64; // a literal fills its array (S007)
}

// a bitfield field's value: the backing integer shifted and masked
// (book 5.2)
export func bf_get_addr[at: i64, t: i64, f: ptr[symbol]] return[i64] {
    mut total: i64 = as_ty[t].a;
    if[total < 1] {
        set total = 8;
    };
    expr bt    = ty_int[total, 0];
    expr width = bitfield_field_bits[ty_h[f.ty]];
    expr off   = f.id;
    expr ft    = ty_h[f.ty];
    expr raw_  = iload[bt, at];
    mut w: i64 = raw_;
    if[total < 64] {
        set w = iconv["zext", bt, raw_, ty_u64[]];
    };
    if[off > 0] {
        set w = i2["shr", ty_u64[], w, imm[ty_u64[], off]];
    };
    if[width < 64] {
        set w = i2["and", ty_u64[], w, imm[ty_u64[], (1 << width) -% 1]];
    };
    return iconv["trunc", ty_u64[], w, ft];
}

// assign v to a bitfield field at base, leaving the other bits alone
export func bf_set_addr[at: i64, t: i64, f: ptr[symbol], v: i64] {
    mut total: i64 = as_ty[t].a;
    if[total < 1] {
        set total = 8;
    };
    expr bt    = ty_int[total, 0];
    expr width = bitfield_field_bits[ty_h[f.ty]];
    expr off   = f.id;
    expr ft    = ty_h[f.ty];
    expr raw_  = iload[bt, at];
    mut w: i64 = raw_;
    if[total < 64] {
        set w = iconv["zext", bt, raw_, ty_u64[]];
    };
    mut m: i64 = imm[ty_u64[], 0 -% 1];
    if[width < 64] {
        set m = imm[ty_u64[], (1 << width) -% 1];
    };
    mut sm: i64 = m;
    if[off > 0] {
        set sm = i2["shl", ty_u64[], m, imm[ty_u64[], off]];
    };
    // clear the field, then place the low `width` bits of v
    set w       = i2["and", ty_u64[], w, i2["xor", ty_u64[], imm[ty_u64[], 0 -% 1], sm]];
    expr ut     = ty_int[width, 0];
    expr v0     = iconv["trunc", ft, v, ut];
    mut v1: i64 = iconv["zext", ut, v0, ty_u64[]];
    if[off > 0] {
        set v1 = i2["shl", ty_u64[], v1, imm[ty_u64[], off]];
    };
    set w = i2["or", ty_u64[], w, v1];
    istore[bt, iconv["trunc", ty_u64[], w, bt], at];
}

// the value of inst.field for a bitfield store
export func gen_bitfield_field[n: i64] return[i64] {
    expr f = node_binding[n];
    expr t = f.owner;
    return bf_get_addr[gen_field_base[n], node_ty[t], f];
}
