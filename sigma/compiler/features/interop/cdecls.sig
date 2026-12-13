/*
 * cdecls — C header import (book 26.4.3).
 *
 * sigcc (sigma/sigcc) parses the header and writes its declarations with
 * --emit-decls (the format is described in sigma/sigcc/decls.c); this
 * module reads that dump and writes the bindings as Sigma source, which the
 * driver parses as a module of its own:
 *   function prototype         -> foreign "C" { func name[...] return[T]; }
 *   struct / union definition  -> store (C layout; #[packed] honored)
 *   enum definition            -> store[enum, W] with its backing width
 *   global variable            -> foreign "C" { expr name: T; }
 *   object-like constant macro -> const NAME: i64 / f64
 *   enum constants             -> const NAME: i64 / u64
 *   function-like macro        -> skipped, W034
 * Types map through the table of book 26.2 in reverse: a pointer to char is
 * cstr, any other pointer rawptr; a struct or union passed by value is the
 * store defined for it. A declaration whose types have no mapping
 * (long double, an opaque struct by value) is skipped.
 *
 * The dump carries C's layout, so a store is laid out from the offsets the
 * compiler computed; where Sigma's own layout would differ (padding the C
 * types leave, a bitfield run) the store gets byte-array fillers, and a
 * store whose size or alignment would still differ is skipped.
 */

// the dump's lines: [start, length]
use[PH_WARNING, T_IDENT from defs];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_data,
    buf_int,
    buf_len,
    buf_mem,
    buf_new,
    byte_at,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_eq,
    cstr_len,
    fe_alloc,
    fe_cstr_of,
    fe_grow,
    mem_eq,
    range_is,
    read_file,
    str_of,
    from rt
];
use[zork_source_len, zork_source_text from sigma::zork::sources];
use[zork_report from sigma::zork::zork];
use[is_ident_char, lex_kw_find from sigma::compiler::infrastructure::lexer::scanner];
use[drv_thunk from sigma::compiler::driver::driver];
use[cat2, cat3, line_end, smap_get, smap_new, smap_put, vec_at, vec_len, vec_new, vec_push from util];
use[main_internc_names from sigma::compiler::core::hooks];

mut G_cd_lines: i64 = 0;
mut G_cd_nl: i64    = 0;
// the words of the line cd_split last read: [start, length]
mut G_cd_w: i64  = 0;
mut G_cd_nw: i64 = 0;
// tags: 8 qwords each: id text, id length, kind (1 struct, 2 union, 3 enum;
// +16 once named by a typedef), state (0 opaque, 1 defined, 2 skipped,
// 3 emitted), Sigma name, size, align (an enum: its backing type), line
mut G_cd_tags: i64    = 0;
mut G_cd_ntags: i64   = 0;
mut G_cd_tagcap: i64  = 0;
mut G_cd_types: i64   = 0; // buffer: the stores and type aliases
mut G_cd_funcs: i64   = 0; // buffer: the foreign block's declarations
mut G_cd_consts: i64  = 0; // buffer: const declarations
mut G_cd_internc: i64 = 0; // internc mode: only the functions the C defines
mut G_cd_seen: i64    = 0; // claimed names [text, length]
mut G_cd_seencap: i64 = 0;
mut G_cd_nseen: i64   = 0;
mut G_cd_src: i64     = 0; // where the use header sits (for W034)
mut G_cd_pos: i64     = 0;
mut G_cd_sz: i64      = 0; // cd_layout's result
mut G_cd_al: i64      = 0;
// the store being laid out
mut G_cd_fb: i64       = 0;
mut G_cd_cur: i64      = 0;
mut G_cd_maxal: i64    = 0;
mut G_cd_npad: i64     = 0;
mut G_cd_nbits: i64    = 0;
mut G_cd_nanon: i64    = 0;
mut G_cd_fail: i64     = 0;
mut G_cd_union: i64    = 0;
mut G_cd_nfuncs: i64   = 0; // buffer: foreign "sigcc" declarations of the C wrappers
mut G_cd_pre: i64      = 0; // buffer: #defines placed before the header's #include
mut G_cd_thunks: i64   = 0; // buffer: the wrappers' C
mut G_cd_nonative: i64 = 0; // 1: import no wrappers (they failed to compile)
mut G_cd_hname: i64    = 0; // the header being imported, and who imports it
mut G_cd_importer: i64 = 0;
// the C wrappers some header's thunk unit already defines, program-wide:
// two headers can expose one name (glibc's WIFEXITED is in both stdlib.h
// and sys/wait.h), and a second definition would clash at link time
mut G_cd_wrapped: i64 = 0; // smap: name -> 1
mut G_cd_pending: i64 = 0; // vec: names the last translation's thunks define
// the prefixes the importer reaches this header's module by: its stem, and
// its alias when the use has one (a name another prefix qualifies, as
// stdlib::WIFEXITED for sys/wait.h, is not this header's)
mut G_cd_mname: i64  = 0;
mut G_cd_aliasp: i64 = 0;
mut G_cd_aliasn: i64 = 0;
mut G_cd_units: i64  = 0; // a bitfield run's units: (byte, width)
mut G_cd_nunits: i64 = 0;

export func cd_index[src: i64, n: i64] {
    @unsafe {
        mut cap: i64   = 1024;
        set G_cd_lines = fe_alloc[cap *% 16];
        set G_cd_nl    = 0;
        mut i: i64     = 0;
        limit[i < n] {
            mut j: i64 = line_end[src, n, i];
            if[j > i] {
                if[G_cd_nl >= cap] {
                    set G_cd_lines = fe_grow[G_cd_lines, cap *% 16];
                    set cap        = cap *% 2;
                };
                set deref[bitcast[G_cd_lines +% G_cd_nl *% 16, rawptr], i64]      = src +% i;
                set deref[bitcast[G_cd_lines +% G_cd_nl *% 16 +% 8, rawptr], i64] = j -% i;
                set G_cd_nl += 1;
            };
            set i = j +% 1;
        };
    };
}

// splits line li into words (at most 16); the word count
export func cd_split[li: i64] return[i64] {
    @unsafe {
        expr p     = deref[bitcast[G_cd_lines +% li *% 16, rawptr], i64];
        expr n     = deref[bitcast[G_cd_lines +% li *% 16 +% 8, rawptr], i64];
        mut k: i64 = 0;
        mut i: i64 = 0;
        limit[i < n && k < 16] {
            limit[i < n && byte_at[p, i] == ' ' as i64][i +%= 1] {};
            if[i < n] {
                mut j: i64 = i;
                limit[j < n && byte_at[p, j] != ' ' as i64][j +%= 1] {};
                set deref[bitcast[G_cd_w +% k *% 16, rawptr], i64]      = p +% i;
                set deref[bitcast[G_cd_w +% k *% 16 +% 8, rawptr], i64] = j -% i;
                set k += 1;
                set i = j;
            };
        };
        set G_cd_nw = k;
        return k;
    };
}

export func cd_wp[i: i64] return[i64] {
    @unsafe {
        if[i >= G_cd_nw] {
            return 0;
        };
        return deref[bitcast[G_cd_w +% i *% 16, rawptr], i64];
    };
}

export func cd_wl[i: i64] return[i64] {
    @unsafe {
        if[i >= G_cd_nw] {
            return 0;
        };
        return deref[bitcast[G_cd_w +% i *% 16 +% 8, rawptr], i64];
    };
}

export func cd_weq[i: i64, s_text: cstr] return[i64] {
    if[i >= G_cd_nw] {
        return 0;
    };
    return range_is[cd_wp[i], cd_wl[i], s_text];
}

// the range starts with the C string s
export func cd_has[p: i64, n: i64, s_text: cstr] return[i64] {
    expr s: cstr = s_text;
    expr sl      = cstr_len[s];
    if[n < sl] {
        return 0;
    };
    return mem_eq[p, sl, s, sl];
}

// a signed decimal number
export func cd_atoi[p: i64, n: i64] return[i64] {
    mut i: i64   = 0;
    mut neg: i64 = 0;
    if[n > 0 && byte_of[p] == '-' as i64] {
        set neg = 1;
        set i   = 1;
    };
    mut v: i64 = 0;
    limit[i < n && byte_at[p, i] >= '0' as i64 && byte_at[p, i] <= '9' as i64][i +%= 1] {
        set v = v *% 10 +% byte_at[p, i] -% 48;
    };
    if[neg == 1] {
        return 0 -% v;
    };
    return v;
}

// the number after "key=" in the line's words from word 2 on, or 0 - 1
export func cd_keyval[key_text: cstr] return[i64] {
    expr key: cstr = key_text;
    expr kl        = cstr_len[key];
    mut i: i64     = 2;
    limit[i < G_cd_nw][i +%= 1] {
        if[cd_wl[i] > kl && mem_eq[cd_wp[i], kl, key, kl] == 1 && byte_at[cd_wp[i], kl] == '=' as i64] {
            return cd_atoi[cd_wp[i] +% kl +% 1, cd_wl[i] -% kl -% 1];
        };
    };
    return 0 -% 1;
}

export func cd_flag[key_text: cstr] return[i64] {
    mut i: i64 = 2;
    limit[i < G_cd_nw][i +%= 1] {
        if[cd_weq[i, key_text] == 1] {
            return 1;
        };
    };
    return 0;
}

// a C name Sigma can declare: not internal (_x), not a keyword
export func cd_name_ok[p: i64, n: i64] return[i64] {
    if[n == 0 || byte_of[p] == '_' as i64 || lex_kw_find[p, n] != T_IDENT] {
        return 0;
    };
    return 1;
}

export func cd_seen[p: i64, n: i64] return[i64] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < G_cd_nseen][i +%= 1] {
            if[mem_eq[deref[bitcast[G_cd_seen +% i *% 16, rawptr], i64], deref[bitcast[G_cd_seen +% i *% 16 +% 8, rawptr], i64], cstr_at[p], n] == 1] {
                return 1;
            };
        };
        return 0;
    };
}

// a name Sigma can bind and nothing has bound yet
export func cd_can_claim[p: i64, n: i64] return[i64] {
    if[cd_name_ok[p, n] == 0 || cd_seen[p, n] == 1] {
        return 0;
    };
    return 1;
}

export func cd_claim[p: i64, n: i64] return[i64] {
    @unsafe {
        if[cd_can_claim[p, n] == 0] {
            return 0;
        };
        if[G_cd_nseen >= G_cd_seencap] {
            set G_cd_seen    = fe_grow[G_cd_seen, G_cd_seencap *% 16];
            set G_cd_seencap = G_cd_seencap *% 2;
        };
        set deref[bitcast[G_cd_seen +% G_cd_nseen *% 16, rawptr], i64]      = p;
        set deref[bitcast[G_cd_seen +% G_cd_nseen *% 16 +% 8, rawptr], i64] = n;
        set G_cd_nseen += 1;
        return 1;
    };
}

// ── tags ────────────────────────────────────────────────────────────────

export func cd_tag_find[p: i64, n: i64] return[i64] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < G_cd_ntags][i +%= 1] {
            if[mem_eq[deref[bitcast[G_cd_tags +% i *% 64, rawptr], i64], deref[bitcast[G_cd_tags +% i *% 64 +% 8, rawptr], i64], cstr_at[p], n] == 1] {
                return i;
            };
        };
        return 0 -% 1;
    };
}

// the Sigma name of a tag: its id, or _anonN for $N, with a trailing _
// when the id is a keyword
export func cd_tag_name[p: i64, n: i64] return[i64] {
    if[byte_of[p] == '$' as i64] {
        expr b = buf_new[16];
        buf_cstr[b, "_anon"];
        buf_mem[b, p +% 1, n -% 1];
        return buf_cstr_copy[b];
    };
    if[lex_kw_find[p, n] != T_IDENT] {
        expr b2 = buf_new[n +% 2];
        buf_mem[b2, p, n];
        buf_byte[b2, 95];
        return buf_cstr_copy[b2];
    };
    return fe_cstr_of[p, n];
}

export func cd_tag_add[p: i64, n: i64, kind: i64] return[i64] {
    @unsafe {
        expr f = cd_tag_find[p, n];
        if[f >= 0] {
            return f;
        };
        if[G_cd_ntags >= G_cd_tagcap] {
            set G_cd_tags   = fe_grow[G_cd_tags, G_cd_tagcap *% 64];
            set G_cd_tagcap = G_cd_tagcap *% 2;
        };
        expr e                                   = G_cd_tags +% G_cd_ntags *% 64;
        set deref[bitcast[e, rawptr], i64]       = p;
        set deref[bitcast[e +% 8, rawptr], i64]  = n;
        set deref[bitcast[e +% 16, rawptr], i64] = kind;
        set deref[bitcast[e +% 32, rawptr], i64] = cd_tag_name[p, n];
        set G_cd_ntags += 1;
        return G_cd_ntags -% 1;
    };
}

// the tag a type spelling struct(id) / union(id) / enum(id) names
export func cd_type_tag[p: i64, n: i64] return[i64] {
    mut o: i64 = 0;
    if[cd_has[p, n, "struct("] == 1] {
        set o = 7;
    } elif[cd_has[p, n, "union("] == 1] {
        set o = 6;
    } elif[cd_has[p, n, "enum("] == 1] {
        set o = 5;
    } else {
        return 0 -% 1;
    };
    return cd_tag_find[p +% o, n -% o -% 1];
}

// ── types ───────────────────────────────────────────────────────────────

// the Sigma type of a C type spelling, or 0 outside the table (book 26.2)
export func cd_map[p: i64, n: i64] return[i64] {
    @unsafe {
        if[cd_has[p, n, "ptr("] == 1] {
            if[range_is[p +% 4, n -% 5, "char"] == 1 || range_is[p +% 4, n -% 5, "i8"] == 1] {
                return cstr_addr["cstr"];
            };
            return cstr_addr["rawptr"];
        };
        if[cd_has[p, n, "arr("] == 1] {
            mut c: i64 = 4;
            limit[c < n && byte_at[p, c] != ',' as i64][c +%= 1] {};
            mut inner: i64 = cd_map[p +% c +% 1, n -% c -% 2];
            if[inner == 0] {
                return 0;
            };
            if[cstr_eq[inner, "cstr"] == 1] {
                // an array of char pointers: raw pointers have a C mapping
                set inner = cstr_addr["rawptr"];
            };
            expr b = buf_new[64];
            buf_cstr[b, "array["];
            buf_cstr[b, cstr_at[inner]];
            buf_cstr[b, ", "];
            buf_mem[b, p +% 4, c -% 4];
            buf_byte[b, 93];
            return buf_cstr_copy[b];
        };
        if[range_is[p, n, "void"] == 1] { return cstr_addr["void"]; };
        if[range_is[p, n, "bool"] == 1] { return cstr_addr["bool"]; };
        if[range_is[p, n, "char"] == 1] { return cstr_addr["i8"]; };
        if[range_is[p, n, "i8"] == 1] { return cstr_addr["i8"]; };
        if[range_is[p, n, "u8"] == 1] { return cstr_addr["u8"]; };
        if[range_is[p, n, "i16"] == 1] { return cstr_addr["i16"]; };
        if[range_is[p, n, "u16"] == 1] { return cstr_addr["u16"]; };
        if[range_is[p, n, "i32"] == 1] { return cstr_addr["i32"]; };
        if[range_is[p, n, "u32"] == 1] { return cstr_addr["u32"]; };
        if[range_is[p, n, "i64"] == 1] { return cstr_addr["i64"]; };
        if[range_is[p, n, "u64"] == 1] { return cstr_addr["u64"]; };
        if[range_is[p, n, "f32"] == 1] { return cstr_addr["f32"]; };
        if[range_is[p, n, "f64"] == 1] { return cstr_addr["f64"]; };
        expr ti = cd_type_tag[p, n];
        if[ti < 0] {
            return 0;
        };
        expr e = G_cd_tags +% ti *% 64;
        if[deref[bitcast[e +% 16, rawptr], i64] % 16 == 3] {
            // an enum: its type when one was written, else its backing integer
            if[deref[bitcast[e +% 24, rawptr], i64] == 3] {
                return deref[bitcast[e +% 32, rawptr], i64];
            };
            return deref[bitcast[e +% 48, rawptr], i64];
        };
        if[G_cd_internc == 1] {
            return 0;
        };
        if[deref[bitcast[e +% 24, rawptr], i64] == 1] {
            cd_emit_tag[ti];
        };
        if[deref[bitcast[e +% 24, rawptr], i64] == 3] {
            return deref[bitcast[e +% 32, rawptr], i64];
        };
        return 0;
    };
}

// is s a C type of one byte?
func is_byte_sized_c_type[s: str] return[i64] {
    return match s {
        "bool" => 1,
        "char" => 1,
        "i8" => 1,
        "u8" => 1,
        _ => 0,
    };
}

// the size and alignment of a C type spelling in G_cd_sz / G_cd_al; 0 when
// it is not known
export func cd_layout[p: i64, n: i64] return[i64] {
    @unsafe {
        if[cd_has[p, n, "ptr("] == 1] {
            set G_cd_sz = 8;
            set G_cd_al = 8;
            return 1;
        };
        if[cd_has[p, n, "arr("] == 1] {
            mut c: i64 = 4;
            limit[c < n && byte_at[p, c] != ',' as i64][c +%= 1] {};
            expr cnt = cd_atoi[p +% 4, c -% 4];
            if[cd_layout[p +% c +% 1, n -% c -% 2] == 0] {
                return 0;
            };
            set G_cd_sz = G_cd_sz *% cnt;
            return 1;
        };
        if[is_byte_sized_c_type[str_of[p, n]] == 1] {
            set G_cd_sz = 1;
            set G_cd_al = 1;
            return 1;
        };
        if[range_is[p, n, "i16"] == 1 || range_is[p, n, "u16"] == 1] {
            set G_cd_sz = 2;
            set G_cd_al = 2;
            return 1;
        };
        if[range_is[p, n, "i32"] == 1 || range_is[p, n, "u32"] == 1 || range_is[p, n, "f32"] == 1] {
            set G_cd_sz = 4;
            set G_cd_al = 4;
            return 1;
        };
        if[range_is[p, n, "i64"] == 1 || range_is[p, n, "u64"] == 1 || range_is[p, n, "f64"] == 1] {
            set G_cd_sz = 8;
            set G_cd_al = 8;
            return 1;
        };
        expr ti = cd_type_tag[p, n];
        if[ti < 0] {
            return 0;
        };
        expr e = G_cd_tags +% ti *% 64;
        if[deref[bitcast[e +% 16, rawptr], i64] % 16 == 3] {
            expr btype = deref[bitcast[e +% 48, rawptr], i64];
            if[cstr_eq[btype, "i8"] == 1 || cstr_eq[btype, "u8"] == 1] {
                set G_cd_sz = 1;
                set G_cd_al = 1;
            } elif[cstr_eq[btype, "i16"] == 1 || cstr_eq[btype, "u16"] == 1] {
                set G_cd_sz = 2;
                set G_cd_al = 2;
            } elif[cstr_eq[btype, "i32"] == 1 || cstr_eq[btype, "u32"] == 1] {
                set G_cd_sz = 4;
                set G_cd_al = 4;
            } elif[cstr_eq[btype, "i64"] == 1 || cstr_eq[btype, "u64"] == 1] {
                set G_cd_sz = 8;
                set G_cd_al = 8;
            } else {
                return 0;
            };
            return 1;
        };
        if[deref[bitcast[e +% 24, rawptr], i64] != 3] {
            return 0;
        };
        set G_cd_sz = deref[bitcast[e +% 40, rawptr], i64];
        set G_cd_al = deref[bitcast[e +% 48, rawptr], i64];
        return 1;
    };
}

// ── stores ──────────────────────────────────────────────────────────────

// one field at byte off, size sz, alignment al (a packed store passes 1):
// a filler up to off when C left room Sigma's layout would not
export func cd_place[name: i64, t: i64, off: i64, sz: i64, al: i64] {
    if[G_cd_fail == 1] {
        return;
    };
    if[G_cd_union == 1] {
        if[off != 0] {
            set G_cd_fail = 1;
            return;
        };
    } else {
        if[off < G_cd_cur] {
            set G_cd_fail = 1;
            return;
        };
        expr nat = (G_cd_cur +% al -% 1) / al *% al;
        if[off < nat] {
            set G_cd_fail = 1;
            return;
        };
        if[off > nat] {
            buf_cstr[G_cd_fb, "    mut _pad"];
            buf_int[G_cd_fb, G_cd_npad];
            buf_cstr[G_cd_fb, ": array[u8, "];
            buf_int[G_cd_fb, off -% G_cd_cur];
            buf_cstr[G_cd_fb, "];\n"];
            set G_cd_npad += 1;
            if[(off +% al -% 1) / al *% al != off] {
                set G_cd_fail = 1;
                return;
            };
        };
    };
    buf_cstr[G_cd_fb, "    mut "];
    buf_cstr[G_cd_fb, cstr_at[name]];
    buf_cstr[G_cd_fb, ": "];
    buf_cstr[G_cd_fb, cstr_at[t]];
    buf_cstr[G_cd_fb, ";\n"];
    if[G_cd_union == 1] {
        if[sz > G_cd_cur] {
            set G_cd_cur = sz;
        };
    } else {
        set G_cd_cur = off +% sz;
    };
    if[al > G_cd_maxal] {
        set G_cd_maxal = al;
    };
}

// the Sigma name of a field: _anonN when the member has none
export func cd_fname[p: i64, n: i64] return[i64] {
    if[n == 1 && byte_of[p] == '-' as i64] {
        expr b = buf_new[16];
        buf_cstr[b, "_anon"];
        buf_int[b, G_cd_nanon];
        set G_cd_nanon += 1;
        return buf_cstr_copy[b];
    };
    if[lex_kw_find[p, n] != T_IDENT] {
        expr b2 = buf_new[n +% 2];
        buf_mem[b2, p, n];
        buf_byte[b2, 95];
        return buf_cstr_copy[b2];
    };
    return fe_cstr_of[p, n];
}

// emits tag ti (a struct or union in state 1) as a store, once every store
// it holds by value is emitted; state 3 when it is, 2 when its layout
// cannot be a Sigma store
export func cd_emit_tag[ti: i64] {
    @unsafe {
        expr e = G_cd_tags +% ti *% 64;
        if[deref[bitcast[e +% 24, rawptr], i64] != 1] {
            return;
        };
        set deref[bitcast[e +% 24, rawptr], i64] = 2;
        expr li0                                 = deref[bitcast[e +% 56, rawptr], i64];
        expr csize                               = deref[bitcast[e +% 40, rawptr], i64];
        expr calign                              = deref[bitcast[e +% 48, rawptr], i64];
        cd_split[li0];
        expr isun = cd_weq[0, "union"];
        expr pk   = cd_flag["packed"];
        // the stores held by value first: they use the same scratch state
        mut li: i64 = li0 +% 1;
        limit[li < G_cd_nl][li +%= 1] {
            cd_split[li];
            if[cd_weq[0, "end"] == 1] {
                break;
            };
            if[cd_has[cd_wp[2], cd_wl[2], "arr(0,"] == 0 && cd_map[cd_wp[2], cd_wl[2]] == 0] {
                return;
            };
        };
        set G_cd_fb    = buf_new[256];
        set G_cd_cur   = 0;
        set G_cd_maxal = 1;
        set G_cd_npad  = 0;
        set G_cd_nbits = 0;
        set G_cd_nanon = 0;
        set G_cd_fail  = 0;
        set G_cd_union = isun;
        mut nf: i64    = 0;
        set li         = li0 +% 1;
        limit[li < G_cd_nl && G_cd_fail == 0][li +%= 1] {
            cd_split[li];
            if[cd_weq[0, "end"] == 1] {
                break;
            };
            expr tp = cd_wp[2];
            expr tn = cd_wl[2];
            if[cd_weq[4, "bits"] == 1] {
                // a run of bitfields: storage over the bytes they use
                set G_cd_nunits = 0;
                mut lo: i64     = 0 -% 1;
                mut hi: i64     = 0;
                mut unit: i64   = 0;
                mut j: i64      = li;
                limit[j < G_cd_nl][j +%= 1] {
                    cd_split[j];
                    if[cd_weq[0, "field"] == 0 || cd_weq[4, "bits"] == 0] {
                        break;
                    };
                    expr bpos = cd_atoi[cd_wp[3], cd_wl[3]] *% 8 +% cd_atoi[cd_wp[5], cd_wl[5]];
                    expr top  = bpos +% cd_atoi[cd_wp[6], cd_wl[6]];
                    if[lo < 0 || bpos < lo] {
                        set lo = bpos;
                    };
                    if[top > hi] {
                        set hi = top;
                    };
                    if[cd_layout[cd_wp[2], cd_wl[2]] == 1] {
                        if[unit == 0] {
                            set unit = G_cd_sz;
                        };
                        expr uoff = cd_atoi[cd_wp[3], cd_wl[3]];
                        if[G_cd_nunits < 16 && (G_cd_nunits == 0 || deref[bitcast[G_cd_units +% (G_cd_nunits -% 1) *% 16, rawptr], i64] != uoff)] {
                            set deref[bitcast[G_cd_units +% G_cd_nunits *% 16, rawptr], i64]      = uoff;
                            set deref[bitcast[G_cd_units +% G_cd_nunits *% 16 +% 8, rawptr], i64] = G_cd_sz;
                            set G_cd_nunits += 1;
                        };
                    };
                };
                // the next member bounds how far the unit may be widened
                mut maxto: i64 = csize;
                if[j < G_cd_nl] {
                    cd_split[j];
                    if[cd_weq[0, "field"] == 1 && G_cd_union == 0] {
                        set maxto = cd_atoi[cd_wp[3], cd_wl[3]];
                    };
                };
                mut rlo: i64 = lo / 8;
                mut rhi: i64 = (hi +% 7) / 8;
                if[unit > 0 && rlo % unit == 0 && rlo +% unit > rhi && rlo +% unit <= maxto] {
                    set rhi = rlo +% unit;
                };
                expr width  = rhi -% rlo;
                mut bt: i64 = 0;
                if[width == 1] {
                    set bt = cstr_addr["u8"];
                } elif[width == 2 && (rlo % 2 == 0 || pk == 1)] {
                    set bt = cstr_addr["u16"];
                } elif[width == 4 && (rlo % 4 == 0 || pk == 1)] {
                    set bt = cstr_addr["u32"];
                } elif[width == 8 && (rlo % 8 == 0 || pk == 1)] {
                    set bt = cstr_addr["u64"];
                };
                mut bal: i64 = width;
                if[bt == 0 && pk == 0 && G_cd_nunits > 0] {
                    // the units follow each other: one integer for each
                    mut u: i64 = 0;
                    limit[u < G_cd_nunits][u +%= 1] {
                        expr uo2    = deref[bitcast[G_cd_units +% u *% 16, rawptr], i64];
                        expr us2    = deref[bitcast[G_cd_units +% u *% 16 +% 8, rawptr], i64];
                        mut ut: i64 = 0;
                        if[us2 == 1] { set ut = cstr_addr["u8"]; };
                        if[us2 == 2] { set ut = cstr_addr["u16"]; };
                        if[us2 == 4] { set ut = cstr_addr["u32"]; };
                        if[us2 == 8] { set ut = cstr_addr["u64"]; };
                        if[ut == 0] {
                            set G_cd_fail = 1;
                        } else {
                            expr bn2 = buf_new[16];
                            buf_cstr[bn2, "_bits"];
                            buf_int[bn2, G_cd_nbits];
                            set G_cd_nbits += 1;
                            cd_place[buf_cstr_copy[bn2], ut, uo2, us2, us2];
                        };
                    };
                } else {
                    if[bt == 0] {
                        expr bb = buf_new[32];
                        buf_cstr[bb, "array[u8, "];
                        buf_int[bb, width];
                        buf_byte[bb, 93];
                        set bt  = buf_cstr_copy[bb];
                        set bal = 1;
                    };
                    if[pk == 1 && bal > 1] {
                        set bal = 1;
                    };
                    expr bn = buf_new[16];
                    buf_cstr[bn, "_bits"];
                    buf_int[bn, G_cd_nbits];
                    set G_cd_nbits += 1;
                    cd_place[buf_cstr_copy[bn], bt, rlo, width, bal];
                };
                set nf += 1;
                set li = j -% 1;
            } elif[cd_has[tp, tn, "arr(0,"] == 0] {
                expr ft = cd_map[tp, tn];
                if[cd_layout[tp, tn] == 0] {
                    set G_cd_fail = 1;
                } else {
                    mut fal: i64 = G_cd_al;
                    if[pk == 1] {
                        set fal = 1;
                    };
                    cd_place[cd_fname[cd_wp[1], cd_wl[1]], ft, cd_atoi[cd_wp[3], cd_wl[3]], G_cd_sz, fal];
                    set nf += 1;
                };
            };
        };
        if[G_cd_fail == 1 || nf == 0] {
            return;
        };
        mut sal: i64 = G_cd_maxal;
        if[pk == 1] {
            set sal = 1;
        };
        if[sal != calign || (G_cd_cur +% sal -% 1) / sal *% sal > csize] {
            return;
        };
        if[(G_cd_cur +% sal -% 1) / sal *% sal < csize] {
            buf_cstr[G_cd_fb, "    mut _pad"];
            buf_int[G_cd_fb, G_cd_npad];
            buf_cstr[G_cd_fb, ": array[u8, "];
            buf_int[G_cd_fb, csize -% G_cd_cur];
            buf_cstr[G_cd_fb, "];\n"];
        };
        if[pk == 1] {
            buf_cstr[G_cd_types, "#[packed]\n"];
        };
        buf_cstr[G_cd_types, "store"];
        if[isun == 1] {
            buf_cstr[G_cd_types, "[union]"];
        };
        buf_cstr[G_cd_types, " "];
        buf_cstr[G_cd_types, cstr_at[deref[bitcast[e +% 32, rawptr], i64]]];
        buf_cstr[G_cd_types, " {\n"];
        buf_mem[G_cd_types, buf_data[G_cd_fb], buf_len[G_cd_fb]];
        buf_cstr[G_cd_types, "}\n"];
        set deref[bitcast[e +% 24, rawptr], i64] = 3;
    };
}

// enum ID backing, with the constants and their exact values that follow it (line li)
export func cd_emit_enum[ti: i64, li: i64] {
    @unsafe {
        expr e        = G_cd_tags +% ti *% 64;
        expr nm: cstr = cstr_at[deref[bitcast[e +% 32, rawptr], i64]];
        if[cd_name_ok[cstr_addr[nm], cstr_len[nm]] == 0] {
            return;
        };
        mut count: i64 = 0;
        expr vb        = buf_new[64];
        mut j: i64     = li +% 1;
        limit[j < G_cd_nl][j +%= 1] {
            cd_split[j];
            if[cd_weq[0, "enumconst"] == 0 || cd_type_tag[cd_wp[2], cd_wl[2]] != ti] {
                break;
            };
            buf_mem[vb, cd_wp[1], cd_wl[1]];
            buf_cstr[vb, " = "];
            expr backing = deref[bitcast[e +% 48, rawptr], i64];
            if[cstr_eq[backing, "u64"] == 1] {
                buf_mem[vb, cd_wp[3], cd_wl[3]];
            } else {
                buf_int[vb, cd_atoi[cd_wp[3], cd_wl[3]]];
            };
            buf_cstr[vb, ";\n"];
            set count += 1;
        };
        if[count > 0] {
            buf_cstr[G_cd_types, "#[c_enum]\n"];
            buf_cstr[G_cd_types, "store[enum, "];
            buf_cstr[G_cd_types, cstr_at[deref[bitcast[e +% 48, rawptr], i64]]];
            buf_cstr[G_cd_types, "] "];
            buf_cstr[G_cd_types, nm];
            buf_cstr[G_cd_types, " {\n"];
            buf_mem[G_cd_types, buf_data[vb], buf_len[vb]];
            buf_cstr[G_cd_types, "}\n"];
        } else {
            buf_cstr[G_cd_types, "type "];
            buf_cstr[G_cd_types, nm];
            buf_cstr[G_cd_types, " = "];
            buf_cstr[G_cd_types, cstr_at[deref[bitcast[e +% 48, rawptr], i64]]];
            buf_cstr[G_cd_types, ";\n"];
        };
        set deref[bitcast[e +% 24, rawptr], i64] = 3;
    };
}

// ── functions, variables, constants ─────────────────────────────────────

// the C spelling of a type, to write a wrapper in C; 0 when it has none
// (a pointer to anything without one is void *)
export func cd_ctype[p: i64, n: i64] return[i64] {
    @unsafe {
        if[cd_has[p, n, "ptr("] == 1] {
            mut ci: i64 = 0;
            if[cd_has[p +% 4, n -% 5, "fn("] == 0] {
                set ci = cd_ctype[p +% 4, n -% 5];
            };
            if[ci == 0 || cstr_eq[ci, "void"] == 1] {
                return cstr_addr["void *"];
            };
            return cstr_addr[cat2[cstr_at[ci], " *"]];
        };
        if[range_is[p, n, "void"] == 1] { return cstr_addr["void"]; };
        if[range_is[p, n, "bool"] == 1] { return cstr_addr["_Bool"]; };
        if[range_is[p, n, "char"] == 1] { return cstr_addr["char"]; };
        if[range_is[p, n, "i8"] == 1] { return cstr_addr["signed char"]; };
        if[range_is[p, n, "u8"] == 1] { return cstr_addr["unsigned char"]; };
        if[range_is[p, n, "i16"] == 1] { return cstr_addr["short"]; };
        if[range_is[p, n, "u16"] == 1] { return cstr_addr["unsigned short"]; };
        if[range_is[p, n, "i32"] == 1] { return cstr_addr["int"]; };
        if[range_is[p, n, "u32"] == 1] { return cstr_addr["unsigned"]; };
        if[range_is[p, n, "i64"] == 1] { return cstr_addr["long"]; };
        if[range_is[p, n, "u64"] == 1] { return cstr_addr["unsigned long"]; };
        if[range_is[p, n, "f32"] == 1] { return cstr_addr["float"]; };
        if[range_is[p, n, "f64"] == 1] { return cstr_addr["double"]; };
        expr ti = cd_type_tag[p, n];
        if[ti < 0 || byte_of[deref[bitcast[G_cd_tags +% ti *% 64, rawptr], i64]] == '$' as i64] {
            return 0;
        };
        expr e        = G_cd_tags +% ti *% 64;
        expr id: cstr = cstr_at[fe_cstr_of[deref[bitcast[e, rawptr], i64], deref[bitcast[e +% 8, rawptr], i64]]];
        if[deref[bitcast[e +% 16, rawptr], i64] % 16 == 3] {
            expr btype = deref[bitcast[e +% 48, rawptr], i64];
            if[cstr_eq[btype, "i8"] == 1] { return cstr_addr["signed char"]; };
            if[cstr_eq[btype, "u8"] == 1] { return cstr_addr["unsigned char"]; };
            if[cstr_eq[btype, "i16"] == 1] { return cstr_addr["short"]; };
            if[cstr_eq[btype, "u16"] == 1] { return cstr_addr["unsigned short"]; };
            if[cstr_eq[btype, "i32"] == 1] { return cstr_addr["int"]; };
            if[cstr_eq[btype, "u32"] == 1] { return cstr_addr["unsigned"]; };
            if[cstr_eq[btype, "i64"] == 1] { return cstr_addr["long"]; };
            if[cstr_eq[btype, "u64"] == 1] { return cstr_addr["unsigned long"]; };
            return 0;
        };
        if[cd_has[p, n, "union("] == 1] {
            return cstr_addr[cat2["union ", id]];
        };
        return cstr_addr[cat2["struct ", id]];
    };
}

/*
 * func NAME fn(R,P...): a foreign func, when every type maps. Mode 1 is a C
 * function the header defines static or inline: sigcc compiles a wrapper
 * the function's own name for it; the module declares it foreign "sigcc", so
 * calls need no unsafe marking. Mode 2 is a function-like macro, whose
 * parameter types the caller has chosen (see cd_macro_thunk).
 */
export func cd_func[np: i64, nn: i64, tp: i64, tn: i64, mode_: i64] {
    expr pb        = buf_new[128];
    expr ab        = buf_new[64];
    expr cb        = buf_new[128];
    mut count: i64 = 0;
    mut rt: i64    = 0;
    mut rct: i64   = 0;
    mut depth: i64 = 0;
    mut idx: i64   = 0;
    mut s: i64     = 3;
    expr last      = tn -% 1;
    mut i: i64     = 3;
    limit[i <= last][i +%= 1] {
        mut c: i64 = 41;
        if[i < last] {
            set c = byte_at[tp, i];
        };
        if[c == 40] {
            set depth += 1;
        } elif[c == 41 && i < last] {
            set depth -= 1;
        } elif[depth == 0 && (c == 44 || i == last)] {
            if[idx == 0] {
                set rt  = cd_map[tp +% s, i -% s];
                set rct = cd_ctype[tp +% s, i -% s];
                if[rt == 0] {
                    return;
                };
            } elif[range_is[tp +% s, i -% s, "..."] == 1] {
                if[mode_ != 0] {
                    return;
                };
                if[count > 0] {
                    buf_cstr[pb, ", "];
                };
                buf_cstr[pb, "..."];
                set count += 1;
            } else {
                expr pt = cd_map[tp +% s, i -% s];
                if[pt == 0 || cstr_eq[pt, "void"] == 1] {
                    return;
                };
                if[count > 0] {
                    buf_cstr[pb, ", "];
                    buf_cstr[ab, ", "];
                    buf_cstr[cb, ", "];
                };
                buf_cstr[pb, "p"];
                buf_int[pb, count];
                buf_cstr[pb, ": "];
                buf_cstr[pb, cstr_at[pt]];
                buf_cstr[ab, "p"];
                buf_int[ab, count];
                if[mode_ != 0] {
                    expr pct: cstr = cstr_at[cd_ctype[tp +% s, i -% s]];
                    if[pct == null] {
                        return;
                    };
                    buf_cstr[cb, pct];
                    buf_cstr[cb, " p"];
                    buf_int[cb, count];
                };
                set count += 1;
            };
            set idx += 1;
            set s = i +% 1;
        };
    };
    if[cd_claim[np, nn] == 0] {
        return;
    };
    if[mode_ == 0 || mode_ == 3] {
        // mode 3: a function an internc block of the program defines
        mut tb: i64 = G_cd_funcs;
        if[mode_ == 3] {
            set tb = G_cd_nfuncs;
        };
        buf_cstr[tb, "    func "];
        buf_mem[tb, np, nn];
        buf_byte[tb, 91];
        buf_mem[tb, buf_data[pb], buf_len[pb]];
        buf_byte[tb, 93];
        if[cstr_eq[rt, "void"] == 0] {
            buf_cstr[tb, " return["];
            buf_cstr[tb, cstr_at[rt]];
            buf_byte[tb, 93];
        };
        buf_cstr[tb, ";\n"];
        return;
    };
    if[rct == 0] {
        return;
    };
    /*
     * foreign "sigcc" { func NAME[...]; }: the wrapper has the function's own
     * name, so the header's static function is renamed NAME__orig for the
     * wrapper's translation unit (a macro needs no renaming; the name in
     * parentheses keeps it from expanding)
     */
    expr rsig = buf_new[32];
    if[cstr_eq[rt, "void"] == 0] {
        buf_cstr[rsig, " return["];
        buf_cstr[rsig, cstr_at[rt]];
        buf_byte[rsig, 93];
    };
    buf_cstr[G_cd_nfuncs, "    func "];
    buf_mem[G_cd_nfuncs, np, nn];
    buf_byte[G_cd_nfuncs, 91];
    buf_mem[G_cd_nfuncs, buf_data[pb], buf_len[pb]];
    buf_byte[G_cd_nfuncs, 93];
    buf_mem[G_cd_nfuncs, buf_data[rsig], buf_len[rsig]];
    buf_cstr[G_cd_nfuncs, ";\n"];
    // an earlier header's unit already defines this wrapper: declare it only
    expr wname = fe_cstr_of[np, nn];
    if[G_cd_wrapped != 0 && smap_get[G_cd_wrapped, wname] != 0] {
        return;
    };
    vec_push[G_cd_pending, cstr_at[wname]];
    if[mode_ == 1] {
        buf_cstr[G_cd_pre, "#define "];
        buf_mem[G_cd_pre, np, nn];
        buf_byte[G_cd_pre, 32];
        buf_mem[G_cd_pre, np, nn];
        buf_cstr[G_cd_pre, "__orig\n"];
        buf_cstr[G_cd_thunks, "#undef "];
        buf_mem[G_cd_thunks, np, nn];
        buf_byte[G_cd_thunks, 10];
    };
    buf_cstr[G_cd_thunks, cstr_at[rct]];
    buf_cstr[G_cd_thunks, " ("];
    buf_mem[G_cd_thunks, np, nn];
    buf_cstr[G_cd_thunks, ")("];
    if[count == 0] {
        buf_cstr[G_cd_thunks, "void"];
    };
    buf_mem[G_cd_thunks, buf_data[cb], buf_len[cb]];
    buf_cstr[G_cd_thunks, ") { "];
    if[cstr_eq[rt, "void"] == 0] {
        buf_cstr[G_cd_thunks, "return "];
    };
    buf_mem[G_cd_thunks, np, nn];
    if[mode_ == 1] {
        buf_cstr[G_cd_thunks, "__orig"];
    };
    buf_byte[G_cd_thunks, 40];
    buf_mem[G_cd_thunks, buf_data[ab], buf_len[ab]];
    buf_cstr[G_cd_thunks, "); }\n"];
}

export func cd_float_ok[p: i64, n: i64] return[i64] {
    mut dot: i64 = 0;
    mut i: i64   = 0;
    limit[i < n][i +%= 1] {
        expr c = byte_at[p, i];
        if[c == 46] {
            if[i == 0 || i +% 1 >= n || byte_of[p +% i +% 1] < '0' as i64 || byte_of[p +% i +% 1] > '9' as i64] {
                return 0;
            };
            set dot = 1;
        } elif[(c < 48 || c > 57) && c != 101 && c != 69 && c != 43 && c != 45] {
            return 0;
        };
    };
    return dot;
}

/*
 * does the identifier p[n] occur in the source of the module that imports
 * the header?
 * 1 when the name starting at text byte i is written `X::name` for an X
 * that is not one of this header's prefixes
 */
func cd_other_prefix[text: i64, i: i64] return[i64] {
    if[i < 3 || byte_at[text, i -% 1] != ':' as i64 || byte_at[text, i -% 2] != ':' as i64] {
        return 0;
    };
    expr e     = i -% 2;
    mut s: i64 = e;
    limit[s > 0 && is_ident_char[byte_at[text, s -% 1]] == 1] {
        set s -= 1;
    };
    expr n = e -% s;
    if[n == 0] {
        return 0;
    };
    if[G_cd_mname != 0 && cstr_len[cstr_at[G_cd_mname]] == n && mem_eq[text +% s, n, cstr_at[G_cd_mname], n] == 1] {
        return 0;
    };
    if[G_cd_aliasp != 0 && G_cd_aliasn == n && mem_eq[text +% s, n, cstr_at[G_cd_aliasp], n] == 1] {
        return 0;
    };
    return 1;
}

export func cd_in_source[p: i64, n: i64] return[i64] {
    expr text = zork_source_text[G_cd_src];
    expr tl   = zork_source_len[G_cd_src];
    if[text == 0] {
        return 0;
    };
    mut i: i64 = 0;
    limit[i +% n <= tl][i +%= 1] {
        if[mem_eq[text +% i, n, cstr_at[p], n] == 1 && (i == 0 || is_ident_char[byte_at[text, i -% 1]] == 0) && (i +% n == tl || is_ident_char[byte_of[text +% i +% n]] == 0) && cd_other_prefix[text, i] == 0] {
            return 1;
        };
    };
    return 0;
}

// the return type of the one function a probe dump declares (cd_macro_thunk)
export func cd_probe_ret[b: i64] return[i64] {
    expr t     = buf_data[b];
    expr tl    = buf_len[b];
    mut i: i64 = 0;
    limit[i +% 22 < tl][i +%= 1] {
        if[mem_eq[t +% i, 19, "func __sigma_probe ", 19] == 1 && (i == 0 || byte_at[t, i -% 1] == '\n' as i64)] {
            // fn(R, ...: R ends at the first , or ) at depth 0
            mut j: i64     = i +% 22;
            expr rs        = j;
            mut depth: i64 = 0;
            limit[j < tl && byte_at[t, j] != '\n' as i64][j +%= 1] {
                if[byte_at[t, j] == '(' as i64] {
                    set depth += 1;
                } elif[byte_at[t, j] == ')' as i64 && depth > 0] {
                    set depth -= 1;
                } elif[(byte_at[t, j] == ',' as i64 || byte_at[t, j] == ')' as i64) && depth == 0] {
                    break;
                };
            };
            return fe_cstr_of[t +% rs, j -% rs];
        };
    };
    return 0;
}

/*
 * a function-like macro the program uses (line li of the dump): sigcc has
 * no types for its arguments, so it is imported with all its parameters
 * long, double or void *, whichever the macro compiles with; its result
 * type is what sigcc says the expansion has. The wrapper is the macro's
 * call in a C function, built like a header's static inline functions.
 */
export func cd_macro_thunk[li: i64] {
    @unsafe {
        cd_split[li];
        expr np = cd_wp[1];
        expr nn = cd_wl[1];
        expr kp = cd_wp[2];
        expr kn = cd_wl[2];
        if[cd_can_claim[np, nn] == 0] {
            return;
        };
        // the macro's parameters
        mut k: i64   = 0;
        mut bad: i64 = 0;
        if[kn > 4] {
            set k = 1;
        };
        mut i: i64 = 3;
        limit[i < kn -% 1][i +%= 1] {
            if[byte_at[kp, i] == ',' as i64] {
                set k += 1;
            };
        };
        if[range_is[kp, kn, "fn(...)"] == 1 || cd_has[kp +% kn -% 5, 5, ",...)"] == 1 || k > 6] {
            set bad = 1;
        };
        // stringizing and pasting need the macro's own text
        expr lp = deref[bitcast[G_cd_lines +% li *% 16, rawptr], i64];
        expr ll = deref[bitcast[G_cd_lines +% li *% 16 +% 8, rawptr], i64];
        set i   = kp +% kn -% lp;
        limit[i < ll][i +%= 1] {
            if[byte_at[lp, i] == '#' as i64] {
                set bad = 1;
            };
        };
        if[bad == 0] {
            mut cls: i64 = 0;
            limit[cls < 3 && bad == 0][cls +%= 1] {
                mut ct: cstr = "long";
                mut st: i64  = cstr_addr["i64"];
                if[cls == 1] {
                    set ct = "double";
                    set st = cstr_addr["f64"];
                } elif[cls == 2] {
                    set ct = "void *";
                    set st = cstr_addr["rawptr"];
                };
                expr cb    = buf_new[64];
                expr ab    = buf_new[32];
                expr sb    = buf_new[64];
                mut q: i64 = 0;
                limit[q < k][q +%= 1] {
                    if[q > 0] {
                        buf_cstr[cb, ", "];
                        buf_cstr[ab, ", "];
                        buf_cstr[sb, ", "];
                    };
                    buf_cstr[cb, ct];
                    buf_cstr[cb, " a"];
                    buf_int[cb, q];
                    buf_cstr[ab, "a"];
                    buf_int[ab, q];
                    buf_cstr[sb, "p"];
                    buf_int[sb, q];
                    buf_cstr[sb, ": "];
                    buf_cstr[sb, cstr_at[st]];
                };
                if[k == 0] {
                    buf_cstr[cb, "void"];
                };
                expr mname: cstr = cstr_at[fe_cstr_of[np, nn]];
                expr args: cstr  = cstr_at[buf_cstr_copy[ab]];
                // the result type first (the value), else a statement
                mut ret: i64 = 0;
                // the arguments' names must exist where the result type is written
                expr ex     = buf_new[64];
                mut q3: i64 = 0;
                limit[q3 < k][q3 +%= 1] {
                    buf_cstr[ex, "extern "];
                    buf_cstr[ex, ct];
                    buf_cstr[ex, " a"];
                    buf_int[ex, q3];
                    buf_cstr[ex, ";\n"];
                };
                expr probe1 = cat3[
                    cstr_at[buf_cstr_copy[ex]],
                    cat3["__typeof__(", mname, "("],
                    cat3[args, ")) __sigma_probe(", ""],
                ];
                expr src1 = cstr_addr[cat3[
                    cat3[probe1, cstr_at[buf_cstr_copy[cb]], ") { return "],
                    mname,
                    cat3["(", args, "); }\n"],
                ]];
                expr of1 = drv_thunk[G_cd_hname, G_cd_importer, "", src1, 1];
                if[of1 != 0] {
                    expr d1 = read_file[of1];
                    if[d1 != 0] {
                        set ret = cd_probe_ret[d1];
                    };
                };
                if[ret == 0] {
                    expr src2 = cstr_addr[cat3[
                        cat3[
                            "void __sigma_probe(",
                            cstr_at[buf_cstr_copy[cb]],
                            ") { ",
                        ],
                        mname,
                        cat3["(", args, "); }\n"],
                    ]];
                    expr of2 = drv_thunk[G_cd_hname, G_cd_importer, "", src2, 1];
                    if[of2 != 0] {
                        set ret = cstr_addr["void"];
                    };
                };
                if[ret != 0 && (cstr_eq[ret, "void"] == 1 || cd_map[ret, cstr_len[cstr_at[ret]]] != 0)] {
                    // a fn type for cd_func, with the parameters chosen
                    expr ft = buf_new[64];
                    buf_cstr[ft, "fn("];
                    buf_cstr[ft, cstr_at[ret]];
                    mut q2: i64 = 0;
                    limit[q2 < k][q2 +%= 1] {
                        buf_byte[ft, 44];
                        if[cls == 0] {
                            buf_cstr[ft, "i64"];
                        } elif[cls == 1] {
                            buf_cstr[ft, "f64"];
                        } else {
                            buf_cstr[ft, "ptr(void)"];
                        };
                    };
                    buf_byte[ft, 41];
                    cd_func[np, nn, buf_cstr_copy[ft], buf_len[ft], 2];
                    set bad = 2;
                };
            };
        };
        if[bad != 2 && byte_of[np] != '_' as i64] {
            expr mb = buf_new[96];
            buf_cstr[mb, "Function-like macro '"];
            buf_mem[mb, np, nn];
            buf_cstr[mb, "' cannot be imported: it does not compile with long, double or pointer arguments"];
            zork_report[PH_WARNING, "W034", cstr_at[buf_cstr_copy[mb]], G_cd_src, G_cd_pos];
        };
    };
}

// does an internc block define the function p[n]?
export func cd_internc_defines[p: i64, n: i64] return[i64] {
    expr names = main_internc_names[];
    expr b     = buf_data[names];
    expr bl    = buf_len[names];
    mut i: i64 = 0;
    limit[i +% n +% 2 <= bl][i +%= 1] {
        if[byte_at[b, i] == '\n' as i64 && mem_eq[b +% i +% 1, n, cstr_at[p], n] == 1 && byte_of[b +% i +% 1 +% n] == '\n' as i64] {
            return 1;
        };
    };
    return 0;
}

export func cd_line[li: i64] {
    @unsafe {
        cd_split[li];
        if[G_cd_nw < 2] {
            return;
        };
        if[cd_weq[0, "enum"] == 1] {
            expr ti = cd_tag_find[cd_wp[1], cd_wl[1]];
            if[ti >= 0 && G_cd_internc == 0] {
                cd_emit_enum[ti, li];
            };
            return;
        };
        if[cd_weq[0, "struct"] == 1 || cd_weq[0, "union"] == 1] {
            expr ti2 = cd_tag_find[cd_wp[1], cd_wl[1]];
            // an ordinary name is stored now; others only if something holds
            // them by value
            if[ti2 >= 0 && G_cd_internc == 0 && byte_of[deref[bitcast[G_cd_tags +% ti2 *% 64 +% 32, rawptr], i64]] != '_' as i64] {
                cd_emit_tag[ti2];
            };
            return;
        };
        if[cd_weq[0, "enumconst"] == 1 && G_cd_nw >= 4 && G_cd_internc == 0] {
            if[cd_claim[cd_wp[1], cd_wl[1]] == 1] {
                expr ti = cd_type_tag[cd_wp[2], cd_wl[2]];
                if[ti >= 0 && cstr_eq[deref[bitcast[G_cd_tags +% ti *% 64 +% 48, rawptr], i64], "u64"] == 1] {
                    cd_const_u64[cd_wp[1], cd_wl[1], cd_wp[3], cd_wl[3]];
                } else {
                    expr v = cd_atoi[cd_wp[3], cd_wl[3]];
                    cd_const_int[cd_wp[1], cd_wl[1], v];
                };
            };
            return;
        };
        if[cd_weq[0, "const"] == 1 && G_cd_nw >= 4 && G_cd_internc == 0] {
            if[cd_weq[2, "int"] == 1] {
                if[cd_claim[cd_wp[1], cd_wl[1]] == 1] {
                    cd_const_int[cd_wp[1], cd_wl[1], cd_atoi[cd_wp[3], cd_wl[3]]];
                };
            } elif[cd_weq[2, "f64"] == 1 || cd_weq[2, "f32"] == 1] {
                mut fp: i64  = cd_wp[3];
                mut fl: i64  = cd_wl[3];
                mut neg: i64 = 0;
                if[fl > 0 && byte_of[fp] == '-' as i64] {
                    set neg = 1;
                    set fp += 1;
                    set fl -= 1;
                };
                if[cd_float_ok[fp, fl] == 1 && cd_claim[cd_wp[1], cd_wl[1]] == 1] {
                    buf_cstr[G_cd_consts, "const "];
                    buf_mem[G_cd_consts, cd_wp[1], cd_wl[1]];
                    buf_cstr[G_cd_consts, ": f64 = "];
                    if[neg == 1] {
                        buf_cstr[G_cd_consts, "0.0 - "];
                    };
                    buf_mem[G_cd_consts, fp, fl];
                    buf_cstr[G_cd_consts, ";\n"];
                };
            };
            return;
        };
        if[cd_weq[0, "macro"] == 1 && G_cd_nw >= 3 && G_cd_internc == 0] {
            // only the macros the importer's source names are worth a wrapper
            if[(cd_has[cd_wp[2], cd_wl[2], "fn("] == 1 && G_cd_nonative == 0) && (cd_in_source[cd_wp[1], cd_wl[1]] == 1)] {
                cd_macro_thunk[li];
            };
            return;
        };
        if[cd_weq[0, "func"] == 1 && G_cd_nw >= 3] {
            if[cd_flag["static"] == 1 || cd_flag["inline"] == 1] {
                // C the header defines: native, through a wrapper sigcc compiles
                if[G_cd_internc == 0 && G_cd_nonative == 0 && cd_flag["def"] == 1 && cd_weq[1, "main"] == 0] {
                    cd_func[cd_wp[1], cd_wl[1], cd_wp[2], cd_wl[2], 1];
                };
                return;
            };
            if[G_cd_internc == 1 && cd_flag["def"] == 0] {
                return;
            };
            mut fmode: i64 = 0;
            if[G_cd_internc == 0 && cd_internc_defines[cd_wp[1], cd_wl[1]] == 1] {
                set fmode = 3;
            };
            cd_func[cd_wp[1], cd_wl[1], cd_wp[2], cd_wl[2], fmode];
            return;
        };
        if[cd_weq[0, "var"] == 1 && G_cd_nw >= 3 && G_cd_internc == 0] {
            if[cd_flag["static"] == 1] {
                return;
            };
            expr vt = cd_map[cd_wp[2], cd_wl[2]];
            if[vt == 0 || cstr_eq[vt, "void"] == 1] {
                return;
            };
            if[cd_has[vt, cstr_len[cstr_at[vt]], "array[rawptr"] == 1] {
                // a foreign global of pointers has no C mapping
                return;
            };
            if[cd_claim[cd_wp[1], cd_wl[1]] == 0] {
                return;
            };
            buf_cstr[G_cd_funcs, "    expr "];
            buf_mem[G_cd_funcs, cd_wp[1], cd_wl[1]];
            buf_cstr[G_cd_funcs, ": "];
            buf_cstr[G_cd_funcs, cstr_at[vt]];
            buf_cstr[G_cd_funcs, ";\n"];
        };
    };
}

export func cd_const_int[p: i64, n: i64, v: i64] {
    buf_cstr[G_cd_consts, "const "];
    buf_mem[G_cd_consts, p, n];
    buf_cstr[G_cd_consts, ": i64 = "];
    if[v < 0 -% 9223372036854775807] {
        // INT64_MIN has no positive literal
        buf_cstr[G_cd_consts, "0 - 9223372036854775807 - 1"];
    } elif[v < 0] {
        buf_cstr[G_cd_consts, "0 - "];
        buf_int[G_cd_consts, 0 -% v];
    } else {
        buf_int[G_cd_consts, v];
    };
    buf_cstr[G_cd_consts, ";\n"];
}

// A full-width unsigned C enumerator must remain a u64 constant. Preserve
// its decimal spelling so UINT64_MAX is never routed through signed i64.
export func cd_const_u64[p: i64, n: i64, vp: i64, vn: i64] {
    buf_cstr[G_cd_consts, "const "];
    buf_mem[G_cd_consts, p, n];
    buf_cstr[G_cd_consts, ": u64 = "];
    buf_mem[G_cd_consts, vp, vn];
    buf_cstr[G_cd_consts, ";\n"];
}

// the tags of the dump, with the typedef names that give a struct, union or
// enum an ordinary name
export func cd_scan_tags[] {
    @unsafe {
        set G_cd_tagcap = 256;
        set G_cd_tags   = fe_alloc[G_cd_tagcap *% 64];
        set G_cd_ntags  = 0;
        mut li: i64     = 0;
        limit[li < G_cd_nl][li +%= 1] {
            cd_split[li];
            if[cd_weq[0, "struct"] == 1 || cd_weq[0, "union"] == 1] {
                mut k: i64 = 1;
                if[cd_weq[0, "union"] == 1] {
                    set k = 2;
                };
                expr ti = cd_tag_add[cd_wp[1], cd_wl[1], k];
                expr e  = G_cd_tags +% ti *% 64;
                if[cd_weq[2, "opaque"] == 0] {
                    set deref[bitcast[e +% 24, rawptr], i64] = 1;
                    set deref[bitcast[e +% 40, rawptr], i64] = cd_keyval["size"];
                    set deref[bitcast[e +% 48, rawptr], i64] = cd_keyval["align"];
                    set deref[bitcast[e +% 56, rawptr], i64] = li;
                };
            } elif[cd_weq[0, "enum"] == 1] {
                expr ti2                                  = cd_tag_add[cd_wp[1], cd_wl[1], 3];
                expr e2                                   = G_cd_tags +% ti2 *% 64;
                set deref[bitcast[e2 +% 24, rawptr], i64] = 1;
                set deref[bitcast[e2 +% 48, rawptr], i64] = fe_cstr_of[cd_wp[2], cd_wl[2]];
            } elif[cd_weq[0, "skip"] == 1 && G_cd_nw >= 3 && (cd_weq[1, "struct"] == 1 || cd_weq[1, "union"] == 1)] {
                mut k2: i64 = 1;
                if[cd_weq[1, "union"] == 1] {
                    set k2 = 2;
                };
                expr ti3                                                      = cd_tag_add[cd_wp[2], cd_wl[2], k2];
                set deref[bitcast[G_cd_tags +% ti3 *% 64 +% 24, rawptr], i64] = 2;
            } elif[cd_weq[0, "typedef"] == 1 && G_cd_nw >= 3] {
                expr tt = cd_type_tag[cd_wp[2], cd_wl[2]];
                if[tt >= 0] {
                    expr e3  = G_cd_tags +% tt *% 64;
                    expr cur = deref[bitcast[e3 +% 32, rawptr], i64];
                    if[deref[bitcast[e3 +% 16, rawptr], i64] < 16 && byte_of[cur] == '_' as i64 && cd_name_ok[cd_wp[1], cd_wl[1]] == 1] {
                        set deref[bitcast[e3 +% 32, rawptr], i64] = fe_cstr_of[cd_wp[1], cd_wl[1]];
                        set deref[bitcast[e3 +% 16, rawptr], i64] = deref[bitcast[e3 +% 16, rawptr], i64] +% 16;
                    };
                };
            };
        };
        /*
         * C keeps tags apart from ordinary names, Sigma does not: a struct
         * or union named like a function, variable or constant of the same
         * header (glibc's struct sigaction and sigaction()) is imported as
         * struct_<tag> / union_<tag>, as Zig's translate-c names every tag
         */
        set li = 0;
        limit[li < G_cd_nl][li +%= 1] {
            cd_split[li];
            if[G_cd_nw >= 2 && (cd_weq[0, "func"] == 1 || cd_weq[0, "var"] == 1 || cd_weq[0, "enumconst"] == 1 || cd_weq[0, "const"] == 1 || cd_weq[0, "macro"] == 1)] {
                expr tc = cd_tag_find[cd_wp[1], cd_wl[1]];
                if[tc >= 0] {
                    expr ec    = G_cd_tags +% tc *% 64;
                    expr kindc = deref[bitcast[ec +% 16, rawptr], i64];
                    expr namec = deref[bitcast[ec +% 32, rawptr], i64];
                    // still named after the tag (not by a typedef), a struct or union
                    if[(kindc == 1 || kindc == 2) && cstr_eq[namec, cstr_at[fe_cstr_of[cd_wp[1], cd_wl[1]]]] == 1] {
                        expr bc = buf_new[cd_wl[1] +% 8];
                        if[kindc == 2] {
                            buf_cstr[bc, "union_"];
                        } else {
                            buf_cstr[bc, "struct_"];
                        };
                        buf_mem[bc, cd_wp[1], cd_wl[1]];
                        set deref[bitcast[ec +% 32, rawptr], i64] = buf_cstr_copy[bc];
                    };
                };
            };
        };
    };
}

// the Sigma source for a header's dump [src, n): its types, foreign block
// and constants. src_id / pos place W034 at the use header. In internc mode
// only the declarations of the functions the C defines.
export func cdecls_translate[src: i64, n: i64, src_id: i64, pos: i64, internc: i64] return[i64] {
    set G_cd_src     = src_id;
    set G_cd_pos     = pos;
    set G_cd_internc = internc;
    set G_cd_types   = buf_new[4096];
    set G_cd_funcs   = buf_new[4096];
    set G_cd_consts  = buf_new[4096];
    set G_cd_w       = fe_alloc[16 *% 16];
    set G_cd_nfuncs  = buf_new[256];
    set G_cd_pre     = buf_new[64];
    set G_cd_thunks  = buf_new[256];
    set G_cd_pending = vec_new[];
    set G_cd_units   = fe_alloc[16 *% 16];
    set G_cd_seencap = 4096;
    set G_cd_seen    = fe_alloc[G_cd_seencap *% 16];
    set G_cd_nseen   = 0;
    cd_index[src, n];
    cd_scan_tags[];
    mut li: i64 = 0;
    limit[li < G_cd_nl][li +%= 1] {
        cd_line[li];
    };
    expr out = buf_new[buf_len[G_cd_types] +% buf_len[G_cd_funcs] +% buf_len[G_cd_consts] +% 64];
    if[internc == 1] {
        // declarations for the root module: sigcc compiles the bodies
        if[buf_len[G_cd_funcs] > 0] {
            buf_cstr[out, "foreign \"sigcc\" {\n"];
            buf_mem[out, buf_data[G_cd_funcs], buf_len[G_cd_funcs]];
            buf_cstr[out, "}\n"];
        };
        return out;
    };
    buf_cstr[out, "mode[functional];\n"];
    buf_mem[out, buf_data[G_cd_types], buf_len[G_cd_types]];
    if[buf_len[G_cd_funcs] > 0] {
        buf_cstr[out, "foreign \"C\" {\n"];
        buf_mem[out, buf_data[G_cd_funcs], buf_len[G_cd_funcs]];
        buf_cstr[out, "}\n"];
    };
    if[buf_len[G_cd_nfuncs] > 0] {
        buf_cstr[out, "foreign \"sigcc\" {\n"];
        buf_mem[out, buf_data[G_cd_nfuncs], buf_len[G_cd_nfuncs]];
        buf_cstr[out, "}\n"];
    };
    buf_mem[out, buf_data[G_cd_consts], buf_len[G_cd_consts]];
    return out;
}

// the C of the wrappers the last translation needs, and what goes before the
// header's #include (0 when there are none)
export func cdecls_pre[] return[cstr] {
    return cstr_at[buf_cstr_copy[G_cd_pre]];
}

export func cdecls_thunks[] return[i64] {
    if[buf_len[G_cd_thunks] == 0] {
        return 0;
    };
    return buf_cstr_copy[G_cd_thunks];
}

// the last translation's thunks compiled: their wrappers now exist
export func cdecls_commit_thunks[] {
    if[G_cd_wrapped == 0] {
        set G_cd_wrapped = smap_new[];
    };
    mut i: i64 = 0;
    limit[i < vec_len[G_cd_pending]][i +%= 1] {
        smap_put[G_cd_wrapped, vec_at[G_cd_pending, i], 1];
    };
}

// the module name and the alias (an identifier's text, or 0) the importer
// uses for the header being imported
export func cdecls_set_prefixes[mname: i64, aliasp: i64, aliasn: i64] {
    set G_cd_mname  = mname;
    set G_cd_aliasp = aliasp;
    set G_cd_aliasn = aliasn;
}

export func cdecls_set_nonative[v: i64] {
    set G_cd_nonative = v;
}

// the header being imported and the file that imports it (for -I)
export func cdecls_set_origin[hname: i64, importer: i64] {
    set G_cd_hname    = hname;
    set G_cd_importer = importer;
}
