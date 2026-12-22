/*
 * compiler/infrastructure/types/database.sig — type records and symbol tables (book ch. 1-3, 7).
 *
 * Types are interned: two types are equal exactly when their records are
 * the same pointer. Integers are int<bits, signed> for any width (book
 * 1.x, 2.2.5), lowered to sigIL's int<N, s> (book 29.1.1).
 *
 * Symbols: the global table is a hash map (functions, stores, consts,
 * globals, types); locals live on a scope stack, a linked list searched
 * from the innermost binding outward.
 */

use[
    TN_ANY,
    TN_BOOL,
    TN_CHAR,
    TN_CSTR,
    TN_F32,
    TN_F64,
    TN_FLIT,
    TN_I64,
    TN_NS,
    TN_NULL,
    TN_RAWPTR,
    TN_STR,
    TN_SYM,
    TN_TYPE,
    TN_U64,
    TN_U8,
    TN_ULIT,
    TYPE_SIZE,
    TY_ANY,
    TY_ARRAY,
    TY_BOOL,
    TY_CHAR,
    TY_CLOSURE,
    TY_CODE,
    TY_CSTR,
    TY_ERROR,
    TY_F32,
    TY_F64,
    TY_FLIT,
    TY_FUNC,
    TY_IFACE,
    TY_INT,
    TY_LIST,
    TY_META,
    TY_NS,
    TY_NULL,
    TY_PTR,
    TY_RAWPTR,
    TY_SLICE,
    TY_STORE,
    TY_STR,
    TY_SYM,
    TY_TUPLE,
    TY_TYPE,
    TY_ULIT,
    TY_UNION,
    TY_VOID,
    from defs
];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_int,
    buf_mem,
    buf_new,
    byte_at,
    cstr_addr,
    cstr_at,
    fe_alloc,
    fe_cstr_of,
    fe_perm_begin,
    fe_perm_end,
    from rt
];
use[as_ty, as_variant from records];
use[effect_iface_value from sigma::compiler::core::hooks];
use[meta_member from sigma::compiler::meta::types::family];
use[
    infer_set_add,
    is_infer_set,
    is_tag_union,
    tuple_align,
    tuple_size,
    union_find_type,
    union_niche,
    union_payload_align,
    union_payload_off,
    union_payload_size,
    union_subset,
    union_tag_size,
    from sigma::compiler::core::hooks
];
use[gset_G_globals from sigma::compiler::infrastructure::types::scope];
use[store_iface_of from sigma::compiler::core::hooks];
use[enum_scalar_type from sigma::compiler::core::hooks];
use[bi_bits, bi_cmp, bi_pow2_exp, bi_text, bi_to_i64 from bigint];
use[lower_width_unsupported from sigma::compiler::infrastructure::sigil::emit];

const GHASH: i64 = 4096;
const LHASH: i64 = 1024;

mut G_ty_void: i64 = 0;
mut G_ty_bool: i64 = 0;
mut G_ty_char: i64 = 0;
mut G_ty_f32: i64  = 0;
mut G_ty_f64: i64  = 0;
/*
 * pointer width: 0 means 8 bytes, 4 means a 32-bit target (the seed
 * dialect does not run non-zero global initializers here, so the default
 * is the zero value). Set once by the driver from the target
 * (gen_set_target), before any source is read; the pointer-shaped types
 * (ptr, cstr, rawptr, function pointers, closures) take their size from
 * ty_psz[]. str, slice and any keep a 64-bit length word for now, so
 * they stay 16 bytes: { ptr, pad, i64 }.
 */
mut G_psz4: i64      = 0;
mut G_ty_str: i64    = 0;
mut G_ty_cstr: i64   = 0;
mut G_ty_null: i64   = 0;
mut G_ty_ulit: i64   = 0;
mut G_ty_flit: i64   = 0;
mut G_ty_error: i64  = 0;
mut G_ty_rawptr: i64 = 0;
mut G_ty_ns: i64     = 0;
mut G_ty_type: i64   = 0;
mut G_ints: i64      = 0; // TY_LIST of interned ints
mut G_ptrs: i64      = 0; // TY_LIST of interned pointers
mut G_arrays: i64    = 0; // TY_LIST of interned arrays
mut G_slices: i64    = 0; // TY_LIST of interned slices
mut G_funcs: i64     = 0; // TY_LIST of interned function types
mut G_lhash: i64     = 0; // LHASH buckets of the locals in scope, innermost first

// fills a lasting cache: its allocations outlive the function being generated
export func ty_prim[kind: i64, sz: i64, al: i64, sig_text: cstr, name_text: cstr] return[i64] {
    fe_perm_begin[];
    expr r = ty_prim_perm_in[kind, sz, al, sig_text, name_text];
    fe_perm_end[];
    return r;
}

func ty_prim_perm_in[kind: i64, sz: i64, al: i64, sig_text: cstr, name_text: cstr] return[i64] {
    expr sig  = cstr_addr[sig_text];
    expr name = cstr_addr[name_text];
    @unsafe {
        expr t                             = fe_alloc[TYPE_SIZE];
        set deref[bitcast[t, rawptr], i64] = kind;
        set as_ty[t].bytes                 = sz;
        set as_ty[t].align                 = al;
        set as_ty[t].sigil                 = sig;
        set as_ty[t].name                  = name;
        return t;
    };
}

export func ty_psz[] return[i64] {
    if[G_psz4 == 1] {
        return 4;
    };
    return 8;
}

export func ty_set_psz[n: i64] {
    if[n == 4] {
        set G_psz4 = 1;
    } else {
        set G_psz4 = 0;
    };
    set as_ty[G_ty_cstr].bytes   = n;
    set as_ty[G_ty_cstr].align   = n;
    set as_ty[G_ty_rawptr].bytes = n;
    set as_ty[G_ty_rawptr].align = n;
}

export func types_init[] {
    set G_ty_void   = ty_prim[TY_VOID, 0, 1, "void", "void"];
    set G_ty_bool   = ty_prim[TY_BOOL, 1, 1, "i1", "bool"];
    set G_ty_char   = ty_prim[TY_CHAR, 4, 4, "char", "char"];
    set G_ty_f32    = ty_prim[TY_F32, 4, 4, "f32", "f32"];
    set G_ty_f64    = ty_prim[TY_F64, 8, 8, "f64", "f64"];
    set G_ty_str    = ty_prim[TY_STR, 16, 8, "@str", "str"];
    set G_ty_cstr   = ty_prim[TY_CSTR, 8, 8, "ptr(u8)", "cstr"];
    set G_ty_null   = ty_prim[TY_NULL, 8, 8, "i64", "null"];
    set G_ty_ulit   = ty_prim[TY_ULIT, 8, 8, "i64", "integer literal"];
    set G_ty_flit   = ty_prim[TY_FLIT, 8, 8, "f64", "float literal"];
    set G_ty_error  = ty_prim[TY_ERROR, 8, 8, "i64", "<error>"];
    set G_ty_rawptr = ty_prim[TY_RAWPTR, 8, 8, "ptr(void)", "rawptr"];
    set G_ty_ns     = ty_prim[TY_NS, 0, 1, "void", "namespace"];
    set G_ty_type   = ty_prim[TY_TYPE, 0, 1, "void", "type"];
    set G_ty_any    = ty_prim[TY_ANY, 16, 8, "@any", "any"];
    gset_G_globals[fe_alloc[GHASH *% 8]];
    set G_lhash = fe_alloc[LHASH *% 8];
}

export func ty_void[] return[i64] { return G_ty_void; }

export func ty_bool[] return[i64] { return G_ty_bool; }

export func ty_char[] return[i64] { return G_ty_char; }

export func ty_f32[] return[i64] { return G_ty_f32; }

export func ty_f64[] return[i64] { return G_ty_f64; }

export func ty_str[] return[i64] { return G_ty_str; }

export func ty_cstr[] return[i64] { return G_ty_cstr; }

export func ty_null[] return[i64] { return G_ty_null; }

export func ty_ulit[] return[i64] { return G_ty_ulit; }

export func ty_flit[] return[i64] { return G_ty_flit; }

export func ty_error[] return[i64] { return G_ty_error; }

export func ty_rawptr[] return[i64] { return G_ty_rawptr; }

export func ty_ns[] return[i64] { return G_ty_ns; }

export func ty_type[] return[i64] { return G_ty_type; }

export func ty_any[] return[i64] { return G_ty_any; }

mut G_ty_any: i64 = 0;

// the compile-time type id an any carries (book 5.3): FNV-1a of the
// type's name, the same in every module
export func ty_any_id[t: i64] return[i64] {
    expr nm    = cstr_addr[ty_name[t]];
    mut h: i64 = 0 -% 3750763034362895579;
    mut i: i64 = 0;
    limit[byte_at[nm, i] != 0][i +%= 1] {
        set h = (h ^^ byte_at[nm, i]) *% 1099511628211;
    };
    return h;
}

// fills a lasting cache: its allocations outlive the function being generated
export func ty_cons[item: i64, rest: i64] return[i64] {
    fe_perm_begin[];
    expr r = ty_cons_perm_in[item, rest];
    fe_perm_end[];
    return r;
}

func ty_cons_perm_in[item: i64, rest: i64] return[i64] {
    @unsafe {
        expr c                             = fe_alloc[TYPE_SIZE];
        set deref[bitcast[c, rawptr], i64] = TY_LIST;
        set as_ty[c].a                     = item;
        set as_ty[c].b                     = rest;
        return c;
    };
}

// int<bits, signed>: 1..64 bits in a 1/2/4/8-byte container, wider as
// 64-bit limbs (the same layout sigil uses)
// fills a lasting cache: its allocations outlive the function being generated
export func ty_int[bits: i64, sgn: i64] return[i64] {
    fe_perm_begin[];
    expr r = ty_int_perm_in[bits, sgn];
    fe_perm_end[];
    return r;
}

func ty_int_perm_in[bits: i64, sgn: i64] return[i64] {
    @unsafe {
        mut l: i64 = G_ints;
        limit[l != 0] {
            expr t = as_ty[l].a;
            if[as_ty[t].a == bits && as_ty[t].b == sgn && as_ty[t].c == 0] {
                return t;
            };
            set l = as_ty[l].b;
        };
        expr t                             = fe_alloc[TYPE_SIZE];
        set deref[bitcast[t, rawptr], i64] = TY_INT;
        set as_ty[t].a                     = bits;
        set as_ty[t].b                     = sgn;
        // ceil(N/8) bytes, packed (book 2.2.5.5); wider: whole 64-bit limbs
        if[bits <= 64] {
            set as_ty[t].bytes = (bits +% 7) / 8;
        } else {
            set as_ty[t].bytes = ((bits +% 63) / 64) *% 8;
        };
        if[bits <= 64] {
            // the largest power of two dividing the size (as sigil does)
            expr sz = as_ty[t].bytes;
            if[(sz & 1) == 1] {
                set as_ty[t].align = 1;
            } elif[(sz & 2) == 2] {
                set as_ty[t].align = 2;
            } elif[(sz & 4) == 4] {
                set as_ty[t].align = 4;
            } else {
                set as_ty[t].align = 8;
            };
        } elif[bits <= 128] {
            set as_ty[t].align = 16;
        } else {
            set as_ty[t].align = 8;
        };
        expr b = buf_new[16];
        if[sgn == 1] {
            buf_byte[b, 105];
        } else {
            buf_byte[b, 117];
        };
        buf_int[b, bits];
        set as_ty[t].sigil = buf_cstr_copy[b];
        set as_ty[t].name  = as_ty[t].sigil;
        set G_ints         = ty_cons[t, G_ints];
        return t;
    };
}

// widths at or past 2^62 are kept exactly (a bigint in TC) with TA = 2^62:
// every "wider than" test still sees them as wide, and every value the bigint
// layer can hold fits them (book 1.x: no width ceiling)
const TY_WIDTH_HUGE: i64 = 4611686018427387904;

// int<width, signed> for an exact width w (a positive bigint): ty_int
// when it is below 2^62, else interned by the exact width
// fills a lasting cache: its allocations outlive the function being generated
export func ty_int_big[w: i64, sgn: i64] return[i64] {
    fe_perm_begin[];
    expr r = ty_int_big_perm_in[w, sgn];
    fe_perm_end[];
    return r;
}

func ty_int_big_perm_in[w: i64, sgn: i64] return[i64] {
    @unsafe {
        if[bi_bits[w] <= 62] {
            return ty_int[bi_to_i64[w], sgn];
        };
        mut l: i64 = G_ints;
        limit[l != 0] {
            expr t  = as_ty[l].a;
            expr tw = as_ty[t].c;
            if[tw != 0 && as_ty[t].b == sgn && bi_cmp[tw, w] == 0] {
                return t;
            };
            set l = as_ty[l].b;
        };
        expr t                             = fe_alloc[TYPE_SIZE];
        set deref[bitcast[t, rawptr], i64] = TY_INT;
        set as_ty[t].a                     = TY_WIDTH_HUGE;
        set as_ty[t].b                     = sgn;
        set as_ty[t].c                     = w;
        set as_ty[t].bytes                 = TY_WIDTH_HUGE / 8;
        set as_ty[t].align                 = 8;
        // u[2^1000], or u[<decimal>] when the width is no power of two
        expr b = buf_new[32];
        if[sgn == 1] {
            buf_byte[b, 105];
        } else {
            buf_byte[b, 117];
        };
        buf_byte[b, 91];
        expr k = bi_pow2_exp[w];
        if[k >= 0] {
            buf_cstr[b, "2^"];
            buf_int[b, k];
        } else {
            buf_cstr[b, bi_text[w]];
        };
        buf_byte[b, 93];
        set as_ty[t].sigil = buf_cstr_copy[b];
        set as_ty[t].name  = as_ty[t].sigil;
        set G_ints         = ty_cons[t, G_ints];
        return t;
    };
}

export func ty_i64[] return[i64] { return ty_int[64, 1]; }

export func ty_u64[] return[i64] { return ty_int[64, 0]; }

export func ty_u8[] return[i64] { return ty_int[8, 0]; }

// fills a lasting cache: its allocations outlive the function being generated
export func ty_ptr[elem: i64] return[i64] {
    fe_perm_begin[];
    expr r = ty_ptr_perm_in[elem];
    fe_perm_end[];
    return r;
}

func ty_ptr_perm_in[elem: i64] return[i64] {
    @unsafe {
        mut l: i64 = G_ptrs;
        limit[l != 0] {
            expr t = as_ty[l].a;
            if[as_ty[t].a == elem] {
                return t;
            };
            set l = as_ty[l].b;
        };
        expr t                             = fe_alloc[TYPE_SIZE];
        set deref[bitcast[t, rawptr], i64] = TY_PTR;
        set as_ty[t].a                     = elem;
        set as_ty[t].bytes                 = ty_psz[];
        set as_ty[t].align                 = ty_psz[];
        expr b                             = buf_new[32];
        buf_cstr[b, "ptr("];
        if[as_ty[elem].kind == TY_VOID] {
            buf_cstr[b, "void"];
        } else {
            buf_cstr[b, cstr_at[as_ty[elem].sigil]];
        };
        buf_cstr[b, ")"];
        set as_ty[t].sigil = buf_cstr_copy[b];
        expr nb            = buf_new[32];
        buf_cstr[nb, "ptr["];
        buf_cstr[nb, cstr_at[as_ty[elem].name]];
        buf_cstr[nb, "]"];
        set as_ty[t].name = buf_cstr_copy[nb];
        set G_ptrs        = ty_cons[t, G_ptrs];
        return t;
    };
}

// slice[T]: shares str's { data, len } layout
export func ty_slice[elem: i64] return[i64] {
    return ty_slice_of[elem, 0];
}

// mut slice[T] (book 2.2.4): the same layout; elements can be written
export func ty_mut_slice[elem: i64] return[i64] {
    return ty_slice_of[elem, 1];
}

// 1 for a mut slice[T]
export func ty_slice_is_mut[t: i64] return[i64] {
    if[as_ty[t].kind == TY_SLICE && as_ty[t].tag == 1] {
        return 1;
    };
    return 0;
}

// the slice type over elem: read-only (mutable 0) or mut (1); interned
// fills a lasting cache: its allocations outlive the function being generated
func ty_slice_of[elem: i64, mutable: i64] return[i64] {
    fe_perm_begin[];
    expr r = ty_slice_of_perm_in[elem, mutable];
    fe_perm_end[];
    return r;
}

func ty_slice_of_perm_in[elem: i64, mutable: i64] return[i64] {
    @unsafe {
        mut l: i64 = G_slices;
        limit[l != 0] {
            expr t = as_ty[l].a;
            if[as_ty[t].a == elem && as_ty[t].tag == mutable] {
                return t;
            };
            set l = as_ty[l].b;
        };
        expr t                             = fe_alloc[TYPE_SIZE];
        set deref[bitcast[t, rawptr], i64] = TY_SLICE;
        set as_ty[t].a                     = elem;
        set as_ty[t].bytes                 = 16;
        set as_ty[t].align                 = 8;
        set as_ty[t].sigil                 = cstr_addr["@str"];
        set as_ty[t].tag                   = mutable;
        expr nb                            = buf_new[32];
        if[mutable == 1] {
            buf_cstr[nb, "mut "];
        };
        buf_cstr[nb, "slice["];
        buf_cstr[nb, cstr_at[as_ty[elem].name]];
        buf_cstr[nb, "]"];
        set as_ty[t].name = buf_cstr_copy[nb];
        set G_slices      = ty_cons[t, G_slices];
        return t;
    };
}

// fills a lasting cache: its allocations outlive the function being generated
export func ty_array[elem: i64, count: i64] return[i64] {
    fe_perm_begin[];
    expr r = ty_array_perm_in[elem, count];
    fe_perm_end[];
    return r;
}

func ty_array_perm_in[elem: i64, count: i64] return[i64] {
    @unsafe {
        mut l: i64 = G_arrays;
        limit[l != 0] {
            expr t = as_ty[l].a;
            if[as_ty[t].a == elem && as_ty[t].b == count] {
                return t;
            };
            set l = as_ty[l].b;
        };
        expr t                             = fe_alloc[TYPE_SIZE];
        set deref[bitcast[t, rawptr], i64] = TY_ARRAY;
        set as_ty[t].a                     = elem;
        set as_ty[t].b                     = count;
        set as_ty[t].bytes                 = as_ty[elem].bytes *% count;
        set as_ty[t].align                 = as_ty[elem].align;
        expr b                             = buf_new[32];
        buf_cstr[b, "["];
        buf_cstr[b, cstr_at[as_ty[elem].sigil]];
        buf_cstr[b, " x "];
        buf_int[b, count];
        buf_cstr[b, "]"];
        set as_ty[t].sigil = buf_cstr_copy[b];
        expr nb            = buf_new[32];
        buf_cstr[nb, "array["];
        buf_cstr[nb, cstr_at[as_ty[elem].name]];
        buf_cstr[nb, ", "];
        buf_int[nb, count];
        buf_cstr[nb, "]"];
        set as_ty[t].name = buf_cstr_copy[nb];
        set G_arrays      = ty_cons[t, G_arrays];
        return t;
    };
}

// a store type: one per declaration; size/align filled by store layout
// fills a lasting cache: its allocations outlive the function being generated
export func ty_store[decl: i64, name: i64, nlen: i64] return[i64] {
    fe_perm_begin[];
    expr r = ty_store_perm_in[decl, name, nlen];
    fe_perm_end[];
    return r;
}

func ty_store_perm_in[decl: i64, name: i64, nlen: i64] return[i64] {
    @unsafe {
        expr t                             = fe_alloc[TYPE_SIZE];
        set deref[bitcast[t, rawptr], i64] = TY_STORE;
        set as_ty[t].c                     = decl;
        expr b                             = buf_new[32];
        buf_cstr[b, "@S."];
        buf_mem[b, name, nlen];
        set as_ty[t].sigil = buf_cstr_copy[b];
        set as_ty[t].name  = fe_cstr_of[name, nlen];
        set as_ty[t].align = 1;
        return t;
    };
}

// the same with an effect level in TTAG: 0 none, 1 pure, 3 isolated
// (book 17.9.1: a function pointer carries the level its callee promises)
// fills a lasting cache: its allocations outlive the function being generated
export func ty_func_eff[params: i64, ret: i64, eff: i64] return[i64] {
    fe_perm_begin[];
    expr r = ty_func_eff_perm_in[params, ret, eff];
    fe_perm_end[];
    return r;
}

func ty_func_eff_perm_in[params: i64, ret: i64, eff: i64] return[i64] {
    @unsafe {
        mut l: i64 = G_funcs;
        limit[l != 0] {
            expr t = as_ty[l].a;
            if[as_ty[t].c == ret && as_ty[t].tag == eff && ty_list_eq[as_ty[t].a, params] == 1] {
                return t;
            };
            set l = as_ty[l].b;
        };
        expr t                             = fe_alloc[TYPE_SIZE];
        set deref[bitcast[t, rawptr], i64] = TY_FUNC;
        set as_ty[t].a                     = params;
        set as_ty[t].c                     = ret;
        set as_ty[t].tag                   = eff;
        set as_ty[t].bytes                 = ty_psz[];
        set as_ty[t].align                 = ty_psz[];
        set as_ty[t].sigil                 = cstr_addr["ptr(func)"];
        expr b                             = buf_new[64];
        if[eff == 1] {
            buf_cstr[b, "pure "];
        } elif[eff == 3] {
            buf_cstr[b, "isolated "];
        };
        buf_cstr[b, "func["];
        mut p: i64 = params;
        limit[p != 0] {
            buf_cstr[b, cstr_at[as_ty[as_ty[p].a].name]];
            set p = as_ty[p].b;
            if[p != 0] {
                buf_cstr[b, ", "];
            };
        };
        buf_cstr[b, "] return["];
        buf_cstr[b, cstr_at[as_ty[ret].name]];
        buf_cstr[b, "]"];
        set as_ty[t].name = buf_cstr_copy[b];
        set G_funcs       = ty_cons[t, G_funcs];
        return t;
    };
}

export func ty_list_eq[a: i64, b: i64] return[i64] {
    mut x: i64 = a;
    mut y: i64 = b;
    limit[x != 0 && y != 0] {
        if[as_ty[x].a != as_ty[y].a] {
            return 0;
        };
        set x = as_ty[x].b;
        set y = as_ty[y].b;
    };
    if[x == 0 && y == 0] {
        return 1;
    };
    return 0;
}

// ── queries ─────────────────────────────────────────────────────────────

export func ty_name[t: i64] return[cstr] {
    if[t == 0] {
        return "<none>";
    };
    return cstr_at[as_ty[t].name];
}

// the sigIL spelling of t; lowering an integer past sigil's widest
// (2^24 bits) is S039, reported where the lowering stands
export func ty_sig[t: i64] return[cstr] {
    if[as_ty[t].kind == TY_INT && as_ty[t].a > 16777216] {
        return cstr_at[lower_width_unsupported[t]];
    };
    return cstr_at[as_ty[t].sigil];
}

export func ty_is_int[t: i64] return[i64] {
    if[as_ty[t].kind == TY_INT || as_ty[t].kind == TY_ULIT] {
        return 1;
    };
    return 0;
}

export func ty_is_float[t: i64] return[i64] {
    @unsafe {
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_F32 || k == TY_F64 || k == TY_FLIT] {
            return 1;
        };
        return 0;
    };
}

export func ty_is_numeric[t: i64] return[i64] {
    if[ty_is_int[t] == 1 || ty_is_float[t] == 1] {
        return 1;
    };
    return 0;
}

// a value held by address (stores, arrays, str): its temp is a pointer
export func ty_is_agg[t: i64] return[i64] {
    @unsafe {
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_UNION && enum_scalar_type[t] != 0] {
            return 0;
        };
        if[k == TY_STORE || k == TY_ARRAY || k == TY_STR || k == TY_UNION || k == TY_TUPLE || k == TY_CLOSURE || k == TY_SLICE || k == TY_ANY || k == TY_IFACE] {
            return 1;
        };
        return 0;
    };
}

export func ty_bits[t: i64] return[i64] {
    if[as_ty[t].kind == TY_INT] {
        return as_ty[t].a;
    };
    if[enum_scalar_type[t] != 0] {
        return ty_bits[enum_scalar_type[t]];
    };
    return 64;
}

export func ty_signed[t: i64] return[i64] {
    if[as_ty[t].kind == TY_INT] {
        return as_ty[t].b;
    };
    if[enum_scalar_type[t] != 0] {
        return ty_signed[enum_scalar_type[t]];
    };
    return 1;
}

// the concrete type of a literal when nothing gives it one (book 4.4)
export func ty_default[t: i64] return[i64] {
    if[as_ty[t].kind == TY_ULIT] {
        return ty_i64[];
    };
    if[as_ty[t].kind == TY_FLIT] {
        return G_ty_f64;
    };
    return t;
}

// ── assignability (book ch. 3, 7.1) ─────────────────────────────────────

/*
 * assignable(src, dst): an implicit conversion exists. Integers widen
 * without changing signedness; literals take any numeric type (the range
 * is checked where the value is known); f32 widens to f64; cstr becomes
 * str; null fits pointers.
 */
export func assignable_plain[src: i64, dst: i64] return[i64] {
    @unsafe {
        if[src == dst] {
            return 1;
        };
        expr sk = deref[bitcast[src, rawptr], i64];
        expr dk = deref[bitcast[dst, rawptr], i64];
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
            if[as_ty[src].b == as_ty[dst].b && as_ty[src].a <= as_ty[dst].a] {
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
        if[sk == TY_PTR && dk == TY_IFACE] {
            // ptr[S] becomes an interface value when S is store[Iface] (book 17.13)
            expr pe = as_ty[src].a;
            if[as_ty[pe].kind == TY_STORE && store_iface_of[as_ty[pe].c] == as_ty[dst].c] {
                effect_iface_value[as_ty[pe].c];
                return 1;
            };
            return 0;
        };
        if[dk == TY_META] {
            // a concrete type is a subtype of its meta-type (book 1.2, 3.3.3)
            return meta_member[src, dst];
        };
        // views (book 2.2.4, 3.x): array[T, N] and str (as bytes) view as a
        // slice; a slice gives up its length to become a pointer
        if[dk == TY_SLICE] {
            if[sk == TY_ARRAY && as_ty[src].a == as_ty[dst].a] {
                return 1;
            };
            if[sk == TY_STR && as_ty[dst].a == ty_u8[] && ty_slice_is_mut[dst] == 0] {
                // a str's bytes are read-only
                return 1;
            };
            if[sk == TY_SLICE && as_ty[src].a == as_ty[dst].a && ty_slice_is_mut[dst] == 0] {
                // mut slice[T] gives up writing to become slice[T]
                return 1;
            };
            return 0;
        };
        if[sk == TY_SLICE && ((dk == TY_PTR && as_ty[dst].a == as_ty[src].a) || dk == TY_RAWPTR)] {
            return 1;
        };
        if[sk == TY_FUNC && dk == TY_FUNC && as_ty[src].c == as_ty[dst].c && ty_list_eq[as_ty[src].a, as_ty[dst].a] == 1] {
            // same signature; a stricter effect level fits a looser pointer type
            expr se = as_ty[src].tag;
            expr de = as_ty[dst].tag;
            if[de == 0 || se == de || (se == 1 && de == 3)] {
                return 1;
            };
        };
        return 0;
    };
}

// assignable with sum types (book 12.6): a variant's value into its
// union, null into a union with a null variant, a union into a superset
export func assignable[src: i64, dst: i64] return[i64] {
    if[assignable_plain[src, dst] == 1] {
        return 1;
    };
    if[as_ty[src].kind != TY_ERROR && as_ty[src].kind != TY_NULL && is_infer_set[dst] == 1] {
        // T!_: this error joins the function's inferred set (book 23.4.3)
        infer_set_add[dst, src];
        return 1;
    };
    if[as_ty[dst].kind != TY_UNION] {
        return 0;
    };
    if[as_ty[src].kind == TY_UNION && as_ty[src].c != 0 && as_ty[src].c != 1 && as_ty[dst].c == 0 && union_find_type[dst, src] != 0] {
        // a nominal enum or errset is one member of the union, not the
        // variants it holds (book 12.6, 23.5); the variants inside it are
        // not the destination's members
        return 1;
    };
    if[as_ty[src].kind == TY_UNION] {
        if[as_ty[src].c == 1 && as_ty[dst].c == 1] {
            // Result: the same Ok type, a smaller error set
            expr so  = as_variant[as_ty[src].a].payload;
            expr doo = as_variant[as_ty[dst].a].payload;
            expr se  = as_variant[as_variant[as_ty[src].a].next].payload;
            expr de  = as_variant[as_variant[as_ty[dst].a].next].payload;
            if[so == doo && assignable[se, de] == 1] {
                return 1;
            };
            return 0;
        };
        if[as_ty[dst].c == 0 || as_ty[dst].c == as_ty[src].c || is_tag_union[src] == 1] {
            return union_subset[src, dst];
        };
        return 0;
    };
    if[as_ty[dst].c == 0 && union_find_type[dst, src] != 0] {
        return 1;
    };
    return 0;
}

// the common type of a binary arithmetic operation, or 0 (S004): the
// widest of two same-signed ints; a literal takes the other side's type;
// an int meeting a float becomes that float
export func ty_unify_num[a: i64, b: i64] return[i64] {
    @unsafe {
        expr ak = deref[bitcast[a, rawptr], i64];
        expr bk = deref[bitcast[b, rawptr], i64];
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
            if[as_ty[a].b != as_ty[b].b] {
                return 0;
            };
            if[as_ty[a].a >= as_ty[b].a] {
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
    };
}

// ── symbols ─────────────────────────────────────────────────────────────

// size and alignment, computed through arrays (an array type can be made
// before its element store is laid out)
export func ty_size[t: i64] return[i64] {
    if[as_ty[t].kind == TY_ARRAY] {
        return ty_size[as_ty[t].a] *% as_ty[t].b;
    };
    if[as_ty[t].kind == TY_TUPLE] {
        return tuple_size[t];
    };
    if[as_ty[t].kind == TY_UNION] {
        expr scalar = enum_scalar_type[t];
        if[scalar != 0] {
            return ty_size[scalar];
        };
        expr nv = union_niche[t];
        if[nv != 0] {
            return ty_size[as_variant[nv].payload];
        };
        // no layout exists: the type contains itself (S094 already reported)
        if[as_ty[t].align < 0] {
            return union_tag_size[t];
        };
        // the tag first, then the payload, padded to the alignment
        expr off = union_payload_off[t];
        expr a   = ty_align[t];
        return (off +% union_payload_size[t] +% a -% 1) / a *% a;
    };
    return as_ty[t].bytes;
}

export func ty_align[t: i64] return[i64] {
    if[as_ty[t].kind == TY_ARRAY] {
        return ty_align[as_ty[t].a];
    };
    if[as_ty[t].kind == TY_TUPLE] {
        return tuple_align[t];
    };
    if[as_ty[t].kind == TY_UNION] {
        expr scalar = enum_scalar_type[t];
        if[scalar != 0] {
            return ty_align[scalar];
        };
        expr nv = union_niche[t];
        if[nv != 0] {
            return ty_align[as_variant[nv].payload];
        };
        // no layout exists: the type contains itself (S094 already reported)
        if[as_ty[t].align < 0] {
            return 1;
        };
        mut a: i64 = union_payload_align[t];
        if[union_tag_size[t] > a] {
            set a = union_tag_size[t];
        };
        return a;
    };
    if[as_ty[t].align < 1] {
        return 1;
    };
    return as_ty[t].align;
}

// ── sum types (book ch. 12) ─────────────────────────────────────────────

mut G_closures_t: i64 = 0;

// closure[P...] return[R] (book 13.16.1): a fat { code, env } pair
// fills a lasting cache: its allocations outlive the function being generated
export func ty_closure[params: i64, ret: i64] return[i64] {
    fe_perm_begin[];
    expr r = ty_closure_perm_in[params, ret];
    fe_perm_end[];
    return r;
}

func ty_closure_perm_in[params: i64, ret: i64] return[i64] {
    @unsafe {
        mut l: i64 = G_closures_t;
        limit[l != 0] {
            expr t = as_ty[l].a;
            if[as_ty[t].c == ret && ty_list_eq[as_ty[t].a, params] == 1] {
                return t;
            };
            set l = as_ty[l].b;
        };
        expr t                             = fe_alloc[TYPE_SIZE];
        set deref[bitcast[t, rawptr], i64] = TY_CLOSURE;
        set as_ty[t].a                     = params;
        set as_ty[t].c                     = ret;
        set as_ty[t].bytes                 = 2 *% ty_psz[];
        set as_ty[t].align                 = ty_psz[];
        set as_ty[t].sigil                 = cstr_addr["@clo"];
        expr b                             = buf_new[64];
        buf_cstr[b, "closure["];
        mut p: i64 = params;
        limit[p != 0] {
            buf_cstr[b, cstr_at[as_ty[as_ty[p].a].name]];
            set p = as_ty[p].b;
            if[p != 0] {
                buf_cstr[b, ", "];
            };
        };
        buf_cstr[b, "] return["];
        buf_cstr[b, cstr_at[as_ty[ret].name]];
        buf_cstr[b, "]"];
        set as_ty[t].name = buf_cstr_copy[b];
        set G_closures_t  = ty_cons[t, G_closures_t];
        return t;
    };
}

mut G_ifaces_t: i64 = 0;

// an interface value (book 17.13): { self, table }, laid out like a closure.
// One type per interface declaration.
// fills a lasting cache: its allocations outlive the function being generated
export func ty_iface[decl: i64, name: i64, nlen: i64] return[i64] {
    fe_perm_begin[];
    expr r = ty_iface_perm_in[decl, name, nlen];
    fe_perm_end[];
    return r;
}

func ty_iface_perm_in[decl: i64, name: i64, nlen: i64] return[i64] {
    @unsafe {
        mut l: i64 = G_ifaces_t;
        limit[l != 0] {
            expr t = as_ty[l].a;
            if[as_ty[t].c == decl] {
                return t;
            };
            set l = as_ty[l].b;
        };
        expr t                             = fe_alloc[TYPE_SIZE];
        set deref[bitcast[t, rawptr], i64] = TY_IFACE;
        set as_ty[t].c                     = decl;
        set as_ty[t].bytes                 = 2 *% ty_psz[];
        set as_ty[t].align                 = ty_psz[];
        set as_ty[t].sigil                 = cstr_addr["@clo"];
        expr b                             = buf_new[32];
        buf_mem[b, name, nlen];
        set as_ty[t].name = buf_cstr_copy[b];
        set G_ifaces_t    = ty_cons[t, G_ifaces_t];
        return t;
    };
}

/*
 * ── mathematical types (book 2.2.3) ─────────────────────────────────────
 * vector / matrix / tensor are arrays with meaning: an array type of their
 * own (TC = 1 vector, 2 matrix, 3 tensor), the same layout, never
 * interchangeable with a plain array without `as`.
 */

/*
 * ── meta-types (book 1.1-1.8, 3.3.3) ────────────────────────────────────
 * A meta-type classifies concrete types; it is a valid type for checking
 * (a bound, a deduced return, a constraint on a binding) but never a
 * representation: nothing is laid out as a `num`.
 */

mut G_ty_sym: i64 = 0;

// fills a lasting cache: its allocations outlive the function being generated
export func ty_sym[] return[i64] {
    fe_perm_begin[];
    expr r = ty_sym_perm_in[];
    fe_perm_end[];
    return r;
}

func ty_sym_perm_in[] return[i64] {
    @unsafe {
        if[G_ty_sym == 0] {
            expr t                             = fe_alloc[TYPE_SIZE];
            set deref[bitcast[t, rawptr], i64] = TY_SYM;
            set as_ty[t].bytes                 = 0;
            set as_ty[t].align                 = 1;
            set as_ty[t].sigil                 = cstr_addr["void"];
            set as_ty[t].name                  = cstr_addr["sym"];
            set G_ty_sym                       = t;
        };
        return G_ty_sym;
    };
}

// list[T] (book 22.15.7): a compile-time array whose length is known only
// when the generator runs (count -1); it never reaches run time
// fills a lasting cache: its allocations outlive the function being generated
export func ty_list[elem: i64] return[i64] {
    fe_perm_begin[];
    expr r = ty_list_perm_in[elem];
    fe_perm_end[];
    return r;
}

func ty_list_perm_in[elem: i64] return[i64] {
    expr t  = ty_array[elem, 0 -% 1];
    expr nb = buf_new[32];
    buf_cstr[nb, "list["];
    buf_cstr[nb, cstr_at[as_ty[elem].name]];
    buf_cstr[nb, "]"];
    set as_ty[t].name  = buf_cstr_copy[nb];
    set as_ty[t].bytes = 0;
    return t;
}

mut G_ty_code: i64 = 0;

// code (book 22.4): the type of @ast { ... } and of a generator's result;
// it exists only at compile time
// fills a lasting cache: its allocations outlive the function being generated
export func ty_code[] return[i64] {
    fe_perm_begin[];
    expr r = ty_code_perm_in[];
    fe_perm_end[];
    return r;
}

func ty_code_perm_in[] return[i64] {
    @unsafe {
        if[G_ty_code == 0] {
            expr t                             = fe_alloc[TYPE_SIZE];
            set deref[bitcast[t, rawptr], i64] = TY_CODE;
            set as_ty[t].bytes                 = 0;
            set as_ty[t].align                 = 1;
            set as_ty[t].sigil                 = cstr_addr["void"];
            set as_ty[t].name                  = cstr_addr["code"];
            set G_ty_code                      = t;
        };
        return G_ty_code;
    };
}

// ── inferred error sets (book 23.4.3) ───────────────────────────────────
// T!_ gives the function a fresh anonymous union that grows while its body
// is checked: every error flowing into it (Err[...] or ?) adds its variants.

// the fixed types by number: sema reaches them through this one function
// (the seed caps a module's foreign calls)
export func ty_named[k: i64] return[i64] {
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

// shared state: reads of G_lhash from other modules
export func gget_G_lhash[] return[i64] {
    return G_lhash;
}
