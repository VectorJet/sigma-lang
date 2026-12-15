/*
 * features/unions/lower — tagged unions in sigIL (book ch. 12).
 *
 * The union record (tag + payload), setting and reading the tag, storing and
 * fetching a variant's payload, and converting between unions.
 */

use[TY_INT, TY_NULL, TY_TUPLE from defs];
use[N_NAMEDARG from syntax];
use[buf_cstr, buf_int, cstr_addr, cstr_at from rt];
use[node_kind, node_next, node_ty from node];
use[as_sym, as_ty, as_variant, ty_h from records];
use[ty_bool, ty_i64, ty_is_agg, ty_sig, ty_size from sigma::compiler::infrastructure::types::database];
use[
    tuple_offset,
    union_find_named,
    union_find_type,
    union_int_niche,
    union_niche,
    union_payload_align,
    union_payload_off,
    union_payload_size,
    union_tag_type,
    from sigma::compiler::infrastructure::types::unions
];
use[enum_decl_for_type, enum_scalar_type from sigma::compiler::features::enums::model];
use[gget_G_types from sigma::compiler::core::hooks];
use[
    e,
    ety,
    ev,
    i2,
    iconv,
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
use[gen_enum_type from sigma::compiler::features::enums::lower];
use[coerce, gen_expr, gen_value_as from sigma::compiler::core::hooks];
use[declare_local, gen_copy from sigma::compiler::core::hooks];
use[sym_slot from sigma::compiler::core::hooks];
use[namedarg_value from sigma::compiler::features::expressions::ast];

export func gen_union_type[t: i64] {
    if[enum_decl_for_type[t] != 0] {
        gen_enum_type[t];
        return;
    };
    gen_union_type_record[t];
}

// Generic tagged-union and niche layout emission. Enum lowering deliberately
// calls this compatibility emitter until its native-integer path is enabled.
export func gen_union_type_record[t: i64] {
    expr niche = union_niche[t];
    if[niche != 0] {
        // T | null as T itself (book 12.3): one word, or str's two
        buf_cstr[gget_G_types[], "type "];
        buf_cstr[gget_G_types[], ty_sig[t]];
        expr nsz = ty_size[as_variant[niche].payload];
        if[nsz > 8] {
            buf_cstr[gget_G_types[], " = { u64, u64 };\n"];
        } elif[nsz == 1] {
            buf_cstr[gget_G_types[], " = { u8 };\n"];
        } elif[nsz == 2] {
            buf_cstr[gget_G_types[], " = { u16 };\n"];
        } elif[nsz == 4] {
            buf_cstr[gget_G_types[], " = { u32 };\n"];
        } else {
            buf_cstr[gget_G_types[], " = { u64 };\n"];
        };
        return;
    };
    expr a  = union_payload_align[t];
    expr sz = union_payload_size[t];
    buf_cstr[gget_G_types[], "type "];
    buf_cstr[gget_G_types[], ty_sig[t]];
    buf_cstr[gget_G_types[], " = { "];
    buf_cstr[gget_G_types[], union_tag_sig[t]];
    if[sz > 0] {
        // the payload: an area of the right size and alignment
        mut unit: i64 = cstr_addr["u8"];
        if[a == 2] { set unit = cstr_addr["u16"]; };
        if[a == 4] { set unit = cstr_addr["u32"]; };
        if[a == 8] { set unit = cstr_addr["u64"]; };
        if[a >= 16] { set unit = cstr_addr["u128"]; };
        mut ua: i64 = a;
        if[ua > 16] {
            set ua = 16;
        };
        buf_cstr[gget_G_types[], ", ["];
        buf_cstr[gget_G_types[], cstr_at[unit]];
        buf_cstr[gget_G_types[], " x "];
        buf_int[gget_G_types[], (sz +% ua -% 1) / ua];
        buf_cstr[gget_G_types[], "]"];
    };
    buf_cstr[gget_G_types[], " };\n"];
}

// the sigIL spelling of a union's tag: its declared width (an imported
// C enum keeps its backing width, book 26.4.3)
export func union_tag_sig[ut: i64] return[cstr] {
    return ty_sig[union_tag_type[ut]];
}

// Give an address the exact pointee type used by the following typed access.
// Union storage and byte offsets are represented by a broader pointer type;
// payload reads/writes must explicitly recover the selected variant type.
export func union_typed_addr[a: i64, t: i64] return[i64] {
    expr d = tmp[];
    ln[];
    ev[d];
    e[" = bitcast ptr(void) "];
    ev[a];
    e[" to ptr("];
    ety[t];
    e[")\n"];
    return d;
}

// the tag of the union at uaddr: the tag, or for a niche union
// (book 12.3) null's index when the address word is zero
export func union_tag[uaddr: i64, ut: i64] return[i64] {
    if[enum_scalar_type[ut] != 0] {
        return uaddr;
    };
    expr tt = union_tag_type[ut];
    expr nv = union_niche[ut];
    if[nv == 0] {
        return iload[tt, union_typed_addr[uaddr, tt]];
    };
    mut wt: i64 = ty_i64[];
    if[as_ty[as_variant[nv].payload].kind == TY_INT] {
        set wt = as_variant[nv].payload;
    };
    expr w      = iload[wt, union_typed_addr[uaddr, wt]];
    expr isnull = iconv["zext", ty_bool[], i2["ceq", wt, w, imm[wt, 0]], tt];
    if[as_variant[nv].discriminant == 0] {
        // the pointer is variant 0, null variant 1
        return isnull;
    };
    return i2["xor", tt, isnull, imm[tt, 1]];
}

export func union_set_tag[uaddr: i64, ut: i64, idx: i64] {
    expr scalar = enum_scalar_type[ut];
    if[scalar != 0] {
        expr tag_addr = tmp[];
        ln[];
        ev[tag_addr];
        e[" = bitcast ptr(void) "];
        ev[uaddr];
        e[" to ptr("];
        ety[scalar];
        e[")\n"];
        istore[scalar, imm[scalar, idx], tag_addr];
        return;
    };
    expr nv = union_niche[ut];
    if[nv == 0] {
        expr tt       = union_tag_type[ut];
        expr tag_addr = tmp[];
        ln[];
        ev[tag_addr];
        e[" = bitcast ptr(void) "];
        ev[uaddr];
        e[" to ptr("];
        ety[tt];
        e[")\n"];
        istore[tt, imm[tt, idx], tag_addr];
        return;
    };
    if[idx != as_variant[nv].discriminant] {
        // null: the zero word (the payload store sets anything else)
        mut wt: i64 = ty_i64[];
        if[as_ty[as_variant[nv].payload].kind == TY_INT] {
            set wt = as_variant[nv].payload;
        };
        expr zero_addr = tmp[];
        ln[];
        ev[zero_addr];
        e[" = bitcast ptr(void) "];
        ev[uaddr];
        e[" to ptr("];
        ety[wt];
        e[")\n"];
        istore[wt, imm[wt, 0], zero_addr];
    };
}

export func union_payload_ptr[uaddr: i64, ut: i64] return[i64] {
    expr inv = union_int_niche[ut];
    if[inv != 0] {
        // an offset integer: the decoded value, in a temporary
        expr it  = as_variant[inv].payload;
        expr dec = slot[it];
        istore[it, i2["sub", it, iload[it, union_typed_addr[uaddr, it]], imm[it, 1]], dec];
        return dec;
    };
    if[union_niche[ut] != 0] {
        return uaddr;
    };
    return ioffset[uaddr, imm[ty_i64[], union_payload_off[ut]]];
}

// store payload h (of type pt) into the union at uaddr
export func union_store_payload[uaddr: i64, ut: i64, h: i64, pt: i64] {
    if[union_int_niche[ut] != 0] {
        istore[pt, i2["add", pt, h, imm[pt, 1]], union_typed_addr[uaddr, pt]];
        return;
    };
    store_payload[union_payload_ptr[uaddr, ut], h, pt];
}

export func store_payload[pp: i64, h: i64, pt: i64] {
    expr typed_pp = union_typed_addr[pp, pt];
    if[ty_is_agg[pt] == 1] {
        gen_copy[typed_pp, h, pt];
    } else {
        istore[pt, h, typed_pp];
    };
}

// the payload at pp as a value (scalars loaded, aggregates by address)
export func payload_value[pp: i64, pt: i64] return[i64] {
    expr typed_pp = union_typed_addr[pp, pt];
    if[ty_is_agg[pt] == 1] {
        return typed_pp;
    };
    return iload[pt, typed_pp];
}

// a snapshot of the payload at pp in a fresh local of its type
export func bind_snapshot[bs: i64, pp: i64] {
    expr bt = ty_h[as_sym[bs].ty];
    declare_local[bs];
    expr typed_pp = union_typed_addr[pp, bt];
    if[ty_is_agg[bt] == 1] {
        gen_copy[sym_slot[as_sym[bs]], typed_pp, bt];
    } else {
        istore[bt, iload[bt, typed_pp], sym_slot[as_sym[bs]]];
    };
}

// Variant / Variant[args]: a union value with that tag
export func gen_variant[n: i64, v: i64, ut: i64, args: i64] return[i64] {
    if[enum_scalar_type[ut] != 0] {
        return imm[ut, as_variant[v].discriminant];
    };
    expr sl = slot[ut];
    union_set_tag[sl, ut, as_variant[v].discriminant];
    expr pay = as_variant[v].payload;
    if[pay == 0 || args == 0] {
        return sl;
    };
    expr pp = union_payload_ptr[sl, ut];
    if[as_ty[pay].kind == TY_TUPLE] {
        mut i: i64 = 0;
        mut m: i64 = as_ty[pay].a;
        mut a: i64 = args;
        limit[m != 0 && a != 0] {
            mut av: i64 = a;
            if[node_kind[a] == N_NAMEDARG] {
                set av = namedarg_value[a];
            };
            expr mt       = as_ty[m].a;
            expr mp       = ioffset[pp, imm[ty_i64[], tuple_offset[pay, i]]];
            expr typed_mp = union_typed_addr[mp, mt];
            if[ty_is_agg[mt] == 1] {
                gen_copy[typed_mp, gen_expr[av], mt];
            } else {
                istore[mt, gen_value_as[av, mt], typed_mp];
            };
            set i += 1;
            set m = as_ty[m].b;
            set a = node_next[a];
        };
        return sl;
    };
    if[ty_is_agg[pay] == 1] {
        gen_copy[union_typed_addr[pp, pay], coerce[gen_expr[args], node_ty[args], pay], pay];
    } else {
        union_store_payload[sl, ut, gen_value_as[args, pay], pay];
    };
    return sl;
}

// a union value into a wider union (or a Result with a wider error set):
// the matching target variant for each source tag, payload converted
export func union_convert[h: i64, st: i64, dt: i64] return[i64] {
    if[st == dt] {
        return h;
    };
    if[enum_scalar_type[st] != 0 && enum_scalar_type[dt] == 0] {
        /*
         * a native-integer enum into a union that holds it as one member: the
         * scalar is the value, and the union's tag says which member it is.
         * A union of the enum's variants (an errset widening) needs the
         * variant-by-variant conversion below instead.
         */
        expr dv = union_find_type[dt, st];
        if[dv != 0] {
            expr sl = slot[dt];
            union_set_tag[sl, dt, as_variant[dv].discriminant];
            union_store_payload[sl, dt, h, as_variant[dv].payload];
            return sl;
        };
    };
    if[enum_scalar_type[dt] != 0] {
        expr tag0 = union_tag[h, st];
        expr stt0 = union_tag_type[st];
        expr dtt0 = enum_scalar_type[dt];
        expr sl0  = slot[dt];
        expr lx0  = label[];
        istore[dtt0, imm[dtt0, 0], sl0];
        mut sv0: i64 = as_ty[st].a;
        limit[sv0 != 0] {
            mut dv0: i64 = 0;
            if[as_variant[sv0].name != 0] {
                set dv0 = union_find_named[
                    dt,
                    as_variant[sv0].name,
                    as_variant[sv0].len,
                ];
            } else {
                set dv0 = union_find_type[dt, as_variant[sv0].payload];
            };
            expr ly0 = label[];
            expr ln0 = label[];
            expr c0  = i2["ceq", stt0, tag0, imm[stt0, as_variant[sv0].discriminant]];
            jnz[c0, ly0, ln0];
            place_label[ly0];
            if[dv0 != 0] {
                istore[dtt0, imm[dtt0, as_variant[dv0].discriminant], sl0];
            };
            jmp[lx0];
            place_label[ln0];
            set sv0 = as_variant[sv0].next;
        };
        jmp[lx0];
        place_label[lx0];
        return iload[dtt0, sl0];
    };
    expr sl    = slot[dt];
    expr tag   = union_tag[h, st];
    expr stt   = union_tag_type[st];
    expr lx    = label[];
    mut v: i64 = as_ty[st].a;
    limit[v != 0] {
        mut dv: i64 = 0;
        if[as_variant[v].name != 0] {
            set dv = union_find_named[
                dt,
                as_variant[v].name,
                as_variant[v].len,
            ];
        } else {
            set dv = union_find_type[dt, as_variant[v].payload];
        };
        expr lyes = label[];
        expr lno  = label[];
        expr c    = i2["ceq", stt, tag, imm[stt, as_variant[v].discriminant]];
        jnz[c, lyes, lno];
        place_label[lyes];
        if[dv != 0] {
            union_set_tag[sl, dt, as_variant[dv].discriminant];
            expr sp = as_variant[v].payload;
            expr dp = as_variant[dv].payload;
            if[sp != 0 && dp != 0 && as_ty[sp].kind != TY_NULL] {
                expr spp = union_payload_ptr[h, st];
                union_store_payload[sl, dt, coerce[payload_value[spp, sp], sp, dp], dp];
            };
        };
        jmp[lx];
        place_label[lno];
        set v = as_variant[v].next;
    };
    jmp[lx];
    place_label[lx];
    return sl;
}
