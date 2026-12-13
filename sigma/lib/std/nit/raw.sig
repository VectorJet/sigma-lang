/*
 * std/nit/raw — the lints' C strings, byte buffers and pointer vectors.
 *
 * The lints keep the compiler-era shape: names and texts are addresses of
 * NUL-terminated bytes (i64), a buffer is a growable byte block, a vector a
 * growable list of i64s. Everything is allocated once and never freed: a
 * nit worker lints one file and exits.
 */

use[std::io];
use[std::alloc::heap];

// n bytes that live until the process ends
func raw_alloc[n: i64] return[i64] {
    @unsafe {
        match heap::malloc[n + 8] {
            Ok[p] => { return bitcast[p, i64]; },
            Err[e] => { panic["nit: out of memory"]; },
        };
    };
    return 0;
}

func raw_copy[d: i64, s: i64, n: i64] {
    @unsafe {
        over[i = 0 until n] {
            set deref[bitcast[d + i, rawptr], u8] = deref[bitcast[s + i, rawptr], u8];
        };
    };
}

// the byte at address p (+ i)
func byte_of[p: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p, rawptr], u8] as i64;
    };
}

func byte_at[p: i64, i: i64] return[i64] {
    return byte_of[p +% i];
}

// a cstr as an address, and back
// n bytes for the lint table
func fe_alloc[n: i64] return[i64] {
    return raw_alloc[n];
}

func cstr_addr[s: cstr] return[i64] {
    @unsafe {
        return bitcast[s, i64];
    };
}

func cstr_at[p: i64] return[cstr] {
    @unsafe {
        return bitcast[p, cstr];
    };
}

func cstr_len[s: cstr] return[i64] {
    expr p     = cstr_addr[s];
    mut n: i64 = 0;
    limit[byte_of[p +% n] != 0][n +%= 1] {};
    return n;
}

// the C strings at a and b are equal (1) or not (0)
func cstr_eq[a: i64, b: cstr] return[i64] {
    expr q     = cstr_addr[b];
    mut k: i64 = 0;
    limit {
        expr c = byte_of[a +% k];
        if[c != byte_of[q +% k]] {
            return 0;
        };
        if[c == 0] {
            return 1;
        };
        set k +%= 1;
    };
    return 0;
}

// the ranges p[0..n) and q[0..m) are equal
func mem_eq[p: i64, n: i64, q: cstr, m: i64] return[i64] {
    if[n != m] {
        return 0;
    };
    expr qa    = cstr_addr[q];
    mut k: i64 = 0;
    limit[k < n][k +%= 1] {
        if[byte_of[p +% k] != byte_of[qa +% k]] {
            return 0;
        };
    };
    return 1;
}

// the range p[0..n) equals the C string c
func range_is[p: i64, n: i64, c: cstr] return[i64] {
    return mem_eq[p, n, c, cstr_len[c]];
}

// a NUL-terminated copy of n bytes at p
func fe_cstr_of[p: i64, n: i64] return[i64] {
    expr d = raw_alloc[n +% 1];
    raw_copy[d, p, n];
    @unsafe {
        set deref[bitcast[d +% n, rawptr], u8] = 0;
    };
    return d;
}

func cview[p: i64, n: i64] return[str] {
    if[n == 0] {
        return "";
    };
    @unsafe {
        return view[bitcast[p, ptr[u8]], n] as str;
    };
}

func err_cstr[s: cstr] {
    io::eprint[[cview[cstr_addr[s], cstr_len[s]]]];
}

// ---- buffers: [data, len, cap] ------------------------------------------------

func word[p: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p, rawptr], i64];
    };
}

func set_word[p: i64, v: i64] {
    @unsafe {
        set deref[bitcast[p, rawptr], i64] = v;
    };
}

func buf_new[cap0: i64] return[i64] {
    mut c: i64 = cap0;
    if[c < 16] {
        set c = 16;
    };
    expr b = raw_alloc[24];
    set_word[b, raw_alloc[c]];
    set_word[b +% 8, 0];
    set_word[b +% 16, c];
    return b;
}

func buf_reserve[b: i64, extra: i64] {
    expr n     = word[b +% 8];
    mut c: i64 = word[b +% 16];
    if[n +% extra <= c] {
        return;
    };
    limit[n +% extra > c] {
        set c = c *% 2;
    };
    expr d = raw_alloc[c];
    raw_copy[d, word[b], n];
    set_word[b, d];
    set_word[b +% 16, c];
}

func buf_len[b: i64] return[i64] {
    return word[b +% 8];
}

func buf_mem[b: i64, p: i64, n: i64] {
    buf_reserve[b, n];
    raw_copy[word[b] +% word[b +% 8], p, n];
    set_word[b +% 8, word[b +% 8] +% n];
}

func buf_byte[b: i64, c: i64] {
    buf_reserve[b, 1];
    @unsafe {
        set deref[bitcast[word[b] +% word[b +% 8], rawptr], u8] = c as u8;
    };
    set_word[b +% 8, word[b +% 8] +% 1];
}

func buf_cstr[b: i64, s: cstr] {
    buf_mem[b, cstr_addr[s], cstr_len[s]];
}

// signed decimal
func buf_int[b: i64, v: i64] {
    if[v < 0] {
        buf_byte[b, 45];
        if[v == 0 -% 9223372036854775807 -% 1] {
            buf_cstr[b, "9223372036854775808"];
            return;
        };
        buf_int[b, 0 -% v];
        return;
    };
    if[v >= 10] {
        buf_int[b, v / 10];
    };
    buf_byte[b, 48 +% v % 10];
}

// the buffer's bytes as a fresh C string
func buf_cstr_copy[b: i64] return[i64] {
    return fe_cstr_of[word[b], word[b +% 8]];
}

// write the buffer to fd 1 (stdout) or 2 (stderr)
func out_buf[fd: i64, b: i64] return[i64] {
    expr s = cview[word[b], word[b +% 8]];
    if[fd == 2] {
        io::eprint[[s]];
    } else {
        io::print[s];
    };
    return 0;
}

// a C string built from parts
func cat2[a: cstr, b: cstr] return[cstr] {
    expr x = buf_new[64];
    buf_cstr[x, a];
    buf_cstr[x, b];
    return cstr_at[buf_cstr_copy[x]];
}

func cat3[a: cstr, b: cstr, c: cstr] return[cstr] {
    return cat2[cat2[a, b], c];
}

// ---- vectors of i64: [items, len, cap] ----------------------------------------

func vec_new[] return[i64] {
    expr v = raw_alloc[24];
    set_word[v, raw_alloc[64]];
    set_word[v +% 8, 0];
    set_word[v +% 16, 8];
    return v;
}

func vec_push[v: i64, x: cstr] {
    expr n = word[v +% 8];
    if[n == word[v +% 16]] {
        expr d = raw_alloc[n *% 16];
        raw_copy[d, word[v], n *% 8];
        set_word[v, d];
        set_word[v +% 16, n *% 2];
    };
    set_word[word[v] +% n *% 8, cstr_addr[x]];
    set_word[v +% 8, n +% 1];
}

func vec_len[v: i64] return[i64] {
    return word[v +% 8];
}

func vec_at[v: i64, i: i64] return[i64] {
    return word[word[v] +% i *% 8];
}
