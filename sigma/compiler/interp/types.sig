/*
 * compiler/interp/types — part of the SigScript interpreter (see interp.sig).
 */

use[cstr_addr, fe_alloc, fe_cstr_of, rt_memcpy from rt];
use[smap_get, smap_new, smap_put from util];
use[
    K_CHAR,
    K_F32,
    K_F64,
    K_FUNC,
    K_INTKW,
    K_OVERLAP,
    K_PACKED,
    K_PTR,
    K_VOID,
    K_VOLATILE,
    K_X,
    from sigma::compiler::interp::sigil_kw
];
use[
    G_nval,
    G_wn,
    G_wp,
    at8,
    at_c,
    cat_mem,
    eat,
    eat_kw,
    ib,
    ierr,
    put8,
    rdnum,
    want,
    want_word,
    word_is,
    word_kw,
    from sigma::compiler::interp::text
];

// ── types ───────────────────────────────────────────────────────────────

public const TK_INT: i64   = 1;
public const TK_FLT: i64   = 2;
public const TK_PTR: i64   = 3;
public const TK_ST: i64    = 4;
public const TK_ARR: i64   = 5;
public const TK_VOID: i64  = 6;
public const TK_NAMED: i64 = 7;

const TMAX: i64 = 262144;

export mut G_tk: i64     = 0; // kind
export mut G_tbits: i64  = 0; // INT / FLT bits
export mut G_tsg: i64    = 0; // INT signed
export mut G_tel: i64    = 0; // ARR element, NAMED target, PTR pointee (0: void / func)
mut G_tn: i64     = 0; // ARR count, ST field count
mut G_tf: i64     = 0; // ST field types (array)
export mut G_toff: i64   = 0; // ST field offsets (array)
mut G_tsz: i64    = 0; // size (after layout)
mut G_tal: i64    = 0; // alignment (after layout)
mut G_tlaid: i64  = 0; // 1 when laid out
mut G_tpk: i64    = 0; // ST: 1 packed (no padding), 2 overlap (every field at 0)
mut G_nt: i64     = 1;
mut G_tnames: i64 = 0;
export mut G_t_i64: i64  = 0;
export mut G_t_ptr: i64  = 0;

export func new_type[k: i64] return[i64] {
    if[G_nt >= TMAX] {
        ierr["too many types"];
    };
    expr t = G_nt;
    set G_nt += 1;
    put8[G_tk, t, k];
    return t;
}

func int_type[bits: i64, sg: i64] return[i64] {
    expr t = new_type[TK_INT];
    put8[G_tbits, t, bits];
    put8[G_tsg, t, sg];
    return t;
}

export func itypes_init[] {
    set G_tk     = fe_alloc[TMAX *% 8];
    set G_tbits  = fe_alloc[TMAX *% 8];
    set G_tsg    = fe_alloc[TMAX *% 8];
    set G_tel    = fe_alloc[TMAX *% 8];
    set G_tn     = fe_alloc[TMAX *% 8];
    set G_tf     = fe_alloc[TMAX *% 8];
    set G_toff   = fe_alloc[TMAX *% 8];
    set G_tsz    = fe_alloc[TMAX *% 8];
    set G_tal    = fe_alloc[TMAX *% 8];
    set G_tlaid  = fe_alloc[TMAX *% 8];
    set G_tpk    = fe_alloc[TMAX *% 8];
    set G_tnames = smap_new[];
    set G_t_i64  = int_type[64, 1];
    set G_t_ptr  = new_type[TK_PTR];
}

// the type a name stands for (through aliases)
export func tres[t0: i64] return[i64] {
    if[at8[G_tk, t0] != TK_NAMED] {
        return t0;
    };
    mut t: i64 = t0;
    mut n: i64 = 0;
    limit[at8[G_tk, t] == TK_NAMED][n +%= 1] {
        expr nx = at8[G_tel, t];
        if[nx == 0 || n > 1000] {
            ierr["a named type is used but never defined"];
        };
        set t = nx;
    };
    return t;
}

export func tkind[t: i64] return[i64] {
    return at8[G_tk, tres[t]];
}

export func align_up[v: i64, a: i64] return[i64] {
    if[a <= 1] {
        return v;
    };
    return (v +% a -% 1) & (0 -% a);
}

export func lay[t0: i64] {
    expr t = tres[t0];
    if[at8[G_tlaid, t] == 1] {
        return;
    };
    expr k      = at8[G_tk, t];
    mut sz: i64 = 8;
    mut al: i64 = 8;
    if[k == TK_INT || k == TK_FLT] {
        expr bits = at8[G_tbits, t];
        if[bits <= 8] {
            set sz = 1;
        } elif[bits <= 16] {
            set sz = 2;
        } elif[bits <= 32] {
            set sz = 4;
        } elif[bits <= 64] {
            set sz = 8;
        } else {
            set sz = ((bits +% 63) / 64) *% 8;
        };
        set al = sz;
        if[al > 16] {
            set al = 16;
        };
    } elif[k == TK_VOID] {
        set sz = 0;
        set al = 1;
    } elif[k == TK_ARR] {
        expr el = at8[G_tel, t];
        lay[el];
        set sz = tsize[el] *% at8[G_tn, t];
        set al = talign[el];
    } elif[k == TK_ST] {
        expr n      = at8[G_tn, t];
        expr fs     = at8[G_tf, t];
        expr offs   = fe_alloc[(n +% 1) *% 8];
        mut o: i64  = 0;
        mut ma: i64 = 1;
        mut i: i64  = 0;
        expr pk     = at8[G_tpk, t];
        limit[i < n][i +%= 1] {
            expr ft = at8[fs, i];
            lay[ft];
            mut fa: i64 = talign[ft];
            if[pk == 1] {
                set fa = 1;
            };
            if[pk == 2] {
                put8[offs, i, 0];
                if[tsize[ft] > o] {
                    set o = tsize[ft];
                };
            } else {
                set o = align_up[o, fa];
                put8[offs, i, o];
                set o +%= tsize[ft];
            };
            if[fa > ma] {
                set ma = fa;
            };
        };
        put8[G_toff, t, offs];
        set sz = align_up[o, ma];
        set al = ma;
    };
    put8[G_tsz, t, sz];
    put8[G_tal, t, al];
    put8[G_tlaid, t, 1];
}

export func tsize[t0: i64] return[i64] {
    expr t = tres[t0];
    lay[t];
    return at8[G_tsz, t];
}

export func talign[t0: i64] return[i64] {
    expr t = tres[t0];
    lay[t];
    return at8[G_tal, t];
}

// is a value of type t an aggregate (held as the address of its bytes)?
export func tagg[t: i64] return[i64] {
    expr k = tkind[t];
    if[k == TK_ST || k == TK_ARR] {
        return 1;
    };
    return 0;
}

export func named_type[p: i64, n: i64] return[i64] {
    expr key = fe_cstr_of[p, n];
    expr got = smap_get[G_tnames, key];
    if[got != 0] {
        return got;
    };
    expr t = new_type[TK_NAMED];
    smap_put[G_tnames, key, t];
    return t;
}

export func iparse_type[] return[i64] {
    if[eat[123] == 1] {
        // { T, ... }
        expr tmp   = fe_alloc[1024 *% 8];
        mut n: i64 = 0;
        if[eat[125] == 0] {
            limit {
                if[n >= 1024] {
                    ierr["a struct with over 1024 fields"];
                };
                put8[tmp, n, iparse_type[]];
                set n += 1;
                if[eat[44] == 0] {
                    break;
                };
            };
            want[125];
        };
        expr t  = new_type[TK_ST];
        expr fs = fe_alloc[(n +% 1) *% 8];
        rt_memcpy[fs, tmp, n *% 8];
        put8[G_tn, t, n];
        put8[G_tf, t, fs];
        return t;
    };
    if[eat[91] == 1] {
        // [T x N]
        expr el = iparse_type[];
        if[eat_kw[K_X] == 0] {
            ierr["expected 'x' in an array type"];
        };
        rdnum[];
        expr cnt = G_nval;
        want[93];
        expr t = new_type[TK_ARR];
        put8[G_tel, t, el];
        put8[G_tn, t, cnt];
        return t;
    };
    if[eat[64] == 1] {
        want_word[];
        return named_type[G_wp, G_wn];
    };
    want_word[];
    if[word_kw[] == K_VOLATILE] {
        return iparse_type[];
    };
    if[word_kw[] == K_PACKED || word_kw[] == K_OVERLAP] {
        mut pk: i64 = 1;
        if[word_kw[] == K_OVERLAP] {
            set pk = 2;
        };
        if[at_c[123] == 0] {
            ierr["expected '{' after packed / overlap"];
        };
        expr t = iparse_type[];
        put8[G_tpk, t, pk];
        return t;
    };
    if[word_kw[] == K_PTR] {
        want[40];
        expr t = new_type[TK_PTR];
        if[eat_kw[K_FUNC] == 0 && eat_kw[K_VOID] == 0] {
            put8[G_tel, t, iparse_type[]];
        };
        want[41];
        return t;
    };
    if[word_kw[] == K_VOID] {
        return new_type[TK_VOID];
    };
    if[word_kw[] == K_F64 || word_kw[] == K_F32] {
        expr t = new_type[TK_FLT];
        if[word_kw[] == K_F64] {
            put8[G_tbits, t, 64];
        } else {
            put8[G_tbits, t, 32];
        };
        return t;
    };
    if[word_kw[] == K_CHAR] {
        return int_type[32, 0];
    };
    if[word_is["bool"] == 1] {
        return int_type[1, 0];
    };
    if[word_kw[] == K_INTKW] {
        want[60];
        rdnum[];
        expr bits = G_nval;
        want[44];
        rdnum[];
        expr sg = G_nval;
        want[62];
        if[bits > 64] {
            ierr["integers wider than 64 bits are not supported by the interpreter yet"];
        };
        return int_type[bits, sg];
    };
    if[G_wn >= 2 && (ib[G_wp] == 105 || ib[G_wp] == 117)] {
        // i1 i8 u8 ... i128
        mut bits: i64 = 0;
        mut i: i64    = 1;
        limit[i < G_wn][i +%= 1] {
            expr c = ib[G_wp +% i];
            if[c < 48 || c > 57] {
                ierr[cat_mem["unknown type", G_wp, G_wn]];
            };
            set bits = bits *% 10 +% (c -% 48);
        };
        if[bits > 64] {
            ierr["integers wider than 64 bits are not supported by the interpreter yet"];
        };
        mut sg: i64 = 0;
        if[ib[G_wp] == 105 && bits > 1] {
            set sg = 1;
        };
        return int_type[bits, sg];
    };
    ierr[cat_mem["unsupported type", G_wp, G_wn]];
    return 0;
}

// ── values of a type ────────────────────────────────────────────────────

// v made a value of scalar type t: the low bits, sign- or zero-extended
export func norm[v: i64, t0: i64] return[i64] {
    expr t = tres[t0];
    if[at8[G_tk, t] != TK_INT] {
        if[at8[G_tk, t] == TK_FLT && at8[G_tbits, t] == 32] {
            return v & 4294967295;
        };
        return v;
    };
    expr bits = at8[G_tbits, t];
    if[bits >= 64] {
        return v;
    };
    if[at8[G_tsg, t] == 1] {
        return (v << (64 -% bits)) >> (64 -% bits);
    };
    return v & ((1 << bits) -% 1);
}

export func tbits_of[t0: i64] return[i64] {
    expr t = tres[t0];
    expr k = at8[G_tk, t];
    if[k == TK_INT || k == TK_FLT] {
        return at8[G_tbits, t];
    };
    return 64;
}

export func sext_bits[v: i64, bits: i64] return[i64] {
    if[bits >= 64] {
        return v;
    };
    return (v << (64 -% bits)) >> (64 -% bits);
}

export func zext_bits[v: i64, bits: i64] return[i64] {
    if[bits >= 64] {
        return v;
    };
    return v & ((1 << bits) -% 1);
}

// read / write a scalar of type t at p
export func mem_ld[p: i64, t0: i64] return[i64] {
    @unsafe {
        expr t = tres[t0];
        expr k = at8[G_tk, t];
        if[k == TK_PTR] {
            return deref[bitcast[p, rawptr], i64];
        };
        expr bits = at8[G_tbits, t];
        if[k == TK_FLT] {
            if[bits == 32] {
                return deref[bitcast[p, rawptr], u32] as i64;
            };
            return deref[bitcast[p, rawptr], i64];
        };
        expr sg = at8[G_tsg, t];
        if[bits <= 8] {
            if[sg == 1] {
                return deref[bitcast[p, rawptr], i8] as i64;
            };
            return norm[deref[bitcast[p, rawptr], u8] as i64, t];
        };
        if[bits <= 16] {
            if[sg == 1] {
                return deref[bitcast[p, rawptr], i16] as i64;
            };
            return deref[bitcast[p, rawptr], u16] as i64;
        };
        if[bits <= 32] {
            if[sg == 1] {
                return deref[bitcast[p, rawptr], i32] as i64;
            };
            return deref[bitcast[p, rawptr], u32] as i64;
        };
        return deref[bitcast[p, rawptr], i64];
    };
}

export func mem_st[p: i64, t0: i64, v: i64] {
    @unsafe {
        expr t        = tres[t0];
        expr k        = at8[G_tk, t];
        mut bits: i64 = 64;
        if[k == TK_INT || k == TK_FLT] {
            set bits = at8[G_tbits, t];
        };
        if[bits <= 8] {
            set deref[bitcast[p, rawptr], u8] = (v & 255) as u8;
        } elif[bits <= 16] {
            set deref[bitcast[p, rawptr], u16] = (v & 65535) as u16;
        } elif[bits <= 32] {
            set deref[bitcast[p, rawptr], u32] = (v & 4294967295) as u32;
        } else {
            set deref[bitcast[p, rawptr], i64] = v;
        };
    };
}

// ── floats (f32 values are their bits, f64 values theirs) ───────────────

export mut G_fs: i64 = 0; // 8 bytes of scratch for f32 conversions

export func to_f64[v: i64, t: i64] return[f64] {
    @unsafe {
        if[tbits_of[t] == 32] {
            set deref[bitcast[G_fs, rawptr], u32] = (v & 4294967295) as u32;
            return deref[bitcast[G_fs, rawptr], f32] as f64;
        };
        return bitcast[v, f64];
    };
}

export func of_f64[f: f64, t: i64] return[i64] {
    @unsafe {
        if[tbits_of[t] == 32] {
            set deref[bitcast[G_fs, rawptr], f32] = f as f32;
            return deref[bitcast[G_fs, rawptr], u32] as i64;
        };
        return bitcast[f, i64];
    };
}

// ── symbols ─────────────────────────────────────────────────────────────

public const SYM_FUNC: i64 = 1; // a function the sources define: value its index
public const SYM_DATA: i64 = 2; // data: value its address
public const SYM_ASM: i64  = 3; // an @asm function: value the line after its label

export const SMAX: i64 = 131072;

export mut G_syms: i64  = 0; // name -> symbol + 1
export mut G_sk: i64    = 0;
export mut G_sv: i64    = 0;
export mut G_sname: i64 = 0;
export mut G_ns: i64    = 0;

export func sym_find[p_text: cstr, n: i64] return[i64] {
    expr p = cstr_addr[p_text];
    return smap_get[G_syms, fe_cstr_of[p, n]] -% 1;
}

export func sym_add[p: i64, n: i64, k: i64, v: i64] return[i64] {
    expr key = fe_cstr_of[p, n];
    expr got = smap_get[G_syms, key];
    if[got != 0] {
        // a weak definition met again, or an @asm label of a function the
        // sources define: the first stays
        return got -% 1;
    };
    if[G_ns >= SMAX] {
        ierr["too many symbols"];
    };
    expr s = G_ns;
    set G_ns += 1;
    put8[G_sk, s, k];
    put8[G_sv, s, v];
    put8[G_sname, s, key];
    smap_put[G_syms, key, s +% 1];
    return s;
}

// ── functions ───────────────────────────────────────────────────────────

export const FMAX: i64             = 65536;
public const FPTR_BASE: i64 = 5764607523034234880; // 0x5000_0000_0000_0000

export mut G_fhdr: i64 = 0; // the header line of function i
export mut G_fdec: i64 = 0; // its decoded record, or 0
export mut G_fnm: i64  = 0; // its name (cstr)
export mut G_nf: i64   = 0;
