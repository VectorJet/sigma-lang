/*
 * compiler/interp/text — part of the SigScript interpreter (see interp.sig).
 */

use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_new,
    cstr_addr,
    cstr_at,
    cstr_len,
    err_cstr,
    err_mem,
    fe_exit,
    mem_eq,
    range_is,
    from rt
];
use[sigil_word from sigma::compiler::interp::sigil_kw];

// ── bytes and cells ─────────────────────────────────────────────────────

export func ib[p: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p, rawptr], u8] as i64;
    };
}

export func ld[p: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p, rawptr], i64];
    };
}

export func st[p: i64, v: i64] {
    @unsafe {
        set deref[bitcast[p, rawptr], i64] = v;
    };
}

// cell i of the i64 array a
export func at8[a: i64, i: i64] return[i64] {
    return ld[a +% i *% 8];
}

export func put8[a: i64, i: i64, v: i64] {
    st[a +% i *% 8, v];
}

// the stores of an overflow-checked add or sub: the result r, the two sign
// masks x1 and x2, m = x1 & x2 (negative: overflowed) and the flag c, into
// the operand-slot words of the instruction; returns c
export func ovf_store[fr: i64, ins: i64, dst: i64, r: i64, x1: i64, x2: i64, m: i64] return[i64] {
    mut c: i64 = 0;
    if[m < 0] {
        set c = 1;
    };
    put8[fr, dst, r];
    put8[fr, ld[ins +% 80], x1];
    put8[fr, ld[ins +% 144], x2];
    put8[fr, ld[ins +% 208], m];
    put8[fr, ld[ins +% 272], c];
    return c;
}

// logical shift right
export func lshr[x: i64, n: i64] return[i64] {
    @unsafe {
        return bitcast[bitcast[x, u64] >> (n as u64), i64];
    };
}

// ── errors ──────────────────────────────────────────────────────────────

export mut G_line: i64  = 0; // the line being read (its start), for reports
export mut G_lfile: i64 = 0; // the name of the source being read
export mut G_fname: i64 = 0; // the function being decoded or run (cstr)

func line_len[p: i64] return[i64] {
    mut n: i64 = 0;
    limit[ib[p +% n] != 10 && ib[p +% n] != 0][n +%= 1] {};
    return n;
}

export func ierr[msg_text: cstr] {
    err_cstr["sigc run: interpreter: "];
    err_cstr[msg_text];
    if[G_fname != 0] {
        err_cstr[" (in "];
        err_cstr[cstr_at[G_fname]];
        err_cstr[")"];
    };
    err_cstr["\n"];
    if[G_line != 0] {
        err_cstr["  at: "];
        err_mem[G_line, line_len[G_line]];
        err_cstr["\n"];
    };
    fe_exit[70];
}

export func cat_mem[a_text: cstr, p: i64, n: i64] return[cstr] {
    expr b = buf_new[128];
    buf_cstr[b, a_text];
    buf_cstr[b, ": "];
    buf_mem_n[b, p, n];
    return cstr_at[buf_cstr_copy[b]];
}

func buf_mem_n[b: i64, p: i64, n: i64] {
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        buf_byte[b, ib[p +% i]];
    };
}

// ── the line cursor ─────────────────────────────────────────────────────

export mut G_p: i64  = 0; // the cursor
export mut G_e: i64  = 0; // the end of the line
export mut G_wp: i64 = 0; // the last word read
export mut G_wn: i64 = 0;

export func ws[] {
    limit[G_p < G_e && (ib[G_p] == 32 || ib[G_p] == 9)][G_p +%= 1] {};
}

export func at_c[c: i64] return[i64] {
    ws[];
    if[G_p < G_e && ib[G_p] == c] {
        return 1;
    };
    return 0;
}

export func eat[c: i64] return[i64] {
    if[at_c[c] == 1] {
        set G_p +%= 1;
        return 1;
    };
    return 0;
}

export func want[c: i64] {
    if[eat[c] == 0] {
        expr b = buf_new[32];
        buf_cstr[b, "expected '"];
        buf_byte[b, c];
        buf_cstr[b, "'"];
        ierr[cstr_at[buf_cstr_copy[b]]];
    };
}

export func is_name_char[c: i64] return[i64] {
    if[(c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95 || c == 46 || c == 36] {
        return 1;
    };
    return 0;
}

// a name (letters, digits, _ . $) at the cursor into G_wp / G_wn; 0 if none
export func rdword[] return[i64] {
    ws[];
    set G_wp = G_p;
    limit[G_p < G_e && is_name_char[ib[G_p]] == 1][G_p +%= 1] {};
    set G_wn = G_p -% G_wp;
    return G_wn;
}

export func word_is[s_text: cstr] return[i64] {
    expr s = cstr_addr[s_text];
    return range_is[G_wp, G_wn, s_text];
}

// the sigIL word (sigil_kw.h) the last rdword read: a K_, or 0 for any
// other name
export func word_kw[] return[i64] {
    return sigil_word[cstr_at[G_wp], G_wn];
}

// is the next word the sigIL word k? (the cursor moves past it only when it is)
export func eat_kw[k: i64] return[i64] {
    expr save = G_p;
    if[rdword[] > 0 && word_kw[] == k] {
        return 1;
    };
    set G_p = save;
    return 0;
}

export func want_word[] {
    if[rdword[] == 0] {
        ierr["expected a name"];
    };
}

// ── numbers ─────────────────────────────────────────────────────────────

export mut G_nfloat: i64 = 0; // the last number was a float
export mut G_nval: i64   = 0; // its value: the integer, or the f64 bits

export func is_num_start[] return[i64] {
    ws[];
    if[G_p >= G_e] {
        return 0;
    };
    expr c = ib[G_p];
    if[c >= 48 && c <= 57] {
        return 1;
    };
    if[c == 45 && G_p +% 1 < G_e && ib[G_p +% 1] >= 48 && ib[G_p +% 1] <= 57] {
        return 1;
    };
    return 0;
}

export func rdnum[] {
    ws[];
    mut neg: i64 = 0;
    if[eat[45] == 1] {
        set neg = 1;
    };
    set G_nfloat = 0;
    mut v: i64   = 0;
    if[G_p +% 1 < G_e && ib[G_p] == 48 && ib[G_p +% 1] == 120 && hex_float_at[G_p +% 2] == 1] {
        hex_float[neg];
        return;
    };
    if[G_p +% 1 < G_e && ib[G_p] == 48 && (ib[G_p +% 1] == 120 || ib[G_p +% 1] == 98)] {
        expr radix_b = ib[G_p +% 1];
        set G_p +%= 2;
        limit[G_p < G_e][G_p +%= 1] {
            expr c = ib[G_p];
            if[c == 95] {
                continue;
            };
            mut d: i64 = 0 -% 1;
            if[c >= 48 && c <= 57] {
                set d = c -% 48;
            } elif[c >= 97 && c <= 102] {
                set d = c -% 87;
            } elif[c >= 65 && c <= 70] {
                set d = c -% 55;
            };
            if[d < 0] {
                break;
            };
            if[radix_b == 120] {
                set v = (v << 4) | d;
            } else {
                set v = (v << 1) | d;
            };
        };
    } else {
        expr start = G_p;
        limit[G_p < G_e && ((ib[G_p] >= 48 && ib[G_p] <= 57) || ib[G_p] == 95)][G_p +%= 1] {
            if[ib[G_p] != 95] {
                set v = v *% 10 +% (ib[G_p] -% 48);
            };
        };
        if[G_p < G_e && (ib[G_p] == 46 || ib[G_p] == 101 || ib[G_p] == 69)] {
            set G_p = start;
            float_num[neg];
            return;
        };
    };
    if[neg == 1] {
        set v = 0 -% v;
    };
    set G_nval = v;
}

func hex_digit[c: i64] return[i64] {
    if[c >= 48 && c <= 57] {
        return c -% 48;
    };
    if[c >= 97 && c <= 102] {
        return c -% 87;
    };
    if[c >= 65 && c <= 70] {
        return c -% 55;
    };
    return 0 -% 1;
}

// is the hex number at q a float (0x1.8p+1)?
func hex_float_at[q0: i64] return[i64] {
    mut q: i64 = q0;
    limit[q < G_e && hex_digit[ib[q]] >= 0][q +%= 1] {};
    if[q < G_e && (ib[q] == 46 || ib[q] == 112)] {
        return 1;
    };
    return 0;
}

// 0xH.HHHp[+-]E at the cursor (sign already read): exact for f64 literals
func hex_float[neg: i64] {
    set G_p +%= 2;
    mut m: i64 = 0;
    mut e: i64 = 0;
    limit[G_p < G_e && hex_digit[ib[G_p]] >= 0][G_p +%= 1] {
        set m = (m << 4) | hex_digit[ib[G_p]];
    };
    if[G_p < G_e && ib[G_p] == 46] {
        set G_p +%= 1;
        limit[G_p < G_e && hex_digit[ib[G_p]] >= 0][G_p +%= 1] {
            if[m < 72057594037927936] {
                set m = (m << 4) | hex_digit[ib[G_p]];
                set e -= 4;
            };
        };
    };
    if[G_p < G_e && ib[G_p] == 112] {
        set G_p +%= 1;
        mut es: i64 = 1;
        if[G_p < G_e && ib[G_p] == 45] {
            set es = 0 -% 1;
            set G_p +%= 1;
        } elif[G_p < G_e && ib[G_p] == 43] {
            set G_p +%= 1;
        };
        mut ev: i64 = 0;
        limit[G_p < G_e && ib[G_p] >= 48 && ib[G_p] <= 57][G_p +%= 1] {
            set ev = ev *% 10 +% (ib[G_p] -% 48);
        };
        set e += es *% ev;
    };
    mut f: f64 = m as f64;
    limit[e > 0][e -= 1] {
        set f = f * 2.0;
    };
    limit[e < 0][e += 1] {
        set f = f / 2.0;
    };
    if[neg == 1] {
        set f = 0.0 - f;
    };
    set G_nfloat = 1;
    @unsafe {
        set G_nval = bitcast[f, i64];
    };
}

// a decimal float at the cursor (sign already read): G_nval its f64 bits.
// Not correctly rounded in every last bit; sigc writes few float literals.
func float_num[neg: i64] {
    mut m: f64     = 0.0;
    mut scale: i64 = 0;
    limit[G_p < G_e && ib[G_p] >= 48 && ib[G_p] <= 57][G_p +%= 1] {
        set m = m * 10.0 + ((ib[G_p] -% 48) as f64);
    };
    if[G_p < G_e && ib[G_p] == 46] {
        set G_p +%= 1;
        limit[G_p < G_e && ib[G_p] >= 48 && ib[G_p] <= 57][G_p +%= 1] {
            set m = m * 10.0 + ((ib[G_p] -% 48) as f64);
            set scale -= 1;
        };
    };
    if[G_p < G_e && (ib[G_p] == 101 || ib[G_p] == 69)] {
        set G_p +%= 1;
        mut es: i64 = 1;
        if[G_p < G_e && ib[G_p] == 45] {
            set es = 0 -% 1;
            set G_p +%= 1;
        } elif[G_p < G_e && ib[G_p] == 43] {
            set G_p +%= 1;
        };
        mut ev: i64 = 0;
        limit[G_p < G_e && ib[G_p] >= 48 && ib[G_p] <= 57][G_p +%= 1] {
            set ev = ev *% 10 +% (ib[G_p] -% 48);
        };
        set scale += es *% ev;
    };
    limit[scale > 0][scale -= 1] {
        set m = m * 10.0;
    };
    limit[scale < 0][scale += 1] {
        set m = m / 10.0;
    };
    if[neg == 1] {
        set m = 0.0 - m;
    };
    set G_nfloat = 1;
    @unsafe {
        set G_nval = bitcast[m, i64];
    };
}


export func starts[p: i64, e: i64, s_text: cstr] return[i64] {
    expr n = cstr_len[s_text];
    if[e -% p < n] {
        return 0;
    };
    return mem_eq[p, n, s_text, n];
}

export func line_end_of[p: i64, se: i64] return[i64] {
    mut q: i64 = p;
    limit[q < se && ib[q] != 10][q +%= 1] {};
    return q;
}
