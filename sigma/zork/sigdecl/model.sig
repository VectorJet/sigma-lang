/*
 * zork/sigdecl/model — the declaration model sigdecl reads, explains and writes.
 *
 * sigdecl is Zork's cdecl: it turns a Sigma declaration into English, English
 * into a Sigma declaration, and answers structured questions about one (is it
 * mut, what does it own, which effects). Every direction goes through this
 * model, a small tree of records built from the compiler's own parse and
 * types (zork/sigdecl/build), never from a grammar of its own.
 *
 * A record is 64 bytes:
 *   +0 kind (SD_* for a declaration, SDT_* for a type)
 *   +8 name (bytes)  +16 name length
 *   +24 flags (SDF_*)
 *   +32 a: the declared type, or a type's inner / element / ok / return type
 *   +40 b: a list (parameters, fields, members, type arguments, err type)
 *   +48 c: a number (qualifier keyword, int bits) or a second text
 *   +56 next: the next record in a list
 * Records are built on demand and dropped with the query: the model never
 * holds what the compiler knows (book 22.5, query, never hold).
 */

use[SDF_SIGNED, SDT_INT from kinds];
use[buf_byte, buf_cstr_copy, buf_int, buf_new, cstr_addr, cstr_at, cstr_len, fe_alloc from rt];

const SD_SIZE: i64 = 72;

export func sd_new[kind: i64] return[i64] {
    @unsafe {
        expr r                             = fe_alloc[SD_SIZE];
        set deref[bitcast[r, rawptr], i64] = kind;
        return r;
    };
}

// an int type of `bits` bits, named i<bits> or u<bits>
export func sd_int[bits: i64, signed: i64] return[i64] {
    expr r = sd_new[SDT_INT];
    sd_set_c[r, bits];
    expr b = buf_new[8];
    if[signed == 1] {
        sd_set_flags[r, SDF_SIGNED];
        buf_byte[b, 105];
    } else {
        buf_byte[b, 117];
    };
    buf_int[b, bits];
    expr s: cstr = cstr_at[buf_cstr_copy[b]];
    sd_set_name[r, s, cstr_len[s]];
    return r;
}

export func sd_kind[r: i64] return[i64] {
    @unsafe { return deref[bitcast[r, rawptr], i64]; };
}

export func sd_name[r: i64] return[i64] {
    @unsafe { return deref[bitcast[r +% 8, rawptr], i64]; };
}

export func sd_name_len[r: i64] return[i64] {
    @unsafe { return deref[bitcast[r +% 16, rawptr], i64]; };
}

export func sd_set_name[r: i64, p_text: cstr, n: i64] {
    expr p = cstr_addr[p_text];
    @unsafe {
        set deref[bitcast[r +% 8, rawptr], i64]  = p;
        set deref[bitcast[r +% 16, rawptr], i64] = n;
    };
}

export func sd_flags[r: i64] return[i64] {
    @unsafe { return deref[bitcast[r +% 24, rawptr], i64]; };
}

export func sd_set_flags[r: i64, f: i64] {
    @unsafe { set deref[bitcast[r +% 24, rawptr], i64] = f; };
}

export func sd_a[r: i64] return[i64] {
    @unsafe { return deref[bitcast[r +% 32, rawptr], i64]; };
}

export func sd_set_a[r: i64, v: i64] {
    @unsafe { set deref[bitcast[r +% 32, rawptr], i64] = v; };
}

export func sd_b[r: i64] return[i64] {
    @unsafe { return deref[bitcast[r +% 40, rawptr], i64]; };
}

export func sd_set_b[r: i64, v: i64] {
    @unsafe { set deref[bitcast[r +% 40, rawptr], i64] = v; };
}

export func sd_c[r: i64] return[i64] {
    @unsafe { return deref[bitcast[r +% 48, rawptr], i64]; };
}

export func sd_set_c[r: i64, v: i64] {
    @unsafe { set deref[bitcast[r +% 48, rawptr], i64] = v; };
}

export func sd_next[r: i64] return[i64] {
    @unsafe { return deref[bitcast[r +% 56, rawptr], i64]; };
}

export func sd_set_next[r: i64, v: i64] {
    @unsafe { set deref[bitcast[r +% 56, rawptr], i64] = v; };
}

// what a function's effect[...] clause says ("io, m::config"), or null
export func sd_effects[r: i64] return[cstr] {
    @unsafe { return cstr_at[deref[bitcast[r +% 64, rawptr], i64]]; };
}

export func sd_set_effects[r: i64, s_text: cstr] {
    @unsafe { set deref[bitcast[r +% 64, rawptr], i64] = cstr_addr[s_text]; };
}

// the number of records in the list starting at r
export func sd_count[r: i64] return[i64] {
    mut n: i64  = 0;
    mut it: i64 = r;
    limit[it != 0] {
        set n +%= 1;
        set it = sd_next[it];
    };
    return n;
}
