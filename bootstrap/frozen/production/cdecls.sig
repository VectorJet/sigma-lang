// cdecls — C header import (book 26.4.3).
//
// sigcc (sigma/sigcc) parses the header and writes its declarations with
// --emit-decls (the format is described in sigma/sigcc/decls.c); this
// module reads that dump and writes the bindings as Sigma source, which the
// driver parses as a module of its own:
//   function prototype         -> foreign "C" { func name[...] return[T]; }
//   struct / union definition  -> store (C layout; #[packed] honored)
//   enum definition            -> store[enum, W] with its backing width
//   global variable            -> foreign "C" { expr name: T; }
//   object-like constant macro -> const NAME: i64 / f64
//   enum constants             -> const NAME: i64
//   function-like macro        -> skipped, W034
// Types map through the table of book 26.2 in reverse: a pointer to char is
// cstr, any other pointer rawptr; a struct or union passed by value is the
// store defined for it. A declaration whose types have no mapping
// (long double, an opaque struct by value) is skipped.
//
// The dump carries C's layout, so a store is laid out from the offsets the
// compiler computed; where Sigma's own layout would differ (padding the C
// types leave, a bitfield run) the store gets byte-array fillers, and a
// store whose size or alignment would still differ is skipped.

declare op[cdecls_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text
};

// the dump's lines: [start, length]
expr[G_cd_lines] = 0;
expr[G_cd_nl] = 0;
// the words of the line cd_split last read: [start, length]
expr[G_cd_w] = 0;
expr[G_cd_nw] = 0;
// tags: 8 qwords each: id text, id length, kind (1 struct, 2 union, 3 enum;
// +16 once named by a typedef), state (0 opaque, 1 defined, 2 skipped,
// 3 emitted), Sigma name, size, align (an enum: its backing type), line
expr[G_cd_tags] = 0;
expr[G_cd_ntags] = 0;
expr[G_cd_tagcap] = 0;
expr[G_cd_types] = 0;     // buffer: the stores and type aliases
expr[G_cd_funcs] = 0;     // buffer: the foreign block's declarations
expr[G_cd_consts] = 0;    // buffer: const declarations
expr[G_cd_internc] = 0;   // internc mode: only the functions the C defines
expr[G_cd_seen] = 0;      // claimed names [text, length]
expr[G_cd_seencap] = 0;
expr[G_cd_nseen] = 0;
expr[G_cd_src] = 0;       // where the use header sits (for W034)
expr[G_cd_pos] = 0;
expr[G_cd_sz] = 0;        // cd_layout's result
expr[G_cd_al] = 0;
// the store being laid out
expr[G_cd_fb] = 0;
expr[G_cd_cur] = 0;
expr[G_cd_maxal] = 0;
expr[G_cd_npad] = 0;
expr[G_cd_nbits] = 0;
expr[G_cd_nanon] = 0;
expr[G_cd_fail] = 0;
expr[G_cd_union] = 0;
expr[G_cd_nfuncs] = 0;    // buffer: foreign "sigcc" declarations of the C wrappers
expr[G_cd_pre] = 0;       // buffer: #defines placed before the header's #include
expr[G_cd_thunks] = 0;    // buffer: the wrappers' C
expr[G_cd_nonative] = 0;  // 1: import no wrappers (they failed to compile)
expr[G_cd_hname] = 0;     // the header being imported, and who imports it
expr[G_cd_importer] = 0;
expr[G_cd_units] = 0;     // a bitfield run's units: (byte, width)
expr[G_cd_nunits] = 0;

declare func[cd_index(src[ptr], n[int])] return[void] {
    mut expr[cap] = 1024;
    op set[G_cd_lines] = fe_alloc[cap * 16];
    op set[G_cd_nl] = 0;
    mut expr[i] = 0;
    limit[][i < n][] {
        mut expr[j] = i;
        limit[][j < n && deref[src + j] != 10][j += 1] { };
        if[j > i] {
            if[G_cd_nl >= cap] {
                op set[G_cd_lines] = fe_grow[G_cd_lines, cap * 16];
                op set[cap] = cap * 2;
            };
            op set[qword[G_cd_lines + G_cd_nl * 16]] = src + i;
            op set[qword[G_cd_lines + G_cd_nl * 16 + 8]] = j - i;
            op set[G_cd_nl] += 1;
        };
        op set[i] = j + 1;
    };
}

// splits line li into words (at most 16); the word count
declare func[cd_split(li[int])] return[int] {
    expr[p] = qword[G_cd_lines + li * 16];
    expr[n] = qword[G_cd_lines + li * 16 + 8];
    mut expr[k] = 0;
    mut expr[i] = 0;
    limit[][i < n && k < 16][] {
        limit[][i < n && deref[p + i] == 32][i += 1] { };
        if[i < n] {
            mut expr[j] = i;
            limit[][j < n && deref[p + j] != 32][j += 1] { };
            op set[qword[G_cd_w + k * 16]] = p + i;
            op set[qword[G_cd_w + k * 16 + 8]] = j - i;
            op set[k] += 1;
            op set[i] = j;
        };
    };
    op set[G_cd_nw] = k;
    return k;
}

declare func[cd_wp(i[int])] return[ptr] {
    if[i >= G_cd_nw] {
        return 0;
    };
    return qword[G_cd_w + i * 16];
}

declare func[cd_wl(i[int])] return[int] {
    if[i >= G_cd_nw] {
        return 0;
    };
    return qword[G_cd_w + i * 16 + 8];
}

declare func[cd_weq(i[int], s[ptr])] return[int] {
    if[i >= G_cd_nw] {
        return 0;
    };
    return range_is[cd_wp[i], cd_wl[i], s];
}

// the range starts with the C string s
declare func[cd_has(p[ptr], n[int], s[ptr])] return[int] {
    expr[sl] = cstr_len[s];
    if[n < sl] {
        return 0;
    };
    return mem_eq[p, sl, s, sl];
}

// a signed decimal number
declare func[cd_atoi(p[ptr], n[int])] return[int] {
    mut expr[i] = 0;
    mut expr[neg] = 0;
    if[n > 0 && deref[p] == 45] {
        op set[neg] = 1;
        op set[i] = 1;
    };
    mut expr[v] = 0;
    limit[][i < n && deref[p + i] >= 48 && deref[p + i] <= 57][i += 1] {
        op set[v] = v * 10 + deref[p + i] - 48;
    };
    if[neg == 1] {
        return 0 - v;
    };
    return v;
}

// the number after "key=" in the line's words from word 2 on, or 0 - 1
declare func[cd_keyval(key[ptr])] return[int] {
    expr[kl] = cstr_len[key];
    mut expr[i] = 2;
    limit[][i < G_cd_nw][i += 1] {
        if[cd_wl[i] > kl && mem_eq[cd_wp[i], kl, key, kl] == 1 && deref[cd_wp[i] + kl] == 61] {
            return cd_atoi[cd_wp[i] + kl + 1, cd_wl[i] - kl - 1];
        };
    };
    return 0 - 1;
}

declare func[cd_flag(key[ptr])] return[int] {
    mut expr[i] = 2;
    limit[][i < G_cd_nw][i += 1] {
        if[cd_weq[i, key] == 1] {
            return 1;
        };
    };
    return 0;
}

// a C name Sigma can declare: not internal (_x), not a keyword
declare func[cd_name_ok(p[ptr], n[int])] return[int] {
    if[n == 0 || deref[p] == 95 || lex_kw_find[p, n] != T_IDENT] {
        return 0;
    };
    return 1;
}

declare func[cd_seen(p[ptr], n[int])] return[int] {
    mut expr[i] = 0;
    limit[][i < G_cd_nseen][i += 1] {
        if[mem_eq[qword[G_cd_seen + i * 16], qword[G_cd_seen + i * 16 + 8], p, n] == 1] {
            return 1;
        };
    };
    return 0;
}

// a name Sigma can bind and nothing has bound yet
declare func[cd_can_claim(p[ptr], n[int])] return[int] {
    if[cd_name_ok[p, n] == 0 || cd_seen[p, n] == 1] {
        return 0;
    };
    return 1;
}

declare func[cd_claim(p[ptr], n[int])] return[int] {
    if[cd_can_claim[p, n] == 0] {
        return 0;
    };
    if[G_cd_nseen >= G_cd_seencap] {
        op set[G_cd_seen] = fe_grow[G_cd_seen, G_cd_seencap * 16];
        op set[G_cd_seencap] = G_cd_seencap * 2;
    };
    op set[qword[G_cd_seen + G_cd_nseen * 16]] = p;
    op set[qword[G_cd_seen + G_cd_nseen * 16 + 8]] = n;
    op set[G_cd_nseen] += 1;
    return 1;
}

// ── tags ────────────────────────────────────────────────────────────────

declare func[cd_tag_find(p[ptr], n[int])] return[int] {
    mut expr[i] = 0;
    limit[][i < G_cd_ntags][i += 1] {
        if[mem_eq[qword[G_cd_tags + i * 64], qword[G_cd_tags + i * 64 + 8], p, n] == 1] {
            return i;
        };
    };
    return 0 - 1;
}

// the Sigma name of a tag: its id, or _anonN for $N, with a trailing _
// when the id is a keyword
declare func[cd_tag_name(p[ptr], n[int])] return[ptr] {
    if[deref[p] == 36] {
        expr[b] = buf_new[16];
        eval buf_cstr[b, "_anon"];
        eval buf_mem[b, p + 1, n - 1];
        return buf_cstr_copy[b];
    };
    if[lex_kw_find[p, n] != T_IDENT] {
        expr[b2] = buf_new[n + 2];
        eval buf_mem[b2, p, n];
        eval buf_byte[b2, 95];
        return buf_cstr_copy[b2];
    };
    return fe_cstr_of[p, n];
}

declare func[cd_tag_add(p[ptr], n[int], kind[int])] return[int] {
    expr[f] = cd_tag_find[p, n];
    if[f >= 0] {
        return f;
    };
    if[G_cd_ntags >= G_cd_tagcap] {
        op set[G_cd_tags] = fe_grow[G_cd_tags, G_cd_tagcap * 64];
        op set[G_cd_tagcap] = G_cd_tagcap * 2;
    };
    expr[e] = G_cd_tags + G_cd_ntags * 64;
    op set[qword[e]] = p;
    op set[qword[e + 8]] = n;
    op set[qword[e + 16]] = kind;
    op set[qword[e + 32]] = cd_tag_name[p, n];
    op set[G_cd_ntags] += 1;
    return G_cd_ntags - 1;
}

// the tag a type spelling struct(id) / union(id) / enum(id) names
declare func[cd_type_tag(p[ptr], n[int])] return[int] {
    mut expr[o] = 0;
    if[cd_has[p, n, "struct("] == 1] {
        op set[o] = 7;
    } elif[cd_has[p, n, "union("] == 1] {
        op set[o] = 6;
    } elif[cd_has[p, n, "enum("] == 1] {
        op set[o] = 5;
    } else {
        return 0 - 1;
    };
    return cd_tag_find[p + o, n - o - 1];
}

// ── types ───────────────────────────────────────────────────────────────

// the Sigma type of a C type spelling, or 0 outside the table (book 26.2)
declare func[cd_map(p[ptr], n[int])] return[ptr] {
    if[cd_has[p, n, "ptr("] == 1] {
        if[range_is[p + 4, n - 5, "char"] == 1 || range_is[p + 4, n - 5, "i8"] == 1] {
            return "cstr";
        };
        return "rawptr";
    };
    if[cd_has[p, n, "arr("] == 1] {
        mut expr[c] = 4;
        limit[][c < n && deref[p + c] != 44][c += 1] { };
        mut expr[inner] = cd_map[p + c + 1, n - c - 2];
        if[inner == 0] {
            return 0;
        };
        if[cstr_eq[inner, "cstr"] == 1] {
            // an array of char pointers: raw pointers have a C mapping
            op set[inner] = "rawptr";
        };
        expr[b] = buf_new[64];
        eval buf_cstr[b, "array["];
        eval buf_cstr[b, inner];
        eval buf_cstr[b, ", "];
        eval buf_mem[b, p + 4, c - 4];
        eval buf_byte[b, 93];
        return buf_cstr_copy[b];
    };
    if[range_is[p, n, "void"] == 1] { return "void"; };
    if[range_is[p, n, "bool"] == 1] { return "bool"; };
    if[range_is[p, n, "char"] == 1] { return "i8"; };
    if[range_is[p, n, "i8"] == 1] { return "i8"; };
    if[range_is[p, n, "u8"] == 1] { return "u8"; };
    if[range_is[p, n, "i16"] == 1] { return "i16"; };
    if[range_is[p, n, "u16"] == 1] { return "u16"; };
    if[range_is[p, n, "i32"] == 1] { return "i32"; };
    if[range_is[p, n, "u32"] == 1] { return "u32"; };
    if[range_is[p, n, "i64"] == 1] { return "i64"; };
    if[range_is[p, n, "u64"] == 1] { return "u64"; };
    if[range_is[p, n, "f32"] == 1] { return "f32"; };
    if[range_is[p, n, "f64"] == 1] { return "f64"; };
    expr[ti] = cd_type_tag[p, n];
    if[ti < 0] {
        return 0;
    };
    expr[e] = G_cd_tags + ti * 64;
    if[qword[e + 16] % 16 == 3] {
        // an enum: its type when one was written, else its backing integer
        if[qword[e + 24] == 3] {
            return qword[e + 32];
        };
        return qword[e + 48];
    };
    if[G_cd_internc == 1] {
        return 0;
    };
    if[qword[e + 24] == 1] {
        eval cd_emit_tag[ti];
    };
    if[qword[e + 24] == 3] {
        return qword[e + 32];
    };
    return 0;
}

// the size and alignment of a C type spelling in G_cd_sz / G_cd_al; 0 when
// it is not known
declare func[cd_layout(p[ptr], n[int])] return[int] {
    if[cd_has[p, n, "ptr("] == 1] {
        op set[G_cd_sz] = 8;
        op set[G_cd_al] = 8;
        return 1;
    };
    if[cd_has[p, n, "arr("] == 1] {
        mut expr[c] = 4;
        limit[][c < n && deref[p + c] != 44][c += 1] { };
        expr[cnt] = cd_atoi[p + 4, c - 4];
        if[cd_layout[p + c + 1, n - c - 2] == 0] {
            return 0;
        };
        op set[G_cd_sz] = G_cd_sz * cnt;
        return 1;
    };
    if[range_is[p, n, "bool"] == 1 || range_is[p, n, "char"] == 1 || range_is[p, n, "i8"] == 1 || range_is[p, n, "u8"] == 1] {
        op set[G_cd_sz] = 1;
        op set[G_cd_al] = 1;
        return 1;
    };
    if[range_is[p, n, "i16"] == 1 || range_is[p, n, "u16"] == 1] {
        op set[G_cd_sz] = 2;
        op set[G_cd_al] = 2;
        return 1;
    };
    if[range_is[p, n, "i32"] == 1 || range_is[p, n, "u32"] == 1 || range_is[p, n, "f32"] == 1] {
        op set[G_cd_sz] = 4;
        op set[G_cd_al] = 4;
        return 1;
    };
    if[range_is[p, n, "i64"] == 1 || range_is[p, n, "u64"] == 1 || range_is[p, n, "f64"] == 1] {
        op set[G_cd_sz] = 8;
        op set[G_cd_al] = 8;
        return 1;
    };
    expr[ti] = cd_type_tag[p, n];
    if[ti < 0] {
        return 0;
    };
    expr[e] = G_cd_tags + ti * 64;
    if[qword[e + 16] % 16 == 3] {
        op set[G_cd_sz] = 4;
        op set[G_cd_al] = 4;
        return 1;
    };
    if[qword[e + 24] != 3] {
        return 0;
    };
    op set[G_cd_sz] = qword[e + 40];
    op set[G_cd_al] = qword[e + 48];
    return 1;
}

// ── stores ──────────────────────────────────────────────────────────────

// one field at byte off, size sz, alignment al (a packed store passes 1):
// a filler up to off when C left room Sigma's layout would not
declare func[cd_place(name[ptr], t[ptr], off[int], sz[int], al[int])] return[void] {
    if[G_cd_fail == 1] {
        return;
    };
    if[G_cd_union == 1] {
        if[off != 0] {
            op set[G_cd_fail] = 1;
            return;
        };
    } else {
        if[off < G_cd_cur] {
            op set[G_cd_fail] = 1;
            return;
        };
        expr[nat] = (G_cd_cur + al - 1) / al * al;
        if[off < nat] {
            op set[G_cd_fail] = 1;
            return;
        };
        if[off > nat] {
            eval buf_cstr[G_cd_fb, "    mut _pad"];
            eval buf_int[G_cd_fb, G_cd_npad];
            eval buf_cstr[G_cd_fb, ": array[u8, "];
            eval buf_int[G_cd_fb, off - G_cd_cur];
            eval buf_cstr[G_cd_fb, "];\n"];
            op set[G_cd_npad] += 1;
            if[(off + al - 1) / al * al != off] {
                op set[G_cd_fail] = 1;
                return;
            };
        };
    };
    eval buf_cstr[G_cd_fb, "    mut "];
    eval buf_cstr[G_cd_fb, name];
    eval buf_cstr[G_cd_fb, ": "];
    eval buf_cstr[G_cd_fb, t];
    eval buf_cstr[G_cd_fb, ";\n"];
    if[G_cd_union == 1] {
        if[sz > G_cd_cur] {
            op set[G_cd_cur] = sz;
        };
    } else {
        op set[G_cd_cur] = off + sz;
    };
    if[al > G_cd_maxal] {
        op set[G_cd_maxal] = al;
    };
}

// the Sigma name of a field: _anonN when the member has none
declare func[cd_fname(p[ptr], n[int])] return[ptr] {
    if[n == 1 && deref[p] == 45] {
        expr[b] = buf_new[16];
        eval buf_cstr[b, "_anon"];
        eval buf_int[b, G_cd_nanon];
        op set[G_cd_nanon] += 1;
        return buf_cstr_copy[b];
    };
    if[lex_kw_find[p, n] != T_IDENT] {
        expr[b2] = buf_new[n + 2];
        eval buf_mem[b2, p, n];
        eval buf_byte[b2, 95];
        return buf_cstr_copy[b2];
    };
    return fe_cstr_of[p, n];
}

// emits tag ti (a struct or union in state 1) as a store, once every store
// it holds by value is emitted; state 3 when it is, 2 when its layout
// cannot be a Sigma store
declare func[cd_emit_tag(ti[int])] return[void] {
    expr[e] = G_cd_tags + ti * 64;
    if[qword[e + 24] != 1] {
        return;
    };
    op set[qword[e + 24]] = 2;
    expr[li0] = qword[e + 56];
    expr[csize] = qword[e + 40];
    expr[calign] = qword[e + 48];
    eval cd_split[li0];
    expr[isun] = cd_weq[0, "union"];
    expr[pk] = cd_flag["packed"];
    // the stores held by value first: they use the same scratch state
    mut expr[li] = li0 + 1;
    limit[][li < G_cd_nl][li += 1] {
        eval cd_split[li];
        if[cd_weq[0, "end"] == 1] {
            break;
        };
        if[cd_has[cd_wp[2], cd_wl[2], "arr(0,"] == 0 && cd_map[cd_wp[2], cd_wl[2]] == 0] {
            return;
        };
    };
    op set[G_cd_fb] = buf_new[256];
    op set[G_cd_cur] = 0;
    op set[G_cd_maxal] = 1;
    op set[G_cd_npad] = 0;
    op set[G_cd_nbits] = 0;
    op set[G_cd_nanon] = 0;
    op set[G_cd_fail] = 0;
    op set[G_cd_union] = isun;
    mut expr[nf] = 0;
    op set[li] = li0 + 1;
    limit[][li < G_cd_nl && G_cd_fail == 0][li += 1] {
        eval cd_split[li];
        if[cd_weq[0, "end"] == 1] {
            break;
        };
        expr[tp] = cd_wp[2];
        expr[tn] = cd_wl[2];
        if[cd_weq[4, "bits"] == 1] {
            // a run of bitfields: storage over the bytes they use
            op set[G_cd_nunits] = 0;
            mut expr[lo] = 0 - 1;
            mut expr[hi] = 0;
            mut expr[unit] = 0;
            mut expr[j] = li;
            limit[][j < G_cd_nl][j += 1] {
                eval cd_split[j];
                if[cd_weq[0, "field"] == 0 || cd_weq[4, "bits"] == 0] {
                    break;
                };
                expr[bpos] = cd_atoi[cd_wp[3], cd_wl[3]] * 8 + cd_atoi[cd_wp[5], cd_wl[5]];
                expr[top] = bpos + cd_atoi[cd_wp[6], cd_wl[6]];
                if[lo < 0 || bpos < lo] {
                    op set[lo] = bpos;
                };
                if[top > hi] {
                    op set[hi] = top;
                };
                if[cd_layout[cd_wp[2], cd_wl[2]] == 1] {
                    if[unit == 0] {
                        op set[unit] = G_cd_sz;
                    };
                    expr[uoff] = cd_atoi[cd_wp[3], cd_wl[3]];
                    if[G_cd_nunits < 16 && (G_cd_nunits == 0 || qword[G_cd_units + (G_cd_nunits - 1) * 16] != uoff)] {
                        op set[qword[G_cd_units + G_cd_nunits * 16]] = uoff;
                        op set[qword[G_cd_units + G_cd_nunits * 16 + 8]] = G_cd_sz;
                        op set[G_cd_nunits] += 1;
                    };
                };
            };
            // the next member bounds how far the unit may be widened
            mut expr[maxto] = csize;
            if[j < G_cd_nl] {
                eval cd_split[j];
                if[cd_weq[0, "field"] == 1 && G_cd_union == 0] {
                    op set[maxto] = cd_atoi[cd_wp[3], cd_wl[3]];
                };
            };
            mut expr[rlo] = lo / 8;
            mut expr[rhi] = (hi + 7) / 8;
            if[unit > 0 && rlo % unit == 0 && rlo + unit > rhi && rlo + unit <= maxto] {
                op set[rhi] = rlo + unit;
            };
            expr[width] = rhi - rlo;
            mut expr[bt] = 0;
            if[width == 1] {
                op set[bt] = "u8";
            } elif[width == 2 && (rlo % 2 == 0 || pk == 1)] {
                op set[bt] = "u16";
            } elif[width == 4 && (rlo % 4 == 0 || pk == 1)] {
                op set[bt] = "u32";
            } elif[width == 8 && (rlo % 8 == 0 || pk == 1)] {
                op set[bt] = "u64";
            };
            mut expr[bal] = width;
            if[bt == 0 && pk == 0 && G_cd_nunits > 0] {
                // the units follow each other: one integer for each
                mut expr[u] = 0;
                limit[][u < G_cd_nunits][u += 1] {
                    expr[uo2] = qword[G_cd_units + u * 16];
                    expr[us2] = qword[G_cd_units + u * 16 + 8];
                    mut expr[ut] = 0;
                    if[us2 == 1] { op set[ut] = "u8"; };
                    if[us2 == 2] { op set[ut] = "u16"; };
                    if[us2 == 4] { op set[ut] = "u32"; };
                    if[us2 == 8] { op set[ut] = "u64"; };
                    if[ut == 0] {
                        op set[G_cd_fail] = 1;
                    } else {
                        expr[bn2] = buf_new[16];
                        eval buf_cstr[bn2, "_bits"];
                        eval buf_int[bn2, G_cd_nbits];
                        op set[G_cd_nbits] += 1;
                        eval cd_place[buf_cstr_copy[bn2], ut, uo2, us2, us2];
                    };
                };
            } else {
                if[bt == 0] {
                    expr[bb] = buf_new[32];
                    eval buf_cstr[bb, "array[u8, "];
                    eval buf_int[bb, width];
                    eval buf_byte[bb, 93];
                    op set[bt] = buf_cstr_copy[bb];
                    op set[bal] = 1;
                };
                if[pk == 1 && bal > 1] {
                    op set[bal] = 1;
                };
                expr[bn] = buf_new[16];
                eval buf_cstr[bn, "_bits"];
                eval buf_int[bn, G_cd_nbits];
                op set[G_cd_nbits] += 1;
                eval cd_place[buf_cstr_copy[bn], bt, rlo, width, bal];
            };
            op set[nf] += 1;
            op set[li] = j - 1;
        } elif[cd_has[tp, tn, "arr(0,"] == 0] {
            expr[ft] = cd_map[tp, tn];
            if[cd_layout[tp, tn] == 0] {
                op set[G_cd_fail] = 1;
            } else {
                mut expr[fal] = G_cd_al;
                if[pk == 1] {
                    op set[fal] = 1;
                };
                eval cd_place[cd_fname[cd_wp[1], cd_wl[1]], ft, cd_atoi[cd_wp[3], cd_wl[3]], G_cd_sz, fal];
                op set[nf] += 1;
            };
        };
    };
    if[G_cd_fail == 1 || nf == 0] {
        return;
    };
    mut expr[sal] = G_cd_maxal;
    if[pk == 1] {
        op set[sal] = 1;
    };
    if[sal != calign || (G_cd_cur + sal - 1) / sal * sal > csize] {
        return;
    };
    if[(G_cd_cur + sal - 1) / sal * sal < csize] {
        eval buf_cstr[G_cd_fb, "    mut _pad"];
        eval buf_int[G_cd_fb, G_cd_npad];
        eval buf_cstr[G_cd_fb, ": array[u8, "];
        eval buf_int[G_cd_fb, csize - G_cd_cur];
        eval buf_cstr[G_cd_fb, "];\n"];
    };
    if[pk == 1] {
        eval buf_cstr[G_cd_types, "#[packed]\n"];
    };
    eval buf_cstr[G_cd_types, "store"];
    if[isun == 1] {
        eval buf_cstr[G_cd_types, "[union]"];
    };
    eval buf_cstr[G_cd_types, " "];
    eval buf_cstr[G_cd_types, qword[e + 32]];
    eval buf_cstr[G_cd_types, " {\n"];
    eval buf_mem[G_cd_types, buf_data[G_cd_fb], buf_len[G_cd_fb]];
    eval buf_cstr[G_cd_types, "}\n"];
    op set[qword[e + 24]] = 3;
}

// enum ID backing, with the constants that follow it (line li)
declare func[cd_emit_enum(ti[int], li[int])] return[void] {
    expr[e] = G_cd_tags + ti * 64;
    expr[nm] = qword[e + 32];
    if[cd_name_ok[nm, cstr_len[nm]] == 0] {
        return;
    };
    mut expr[dense] = 1;
    mut expr[count] = 0;
    expr[vb] = buf_new[64];
    mut expr[j] = li + 1;
    limit[][j < G_cd_nl][j += 1] {
        eval cd_split[j];
        if[cd_weq[0, "enumconst"] == 0 || cd_type_tag[cd_wp[2], cd_wl[2]] != ti] {
            break;
        };
        if[cd_atoi[cd_wp[3], cd_wl[3]] != count || cd_can_claim[cd_wp[1], cd_wl[1]] == 0] {
            op set[dense] = 0;
        };
        eval buf_mem[vb, cd_wp[1], cd_wl[1]];
        eval buf_cstr[vb, ";\n"];
        op set[count] += 1;
    };
    if[dense == 1 && count > 0 && count <= 4096] {
        eval buf_cstr[G_cd_types, "store[enum, "];
        eval buf_cstr[G_cd_types, qword[e + 48]];
        eval buf_cstr[G_cd_types, "] "];
        eval buf_cstr[G_cd_types, nm];
        eval buf_cstr[G_cd_types, " {\n"];
        eval buf_mem[G_cd_types, buf_data[vb], buf_len[vb]];
        eval buf_cstr[G_cd_types, "}\n"];
    } else {
        eval buf_cstr[G_cd_types, "type "];
        eval buf_cstr[G_cd_types, nm];
        eval buf_cstr[G_cd_types, " = "];
        eval buf_cstr[G_cd_types, qword[e + 48]];
        eval buf_cstr[G_cd_types, ";\n"];
    };
    op set[qword[e + 24]] = 3;
}

// ── functions, variables, constants ─────────────────────────────────────

// the C spelling of a type, to write a wrapper in C; 0 when it has none
// (a pointer to anything without one is void *)
declare func[cd_ctype(p[ptr], n[int])] return[ptr] {
    if[cd_has[p, n, "ptr("] == 1] {
        mut expr[ci] = 0;
        if[cd_has[p + 4, n - 5, "fn("] == 0] {
            op set[ci] = cd_ctype[p + 4, n - 5];
        };
        if[ci == 0 || cstr_eq[ci, "void"] == 1] {
            return "void *";
        };
        return cat2[ci, " *"];
    };
    if[range_is[p, n, "void"] == 1] { return "void"; };
    if[range_is[p, n, "bool"] == 1] { return "_Bool"; };
    if[range_is[p, n, "char"] == 1] { return "char"; };
    if[range_is[p, n, "i8"] == 1] { return "signed char"; };
    if[range_is[p, n, "u8"] == 1] { return "unsigned char"; };
    if[range_is[p, n, "i16"] == 1] { return "short"; };
    if[range_is[p, n, "u16"] == 1] { return "unsigned short"; };
    if[range_is[p, n, "i32"] == 1] { return "int"; };
    if[range_is[p, n, "u32"] == 1] { return "unsigned"; };
    if[range_is[p, n, "i64"] == 1] { return "long"; };
    if[range_is[p, n, "u64"] == 1] { return "unsigned long"; };
    if[range_is[p, n, "f32"] == 1] { return "float"; };
    if[range_is[p, n, "f64"] == 1] { return "double"; };
    expr[ti] = cd_type_tag[p, n];
    if[ti < 0 || deref[qword[G_cd_tags + ti * 64]] == 36] {
        return 0;
    };
    expr[e] = G_cd_tags + ti * 64;
    expr[id] = fe_cstr_of[qword[e], qword[e + 8]];
    if[qword[e + 16] % 16 == 3] {
        if[cstr_eq[qword[e + 48], "u32"] == 1] {
            return "unsigned";
        };
        return "int";
    };
    if[cd_has[p, n, "union("] == 1] {
        return cat2["union ", id];
    };
    return cat2["struct ", id];
}

// func NAME fn(R,P...): a foreign func, when every type maps. Mode 1 is a C
// function the header defines static or inline: sigcc compiles a wrapper
// the function's own name for it; the module declares it foreign "sigcc", so
// calls need no unsafe marking. Mode 2 is a function-like macro, whose
// parameter types the caller has chosen (see cd_macro_thunk).
declare func[cd_func(np[ptr], nn[int], tp[ptr], tn[int], mode[int])] return[void] {
    expr[pb] = buf_new[128];
    expr[ab] = buf_new[64];
    expr[cb] = buf_new[128];
    mut expr[count] = 0;
    mut expr[rt] = 0;
    mut expr[rct] = 0;
    mut expr[depth] = 0;
    mut expr[idx] = 0;
    mut expr[s] = 3;
    expr[last] = tn - 1;
    mut expr[i] = 3;
    limit[][i <= last][i += 1] {
        mut expr[c] = 41;
        if[i < last] {
            op set[c] = deref[tp + i];
        };
        if[c == 40] {
            op set[depth] += 1;
        } elif[c == 41 && i < last] {
            op set[depth] -= 1;
        } elif[depth == 0 && (c == 44 || i == last)] {
            if[idx == 0] {
                op set[rt] = cd_map[tp + s, i - s];
                op set[rct] = cd_ctype[tp + s, i - s];
                if[rt == 0] {
                    return;
                };
            } elif[range_is[tp + s, i - s, "..."] == 1] {
                if[mode != 0] {
                    return;
                };
                if[count > 0] {
                    eval buf_cstr[pb, ", "];
                };
                eval buf_cstr[pb, "..."];
                op set[count] += 1;
            } else {
                expr[pt] = cd_map[tp + s, i - s];
                if[pt == 0 || cstr_eq[pt, "void"] == 1] {
                    return;
                };
                if[count > 0] {
                    eval buf_cstr[pb, ", "];
                    eval buf_cstr[ab, ", "];
                    eval buf_cstr[cb, ", "];
                };
                eval buf_cstr[pb, "p"];
                eval buf_int[pb, count];
                eval buf_cstr[pb, ": "];
                eval buf_cstr[pb, pt];
                eval buf_cstr[ab, "p"];
                eval buf_int[ab, count];
                if[mode != 0] {
                    expr[pct] = cd_ctype[tp + s, i - s];
                    if[pct == 0] {
                        return;
                    };
                    eval buf_cstr[cb, pct];
                    eval buf_cstr[cb, " p"];
                    eval buf_int[cb, count];
                };
                op set[count] += 1;
            };
            op set[idx] += 1;
            op set[s] = i + 1;
        };
    };
    if[cd_claim[np, nn] == 0] {
        return;
    };
    if[mode == 0 || mode == 3] {
        // mode 3: a function an internc block of the program defines
        mut expr[tb] = G_cd_funcs;
        if[mode == 3] {
            op set[tb] = G_cd_nfuncs;
        };
        eval buf_cstr[tb, "    func "];
        eval buf_mem[tb, np, nn];
        eval buf_byte[tb, 91];
        eval buf_mem[tb, buf_data[pb], buf_len[pb]];
        eval buf_byte[tb, 93];
        if[cstr_eq[rt, "void"] == 0] {
            eval buf_cstr[tb, " return["];
            eval buf_cstr[tb, rt];
            eval buf_byte[tb, 93];
        };
        eval buf_cstr[tb, ";\n"];
        return;
    };
    if[rct == 0] {
        return;
    };
    // foreign "sigcc" { func NAME[...]; }: the wrapper has the function's own
    // name, so the header's static function is renamed NAME__orig for the
    // wrapper's translation unit (a macro needs no renaming; the name in
    // parentheses keeps it from expanding)
    expr[rsig] = buf_new[32];
    if[cstr_eq[rt, "void"] == 0] {
        eval buf_cstr[rsig, " return["];
        eval buf_cstr[rsig, rt];
        eval buf_byte[rsig, 93];
    };
    eval buf_cstr[G_cd_nfuncs, "    func "];
    eval buf_mem[G_cd_nfuncs, np, nn];
    eval buf_byte[G_cd_nfuncs, 91];
    eval buf_mem[G_cd_nfuncs, buf_data[pb], buf_len[pb]];
    eval buf_byte[G_cd_nfuncs, 93];
    eval buf_mem[G_cd_nfuncs, buf_data[rsig], buf_len[rsig]];
    eval buf_cstr[G_cd_nfuncs, ";\n"];
    if[mode == 1] {
        eval buf_cstr[G_cd_pre, "#define "];
        eval buf_mem[G_cd_pre, np, nn];
        eval buf_byte[G_cd_pre, 32];
        eval buf_mem[G_cd_pre, np, nn];
        eval buf_cstr[G_cd_pre, "__orig\n"];
        eval buf_cstr[G_cd_thunks, "#undef "];
        eval buf_mem[G_cd_thunks, np, nn];
        eval buf_byte[G_cd_thunks, 10];
    };
    eval buf_cstr[G_cd_thunks, rct];
    eval buf_cstr[G_cd_thunks, " ("];
    eval buf_mem[G_cd_thunks, np, nn];
    eval buf_cstr[G_cd_thunks, ")("];
    if[count == 0] {
        eval buf_cstr[G_cd_thunks, "void"];
    };
    eval buf_mem[G_cd_thunks, buf_data[cb], buf_len[cb]];
    eval buf_cstr[G_cd_thunks, ") { "];
    if[cstr_eq[rt, "void"] == 0] {
        eval buf_cstr[G_cd_thunks, "return "];
    };
    eval buf_mem[G_cd_thunks, np, nn];
    if[mode == 1] {
        eval buf_cstr[G_cd_thunks, "__orig"];
    };
    eval buf_byte[G_cd_thunks, 40];
    eval buf_mem[G_cd_thunks, buf_data[ab], buf_len[ab]];
    eval buf_cstr[G_cd_thunks, "); }\n"];
}

declare func[cd_float_ok(p[ptr], n[int])] return[int] {
    mut expr[dot] = 0;
    mut expr[i] = 0;
    limit[][i < n][i += 1] {
        expr[c] = deref[p + i];
        if[c == 46] {
            if[i == 0 || i + 1 >= n || deref[p + i + 1] < 48 || deref[p + i + 1] > 57] {
                return 0;
            };
            op set[dot] = 1;
        } elif[(c < 48 || c > 57) && c != 101 && c != 69 && c != 43 && c != 45] {
            return 0;
        };
    };
    return dot;
}

// does the identifier p[n] occur in the source of the module that imports
// the header?
declare func[cd_in_source(p[ptr], n[int])] return[int] {
    expr[text] = diag_source_text[G_cd_src];
    expr[tl] = diag_source_len[G_cd_src];
    if[text == 0] {
        return 0;
    };
    mut expr[i] = 0;
    limit[][i + n <= tl][i += 1] {
        if[mem_eq[text + i, n, p, n] == 1 && (i == 0 || is_ident_char[deref[text + i - 1]] == 0) && (i + n == tl || is_ident_char[deref[text + i + n]] == 0)] {
            return 1;
        };
    };
    return 0;
}

// the return type of the one function a probe dump declares (cd_macro_thunk)
declare func[cd_probe_ret(b[ptr])] return[ptr] {
    expr[t] = buf_data[b];
    expr[tl] = buf_len[b];
    mut expr[i] = 0;
    limit[][i + 22 < tl][i += 1] {
        if[mem_eq[t + i, 19, "func __sigma_probe ", 19] == 1 && (i == 0 || deref[t + i - 1] == 10)] {
            // fn(R, ...: R ends at the first , or ) at depth 0
            mut expr[j] = i + 22;
            expr[rs] = j;
            mut expr[depth] = 0;
            limit[][j < tl && deref[t + j] != 10][j += 1] {
                if[deref[t + j] == 40] {
                    op set[depth] += 1;
                } elif[deref[t + j] == 41 && depth > 0] {
                    op set[depth] -= 1;
                } elif[(deref[t + j] == 44 || deref[t + j] == 41) && depth == 0] {
                    break;
                };
            };
            return fe_cstr_of[t + rs, j - rs];
        };
    };
    return 0;
}

// a function-like macro the program uses (line li of the dump): sigcc has
// no types for its arguments, so it is imported with all its parameters
// long, double or void *, whichever the macro compiles with; its result
// type is what sigcc says the expansion has. The wrapper is the macro's
// call in a C function, built like a header's static inline functions.
declare func[cd_macro_thunk(li[int])] return[void] {
    eval cd_split[li];
    expr[np] = cd_wp[1];
    expr[nn] = cd_wl[1];
    expr[kp] = cd_wp[2];
    expr[kn] = cd_wl[2];
    if[cd_can_claim[np, nn] == 0] {
        return;
    };
    // the macro's parameters
    mut expr[k] = 0;
    mut expr[bad] = 0;
    if[kn > 4] {
        op set[k] = 1;
    };
    mut expr[i] = 3;
    limit[][i < kn - 1][i += 1] {
        if[deref[kp + i] == 44] {
            op set[k] += 1;
        };
    };
    if[range_is[kp, kn, "fn(...)"] == 1 || cd_has[kp + kn - 5, 5, ",...)"] == 1 || k > 6] {
        op set[bad] = 1;
    };
    // stringizing and pasting need the macro's own text
    expr[lp] = qword[G_cd_lines + li * 16];
    expr[ll] = qword[G_cd_lines + li * 16 + 8];
    op set[i] = kp + kn - lp;
    limit[][i < ll][i += 1] {
        if[deref[lp + i] == 35] {
            op set[bad] = 1;
        };
    };
    if[bad == 0] {
        mut expr[cls] = 0;
        limit[][cls < 3 && bad == 0][cls += 1] {
            mut expr[ct] = "long";
            mut expr[st] = "i64";
            if[cls == 1] {
                op set[ct] = "double";
                op set[st] = "f64";
            } elif[cls == 2] {
                op set[ct] = "void *";
                op set[st] = "rawptr";
            };
            expr[cb] = buf_new[64];
            expr[ab] = buf_new[32];
            expr[sb] = buf_new[64];
            mut expr[q] = 0;
            limit[][q < k][q += 1] {
                if[q > 0] {
                    eval buf_cstr[cb, ", "];
                    eval buf_cstr[ab, ", "];
                    eval buf_cstr[sb, ", "];
                };
                eval buf_cstr[cb, ct];
                eval buf_cstr[cb, " a"];
                eval buf_int[cb, q];
                eval buf_cstr[ab, "a"];
                eval buf_int[ab, q];
                eval buf_cstr[sb, "p"];
                eval buf_int[sb, q];
                eval buf_cstr[sb, ": "];
                eval buf_cstr[sb, st];
            };
            if[k == 0] {
                eval buf_cstr[cb, "void"];
            };
            expr[mname] = fe_cstr_of[np, nn];
            expr[args] = buf_cstr_copy[ab];
            // the result type first (the value), else a statement
            mut expr[ret] = 0;
            // the arguments' names must exist where the result type is written
            expr[ex] = buf_new[64];
            mut expr[q3] = 0;
            limit[][q3 < k][q3 += 1] {
                eval buf_cstr[ex, "extern "];
                eval buf_cstr[ex, ct];
                eval buf_cstr[ex, " a"];
                eval buf_int[ex, q3];
                eval buf_cstr[ex, ";\n"];
            };
            expr[probe1] = cat3[buf_cstr_copy[ex], cat3["__typeof__(", mname, "("], cat3[args, ")) __sigma_probe(", ""]];
            expr[src1] = cat3[cat3[probe1, buf_cstr_copy[cb], ") { return "], mname, cat3["(", args, "); }\n"]];
            expr[of1] = drv_thunk[G_cd_hname, G_cd_importer, "", src1, 1];
            if[of1 != 0] {
                expr[d1] = read_file[of1];
                if[d1 != 0] {
                    op set[ret] = cd_probe_ret[d1];
                };
            };
            if[ret == 0] {
                expr[src2] = cat3[cat3["void __sigma_probe(", buf_cstr_copy[cb], ") { "], mname, cat3["(", args, "); }\n"]];
                expr[of2] = drv_thunk[G_cd_hname, G_cd_importer, "", src2, 1];
                if[of2 != 0] {
                    op set[ret] = "void";
                };
            };
            if[ret != 0 && (cstr_eq[ret, "void"] == 1 || cd_map[ret, cstr_len[ret]] != 0)] {
                // a fn type for cd_func, with the parameters chosen
                expr[ft] = buf_new[64];
                eval buf_cstr[ft, "fn("];
                eval buf_cstr[ft, ret];
                mut expr[q2] = 0;
                limit[][q2 < k][q2 += 1] {
                    eval buf_byte[ft, 44];
                    if[cls == 0] {
                        eval buf_cstr[ft, "i64"];
                    } elif[cls == 1] {
                        eval buf_cstr[ft, "f64"];
                    } else {
                        eval buf_cstr[ft, "ptr(void)"];
                    };
                };
                eval buf_byte[ft, 41];
                eval cd_func[np, nn, buf_cstr_copy[ft], buf_len[ft], 2];
                op set[bad] = 2;
            };
        };
    };
    if[bad != 2 && deref[np] != 95] {
        expr[mb] = buf_new[96];
        eval buf_cstr[mb, "Function-like macro '"];
        eval buf_mem[mb, np, nn];
        eval buf_cstr[mb, "' cannot be imported: it does not compile with long, double or pointer arguments"];
        eval diag_report[PH_WARNING, "W034", buf_cstr_copy[mb], G_cd_src, G_cd_pos];
    };
}

// does an internc block define the function p[n]?
declare func[cd_internc_defines(p[ptr], n[int])] return[int] {
    expr[names] = main_internc_names[];
    expr[b] = buf_data[names];
    expr[bl] = buf_len[names];
    mut expr[i] = 0;
    limit[][i + n + 2 <= bl][i += 1] {
        if[deref[b + i] == 10 && mem_eq[b + i + 1, n, p, n] == 1 && deref[b + i + 1 + n] == 10] {
            return 1;
        };
    };
    return 0;
}

declare func[cd_line(li[int])] return[void] {
    eval cd_split[li];
    if[G_cd_nw < 2] {
        return;
    };
    if[cd_weq[0, "enum"] == 1] {
        expr[ti] = cd_tag_find[cd_wp[1], cd_wl[1]];
        if[ti >= 0 && G_cd_internc == 0] {
            eval cd_emit_enum[ti, li];
        };
        return;
    };
    if[cd_weq[0, "struct"] == 1 || cd_weq[0, "union"] == 1] {
        expr[ti2] = cd_tag_find[cd_wp[1], cd_wl[1]];
        // an ordinary name is stored now; others only if something holds
        // them by value
        if[ti2 >= 0 && G_cd_internc == 0 && deref[qword[G_cd_tags + ti2 * 64 + 32]] != 95] {
            eval cd_emit_tag[ti2];
        };
        return;
    };
    if[cd_weq[0, "enumconst"] == 1 && G_cd_nw >= 4 && G_cd_internc == 0] {
        if[cd_claim[cd_wp[1], cd_wl[1]] == 1] {
            expr[v] = cd_atoi[cd_wp[3], cd_wl[3]];
            eval cd_const_int[cd_wp[1], cd_wl[1], v];
        };
        return;
    };
    if[cd_weq[0, "const"] == 1 && G_cd_nw >= 4 && G_cd_internc == 0] {
        if[cd_weq[2, "int"] == 1] {
            if[cd_claim[cd_wp[1], cd_wl[1]] == 1] {
                eval cd_const_int[cd_wp[1], cd_wl[1], cd_atoi[cd_wp[3], cd_wl[3]]];
            };
        } elif[cd_weq[2, "f64"] == 1 || cd_weq[2, "f32"] == 1] {
            mut expr[fp] = cd_wp[3];
            mut expr[fl] = cd_wl[3];
            mut expr[neg] = 0;
            if[fl > 0 && deref[fp] == 45] {
                op set[neg] = 1;
                op set[fp] += 1;
                op set[fl] -= 1;
            };
            if[cd_float_ok[fp, fl] == 1 && cd_claim[cd_wp[1], cd_wl[1]] == 1] {
                eval buf_cstr[G_cd_consts, "const "];
                eval buf_mem[G_cd_consts, cd_wp[1], cd_wl[1]];
                eval buf_cstr[G_cd_consts, ": f64 = "];
                if[neg == 1] {
                    eval buf_cstr[G_cd_consts, "0.0 - "];
                };
                eval buf_mem[G_cd_consts, fp, fl];
                eval buf_cstr[G_cd_consts, ";\n"];
            };
        };
        return;
    };
    if[cd_weq[0, "macro"] == 1 && G_cd_nw >= 3 && G_cd_internc == 0] {
        if[cd_has[cd_wp[2], cd_wl[2], "fn("] == 1 && G_cd_nonative == 0] {
            // only the macros the importer's source names are worth a wrapper
            if[cd_in_source[cd_wp[1], cd_wl[1]] == 1] {
                eval cd_macro_thunk[li];
            };
        };
        return;
    };
    if[cd_weq[0, "func"] == 1 && G_cd_nw >= 3] {
        if[cd_flag["static"] == 1 || cd_flag["inline"] == 1] {
            // C the header defines: native, through a wrapper sigcc compiles
            if[G_cd_internc == 0 && G_cd_nonative == 0 && cd_flag["def"] == 1 && cd_weq[1, "main"] == 0] {
                eval cd_func[cd_wp[1], cd_wl[1], cd_wp[2], cd_wl[2], 1];
            };
            return;
        };
        if[G_cd_internc == 1 && cd_flag["def"] == 0] {
            return;
        };
        mut expr[fmode] = 0;
        if[G_cd_internc == 0 && cd_internc_defines[cd_wp[1], cd_wl[1]] == 1] {
            op set[fmode] = 3;
        };
        eval cd_func[cd_wp[1], cd_wl[1], cd_wp[2], cd_wl[2], fmode];
        return;
    };
    if[cd_weq[0, "var"] == 1 && G_cd_nw >= 3 && G_cd_internc == 0] {
        if[cd_flag["static"] == 1] {
            return;
        };
        expr[vt] = cd_map[cd_wp[2], cd_wl[2]];
        if[vt == 0 || cstr_eq[vt, "void"] == 1] {
            return;
        };
        if[cd_has[vt, cstr_len[vt], "array[rawptr"] == 1] {
            // a foreign global of pointers has no C mapping
            return;
        };
        if[cd_claim[cd_wp[1], cd_wl[1]] == 0] {
            return;
        };
        eval buf_cstr[G_cd_funcs, "    expr "];
        eval buf_mem[G_cd_funcs, cd_wp[1], cd_wl[1]];
        eval buf_cstr[G_cd_funcs, ": "];
        eval buf_cstr[G_cd_funcs, vt];
        eval buf_cstr[G_cd_funcs, ";\n"];
    };
}

declare func[cd_const_int(p[ptr], n[int], v[int])] return[void] {
    eval buf_cstr[G_cd_consts, "const "];
    eval buf_mem[G_cd_consts, p, n];
    eval buf_cstr[G_cd_consts, ": i64 = "];
    if[v < 0 - 9223372036854775807] {
        // INT64_MIN has no positive literal
        eval buf_cstr[G_cd_consts, "0 - 9223372036854775807 - 1"];
    } elif[v < 0] {
        eval buf_cstr[G_cd_consts, "0 - "];
        eval buf_int[G_cd_consts, 0 - v];
    } else {
        eval buf_int[G_cd_consts, v];
    };
    eval buf_cstr[G_cd_consts, ";\n"];
}

// the tags of the dump, with the typedef names that give a struct, union or
// enum an ordinary name
declare func[cd_scan_tags()] return[void] {
    op set[G_cd_tagcap] = 256;
    op set[G_cd_tags] = fe_alloc[G_cd_tagcap * 64];
    op set[G_cd_ntags] = 0;
    mut expr[li] = 0;
    limit[][li < G_cd_nl][li += 1] {
        eval cd_split[li];
        if[cd_weq[0, "struct"] == 1 || cd_weq[0, "union"] == 1] {
            mut expr[k] = 1;
            if[cd_weq[0, "union"] == 1] {
                op set[k] = 2;
            };
            expr[ti] = cd_tag_add[cd_wp[1], cd_wl[1], k];
            expr[e] = G_cd_tags + ti * 64;
            if[cd_weq[2, "opaque"] == 0] {
                op set[qword[e + 24]] = 1;
                op set[qword[e + 40]] = cd_keyval["size"];
                op set[qword[e + 48]] = cd_keyval["align"];
                op set[qword[e + 56]] = li;
            };
        } elif[cd_weq[0, "enum"] == 1] {
            expr[ti2] = cd_tag_add[cd_wp[1], cd_wl[1], 3];
            expr[e2] = G_cd_tags + ti2 * 64;
            op set[qword[e2 + 24]] = 1;
            op set[qword[e2 + 48]] = fe_cstr_of[cd_wp[2], cd_wl[2]];
        } elif[cd_weq[0, "skip"] == 1 && G_cd_nw >= 3 && (cd_weq[1, "struct"] == 1 || cd_weq[1, "union"] == 1)] {
            mut expr[k2] = 1;
            if[cd_weq[1, "union"] == 1] {
                op set[k2] = 2;
            };
            expr[ti3] = cd_tag_add[cd_wp[2], cd_wl[2], k2];
            op set[qword[G_cd_tags + ti3 * 64 + 24]] = 2;
        } elif[cd_weq[0, "typedef"] == 1 && G_cd_nw >= 3] {
            expr[tt] = cd_type_tag[cd_wp[2], cd_wl[2]];
            if[tt >= 0] {
                expr[e3] = G_cd_tags + tt * 64;
                expr[cur] = qword[e3 + 32];
                if[qword[e3 + 16] < 16 && deref[cur] == 95 && cd_name_ok[cd_wp[1], cd_wl[1]] == 1] {
                    op set[qword[e3 + 32]] = fe_cstr_of[cd_wp[1], cd_wl[1]];
                    op set[qword[e3 + 16]] = qword[e3 + 16] + 16;
                };
            };
        };
    };
}

// the Sigma source for a header's dump [src, n): its types, foreign block
// and constants. src_id / pos place W034 at the use header. In internc mode
// only the declarations of the functions the C defines.
declare func[cdecls_translate(src[ptr], n[int], src_id[int], pos[int], internc[int])] return[ptr] {
    op set[G_cd_src] = src_id;
    op set[G_cd_pos] = pos;
    op set[G_cd_internc] = internc;
    op set[G_cd_types] = buf_new[4096];
    op set[G_cd_funcs] = buf_new[4096];
    op set[G_cd_consts] = buf_new[4096];
    op set[G_cd_w] = fe_alloc[16 * 16];
    op set[G_cd_nfuncs] = buf_new[256];
    op set[G_cd_pre] = buf_new[64];
    op set[G_cd_thunks] = buf_new[256];
    op set[G_cd_units] = fe_alloc[16 * 16];
    op set[G_cd_seencap] = 4096;
    op set[G_cd_seen] = fe_alloc[G_cd_seencap * 16];
    op set[G_cd_nseen] = 0;
    eval cd_index[src, n];
    eval cd_scan_tags[];
    mut expr[li] = 0;
    limit[][li < G_cd_nl][li += 1] {
        eval cd_line[li];
    };
    expr[out] = buf_new[buf_len[G_cd_types] + buf_len[G_cd_funcs] + buf_len[G_cd_consts] + 64];
    if[internc == 1] {
        // declarations for the root module: sigcc compiles the bodies
        if[buf_len[G_cd_funcs] > 0] {
            eval buf_cstr[out, "foreign \"sigcc\" {\n"];
            eval buf_mem[out, buf_data[G_cd_funcs], buf_len[G_cd_funcs]];
            eval buf_cstr[out, "}\n"];
        };
        return out;
    };
    eval buf_cstr[out, "mode[functional];\n"];
    eval buf_mem[out, buf_data[G_cd_types], buf_len[G_cd_types]];
    if[buf_len[G_cd_funcs] > 0] {
        eval buf_cstr[out, "foreign \"C\" {\n"];
        eval buf_mem[out, buf_data[G_cd_funcs], buf_len[G_cd_funcs]];
        eval buf_cstr[out, "}\n"];
    };
    if[buf_len[G_cd_nfuncs] > 0] {
        eval buf_cstr[out, "foreign \"sigcc\" {\n"];
        eval buf_mem[out, buf_data[G_cd_nfuncs], buf_len[G_cd_nfuncs]];
        eval buf_cstr[out, "}\n"];
    };
    eval buf_mem[out, buf_data[G_cd_consts], buf_len[G_cd_consts]];
    return out;
}

// the C of the wrappers the last translation needs, and what goes before the
// header's #include (0 when there are none)
declare func[cdecls_pre()] return[ptr] {
    return buf_cstr_copy[G_cd_pre];
}

declare func[cdecls_thunks()] return[ptr] {
    if[buf_len[G_cd_thunks] == 0] {
        return 0;
    };
    return buf_cstr_copy[G_cd_thunks];
}

declare func[cdecls_set_nonative(v[int])] return[void] {
    op set[G_cd_nonative] = v;
}

// the header being imported and the file that imports it (for -I)
declare func[cdecls_set_origin(hname[ptr], importer[ptr])] return[void] {
    op set[G_cd_hname] = hname;
    op set[G_cd_importer] = importer;
}
