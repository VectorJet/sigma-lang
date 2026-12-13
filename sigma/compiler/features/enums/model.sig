// features/enums/model — enum declaration classification, variant type construction,
// ABI profile selection, and backing/layout validation.

use[F_C_ENUM, TY_UNION from defs];
use[N_ERRSET, N_FIELD, N_PARAM, N_STORE, N_VARIANT from syntax];
use[cstr_at, fe_alloc from rt];
use[node_c, node_d, node_e, node_flags, node_kind, node_next, node_set_variant, node_ty, node_variant from node];
use[as_ty, as_variant from records];
use[zork_reason from sigma::zork::context];
use[ty_bits, ty_i64, ty_int, ty_is_int, ty_signed, ty_size from sigma::compiler::infrastructure::types::database];
use[ty_tuple, ty_union_new, union_add_variant, union_find_named from sigma::compiler::infrastructure::types::unions];
use[msg_name, node_name_is, sem_err from sigma::compiler::infrastructure::sema::report];
use[eval_const, gget_G_cv from sigma::compiler::core::hooks];
use[list_append_ty, resolve_type from sigma::compiler::core::hooks];
use[check_value from sigma::compiler::core::hooks];
use[variant_name, variant_name_len, variant_payload from sigma::compiler::features::declarations::ast];
use[param_type from sigma::compiler::features::functions::ast];

// Return the declaration behind a nominal enum TY_UNION, or zero for an
// anonymous union, Result, or another sum type. The type graph stores the
// originating declaration in TC; Result uses the sentinel 1.
export func enum_decl_for_type[t: i64] return[i64] {
    if[as_ty[t].kind != TY_UNION] {
        return 0;
    };
    expr decl = as_ty[t].c;
    if[decl == 0 || decl == 1] {
        return 0;
    };
    expr k = node_kind[decl];
    if[k == N_STORE || k == N_ERRSET] {
        return decl;
    };
    return 0;
}

// ABI profile values: 1 is a payloadless native-integer enum; 2 is a
// payload-bearing tagged enum.
export func enum_abi_profile[n: i64] return[i64] {
    mut m: i64 = node_c[n];
    limit[m != 0] {
        if[node_kind[m] == N_VARIANT && variant_payload[m] != 0] {
            return 2;
        };
        set m = node_next[m];
    };
    return 1;
}

// Enum types retain their declaration and variant identities in TY_UNION
// records, while the scalar profile is lowered as its backing integer.
// Semantic identity therefore remains independent of storage ABI.
export func enum_type_new[decl: i64, name: i64] return[i64] {
    return ty_union_new[decl, cstr_at[name]];
}

/*
 * The concrete integer representation of a payloadless enum, or zero for a
 * payload-bearing enum / non-enum union. Explicit backing types are returned
 * verbatim (including signedness); inferred tags use the smallest signed or
 * unsigned integer of the finalized ABI width.
 */
export func enum_backing_type[t: i64] return[i64] {
    expr decl = enum_decl_for_type[t];
    if[decl == 0] {
        return 0;
    };
    if[node_kind[decl] == N_STORE && node_e[decl] != 0] {
        return resolve_type[node_e[decl]];
    };
    mut width: i64 = as_ty[t].tag;
    if[width < 1] {
        set width = 1;
    };
    mut signed: i64 = 0;
    mut v: i64      = as_ty[t].a;
    limit[v != 0] {
        if[as_variant[v].discriminant < 0] {
            set signed = 1;
            break;
        };
        set v = as_variant[v].next;
    };
    return ty_int[width *% 8, signed];
}

export func enum_scalar_type[t: i64] return[i64] {
    expr decl = enum_decl_for_type[t];
    if[decl == 0 || enum_abi_profile[decl] != 1] {
        return 0;
    };
    return enum_backing_type[t];
}

// Pass 3: build variant identities and dense ordinals before ordinary type
// checking needs to resolve Name.Variant. Discriminant values are applied later.
export func enum_prepare[n: i64] {
    // A declared backing width affects sizeof/alignment during pass 4, so
    // establish it before resolving constants that may inspect the type.
    if[node_kind[n] == N_STORE && node_e[n] != 0] {
        expr wt   = resolve_type[node_e[n]];
        expr bits = ty_bits[wt];
        if[ty_is_int[wt] == 0 || (bits != 8 && bits != 16 && bits != 32 && bits != 64)] {
            zork_reason["enum-backing"];
            sem_err[
                "S006",
                node_e[n],
                "An enum backing type is i8/u8, i16/u16, i32/u32, or i64/u64",
            ];
        } else {
            set as_ty[node_ty[n]].tag = ty_size[wt];
        };
    };
    enum_variants[n];
}

// Does an integer value fit the declared backing integer's value range?
func enum_value_fits[v: i64, bits: i64, sign: i64, value_sign: i64] return[i64] {
    /*
     * The internal i64 carries the raw bits. A negative value with a
     * different source signedness is outside the destination's range:
     * signed negatives do not fit unsigned types, and high-bit u64
     * values do not fit signed types.
     */
    if[v < 0 && value_sign != sign] {
        return 0;
    };
    if[bits >= 64] {
        return 1;
    };
    if[sign == 1] {
        expr lim = 1 << (bits -% 1);
        return (v >= 0 -% lim && v < lim) as i64;
    };
    return (v >= 0 && v < (1 << bits)) as i64;
}

// Pass 4, after module constants have resolved: assign explicit and implicit
// discriminants, reject duplicates/non-constant values, and choose the tag width.
export func enum_finalize[n: i64] {
    expr t              = node_ty[n];
    mut lo: i64         = 0;
    mut hi: i64         = 0;
    mut have_value: i64 = 0;
    mut next_value: i64 = 0;
    mut exhausted: i64  = 0;
    mut m: i64          = node_c[n];
    limit[m != 0] {
        guard[node_kind[m] == N_VARIANT] else {
            set m = node_next[m];
            continue;
        };
        expr v = node_variant[m];
        if[v == 0] {
            zork_reason["enum-metadata"];
            sem_err["S006", m, "Unable to construct enum variant metadata"];
            set m = node_next[m];
            continue;
        };
        mut backing: i64 = 0;
        if[node_kind[n] == N_STORE && node_e[n] != 0] {
            expr candidate      = resolve_type[node_e[n]];
            expr candidate_bits = ty_bits[candidate];
            if[ty_is_int[candidate] == 1 && (candidate_bits == 8 || candidate_bits == 16 || candidate_bits == 32 || candidate_bits == 64)] {
                set backing = candidate;
            };
        };
        mut value: i64 = next_value;
        if[node_d[m] != 0] {
            mut want: i64 = ty_i64[];
            // Keep the historical i64 folding path for signed and
            // narrower backing types. A full u64 literal needs the
            // unsigned context to remain representable during folding.
            if[backing != 0 && ty_bits[backing] == 64 && ty_signed[backing] == 0] {
                set want = backing;
            };
            expr dt = check_value[node_d[m], want];
            if[ty_is_int[dt] == 0] {
                zork_reason["enum-disc-value"];
                sem_err["S006", node_d[m], "An enum discriminant must be an integer constant"];
                set value     = next_value;
                set exhausted = 0;
            } elif[eval_const[node_d[m]] == 0] {
                zork_reason["enum-disc-value"];
                sem_err["S006", node_d[m], "An enum discriminant must be known at compile time"];
                set value     = next_value;
                set exhausted = 0;
            } else {
                set value     = gget_G_cv[];
                set exhausted = 0;
                if[backing != 0 && enum_value_fits[value, ty_bits[backing], ty_signed[backing], ty_signed[dt]] == 0] {
                    zork_reason["enum-disc-range"];
                    sem_err["S006", n, "Enum discriminant does not fit its declared backing type"];
                };
            };
        } elif[exhausted == 1] {
            zork_reason["enum-disc-range"];
            sem_err[
                "S006",
                m,
                "Implicit enum discriminant overflows its 64-bit backing; provide an explicit value",
            ];
            set value     = 0;
            set exhausted = 0;
        };
        // Check duplicate values against preceding variants. Ordinals remain
        // dense and independent, so match coverage never indexes by a tag.
        mut prior: i64     = as_ty[t].a;
        mut duplicate: i64 = 0;
        limit[prior != 0 && prior != v] {
            if[as_variant[prior].discriminant == value] {
                set duplicate = 1;
                break;
            };
            set prior = as_variant[prior].next;
        };
        if[duplicate == 1 && (node_flags[n] & F_C_ENUM) == 0] {
            sem_err["S042", m, "Duplicate enum discriminant"];
        };
        set as_variant[v].discriminant = value;
        if[have_value == 0] {
            set lo         = value;
            set hi         = value;
            set have_value = 1;
        } else {
            if[value < lo] { set lo = value; };
            if[value > hi] { set hi = value; };
        };
        if[backing != 0 && ty_bits[backing] == 64 && ty_signed[backing] == 0] {
            if[value == 0 -% 1] {
                set exhausted = 1;
            } else {
                set exhausted  = 0;
                set next_value = value +% 1;
            };
        } elif[value == 9223372036854775807] {
            set exhausted = 1;
        } else {
            set exhausted  = 0;
            set next_value = value +% 1;
        };
        set m = node_next[m];
    };
    if[have_value == 0] {
        set lo = 0;
        set hi = 0;
    };
    if[node_kind[n] == N_STORE && node_e[n] != 0] {
        expr wt   = resolve_type[node_e[n]];
        expr bits = ty_bits[wt];
        if[ty_is_int[wt] == 1 && (bits == 8 || bits == 16 || bits == 32 || bits == 64)] {
            set as_ty[t].tag = ty_size[wt];
            mut v2: i64      = as_ty[t].a;
            limit[v2 != 0] {
                expr value2 = as_variant[v2].discriminant;
                // Explicit discriminants were checked against their
                // source signedness above. This pass also catches
                // implicit values that overflow the declared width.
                if[enum_value_fits[value2, bits, ty_signed[wt], ty_signed[wt]] == 0] {
                    zork_reason["enum-disc-range"];
                    sem_err["S006", n, "Enum discriminant does not fit its declared backing type"];
                };
                set v2 = as_variant[v2].next;
            };
        };
    } else {
        // Select the smallest signed or unsigned ABI integer that can
        // preserve every discriminant without changing its value.
        mut width: i64 = 8;
        if[lo < 0] {
            if[lo >= 0 -% 128 && hi <= 127] {
                set width = 1;
            } elif[lo >= 0 -% 32768 && hi <= 32767] {
                set width = 2;
            } elif[lo >= 0 -% 2147483648 && hi <= 2147483647] {
                set width = 4;
            };
        } elif[hi <= 255] {
            set width = 1;
        } elif[hi <= 65535] {
            set width = 2;
        } elif[hi <= 4294967295] {
            set width = 4;
        };
        set as_ty[t].tag = width;
    };
}

// a store whose body is variants (or whose constraint is enum) is an enum
export func is_enum_store[n: i64] return[i64] {
    expr c = node_d[n];
    if[c != 0 && node_name_is[c, "enum"] == 1] {
        return 1;
    };
    if[c != 0] {
        return 0;
    };
    mut has_var: i64 = 0;
    mut m: i64       = node_c[n];
    limit[m != 0] {
        if[node_kind[m] == N_FIELD] {
            return 0;
        };
        if[node_kind[m] == N_VARIANT] {
            set has_var = 1;
        };
        set m = node_next[m];
    };
    return has_var;
}

// the variants of an enum store / errset (payload: none, one type, or a
// tuple of several)
func enum_variant_payload[pl: i64] return[i64] {
    @unsafe {
        if[pl == 0] {
            return 0;
        };
        if[node_next[pl] == 0 && node_kind[pl] != N_PARAM] {
            return resolve_type[pl];
        };
        expr head  = fe_alloc[8];
        mut x: i64 = pl;
        limit[x != 0] {
            mut xt: i64 = 0;
            if[node_kind[x] == N_PARAM] {
                set xt = resolve_type[param_type[x]];
            } else {
                set xt = resolve_type[x];
            };
            list_append_ty[head, xt];
            set x = node_next[x];
        };
        return ty_tuple[deref[bitcast[head, rawptr], i64]];
    };
}

export func enum_variants[n: i64] {
    expr t = node_ty[n];
    if[as_ty[t].b != 0] {
        return;
    };
    mut m: i64 = node_c[n];
    limit[m != 0] {
        guard[node_kind[m] == N_VARIANT] else {
            set m = node_next[m];
            continue;
        };
        if[union_find_named[t, variant_name[m], variant_name_len[m]] != 0] {
            sem_err[
                "S042",
                m,
                msg_name["Duplicate variant '", variant_name[m], variant_name_len[m], "'"],
            ];
        };
        expr pay = enum_variant_payload[variant_payload[m]];
        expr v   = union_add_variant[t, cstr_at[variant_name[m]], variant_name_len[m], pay];
        node_set_variant[m, v];
        set m = node_next[m];
    };
}
