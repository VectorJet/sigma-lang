// compiler/production/types.sig — type records and symbol tables (book ch. 1-3, 7).
//
// Types are interned: two types are equal exactly when their records are
// the same pointer. Integers are int<bits, signed> for any width (book
// 1.x, 2.2.5), lowered to sigIL's int<N, s> (book 29.1.1).
//
// Symbols: the global table is a hash map (functions, stores, consts,
// globals, types); locals live on a scope stack, a linked list searched
// from the innermost binding outward.

declare op[types_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text
};

const[int][GHASH] = 4096;
const[int][LHASH] = 1024;

expr[G_ty_void] = 0;
expr[G_ty_bool] = 0;
expr[G_ty_char] = 0;
expr[G_ty_f32] = 0;
expr[G_ty_f64] = 0;
// pointer width: 0 means 8 bytes, 4 means a 32-bit target (the seed
// dialect does not run non-zero global initializers here, so the default
// is the zero value). Set once by the driver from the target
// (gen_set_target), before any source is read; the pointer-shaped types
// (ptr, cstr, rawptr, function pointers, closures) take their size from
// ty_psz[]. str, slice and any keep a 64-bit length word for now, so
// they stay 16 bytes: { ptr, pad, i64 }.
expr[G_psz4] = 0;
expr[G_ty_str] = 0;
expr[G_ty_cstr] = 0;
expr[G_ty_null] = 0;
expr[G_ty_ulit] = 0;
expr[G_ty_flit] = 0;
expr[G_ty_error] = 0;
expr[G_ty_rawptr] = 0;
expr[G_ty_ns] = 0;
expr[G_ty_type] = 0;
expr[G_ints] = 0;         // TY_LIST of interned ints
expr[G_ptrs] = 0;         // TY_LIST of interned pointers
expr[G_arrays] = 0;       // TY_LIST of interned arrays
expr[G_slices] = 0;       // TY_LIST of interned slices
expr[G_funcs] = 0;        // TY_LIST of interned function types
expr[G_globals] = 0;      // GHASH buckets of symbols
expr[G_scope] = 0;        // innermost local symbol
expr[G_lhash] = 0;        // LHASH buckets of the locals in scope, innermost first
expr[G_curmod] = 0;       // module whose declarations are being resolved

declare func[ty_prim(kind[int], sz[int], al[int], sig[ptr], name[ptr])] return[ptr] {
    expr[t] = fe_alloc[TYPE_SIZE];
    op set[qword[t]] = kind;
    op set[qword[t + TSIZE]] = sz;
    op set[qword[t + TALIGN]] = al;
    op set[qword[t + TSIG]] = sig;
    op set[qword[t + TNAME]] = name;
    return t;
}

declare func[ty_psz()] return[int] {
    if[G_psz4 == 1] {
        return 4;
    };
    return 8;
}

declare func[ty_set_psz(n[int])] return[void] {
    if[n == 4] {
        op set[G_psz4] = 1;
    } else {
        op set[G_psz4] = 0;
    };
    op set[qword[G_ty_cstr + TSIZE]] = n;
    op set[qword[G_ty_cstr + TALIGN]] = n;
    op set[qword[G_ty_rawptr + TSIZE]] = n;
    op set[qword[G_ty_rawptr + TALIGN]] = n;
}

declare func[types_init()] return[void] {
    op set[G_ty_void] = ty_prim[TY_VOID, 0, 1, "void", "void"];
    op set[G_ty_bool] = ty_prim[TY_BOOL, 1, 1, "i1", "bool"];
    op set[G_ty_char] = ty_prim[TY_CHAR, 4, 4, "char", "char"];
    op set[G_ty_f32] = ty_prim[TY_F32, 4, 4, "f32", "f32"];
    op set[G_ty_f64] = ty_prim[TY_F64, 8, 8, "f64", "f64"];
    op set[G_ty_str] = ty_prim[TY_STR, 16, 8, "@str", "str"];
    op set[G_ty_cstr] = ty_prim[TY_CSTR, 8, 8, "ptr(u8)", "cstr"];
    op set[G_ty_null] = ty_prim[TY_NULL, 8, 8, "i64", "null"];
    op set[G_ty_ulit] = ty_prim[TY_ULIT, 8, 8, "i64", "integer literal"];
    op set[G_ty_flit] = ty_prim[TY_FLIT, 8, 8, "f64", "float literal"];
    op set[G_ty_error] = ty_prim[TY_ERROR, 8, 8, "i64", "<error>"];
    op set[G_ty_rawptr] = ty_prim[TY_RAWPTR, 8, 8, "ptr(void)", "rawptr"];
    op set[G_ty_ns] = ty_prim[TY_NS, 0, 1, "void", "namespace"];
    op set[G_ty_type] = ty_prim[TY_TYPE, 0, 1, "void", "type"];
    op set[G_ty_any] = ty_prim[TY_ANY, 16, 8, "@any", "any"];
    op set[G_globals] = fe_alloc[GHASH * 8];
    op set[G_lhash] = fe_alloc[LHASH * 8];
}

declare func[ty_void()] return[ptr] { return G_ty_void; }
declare func[ty_bool()] return[ptr] { return G_ty_bool; }
declare func[ty_char()] return[ptr] { return G_ty_char; }
declare func[ty_f32()] return[ptr] { return G_ty_f32; }
declare func[ty_f64()] return[ptr] { return G_ty_f64; }
declare func[ty_str()] return[ptr] { return G_ty_str; }
declare func[ty_cstr()] return[ptr] { return G_ty_cstr; }
declare func[ty_null()] return[ptr] { return G_ty_null; }
declare func[ty_ulit()] return[ptr] { return G_ty_ulit; }
declare func[ty_flit()] return[ptr] { return G_ty_flit; }
declare func[ty_error()] return[ptr] { return G_ty_error; }
declare func[ty_rawptr()] return[ptr] { return G_ty_rawptr; }
declare func[ty_ns()] return[ptr] { return G_ty_ns; }
declare func[ty_type()] return[ptr] { return G_ty_type; }
declare func[ty_any()] return[ptr] { return G_ty_any; }

expr[G_ty_any] = 0;

// the compile-time type id an any carries (book 5.3): FNV-1a of the
// type's name, the same in every module
declare func[ty_any_id(t[ptr])] return[int] {
    expr[nm] = ty_name[t];
    mut expr[h] = 0 - 3750763034362895579;
    mut expr[i] = 0;
    limit[][deref[nm + i] != 0][i += 1] {
        op set[h] = (h ^ deref[nm + i]) * 1099511628211;
    };
    return h;
}

declare func[ty_cons(item[ptr], rest[ptr])] return[ptr] {
    expr[c] = fe_alloc[TYPE_SIZE];
    op set[qword[c]] = TY_LIST;
    op set[qword[c + TA]] = item;
    op set[qword[c + TB]] = rest;
    return c;
}

// int<bits, signed>: 1..64 bits in a 1/2/4/8-byte container, wider as
// 64-bit limbs (the same layout sigil uses)
declare func[ty_int(bits[int], sgn[int])] return[ptr] {
    mut expr[l] = G_ints;
    limit[][l != 0][] {
        expr[t] = qword[l + TA];
        if[qword[t + TA] == bits && qword[t + TB] == sgn] {
            return t;
        };
        op set[l] = qword[l + TB];
    };
    expr[t] = fe_alloc[TYPE_SIZE];
    op set[qword[t]] = TY_INT;
    op set[qword[t + TA]] = bits;
    op set[qword[t + TB]] = sgn;
    // ceil(N/8) bytes, packed (book 2.2.5.5); wider: whole 64-bit limbs
    if[bits <= 64] {
        op set[qword[t + TSIZE]] = (bits + 7) / 8;
    } else {
        op set[qword[t + TSIZE]] = ((bits + 63) / 64) * 8;
    };
    if[bits <= 64] {
        // the largest power of two dividing the size (as sigil does)
        expr[sz] = qword[t + TSIZE];
        if[(sz & 1) == 1] {
            op set[qword[t + TALIGN]] = 1;
        } elif[(sz & 2) == 2] {
            op set[qword[t + TALIGN]] = 2;
        } elif[(sz & 4) == 4] {
            op set[qword[t + TALIGN]] = 4;
        } else {
            op set[qword[t + TALIGN]] = 8;
        };
    } elif[bits <= 128] {
        op set[qword[t + TALIGN]] = 16;
    } else {
        op set[qword[t + TALIGN]] = 8;
    };
    expr[b] = buf_new[16];
    if[sgn == 1] {
        eval buf_byte[b, 105];
    } else {
        eval buf_byte[b, 117];
    };
    eval buf_int[b, bits];
    op set[qword[t + TSIG]] = buf_cstr_copy[b];
    op set[qword[t + TNAME]] = qword[t + TSIG];
    op set[G_ints] = ty_cons[t, G_ints];
    return t;
}

declare func[ty_i64()] return[ptr] { return ty_int[64, 1]; }
declare func[ty_u64()] return[ptr] { return ty_int[64, 0]; }
declare func[ty_u8()] return[ptr] { return ty_int[8, 0]; }

declare func[ty_ptr(elem[ptr])] return[ptr] {
    mut expr[l] = G_ptrs;
    limit[][l != 0][] {
        expr[t] = qword[l + TA];
        if[qword[t + TA] == elem] {
            return t;
        };
        op set[l] = qword[l + TB];
    };
    expr[t] = fe_alloc[TYPE_SIZE];
    op set[qword[t]] = TY_PTR;
    op set[qword[t + TA]] = elem;
    op set[qword[t + TSIZE]] = ty_psz[];
    op set[qword[t + TALIGN]] = ty_psz[];
    expr[b] = buf_new[32];
    eval buf_cstr[b, "ptr("];
    if[qword[elem] == TY_VOID] {
        eval buf_cstr[b, "void"];
    } else {
        eval buf_cstr[b, qword[elem + TSIG]];
    };
    eval buf_cstr[b, ")"];
    op set[qword[t + TSIG]] = buf_cstr_copy[b];
    expr[nb] = buf_new[32];
    eval buf_cstr[nb, "ptr["];
    eval buf_cstr[nb, qword[elem + TNAME]];
    eval buf_cstr[nb, "]"];
    op set[qword[t + TNAME]] = buf_cstr_copy[nb];
    op set[G_ptrs] = ty_cons[t, G_ptrs];
    return t;
}

// slice[T]: shares str's { data, len } layout
declare func[ty_slice(elem[ptr])] return[ptr] {
    mut expr[l] = G_slices;
    limit[][l != 0][] {
        expr[t] = qword[l + TA];
        if[qword[t + TA] == elem] {
            return t;
        };
        op set[l] = qword[l + TB];
    };
    expr[t] = fe_alloc[TYPE_SIZE];
    op set[qword[t]] = TY_SLICE;
    op set[qword[t + TA]] = elem;
    op set[qword[t + TSIZE]] = 16;
    op set[qword[t + TALIGN]] = 8;
    op set[qword[t + TSIG]] = "@str";
    expr[nb] = buf_new[32];
    eval buf_cstr[nb, "slice["];
    eval buf_cstr[nb, qword[elem + TNAME]];
    eval buf_cstr[nb, "]"];
    op set[qword[t + TNAME]] = buf_cstr_copy[nb];
    op set[G_slices] = ty_cons[t, G_slices];
    return t;
}

declare func[ty_array(elem[ptr], count[int])] return[ptr] {
    mut expr[l] = G_arrays;
    limit[][l != 0][] {
        expr[t] = qword[l + TA];
        if[qword[t + TA] == elem && qword[t + TB] == count] {
            return t;
        };
        op set[l] = qword[l + TB];
    };
    expr[t] = fe_alloc[TYPE_SIZE];
    op set[qword[t]] = TY_ARRAY;
    op set[qword[t + TA]] = elem;
    op set[qword[t + TB]] = count;
    op set[qword[t + TSIZE]] = qword[elem + TSIZE] * count;
    op set[qword[t + TALIGN]] = qword[elem + TALIGN];
    expr[b] = buf_new[32];
    eval buf_cstr[b, "["];
    eval buf_cstr[b, qword[elem + TSIG]];
    eval buf_cstr[b, " x "];
    eval buf_int[b, count];
    eval buf_cstr[b, "]"];
    op set[qword[t + TSIG]] = buf_cstr_copy[b];
    expr[nb] = buf_new[32];
    eval buf_cstr[nb, "array["];
    eval buf_cstr[nb, qword[elem + TNAME]];
    eval buf_cstr[nb, ", "];
    eval buf_int[nb, count];
    eval buf_cstr[nb, "]"];
    op set[qword[t + TNAME]] = buf_cstr_copy[nb];
    op set[G_arrays] = ty_cons[t, G_arrays];
    return t;
}

// a store type: one per declaration; size/align filled by store layout
declare func[ty_store(decl[ptr], name[ptr], nlen[int])] return[ptr] {
    expr[t] = fe_alloc[TYPE_SIZE];
    op set[qword[t]] = TY_STORE;
    op set[qword[t + TC]] = decl;
    expr[b] = buf_new[32];
    eval buf_cstr[b, "@S."];
    eval buf_mem[b, name, nlen];
    op set[qword[t + TSIG]] = buf_cstr_copy[b];
    op set[qword[t + TNAME]] = fe_cstr_of[name, nlen];
    op set[qword[t + TALIGN]] = 1;
    return t;
}

// func[params] return[ret]; params is a TY_LIST
declare func[ty_func(params[ptr], ret[ptr])] return[ptr] {
    return ty_func_eff[params, ret, 0];
}

// the same with an effect level in TTAG: 0 none, 1 pure, 3 isolated
// (book 17.9.1: a function pointer carries the level its callee promises)
declare func[ty_func_eff(params[ptr], ret[ptr], eff[int])] return[ptr] {
    mut expr[l] = G_funcs;
    limit[][l != 0][] {
        expr[t] = qword[l + TA];
        if[qword[t + TC] == ret && qword[t + TTAG] == eff && ty_list_eq[qword[t + TA], params] == 1] {
            return t;
        };
        op set[l] = qword[l + TB];
    };
    expr[t] = fe_alloc[TYPE_SIZE];
    op set[qword[t]] = TY_FUNC;
    op set[qword[t + TA]] = params;
    op set[qword[t + TC]] = ret;
    op set[qword[t + TTAG]] = eff;
    op set[qword[t + TSIZE]] = ty_psz[];
    op set[qword[t + TALIGN]] = ty_psz[];
    op set[qword[t + TSIG]] = "ptr(func)";
    expr[b] = buf_new[64];
    if[eff == 1] {
        eval buf_cstr[b, "pure "];
    } elif[eff == 3] {
        eval buf_cstr[b, "isolated "];
    };
    eval buf_cstr[b, "func["];
    mut expr[p] = params;
    limit[][p != 0][] {
        eval buf_cstr[b, qword[qword[p + TA] + TNAME]];
        op set[p] = qword[p + TB];
        if[p != 0] {
            eval buf_cstr[b, ", "];
        };
    };
    eval buf_cstr[b, "] return["];
    eval buf_cstr[b, qword[ret + TNAME]];
    eval buf_cstr[b, "]"];
    op set[qword[t + TNAME]] = buf_cstr_copy[b];
    op set[G_funcs] = ty_cons[t, G_funcs];
    return t;
}

declare func[ty_list_eq(a[ptr], b[ptr])] return[int] {
    mut expr[x] = a;
    mut expr[y] = b;
    limit[][x != 0 && y != 0][] {
        if[qword[x + TA] != qword[y + TA]] {
            return 0;
        };
        op set[x] = qword[x + TB];
        op set[y] = qword[y + TB];
    };
    if[x == 0 && y == 0] {
        return 1;
    };
    return 0;
}

// ── queries ─────────────────────────────────────────────────────────────

declare func[ty_kind(t[ptr])] return[int] {
    return qword[t];
}

declare func[ty_name(t[ptr])] return[ptr] {
    if[t == 0] {
        return "<none>";
    };
    return qword[t + TNAME];
}

declare func[ty_sig(t[ptr])] return[ptr] {
    return qword[t + TSIG];
}

declare func[ty_is_int(t[ptr])] return[int] {
    if[qword[t] == TY_INT || qword[t] == TY_ULIT] {
        return 1;
    };
    return 0;
}

declare func[ty_is_float(t[ptr])] return[int] {
    expr[k] = qword[t];
    if[k == TY_F32 || k == TY_F64 || k == TY_FLIT] {
        return 1;
    };
    return 0;
}

declare func[ty_is_numeric(t[ptr])] return[int] {
    if[ty_is_int[t] == 1 || ty_is_float[t] == 1] {
        return 1;
    };
    return 0;
}

// a value held by address (stores, arrays, str): its temp is a pointer
declare func[ty_is_agg(t[ptr])] return[int] {
    expr[k] = qword[t];
    if[k == TY_STORE || k == TY_ARRAY || k == TY_STR || k == TY_UNION || k == TY_TUPLE || k == TY_CLOSURE || k == TY_SLICE || k == TY_ANY] {
        return 1;
    };
    return 0;
}

declare func[ty_bits(t[ptr])] return[int] {
    if[qword[t] == TY_INT] {
        return qword[t + TA];
    };
    return 64;
}

declare func[ty_signed(t[ptr])] return[int] {
    if[qword[t] == TY_INT] {
        return qword[t + TB];
    };
    return 1;
}

// the concrete type of a literal when nothing gives it one (book 4.4)
declare func[ty_default(t[ptr])] return[ptr] {
    if[qword[t] == TY_ULIT] {
        return ty_i64[];
    };
    if[qword[t] == TY_FLIT] {
        return G_ty_f64;
    };
    return t;
}

// ── assignability (book ch. 3, 7.1) ─────────────────────────────────────

// assignable(src, dst): an implicit conversion exists. Integers widen
// without changing signedness; literals take any numeric type (the range
// is checked where the value is known); f32 widens to f64; cstr becomes
// str; null fits pointers.
declare func[assignable_plain(src[ptr], dst[ptr])] return[int] {
    if[src == dst] {
        return 1;
    };
    expr[sk] = qword[src];
    expr[dk] = qword[dst];
    if[sk == TY_ERROR || dk == TY_ERROR] {
        return 1;
    };
    if[dk == TY_ANY && sk != TY_VOID && sk != TY_NS && sk != TY_TYPE && sk != TY_META && sk != TY_SYM] {
        // T <= any (book 3.3.10)
        return 1;
    };
    if[sk == TY_ULIT && (dk == TY_INT || dk == TY_F32 || dk == TY_F64)] {
        return 1;
    };
    if[sk == TY_FLIT && (dk == TY_F32 || dk == TY_F64)] {
        return 1;
    };
    if[sk == TY_INT && dk == TY_INT] {
        if[qword[src + TB] == qword[dst + TB] && qword[src + TA] <= qword[dst + TA]] {
            return 1;
        };
        return 0;
    };
    if[sk == TY_F32 && dk == TY_F64] {
        return 1;
    };
    if[sk == TY_CSTR && dk == TY_STR] {
        return 1;
    };
    if[sk == TY_NULL && (dk == TY_PTR || dk == TY_RAWPTR || dk == TY_CSTR)] {
        return 1;
    };
    if[sk == TY_PTR && dk == TY_RAWPTR] {
        return 1;
    };
    if[dk == TY_META] {
        // a concrete type is a subtype of its meta-type (book 1.2, 3.3.3)
        return meta_member[src, dst];
    };
    // views (book 2.2.4, 3.x): array[T, N] and str (as bytes) view as a
    // slice; a slice gives up its length to become a pointer
    if[dk == TY_SLICE] {
        if[sk == TY_ARRAY && qword[src + TA] == qword[dst + TA]] {
            return 1;
        };
        if[sk == TY_STR && qword[dst + TA] == ty_u8[]] {
            return 1;
        };
        return 0;
    };
    if[sk == TY_SLICE && ((dk == TY_PTR && qword[dst + TA] == qword[src + TA]) || dk == TY_RAWPTR)] {
        return 1;
    };
    if[sk == TY_FUNC && dk == TY_FUNC && qword[src + TC] == qword[dst + TC] && ty_list_eq[qword[src + TA], qword[dst + TA]] == 1] {
        // same signature; a stricter effect level fits a looser pointer type
        expr[se] = qword[src + TTAG];
        expr[de] = qword[dst + TTAG];
        if[de == 0 || se == de || (se == 1 && de == 3)] {
            return 1;
        };
    };
    return 0;
}

// assignable with sum types (book 12.6): a variant's value into its
// union, null into a union with a null variant, a union into a superset
declare func[assignable(src[ptr], dst[ptr])] return[int] {
    if[assignable_plain[src, dst] == 1] {
        return 1;
    };
    if[qword[src] != TY_ERROR && qword[src] != TY_NULL && is_infer_set[dst] == 1] {
        // T!_: this error joins the function's inferred set (book 23.4.3)
        eval infer_set_add[dst, src];
        return 1;
    };
    if[qword[dst] != TY_UNION] {
        return 0;
    };
    if[qword[src] == TY_UNION] {
        if[qword[src + TC] == 1 && qword[dst + TC] == 1] {
            // Result: the same Ok type, a smaller error set
            expr[so] = qword[qword[src + TA] + VPAY];
            expr[doo] = qword[qword[dst + TA] + VPAY];
            expr[se] = qword[qword[qword[src + TA] + VNEXT] + VPAY];
            expr[de] = qword[qword[qword[dst + TA] + VNEXT] + VPAY];
            if[so == doo && assignable[se, de] == 1] {
                return 1;
            };
            return 0;
        };
        if[qword[dst + TC] == 0 || qword[dst + TC] == qword[src + TC] || is_tag_union[src] == 1] {
            return union_subset[src, dst];
        };
        return 0;
    };
    if[qword[dst + TC] == 0 && union_find_type[dst, src] != 0] {
        return 1;
    };
    return 0;
}

// an enum whose variants carry no payload (an errset)
declare func[is_tag_union(t[ptr])] return[int] {
    mut expr[v] = qword[t + TA];
    limit[][v != 0][] {
        if[qword[v + VPAY] != 0] {
            return 0;
        };
        op set[v] = qword[v + VNEXT];
    };
    return 1;
}

// the common type of a binary arithmetic operation, or 0 (S004): the
// widest of two same-signed ints; a literal takes the other side's type;
// an int meeting a float becomes that float
declare func[ty_unify_num(a[ptr], b[ptr])] return[ptr] {
    expr[ak] = qword[a];
    expr[bk] = qword[b];
    if[ak == TY_ERROR || bk == TY_ERROR] {
        return G_ty_error;
    };
    if[ak == TY_ULIT && bk == TY_ULIT] {
        return a;
    };
    if[ak == TY_ULIT && ty_is_numeric[b] == 1] {
        return b;
    };
    if[bk == TY_ULIT && ty_is_numeric[a] == 1] {
        return a;
    };
    if[ak == TY_FLIT && bk == TY_FLIT] {
        return a;
    };
    if[ak == TY_FLIT && ty_is_float[b] == 1] {
        return b;
    };
    if[bk == TY_FLIT && ty_is_float[a] == 1] {
        return a;
    };
    if[ak == TY_INT && bk == TY_INT] {
        if[qword[a + TB] != qword[b + TB]] {
            return 0;
        };
        if[qword[a + TA] >= qword[b + TA]] {
            return a;
        };
        return b;
    };
    if[ty_is_float[a] == 1 && ty_is_float[b] == 1] {
        if[ak == TY_F64 || bk == TY_F64] {
            return G_ty_f64;
        };
        return G_ty_f32;
    };
    if[ty_is_float[a] == 1 && ty_is_int[b] == 1] {
        return ty_default[a];
    };
    if[ty_is_int[a] == 1 && ty_is_float[b] == 1] {
        return ty_default[b];
    };
    return 0;
}

// ── symbols ─────────────────────────────────────────────────────────────

declare func[sym_new(kind[int], name[ptr], nlen[int], ty[ptr], decl[ptr])] return[ptr] {
    expr[s] = fe_alloc[SYM_SIZE];
    op set[qword[s]] = kind;
    op set[qword[s + SNAME]] = name;
    op set[qword[s + SLEN]] = nlen;
    op set[qword[s + STYPE]] = ty;
    op set[qword[s + SDECL]] = decl;
    return s;
}

// module id -> source (or interface) path, for package-level visibility
expr[G_tmodpath] = 0;

declare func[types_set_modpath(m[int], path[ptr])] return[void] {
    if[G_tmodpath == 0] {
        op set[G_tmodpath] = fe_alloc[1024 * 8];
    };
    if[m >= 0 && m < 1024] {
        op set[qword[G_tmodpath + m * 8]] = path;
    };
}

// the package a module path belongs to: "std" for .../lib/std/x/y.sig and
// for the cached interface .../mod/arch/std.x.y.<hash>.sigi; else none.
// Writes (start, length) into out.
declare func[pkg_span(path[ptr], out[ptr])] return[void] {
    op set[qword[out]] = 0;
    op set[qword[out + 8]] = 0;
    if[path == 0] {
        return;
    };
    mut expr[n] = 0;
    limit[][deref[path + n] != 0][n += 1] {
    };
    mut expr[i] = 0;
    mut expr[cache] = 0 - 1;
    mut expr[lib] = 0 - 1;
    limit[][i + 5 < n][i += 1] {
        if[deref[path + i] == 47 && deref[path + i + 1] == 108 && deref[path + i + 2] == 105 && deref[path + i + 3] == 98 && deref[path + i + 4] == 47] {
            op set[lib] = i + 5;
        };
        if[deref[path + i] == 47 && deref[path + i + 1] == 109 && deref[path + i + 2] == 111 && deref[path + i + 3] == 100 && deref[path + i + 4] == 47] {
            op set[cache] = i + 5;
        };
    };
    mut expr[st] = 0 - 1;
    mut expr[stop] = 47;
    if[cache >= 0] {
        // .../mod/<arch>/<pkg>.<rest>: skip the arch directory, stop at '.'
        mut expr[j] = cache;
        limit[][j < n && deref[path + j] != 47][j += 1] {
        };
        op set[st] = j + 1;
        op set[stop] = 46;
    } elif[lib >= 0] {
        op set[st] = lib;
    };
    if[st < 0] {
        return;
    };
    mut expr[e] = st;
    limit[][e < n && deref[path + e] != stop][e += 1] {
    };
    if[stop == 47 && e >= n] {
        // lib/<file>.sig: a file directly under lib has no package
        return;
    };
    op set[qword[out]] = st;
    op set[qword[out + 8]] = e - st;
}

declare func[same_package(a[int], b[int])] return[int] {
    if[G_tmodpath == 0 || a < 0 || b < 0 || a >= 1024 || b >= 1024] {
        return 0;
    };
    expr[pa] = qword[G_tmodpath + a * 8];
    expr[pb] = qword[G_tmodpath + b * 8];
    expr[sa] = fe_alloc[16];
    expr[sb] = fe_alloc[16];
    eval pkg_span[pa, sa];
    eval pkg_span[pb, sb];
    if[qword[sa + 8] == 0 || qword[sa + 8] != qword[sb + 8]] {
        return 0;
    };
    mut expr[k] = 0;
    limit[][k < qword[sa + 8]][k += 1] {
        if[deref[pa + qword[sa] + k] != deref[pb + qword[sb] + k]] {
            return 0;
        };
    };
    return 1;
}

// is a member with these flags, declared in module smod, hidden from the
// current module? private: other modules; internal: other packages
declare func[member_hidden(flags[int], smod[int])] return[int] {
    if[smod == G_curmod] {
        return 0;
    };
    if[(flags & F_PRIVATE) != 0] {
        return 1;
    };
    if[(flags & F_INTERNAL) != 0 && opt_on[OPT_INTERNALS] == 0 && same_package[smod, G_curmod] == 0] {
        return 1;
    };
    return 0;
}

declare func[set_cur_module(m[int])] return[void] {
    op set[G_curmod] = m;
}

declare func[cur_module()] return[int] {
    return G_curmod;
}

// global_find_mod(module, name, len) -> that module's symbol or 0
declare func[global_find_mod(m[int], name[ptr], nlen[int])] return[ptr] {
    mut expr[s] = qword[G_globals + (mem_hash[name, nlen] & (GHASH - 1)) * 8];
    limit[][s != 0][] {
        if[qword[s + SMOD] == m && mem_eq[qword[s + SNAME], qword[s + SLEN], name, nlen] == 1] {
            if[qword[s] == SK_ALIAS] {
                return qword[s + SAUX];
            };
            return s;
        };
        op set[s] = qword[s + SNEXT];
    };
    return 0;
}

// module_export(module, name, len) -> the entry of the module's export
// table (book 20.5), or 0: one of its declarations (privacy is the
// caller's C040), or what an `export use` binds. An `export use` entry
// already points at the final declaration or namespace, so no chain is
// followed; a plain `use` binding is not exported at all (book 20.8).
declare func[module_export(m[int], name[ptr], nlen[int])] return[ptr] {
    mut expr[s] = qword[G_globals + (mem_hash[name, nlen] & (GHASH - 1)) * 8];
    limit[][s != 0][] {
        if[qword[s + SMOD] == m && mem_eq[qword[s + SNAME], qword[s + SLEN], name, nlen] == 1] {
            if[qword[s] == SK_ALIAS || qword[s] == SK_NS] {
                if[(qword[s + SFLAGS] & SF_EXPORTED) == 0] {
                    return 0;
                };
                if[qword[s] == SK_ALIAS] {
                    return qword[s + SAUX];
                };
            };
            return s;
        };
        op set[s] = qword[s + SNEXT];
    };
    return 0;
}

// the namespace through which the current module reaches an imported
// module that exports `name`, or 0: the hint of C020 for a bare name
// that needs its module (book 11.3, 19.3)
declare func[ns_exporting(name[ptr], nlen[int])] return[ptr] {
    mut expr[i] = 0;
    limit[][i < GHASH][i += 1] {
        mut expr[s] = qword[G_globals + i * 8];
        limit[][s != 0][] {
            if[qword[s] == SK_NS && qword[s + SMOD] == G_curmod && module_export[qword[s + SAUX], name, nlen] != 0] {
                return s;
            };
            op set[s] = qword[s + SNEXT];
        };
    };
    return 0;
}

// global_find(name, len): in the current module
declare func[global_find(name[ptr], nlen[int])] return[ptr] {
    return global_find_mod[G_curmod, name, nlen];
}

// global_add(sym) -> 0, or the existing symbol of the same name
declare func[global_add(s[ptr])] return[ptr] {
    op set[qword[s + SMOD]] = G_curmod;
    expr[old] = global_find[qword[s + SNAME], qword[s + SLEN]];
    if[old != 0] {
        return old;
    };
    expr[slot] = G_globals + (mem_hash[qword[s + SNAME], qword[s + SLEN]] & (GHASH - 1)) * 8;
    op set[qword[s + SNEXT]] = qword[slot];
    op set[qword[slot]] = s;
    return 0;
}

// local scopes: a stack of symbols; scope_mark/scope_reset bracket a block.
// Each local is also at the head of its name's bucket in G_lhash while it
// is in scope, so lookups skip the unrelated locals (the stack is LIFO:
// a scope only ever resets to a mark taken below it).
declare func[scope_mark()] return[ptr] {
    return G_scope;
}

declare func[local_slot(name[ptr], nlen[int])] return[ptr] {
    return G_lhash + (mem_hash[name, nlen] & (LHASH - 1)) * 8;
}

declare func[scope_reset(mark[ptr])] return[void] {
    mut expr[s] = G_scope;
    limit[][s != 0 && s != mark][] {
        op set[qword[local_slot[qword[s + SNAME], qword[s + SLEN]]]] = qword[s + SHNEXT];
        op set[s] = qword[s + SNEXT];
    };
    op set[G_scope] = mark;
}

declare func[local_add(s[ptr])] return[void] {
    op set[qword[s + SNEXT]] = G_scope;
    if[G_scope == 0] {
        op set[qword[s + SPOS]] = 1;
    } else {
        op set[qword[s + SPOS]] = qword[G_scope + SPOS] + 1;
    };
    expr[slot] = local_slot[qword[s + SNAME], qword[s + SLEN]];
    op set[qword[s + SHNEXT]] = qword[slot];
    op set[qword[slot]] = s;
    op set[G_scope] = s;
}

// local_find(name, len, stop) -> the innermost local of that name above
// stop (the scope mark of the enclosing function), or 0
declare func[local_find(name[ptr], nlen[int], stop[ptr])] return[ptr] {
    mut expr[floor] = 0;
    if[stop != 0] {
        op set[floor] = qword[stop + SPOS];
    };
    mut expr[s] = qword[local_slot[name, nlen]];
    limit[][s != 0 && qword[s + SPOS] > floor][] {
        if[mem_eq[qword[s + SNAME], qword[s + SLEN], name, nlen] == 1] {
            return s;
        };
        op set[s] = qword[s + SHNEXT];
    };
    return 0;
}

// lookup(name, len, fn_mark) -> local, else global, else 0
declare func[lookup(name[ptr], nlen[int], stop[ptr])] return[ptr] {
    expr[s] = local_find[name, nlen, stop];
    if[s != 0] {
        return s;
    };
    return global_find[name, nlen];
}

// size and alignment, computed through arrays (an array type can be made
// before its element store is laid out)
declare func[ty_size(t[ptr])] return[int] {
    if[qword[t] == TY_ARRAY] {
        return ty_size[qword[t + TA]] * qword[t + TB];
    };
    if[qword[t] == TY_TUPLE] {
        return tuple_size[t];
    };
    if[qword[t] == TY_UNION] {
        expr[nv] = union_niche[t];
        if[nv != 0] {
            return ty_size[qword[nv + VPAY]];
        };
        // the tag first, then the payload, padded to the alignment
        expr[off] = union_payload_off[t];
        expr[a] = ty_align[t];
        return (off + union_payload_size[t] + a - 1) / a * a;
    };
    return qword[t + TSIZE];
}

// the nullable union optimization (book 12.3): T | null with T a pointer
// (ptr, rawptr, cstr, func, str) has no tag; null is the zero address.
// For an unsigned integer T, null is 0 and a value v is stored as v + 1,
// so T's maximum is not representable (S043). Returns T's variant, or 0
// when the tagged layout applies (signed integers keep it for now).
declare func[union_niche(t[ptr])] return[ptr] {
    if[qword[t] != TY_UNION || qword[t + TC] != 0 || qword[t + TB] != 2] {
        return 0;
    };
    expr[v0] = qword[t + TA];
    expr[v1] = qword[v0 + VNEXT];
    mut expr[pv] = 0;
    mut expr[nullv] = 0;
    if[qword[v0 + VPAY] != 0 && qword[qword[v0 + VPAY]] == TY_NULL] {
        op set[nullv] = v0;
        op set[pv] = v1;
    } elif[qword[v1 + VPAY] != 0 && qword[qword[v1 + VPAY]] == TY_NULL] {
        op set[nullv] = v1;
        op set[pv] = v0;
    };
    if[nullv == 0 || qword[pv + VPAY] == 0] {
        return 0;
    };
    expr[k] = qword[qword[pv + VPAY]];
    if[k == TY_PTR || k == TY_RAWPTR || k == TY_CSTR || k == TY_FUNC || k == TY_STR] {
        return pv;
    };
    if[k == TY_INT && qword[qword[pv + VPAY] + TB] == 0 && qword[qword[pv + VPAY] + TA] <= 64] {
        return pv;
    };
    return 0;
}

// a niche union whose payload is an offset integer
declare func[union_int_niche(t[ptr])] return[ptr] {
    expr[nv] = union_niche[t];
    if[nv != 0 && qword[qword[nv + VPAY]] == TY_INT] {
        return nv;
    };
    return 0;
}

declare func[ty_align(t[ptr])] return[int] {
    if[qword[t] == TY_ARRAY] {
        return ty_align[qword[t + TA]];
    };
    if[qword[t] == TY_TUPLE] {
        return tuple_align[t];
    };
    if[qword[t] == TY_UNION] {
        expr[nv] = union_niche[t];
        if[nv != 0] {
            return ty_align[qword[nv + VPAY]];
        };
        mut expr[a] = union_payload_align[t];
        if[union_tag_size[t] > a] {
            op set[a] = union_tag_size[t];
        };
        return a;
    };
    if[qword[t + TALIGN] < 1] {
        return 1;
    };
    return qword[t + TALIGN];
}

// ── sum types (book ch. 12) ─────────────────────────────────────────────

expr[G_unions] = 0;      // TY_LIST of every union type (gen defines them)
expr[G_tuples] = 0;      // TY_LIST of interned tuples
expr[G_nunion] = 0;

declare func[types_unions()] return[ptr] {
    return G_unions;
}

declare func[var_new(name[ptr], nlen[int], pay[ptr], idx[int])] return[ptr] {
    expr[v] = fe_alloc[VAR_SIZE];
    op set[qword[v + VNAME]] = name;
    op set[qword[v + VLEN]] = nlen;
    op set[qword[v + VPAY]] = pay;
    op set[qword[v + VIDX]] = idx;
    return v;
}

// a fresh union record (variants added by union_add_variant); decl is the
// enum store / errset node, 1 for Result, 0 for an anonymous union
declare func[ty_union_new(decl[ptr], name[ptr])] return[ptr] {
    expr[t] = fe_alloc[TYPE_SIZE];
    op set[qword[t]] = TY_UNION;
    op set[qword[t + TC]] = decl;
    op set[G_nunion] += 1;
    expr[b] = buf_new[16];
    eval buf_cstr[b, "@U."];
    eval buf_int[b, G_nunion];
    op set[qword[t + TSIG]] = buf_cstr_copy[b];
    op set[qword[t + TNAME]] = name;
    op set[G_unions] = ty_cons[t, G_unions];
    return t;
}

declare func[union_add_variant(t[ptr], name[ptr], nlen[int], pay[ptr])] return[ptr] {
    expr[v] = var_new[name, nlen, pay, qword[t + TB]];
    if[qword[t + TA] == 0] {
        op set[qword[t + TA]] = v;
    } else {
        mut expr[x] = qword[t + TA];
        limit[][qword[x + VNEXT] != 0][] {
            op set[x] = qword[x + VNEXT];
        };
        op set[qword[x + VNEXT]] = v;
    };
    op set[qword[t + TB]] = qword[t + TB] + 1;
    return v;
}

declare func[list_has(l[ptr], t[ptr])] return[int] {
    mut expr[x] = l;
    limit[][x != 0][] {
        if[qword[x + TA] == t] {
            return 1;
        };
        op set[x] = qword[x + TB];
    };
    return 0;
}

// append t to the list at hp unless present; returns 1 when added
declare func[list_add_unique(hp[ptr], t[ptr])] return[int] {
    if[list_has[qword[hp], t] == 1] {
        return 0;
    };
    expr[c] = ty_cons[t, 0];
    if[qword[hp] == 0] {
        op set[qword[hp]] = c;
        return 1;
    };
    mut expr[x] = qword[hp];
    limit[][qword[x + TB] != 0][] {
        op set[x] = qword[x + TB];
    };
    op set[qword[x + TB]] = c;
    return 1;
}

declare func[union_members_eq(t[ptr], l[ptr])] return[int] {
    mut expr[v] = qword[t + TA];
    mut expr[x] = l;
    limit[][v != 0 && x != 0][] {
        if[qword[v + VPAY] != qword[x + TA] || qword[v + VNAME] != 0] {
            return 0;
        };
        op set[v] = qword[v + VNEXT];
        op set[x] = qword[x + TB];
    };
    if[v == 0 && x == 0] {
        return 1;
    };
    return 0;
}

// anonymous union of a TY_LIST of types: nested anonymous unions flatten,
// repeats collapse, order is kept (book 3.2.7); one member is itself
declare func[ty_union_of(types[ptr])] return[ptr] {
    expr[head] = fe_alloc[8];
    mut expr[n] = 0;
    mut expr[l] = types;
    limit[][l != 0][] {
        expr[m] = qword[l + TA];
        if[qword[m] == TY_UNION && qword[m + TC] == 0] {
            mut expr[v] = qword[m + TA];
            limit[][v != 0][] {
                op set[n] += list_add_unique[head, qword[v + VPAY]];
                op set[v] = qword[v + VNEXT];
            };
        } else {
            op set[n] += list_add_unique[head, m];
        };
        op set[l] = qword[l + TB];
    };
    if[n == 1] {
        return qword[qword[head] + TA];
    };
    mut expr[u] = G_unions;
    limit[][u != 0][] {
        expr[t] = qword[u + TA];
        if[qword[t + TC] == 0 && union_members_eq[t, qword[head]] == 1] {
            return t;
        };
        op set[u] = qword[u + TB];
    };
    expr[nb] = buf_new[64];
    mut expr[x] = qword[head];
    limit[][x != 0][] {
        eval buf_cstr[nb, ty_name[qword[x + TA]]];
        op set[x] = qword[x + TB];
        if[x != 0] {
            eval buf_cstr[nb, " | "];
        };
    };
    expr[t] = ty_union_new[0, buf_cstr_copy[nb]];
    op set[x] = qword[head];
    limit[][x != 0][] {
        eval union_add_variant[t, 0, 0, qword[x + TA]];
        op set[x] = qword[x + TB];
    };
    return t;
}

// Result[T, E] / T!E: the Ok/Err union (book 23.4), interned by (T, E)
declare func[ty_result(okt[ptr], errt[ptr])] return[ptr] {
    mut expr[u] = G_unions;
    limit[][u != 0][] {
        expr[t] = qword[u + TA];
        if[qword[t + TC] == 1] {
            expr[v0] = qword[t + TA];
            if[qword[v0 + VPAY] == okt && qword[qword[v0 + VNEXT] + VPAY] == errt] {
                return t;
            };
        };
        op set[u] = qword[u + TB];
    };
    expr[nb] = buf_new[64];
    eval buf_cstr[nb, ty_name[okt]];
    eval buf_cstr[nb, "!"];
    eval buf_cstr[nb, ty_name[errt]];
    expr[t] = ty_union_new[1, buf_cstr_copy[nb]];
    eval union_add_variant[t, "Ok", 2, okt];
    eval union_add_variant[t, "Err", 3, errt];
    return t;
}

declare func[ty_is_result(t[ptr])] return[int] {
    if[qword[t] == TY_UNION && qword[t + TC] == 1] {
        return 1;
    };
    return 0;
}

// a tuple (multi-field variant payloads): interned by members
declare func[ty_tuple(l[ptr])] return[ptr] {
    mut expr[x] = G_tuples;
    limit[][x != 0][] {
        expr[t] = qword[x + TA];
        if[ty_list_eq[qword[t + TA], l] == 1] {
            return t;
        };
        op set[x] = qword[x + TB];
    };
    expr[t] = fe_alloc[TYPE_SIZE];
    op set[qword[t]] = TY_TUPLE;
    op set[qword[t + TA]] = l;
    expr[b] = buf_new[64];
    expr[nb] = buf_new[64];
    eval buf_cstr[b, "{ "];
    eval buf_cstr[nb, "("];
    mut expr[m] = l;
    limit[][m != 0][] {
        eval buf_cstr[b, qword[qword[m + TA] + TSIG]];
        eval buf_cstr[nb, ty_name[qword[m + TA]]];
        op set[m] = qword[m + TB];
        if[m != 0] {
            eval buf_cstr[b, ", "];
            eval buf_cstr[nb, ", "];
        };
    };
    eval buf_cstr[b, " }"];
    eval buf_cstr[nb, ")"];
    op set[qword[t + TSIG]] = buf_cstr_copy[b];
    op set[qword[t + TNAME]] = buf_cstr_copy[nb];
    op set[G_tuples] = ty_cons[t, G_tuples];
    return t;
}

// offset of member i of a tuple (C-like layout)
declare func[tuple_offset(t[ptr], idx[int])] return[int] {
    mut expr[off] = 0;
    mut expr[i] = 0;
    mut expr[m] = qword[t + TA];
    limit[][m != 0][] {
        expr[mt] = qword[m + TA];
        expr[a] = ty_align[mt];
        op set[off] = (off + a - 1) / a * a;
        if[i == idx] {
            return off;
        };
        op set[off] += ty_size[mt];
        op set[i] += 1;
        op set[m] = qword[m + TB];
    };
    return off;
}

declare func[tuple_size(t[ptr])] return[int] {
    mut expr[off] = 0;
    mut expr[al] = 1;
    mut expr[m] = qword[t + TA];
    limit[][m != 0][] {
        expr[mt] = qword[m + TA];
        expr[a] = ty_align[mt];
        op set[off] = (off + a - 1) / a * a + ty_size[mt];
        if[a > al] {
            op set[al] = a;
        };
        op set[m] = qword[m + TB];
    };
    return (off + al - 1) / al * al;
}

declare func[tuple_align(t[ptr])] return[int] {
    mut expr[al] = 1;
    mut expr[m] = qword[t + TA];
    limit[][m != 0][] {
        expr[a] = ty_align[qword[m + TA]];
        if[a > al] {
            op set[al] = a;
        };
        op set[m] = qword[m + TB];
    };
    return al;
}

// the width of a union's tag: one byte, unless the store declared a wider
// backing type (an imported C enum, book 26.4.3)
declare func[union_tag_size(t[ptr])] return[int] {
    if[qword[t] == TY_UNION && qword[t + TTAG] > 0] {
        return qword[t + TTAG];
    };
    return 1;
}

// the tag as an integer type of that width (gen loads and stores it)
declare func[union_tag_type(t[ptr])] return[ptr] {
    return ty_int[8 * union_tag_size[t], 0];
}

// where the payload begins: after the tag, aligned for the payload
declare func[union_payload_off(t[ptr])] return[int] {
    mut expr[off] = union_payload_align[t];
    if[union_tag_size[t] > off] {
        op set[off] = union_tag_size[t];
    };
    return off;
}

// union layout (book 12.2): a tag, the payload at the largest variant
// alignment, the size rounded to that alignment
declare func[union_payload_align(t[ptr])] return[int] {
    mut expr[a] = 1;
    mut expr[v] = qword[t + TA];
    limit[][v != 0][] {
        if[qword[v + VPAY] != 0] {
            expr[va] = ty_align[qword[v + VPAY]];
            if[va > a] {
                op set[a] = va;
            };
        };
        op set[v] = qword[v + VNEXT];
    };
    return a;
}

declare func[union_payload_size(t[ptr])] return[int] {
    mut expr[sz] = 0;
    mut expr[v] = qword[t + TA];
    limit[][v != 0][] {
        if[qword[v + VPAY] != 0] {
            expr[vs] = ty_size[qword[v + VPAY]];
            if[vs > sz] {
                op set[sz] = vs;
            };
        };
        op set[v] = qword[v + VNEXT];
    };
    return sz;
}

// the variant of t named (p, n), or 0
declare func[union_find_named(t[ptr], p[ptr], n[int])] return[ptr] {
    mut expr[v] = qword[t + TA];
    limit[][v != 0][] {
        if[qword[v + VNAME] != 0 && mem_eq[qword[v + VNAME], qword[v + VLEN], p, n] == 1] {
            return v;
        };
        op set[v] = qword[v + VNEXT];
    };
    return 0;
}

// the anonymous variant of t whose payload accepts a value of type pt,
// preferring an exact match; 0 when none does
declare func[union_find_type(t[ptr], pt[ptr])] return[ptr] {
    mut expr[v] = qword[t + TA];
    limit[][v != 0][] {
        if[qword[v + VNAME] == 0 && qword[v + VPAY] == pt] {
            return v;
        };
        op set[v] = qword[v + VNEXT];
    };
    op set[v] = qword[t + TA];
    limit[][v != 0][] {
        if[qword[v + VNAME] == 0 && qword[v + VPAY] != 0 && assignable_plain[pt, qword[v + VPAY]] == 1] {
            return v;
        };
        op set[v] = qword[v + VNEXT];
    };
    return 0;
}

// union a's variants are all in b (book 12.6: widening to a superset)
declare func[union_subset(a[ptr], b[ptr])] return[int] {
    mut expr[v] = qword[a + TA];
    limit[][v != 0][] {
        if[qword[v + VNAME] != 0] {
            if[union_find_named[b, qword[v + VNAME], qword[v + VLEN]] == 0] {
                return 0;
            };
        } elif[union_find_type[b, qword[v + VPAY]] == 0] {
            return 0;
        };
        op set[v] = qword[v + VNEXT];
    };
    return 1;
}

expr[G_closures_t] = 0;

// closure[P...] return[R] (book 13.16.1): a fat { code, env } pair
declare func[ty_closure(params[ptr], ret[ptr])] return[ptr] {
    mut expr[l] = G_closures_t;
    limit[][l != 0][] {
        expr[t] = qword[l + TA];
        if[qword[t + TC] == ret && ty_list_eq[qword[t + TA], params] == 1] {
            return t;
        };
        op set[l] = qword[l + TB];
    };
    expr[t] = fe_alloc[TYPE_SIZE];
    op set[qword[t]] = TY_CLOSURE;
    op set[qword[t + TA]] = params;
    op set[qword[t + TC]] = ret;
    op set[qword[t + TSIZE]] = 2 * ty_psz[];
    op set[qword[t + TALIGN]] = ty_psz[];
    op set[qword[t + TSIG]] = "@clo";
    expr[b] = buf_new[64];
    eval buf_cstr[b, "closure["];
    mut expr[p] = params;
    limit[][p != 0][] {
        eval buf_cstr[b, qword[qword[p + TA] + TNAME]];
        op set[p] = qword[p + TB];
        if[p != 0] {
            eval buf_cstr[b, ", "];
        };
    };
    eval buf_cstr[b, "] return["];
    eval buf_cstr[b, qword[ret + TNAME]];
    eval buf_cstr[b, "]"];
    op set[qword[t + TNAME]] = buf_cstr_copy[b];
    op set[G_closures_t] = ty_cons[t, G_closures_t];
    return t;
}

// ── mathematical types (book 2.2.3) ─────────────────────────────────────
// vector / matrix / tensor are arrays with meaning: an array type of their
// own (TC = 1 vector, 2 matrix, 3 tensor), the same layout, never
// interchangeable with a plain array without `as`.

expr[G_maths] = 0;

declare func[ty_math(kind[int], layout[ptr], name[ptr])] return[ptr] {
    mut expr[l] = G_maths;
    limit[][l != 0][] {
        expr[t] = qword[l + TA];
        if[qword[t + TC] == kind && qword[t + TA] == qword[layout + TA] && qword[t + TB] == qword[layout + TB]] {
            return t;
        };
        op set[l] = qword[l + TB];
    };
    expr[t] = fe_alloc[TYPE_SIZE];
    eval fe_copy[t, layout, TYPE_SIZE];
    op set[qword[t + TC]] = kind;
    op set[qword[t + TNAME]] = name;
    op set[G_maths] = ty_cons[t, G_maths];
    return t;
}

declare func[ty_math_kind(t[ptr])] return[int] {
    if[t != 0 && qword[t] == TY_ARRAY] {
        return qword[t + TC];
    };
    return 0;
}

// the scalar element of an (array) type, through every dimension
declare func[ty_scalar(t[ptr])] return[ptr] {
    mut expr[x] = t;
    limit[][qword[x] == TY_ARRAY][] {
        op set[x] = qword[x + TA];
    };
    return x;
}

declare func[ty_flat_count(t[ptr])] return[int] {
    expr[sc] = ty_scalar[t];
    if[ty_size[sc] == 0] {
        return 0;
    };
    return ty_size[t] / ty_size[sc];
}

// ── meta-types (book 1.1-1.8, 3.3.3) ────────────────────────────────────
// A meta-type classifies concrete types; it is a valid type for checking
// (a bound, a deduced return, a constraint on a binding) but never a
// representation: nothing is laid out as a `num`.

expr[G_metas] = 0;

declare func[meta_name(f[int])] return[ptr] {
    if[f == MF_NUM] { return "num"; };
    if[f == MF_WORD] { return "word"; };
    if[f == MF_LOGICAL] { return "logical"; };
    if[f == MF_ARRAY] { return "array"; };
    if[f == MF_CONTAINER] { return "container"; };
    if[f == MF_MATH] { return "mathematical"; };
    if[f == MF_AGGREGATE] { return "aggregate"; };
    if[f == MF_STRUCTYPE] { return "structype"; };
    if[f == MF_OPTYPE] { return "optype"; };
    if[f == MF_CALLABLE] { return "callable"; };
    if[f == MF_PTR] { return "ptr"; };
    if[f == MF_UNION] { return "union"; };
    if[f == MF_VARIABLE] { return "variable"; };
    return "meta";
}

declare func[ty_meta(f[int])] return[ptr] {
    if[G_metas == 0] {
        op set[G_metas] = fe_alloc[16 * 8];
    };
    expr[have] = qword[G_metas + f * 8];
    if[have != 0] {
        return have;
    };
    expr[t] = fe_alloc[TYPE_SIZE];
    op set[qword[t]] = TY_META;
    op set[qword[t + TA]] = f;
    op set[qword[t + TSIZE]] = 0;
    op set[qword[t + TALIGN]] = 1;
    op set[qword[t + TSIG]] = "void";
    op set[qword[t + TNAME]] = meta_name[f];
    op set[qword[G_metas + f * 8]] = t;
    return t;
}

// the family named (p, n), or 0: num, word, logical, container,
// mathematical, aggregate, structype, optype, callable, variable, meta,
// and the bare constructor names array, ptr, union
declare func[meta_family_named(p[ptr], n[int])] return[int] {
    if[range_is[p, n, "num"] == 1] { return MF_NUM; };
    if[range_is[p, n, "word"] == 1] { return MF_WORD; };
    if[range_is[p, n, "logical"] == 1] { return MF_LOGICAL; };
    if[range_is[p, n, "array"] == 1] { return MF_ARRAY; };
    if[range_is[p, n, "container"] == 1] { return MF_CONTAINER; };
    if[range_is[p, n, "mathematical"] == 1] { return MF_MATH; };
    if[range_is[p, n, "aggregate"] == 1] { return MF_AGGREGATE; };
    if[range_is[p, n, "storetypes"] == 1] { return MF_AGGREGATE; };
    if[range_is[p, n, "structype"] == 1] { return MF_STRUCTYPE; };
    if[range_is[p, n, "optype"] == 1] { return MF_OPTYPE; };
    if[range_is[p, n, "callable"] == 1] { return MF_CALLABLE; };
    if[range_is[p, n, "ptr"] == 1] { return MF_PTR; };
    if[range_is[p, n, "union"] == 1] { return MF_UNION; };
    if[range_is[p, n, "variable"] == 1] { return MF_VARIABLE; };
    if[range_is[p, n, "meta"] == 1] { return MF_META; };
    return 0;
}

// does a store declare operations (optype) or fields only (structype)?
declare func[store_has_ops(t[ptr])] return[int] {
    expr[d] = qword[t + TC];
    if[d == 0] {
        return 0;
    };
    mut expr[m] = qword[d + NC];
    limit[][m != 0][] {
        if[qword[m] == N_OPDECL || qword[m] == N_FUNC] {
            return 1;
        };
        op set[m] = qword[m + NNEXT];
    };
    return 0;
}

// the family of a concrete type (the typeof ladder, book 1.2.1); 0 for
// the absolute primitives and the top / bottom types
declare func[meta_family_of(t[ptr])] return[int] {
    expr[k] = qword[t];
    if[k == TY_META] { return MF_META; };
    if[k == TY_INT || k == TY_F32 || k == TY_F64 || k == TY_ULIT || k == TY_FLIT] { return MF_NUM; };
    if[k == TY_STR || k == TY_CSTR || k == TY_CHAR] { return MF_WORD; };
    if[k == TY_BOOL] { return MF_LOGICAL; };
    if[k == TY_ARRAY && qword[t + TC] != 0] { return MF_MATH; };
    if[k == TY_ARRAY || k == TY_TUPLE] { return MF_ARRAY; };
    if[k == TY_STORE && ty_is_complex[t] == 1] {
        return MF_NUM;
    };
    if[k == TY_STORE] {
        if[store_has_ops[t] == 1] {
            return MF_OPTYPE;
        };
        return MF_STRUCTYPE;
    };
    if[k == TY_FUNC || k == TY_CLOSURE] { return MF_CALLABLE; };
    if[k == TY_PTR || k == TY_RAWPTR] { return MF_PTR; };
    if[k == TY_UNION] { return MF_UNION; };
    return 0;
}

// is family a contained in family b (a sub-family, or the same)?
declare func[meta_within(a[int], b[int])] return[int] {
    if[a == b] {
        return 1;
    };
    if[b == MF_AGGREGATE && (a == MF_STRUCTYPE || a == MF_OPTYPE)] {
        return 1;
    };
    if[b == MF_CONTAINER && a == MF_MATH] {
        return 1;
    };
    return 0;
}

// is concrete type t a member of meta-type m (book 1.2 rule 1)?
declare func[meta_member(t[ptr], m[ptr])] return[int] {
    expr[f] = qword[m + TA];
    if[qword[t] == TY_ERROR] {
        return 1;
    };
    if[qword[t] == TY_META] {
        if[f == MF_META] {
            return 1;
        };
        return meta_within[qword[t + TA], f];
    };
    if[f == MF_CONTAINER] {
        // uniform indexed storage: arrays and the mathematical wrappers
        if[qword[t] == TY_ARRAY] {
            return 1;
        };
        return 0;
    };
    expr[tf] = meta_family_of[t];
    if[tf == 0] {
        return 0;
    };
    return meta_within[tf, f];
}

// complex (book 1.4, 5.x, 7.5): the built-in store { re: f64; im: f64 }
declare func[ty_is_complex(t[ptr])] return[int] {
    if[t == 0 || qword[t] != TY_STORE || qword[t + TC] == 0] {
        return 0;
    };
    expr[d] = qword[t + TC];
    if[range_is[qword[d + NA], qword[d + NB], "complex"] == 1 && (qword[d + NFLAGS] & F_RAW) != 0] {
        return 1;
    };
    return 0;
}

expr[G_ty_sym] = 0;

declare func[ty_sym()] return[ptr] {
    if[G_ty_sym == 0] {
        expr[t] = fe_alloc[TYPE_SIZE];
        op set[qword[t]] = TY_SYM;
        op set[qword[t + TSIZE]] = 0;
        op set[qword[t + TALIGN]] = 1;
        op set[qword[t + TSIG]] = "void";
        op set[qword[t + TNAME]] = "sym";
        op set[G_ty_sym] = t;
    };
    return G_ty_sym;
}

// ── inferred error sets (book 23.4.3) ───────────────────────────────────
// T!_ gives the function a fresh anonymous union that grows while its body
// is checked: every error flowing into it (Err[...] or ?) adds its variants.

expr[G_infer_sets] = 0;

declare func[ty_infer_set()] return[ptr] {
    expr[t] = ty_union_new[0, "_"];
    op set[G_infer_sets] = ty_cons[t, G_infer_sets];
    return t;
}

declare func[is_infer_set(t[ptr])] return[int] {
    mut expr[l] = G_infer_sets;
    limit[][l != 0][] {
        if[qword[l + TA] == t] {
            return 1;
        };
        op set[l] = qword[l + TB];
    };
    return 0;
}

// add an error type's variants to an inferred set (by name, deduplicated)
declare func[infer_set_add(iset[ptr], e[ptr])] return[void] {
    if[qword[e] == TY_UNION] {
        mut expr[v] = qword[e + TA];
        limit[][v != 0][] {
            if[qword[v + VNAME] != 0] {
                if[union_find_named[iset, qword[v + VNAME], qword[v + VLEN]] == 0] {
                    eval union_add_variant[iset, qword[v + VNAME], qword[v + VLEN], qword[v + VPAY]];
                };
            } elif[union_find_type[iset, qword[v + VPAY]] == 0] {
                eval union_add_variant[iset, 0, 0, qword[v + VPAY]];
            };
            op set[v] = qword[v + VNEXT];
        };
        return;
    };
    if[union_find_type[iset, e] == 0] {
        eval union_add_variant[iset, 0, 0, e];
    };
}

// the fixed types by number: sema reaches them through this one function
// (the seed caps a module's foreign calls)
declare func[ty_named(k[int])] return[ptr] {
    if[k == TN_BOOL] { return ty_bool[]; };
    if[k == TN_NULL] { return ty_null[]; };
    if[k == TN_I64] { return ty_i64[]; };
    if[k == TN_U8] { return ty_u8[]; };
    if[k == TN_TYPE] { return ty_type[]; };
    if[k == TN_NS] { return ty_ns[]; };
    if[k == TN_STR] { return ty_str[]; };
    if[k == TN_RAWPTR] { return ty_rawptr[]; };
    if[k == TN_F64] { return ty_f64[]; };
    if[k == TN_ULIT] { return ty_ulit[]; };
    if[k == TN_U64] { return ty_u64[]; };
    if[k == TN_SYM] { return ty_sym[]; };
    if[k == TN_CSTR] { return ty_cstr[]; };
    if[k == TN_CHAR] { return ty_char[]; };
    if[k == TN_FLIT] { return ty_flit[]; };
    if[k == TN_F32] { return ty_f32[]; };
    if[k == TN_ANY] { return ty_any[]; };
    return ty_error[];
}
