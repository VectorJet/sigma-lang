/*
 * zork/sigdecl/declare — English to the sigdecl model (cdecl's "declare").
 *
 *   buf as mutable array of 16 bytes          -> mut buf: array[u8, 16];
 *   mutable buf as owned slice of bytes        -> mut buf: own slice[u8];
 *   type Bytes as owned mutable slice of bytes -> type Bytes = own mut slice[u8];
 *   function load taking path as string and out as mutable slice of bytes
 *       returning result of i64 or error IOError
 *                                               -> func load[path: str, out: mut slice[u8]] return[i64!IOError];
 *
 * The words are a small controlled English, the inverse of zork/sigdecl/explain:
 *   type     [owned | mutable | in-out | non-escaping | isolated | optional]...
 *            pointer to T | slice of T | array of N T | integer from A to B
 *            function|closure [taking T, ...] [returning T]
 *            result of T or error E | one of T, T or T
 *            [signed | unsigned] N-bit integer | N-bit float | integer | byte
 *            boolean | character | string | C string | raw pointer | nothing
 *            a NAME (a store, alias, interface or type parameter)
 * a / an / the and a trailing "value(s)" are skipped, and plurals are read as
 * the singular. sd_declare returns the record, or 0 with a message in
 * sd_declare_error[] saying where the words stopped making sense.
 */

use[
    SDF_COMPTIME,
    SDF_EFFECT,
    SDF_EXPORT,
    SDF_FOREIGN,
    SDF_GENERIC,
    SDF_ISOLATED,
    SDF_MUT,
    SDF_PRED,
    SDF_PUBLIC,
    SDF_PURE,
    SDF_READONLY,
    SDF_UNSAFE,
    SDG_GEN,
    SDQ_MUT,
    SDT_APPLY,
    SDT_ARRAY,
    SDT_CLOSURE,
    SDT_FUNC,
    SDT_INT,
    SDT_LIT,
    SDT_NAMED,
    SDT_PRIM,
    SDT_QUAL,
    SDT_RANGE,
    SDT_RESULT,
    SDT_SLICE,
    SDT_UNION,
    SD_ALIAS,
    SD_BINDING,
    SD_CONST,
    SD_FIELD,
    SD_FUNC,
    SD_PARAM,
    SD_STORE,
    SD_TYPE,
    from kinds
];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_data,
    buf_len,
    buf_mem,
    buf_new,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_len,
    fe_alloc,
    fe_perm_begin,
    fe_perm_end,
    range_is,
    str_of,
    from rt
];
use[zork_noun_count, zork_noun_text, zork_noun_type from sigma::zork::tables];
use[
    sd_a,
    sd_c,
    sd_int,
    sd_kind,
    sd_new,
    sd_set_a,
    sd_set_b,
    sd_set_c,
    sd_set_flags,
    sd_set_name,
    sd_set_next,
    from sigma::zork::sigdecl::model
];
use[sdg_count, sdg_kind, sdg_mode, sdg_pat, sdg_sub, sdg_tok, sdg_toklen from sigma::zork::sigdecl::grammar];
use[sd_print_type from sigma::zork::sigdecl::print];
use[name_one_edit from sigma::compiler::infrastructure::types::scope];

const DW_MAX: i64 = 256;
mut G_dw: i64     = 0; // [p, n] word pairs
mut G_ndw: i64    = 0;
mut G_di: i64     = 0; // the next word
mut G_derr: i64   = 0; // the error message, or 0
mut G_far: i64    = 0; // the furthest word a grammar row reached
mut G_farmsg: i64 = 0; // what that row expected there
mut G_probe: i64  = 0; // 1 while trying lexicon nouns: no expectations

// where the words stopped making sense: a pointer into the text, or 0 (the end)
mut G_dstop: i64 = 0;

export func sd_declare_stop[] return[i64] {
    return G_dstop;
}

export func sd_declare_error[] return[cstr] {
    return cstr_at[G_derr];
}

func dw_p[i: i64] return[i64] {
    @unsafe { return deref[bitcast[G_dw +% i *% 16, rawptr], i64]; };
}

func dw_n[i: i64] return[i64] {
    @unsafe { return deref[bitcast[G_dw +% i *% 16 +% 8, rawptr], i64]; };
}

// is c a word character? ':' joins only as "::" (errors::CoreError)
func dw_wordc[p: i64, i: i64, n: i64] return[i64] {
    expr c = byte_of[p +% i];
    if[(c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95 || c == 45] {
        return 1;
    };
    if[c == 58 && ((i +% 1 < n && byte_of[p +% i +% 1] == 58) || (i > 0 && byte_of[p +% i -% 1] == 58))] {
        return 1;
    };
    return 0;
}

func dw_push[p: i64, n: i64] {
    @unsafe {
        set deref[bitcast[G_dw +% G_ndw *% 16, rawptr], i64]      = p;
        set deref[bitcast[G_dw +% G_ndw *% 16 +% 8, rawptr], i64] = n;
    };
    set G_ndw +%= 1;
}

// split the text into words: letters, digits, '_', '-' and "::" join a word;
// a comma and each parenthesis are words of their own; anything else
// (':', '.', spaces) only separates
func dw_split[p: i64, n: i64] {
    if[G_dw == 0] {
        fe_perm_begin[];
        set G_dw = fe_alloc[DW_MAX *% 16];
        fe_perm_end[];
    };
    set G_ndw     = 0;
    set G_di      = 0;
    set G_derr    = 0;
    set G_far     = 0;
    set G_farmsg  = 0;
    set G_fartypo = 0;
    mut i: i64    = 0;
    limit[i < n && G_ndw < DW_MAX] {
        expr c = byte_of[p +% i];
        if[c == 44 || c == 40 || c == 41] {
            dw_push[p +% i, 1];
            set i +%= 1;
        } elif[c == 34] {
            // a string literal is one word, quotes and all
            expr s0 = i;
            set i +%= 1;
            limit[i < n && byte_of[p +% i] != 34][i +%= 1] {
                if[byte_of[p +% i] == 92] {
                    set i +%= 1;
                };
            };
            set i +%= 1;
            if[i > n] {
                set i = n;
            };
            dw_push[p +% s0, i -% s0];
        } elif[dw_wordc[p, i, n] == 1] {
            expr s = i;
            limit[i < n && dw_wordc[p, i, n] == 1] {
                set i +%= 1;
            };
            dw_push[p +% s, i -% s];
        } else {
            set i +%= 1;
        };
    };
}

// is word i the C string w, ignoring case and a plural 's' / 'es'?
func dw_is[i: i64, w_text: cstr] return[i64] {
    expr w = cstr_addr[w_text];
    if[i >= G_ndw] {
        return 0;
    };
    expr p     = dw_p[i];
    mut n: i64 = dw_n[i];
    expr m     = cstr_len[w_text];
    mut k: i64 = 0;
    limit[k < 2][k +%= 1] {
        if[n == m] {
            mut same: i64 = 1;
            mut j: i64    = 0;
            limit[j < n][j +%= 1] {
                mut c: i64 = byte_of[p +% j];
                if[c >= 65 && c <= 90] {
                    set c +%= 32;
                };
                if[c != byte_of[w +% j]] {
                    set same = 0;
                };
            };
            if[same == 1] {
                return 1;
            };
        };
        // the plural: drop one trailing 's'
        if[n <= 1 || byte_of[p +% n -% 1] != 115] {
            return 0;
        };
        set n -%= 1;
    };
    return 0;
}

func dw_take[w_text: cstr] return[i64] {
    if[dw_is[G_di, w_text] == 1] {
        set G_di +%= 1;
        return 1;
    };
    return 0;
}

func dw_articles[] {
    limit[dw_is[G_di, "a"] == 1 || dw_is[G_di, "an"] == 1 || dw_is[G_di, "the"] == 1] {
        set G_di +%= 1;
    };
}

func d_fail[msg0_text: cstr] return[i64] {
    expr msg0 = cstr_addr[msg0_text];
    if[G_derr == 0] {
        // a grammar row that got further knows better what was missing
        mut msg: cstr = cstr_at[msg0];
        expr here     = G_di;
        if[G_farmsg != 0 && (G_far > G_di || G_fartypo == 1)] {
            set msg  = cstr_at[G_farmsg];
            set G_di = G_far;
        };
        expr b = buf_new[96];
        buf_cstr[b, msg];
        if[G_di < G_ndw] {
            buf_cstr[b, " (at '"];
            buf_mem[b, dw_p[G_di], dw_n[G_di]];
            buf_cstr[b, "')"];
        } else {
            buf_cstr[b, " (at the end)"];
        };
        set G_derr  = buf_cstr_copy[b];
        set G_dstop = 0;
        if[G_di < G_ndw] {
            set G_dstop = dw_p[G_di];
        };
        set G_di = here;
    };
    return 0;
}

func d_named[k: i64, p: i64, n: i64] return[i64] {
    expr r = sd_new[k];
    sd_set_name[r, cstr_at[p], n];
    return r;
}

// is the word all digits?
func dw_digits[i: i64] return[i64] {
    if[i >= G_ndw] {
        return 0;
    };
    mut j: i64 = 0;
    limit[j < dw_n[i]][j +%= 1] {
        if[byte_of[dw_p[i] +% j] < 48 || byte_of[dw_p[i] +% j] > 57] {
            return 0;
        };
    };
    return 1;
}

// "8-bit": the bit count, or 0
func dw_bits[i: i64] return[i64] {
    if[i >= G_ndw] {
        return 0;
    };
    expr p = dw_p[i];
    expr n = dw_n[i];
    if[n < 5 || range_is[p +% n -% 4, 4, "-bit"] == 0] {
        return 0;
    };
    mut v: i64 = 0;
    mut j: i64 = 0;
    limit[j < n -% 4][j +%= 1] {
        expr c = byte_of[p +% j];
        if[c < 48 || c > 57] {
            return 0;
        };
        set v = v *% 10 +% (c -% 48);
    };
    return v;
}

func d_prim[s_text: cstr] return[i64] {
    expr s = cstr_addr[s_text];
    return d_named[SDT_PRIM, s, cstr_len[s_text]];
}

// a list of types: T, T and T / T or T
func d_type_list[] return[i64] {
    mut head: i64 = 0;
    mut tail: i64 = 0;
    limit[G_di < G_ndw] {
        expr t = d_type[];
        if[t == 0] {
            return 0;
        };
        if[tail == 0] {
            set head = t;
        } else {
            sd_set_next[tail, t];
        };
        set tail = t;
        if[dw_take[","] == 0 && dw_take["and"] == 0 && dw_take["or"] == 0] {
            break;
        };
    };
    return head;
}

// [taking T, ...|nothing] [returning T] after "function" / "closure"
func d_callable[k: i64] return[i64] {
    expr r = sd_new[k];
    if[dw_take["taking"] == 1 && dw_take["nothing"] == 0] {
        expr ps = d_type_list_until_returning[];
        if[ps == 0 && G_derr != 0] {
            return 0;
        };
        sd_set_b[r, ps];
    };
    dw_take["and"];
    if[dw_take["returning"] == 1] {
        expr t = d_type[];
        if[t == 0] {
            return 0;
        };
        sd_set_a[r, t];
    } else {
        sd_set_a[r, d_prim["void"]];
    };
    return r;
}

// a parameter type list, stopping before "returning"
func d_type_list_until_returning[] return[i64] {
    mut head: i64 = 0;
    mut tail: i64 = 0;
    limit[G_di < G_ndw && dw_is[G_di, "returning"] == 0] {
        expr t = d_type[];
        if[t == 0] {
            return 0;
        };
        if[tail == 0] {
            set head = t;
        } else {
            sd_set_next[tail, t];
        };
        set tail = t;
        if[dw_take[","] == 0 && dw_take["and"] == 0] {
            break;
        };
    };
    return head;
}

// is s a primitive type name other than an int?
func is_prim_name[s: str] return[i64] {
    return match s {
        "f32" => 1,
        "f64" => 1,
        "cstr" => 1,
        "rawptr" => 1,
        "bool" => 1,
        "char" => 1,
        "str" => 1,
        "void" => 1,
        "any" => 1,
        _ => 0,
    };
}

// remember the furthest place a row failed and what it wanted there; a
// misspelling of the word wanted (G_fartypo) beats a plain expectation
mut G_fartypo: i64 = 0;

func d_expect[msg_text: cstr] {
    expr msg = cstr_addr[msg_text];
    if[G_probe == 0 && (G_di > G_far || (G_di == G_far && G_fartypo == 0))] {
        set G_far    = G_di;
        set G_farmsg = msg;
    };
}

// the row wanted pattern word [t, n) at G_di: when the word written is one
// edit from an alternative, say so
func d_expect_word[t: i64, n: i64] {
    mut s: i64 = t;
    mut e: i64 = t +% n;
    if[byte_of[s] == 94] {
        set s +%= 1;
    };
    if[byte_of[e -% 1] == 63] {
        set e -%= 1;
    };
    expr w = buf_new[64];
    if[G_di < G_ndw && G_probe == 0 && G_di >= G_far] {
        mut a: i64 = s;
        limit[a < e] {
            mut m: i64 = a;
            limit[m < e && byte_of[m] != 47] {
                set m +%= 1;
            };
            if[m -% a >= 3 && name_one_edit[dw_p[G_di], dw_n[G_di], a, m -% a] == 1] {
                buf_cstr[w, "did you mean '"];
                buf_mem[w, a, m -% a];
                buf_cstr[w, "'?"];
                set G_far     = G_di;
                set G_farmsg  = buf_cstr_copy[w];
                set G_fartypo = 1;
                return;
            };
            set a = m +% 1;
        };
    };
    buf_cstr[w, "expected '"];
    mut m2: i64 = s;
    limit[m2 < e && byte_of[m2] != 47] {
        set m2 +%= 1;
    };
    buf_mem[w, s, m2 -% s];
    buf_cstr[w, "'"];
    d_expect[cstr_at[buf_cstr_copy[w]]];
}

// does word i match the pattern word [t, n)? (alternatives w1/w2; ^ and ?
// dropped)
func dw_pat[i: i64, t: i64, n: i64] return[i64] {
    mut s: i64 = t;
    mut e: i64 = t +% n;
    if[byte_of[s] == 94] {
        set s +%= 1;
    };
    if[byte_of[e -% 1] == 63] {
        set e -%= 1;
    };
    limit[s < e] {
        mut m: i64 = s;
        limit[m < e && byte_of[m] != 47] {
            set m +%= 1;
        };
        expr w     = buf_new[32];
        mut j: i64 = s;
        limit[j < m][j +%= 1] {
            mut c: i64 = byte_of[j];
            if[c >= 65 && c <= 90] {
                set c +%= 32;
            };
            buf_byte[w, c];
        };
        if[dw_is[i, cstr_at[buf_cstr_copy[w]]] == 1] {
            return 1;
        };
        set s = m +% 1;
    };
    return 0;
}

// the record a row builds from what its slots read
func d_build[
    i: i64,
    k: i64,
    ta: i64,
    tb: i64,
    lst: i64,
    np: i64,
    nn: i64,
    hi: i64,
    sgn: i64,
    bits: i64,
    call: i64,
] return[i64] {
    if[k == SDT_FUNC || k == SDT_CLOSURE] {
        return call;
    };
    if[k == SDT_PRIM] {
        return d_prim[cstr_at[sdg_sub[i]]];
    };
    if[k == SDT_INT] {
        if[sdg_sub[i] == 1] {
            return sd_int[8, 0];
        };
        mut bs: i64 = bits;
        if[bs == 0] {
            set bs = 64;
        };
        mut sg: i64 = sgn;
        if[sg < 0] {
            set sg = 1;
        };
        return sd_int[bs, sg];
    };
    expr r = sd_new[k];
    sd_set_a[r, ta];
    if[k == SDT_QUAL] {
        sd_set_c[r, sdg_sub[i]];
    } elif[k == SDT_RESULT] {
        sd_set_b[r, tb];
    } elif[k == SDT_UNION] {
        sd_set_b[r, lst];
    } elif[k == SDT_ARRAY || k == SDT_RANGE] {
        sd_set_name[r, cstr_at[np], nn];
        if[k == SDT_RANGE] {
            sd_set_c[r, hi];
        };
    };
    return r;
}

// read the type of grammar row i at G_di; 0 (G_di unchanged) when it does not fit
func d_row[i: i64] return[i64] {
    expr k        = sdg_kind[i];
    expr at       = G_di;
    mut ta: i64   = 0;
    mut tb: i64   = 0;
    mut lst: i64  = 0;
    mut np: i64   = 0;
    mut nn: i64   = 0;
    mut hi: i64   = 0;
    mut sgn: i64  = 0 -% 1;
    mut bits: i64 = 0;
    mut call: i64 = 0;
    mut ok: i64   = 1;
    mut t: i64    = sdg_tok[sdg_pat[i]];
    limit[ok == 1 && byte_of[t] != 0] {
        expr n = sdg_toklen[t];
        if[byte_of[t] != 123] {
            if[dw_pat[G_di, t, n] == 1] {
                set G_di +%= 1;
            } elif[byte_of[t +% n -% 1] != 63] {
                d_expect_word[t, n];
                set ok = 0;
            };
        } elif[range_is[t, n, "{T}"] == 1 || range_is[t, n, "{T*}"] == 1 || range_is[t, n, "{T=}"] == 1 || range_is[t, n, "{T#}"] == 1 || range_is[t, n, "{E}"] == 1] {
            expr v = d_type[];
            if[v == 0] {
                set ok = 0;
            } elif[ta == 0] {
                set ta = v;
            } else {
                set tb = v;
            };
        } elif[range_is[t, n, "{Q}"] == 1] {
            dw_take[","];
            set ta = d_type[];
            if[ta == 0] {
                set ok = 0;
            };
        } elif[range_is[t, n, "{L}"] == 1] {
            set lst = d_type_list[];
            if[lst == 0] {
                set ok = 0;
            };
        } elif[range_is[t, n, "{CALL}"] == 1] {
            set call = d_callable[k];
            if[call == 0] {
                set ok = 0;
            };
        } elif[range_is[t, n, "{N}"] == 1] {
            if[dw_digits[G_di] == 1] {
                set np = dw_p[G_di];
                set nn = dw_n[G_di];
                set G_di +%= 1;
            } else {
                d_expect["expected a count"];
                set ok = 0;
            };
        } elif[range_is[t, n, "{W}"] == 1 || range_is[t, n, "{HI}"] == 1] {
            if[G_di < G_ndw] {
                if[range_is[t, n, "{W}"] == 1] {
                    set np = dw_p[G_di];
                    set nn = dw_n[G_di];
                } else {
                    set hi = d_named[SDT_LIT, dw_p[G_di], dw_n[G_di]];
                };
                set G_di +%= 1;
            } else {
                d_expect["expected a bound"];
                set ok = 0;
            };
        } elif[range_is[t, n, "{SIGN}"] == 1] {
            if[dw_take["signed"] == 1] {
                set sgn = 1;
            } elif[dw_take["unsigned"] == 1] {
                set sgn = 0;
            };
        } elif[range_is[t, n, "{BITS}"] == 1] {
            set bits = dw_bits[G_di];
            if[bits > 0] {
                set G_di +%= 1;
            } else {
                d_expect["expected a bit width such as '8-bit'"];
                set ok = 0;
            };
        };
        set t = sdg_tok[t +% n];
    };
    if[ok == 0] {
        set G_di = at;
        return 0;
    };
    return d_build[i, k, ta, tb, lst, np, nn, hi, sgn, bits, call];
}

// a word that ends a type: a list or clause word, never a name
func dw_stop[i: i64] return[i64] {
    if[i >= G_ndw] {
        return 1;
    };
    return dw_is[
        i,
        ",",
    ] | dw_is[
        i,
        "and",
    ] | dw_is[
        i,
        "or",
    ] | dw_is[i, "returning"] | dw_is[i, "taking"] | dw_is[i, "("] | dw_is[i, ")"];
}

// after a name: skip a parenthesis explain wrote ("a Bytes value (an owned ...)")
func dw_skip_paren[] {
    if[dw_is[G_di, "("] == 0] {
        return;
    };
    mut depth: i64 = 0;
    limit[G_di < G_ndw] {
        if[dw_is[G_di, "("] == 1] {
            set depth +%= 1;
        } elif[dw_is[G_di, ")"] == 1] {
            set depth -%= 1;
        };
        set G_di +%= 1;
        if[depth == 0] {
            break;
        };
    };
}

// is the lexicon type ty a plain name (no spaces, brackets or a builtin)?
func noun_plain[ty: i64] return[i64] {
    expr n = cstr_len[cstr_at[ty]];
    if[n == 0 || is_prim_name[str_of[ty, n]] == 1] {
        return 0;
    };
    mut j: i64 = 0;
    limit[j < n][j +%= 1] {
        expr c = byte_of[ty +% j];
        if[c == 32 || c == 91 || c == 63] {
            return 0;
        };
    };
    if[n <= 4 && (byte_of[ty] == 105 || byte_of[ty] == 117) && byte_of[ty +% 1] >= 48 && byte_of[ty +% 1] <= 57] {
        return 0;
    };
    return 1;
}

// the longest noun in the lexicon at G_di for a named type: its record
// (G_di moved past it), or -1
func d_noun[] return[i64] {
    expr at        = G_di;
    mut best: i64  = 0 -% 1;
    mut bestw: i64 = at;
    mut i: i64     = 0;
    limit[i < zork_noun_count[]][i +%= 1] {
        if[noun_plain[zork_noun_type[i]] == 0] {
            continue;
        };
        set G_di    = at;
        set G_probe = 1;
        expr hit    = dw_words[zork_noun_text[i]];
        set G_probe = 0;
        if[hit == 1 && G_di >= bestw && G_di > at] {
            set best  = i;
            set bestw = G_di;
        };
    };
    set G_di = bestw;
    return best;
}

// one type phrase: the grammar's rows in order, then a Sigma type name
export func d_type[] return[i64] {
    dw_articles[];
    if[G_di >= G_ndw] {
        d_expect["expected a type"];
        return d_fail["expected a type"];
    };
    mut i: i64 = 0;
    limit[i < sdg_count[]][i +%= 1] {
        if[sdg_mode[i] == SDG_GEN] {
            continue;
        };
        expr r = d_row[i];
        if[r != 0] {
            return r;
        };
    };
    if[dw_stop[G_di] == 1] {
        d_expect["expected a type"];
        return d_fail["expected a type"];
    };
    // a Sigma type name as written: i64, u8, Point, errors::CoreError,
    // or a type's noun from the lexicon (@zork noun["Vec", "vector", ...])
    mut t: i64             = 0;
    mut p: i64             = dw_p[G_di];
    mut n: i64             = dw_n[G_di];
    mut named_by_noun: i64 = 0;
    expr nb                = d_noun[];
    if[nb >= 0] {
        set p             = zork_noun_type[nb];
        set n             = cstr_len[cstr_at[p]];
        set named_by_noun = 1;
    } else {
        set G_di +%= 1;
    };
    if[n >= 2 && n <= 4 && (byte_of[p] == 105 || byte_of[p] == 117) && byte_of[p +% 1] >= 48 && byte_of[p +% 1] <= 57] {
        mut bits2: i64 = 0;
        mut j: i64     = 1;
        limit[j < n][j +%= 1] {
            set bits2 = bits2 *% 10 +% (byte_of[p +% j] -% 48);
        };
        mut sg: i64 = 1;
        if[byte_of[p] == 117] {
            set sg = 0;
        };
        return sd_int[bits2, sg];
    };
    if[is_prim_name[str_of[p, n]] == 1] {
        return d_named[SDT_PRIM, p, n];
    };
    // a generic applied: "Vec of strings", "Map values of K and V"
    dw_take["value"];
    if[dw_is[G_di, "of"] == 1 && ((byte_of[p] >= 65 && byte_of[p] <= 90) || named_by_noun == 1)] {
        set G_di +%= 1;
        set t     = d_named[SDT_APPLY, p, n];
        expr args = d_type_list_and[];
        if[args == 0] {
            return 0;
        };
        sd_set_b[t, args];
        return t;
    };
    // a lowercase word one edit from a word of the grammar or a noun is a
    // misspelling, not a type name ("strngs", "booleen")
    if[named_by_noun == 0 && byte_of[p] >= 97 && byte_of[p] <= 122] {
        expr near: cstr = cstr_at[d_near_word[p, n]];
        if[near != null] {
            set G_di -%= 1;
            expr w = buf_new[48];
            buf_cstr[w, "did you mean '"];
            buf_cstr[w, near];
            buf_cstr[w, "'?"];
            set G_far     = G_di;
            set G_farmsg  = buf_cstr_copy[w];
            set G_fartypo = 1;
            return d_fail[cstr_at[G_farmsg]];
        };
    };
    set t = d_named[SDT_NAMED, p, n];
    dw_skip_paren[];
    return t;
}

// the word [t, n) of a pattern or noun, as a C string, when the word [p, m)
// (or it without a plural 's') is one edit from it; else 0
func near_one[p: i64, m: i64, t: i64, n: i64] return[i64] {
    if[n < 3 || (m == n && mem_same[p, t, n] == 1) || (m == n +% 1 && mem_same[p, t, n] == 1)] {
        return 0;
    };
    mut hit: i64 = name_one_edit[p, m, t, n];
    if[hit == 0 && m > 3 && byte_of[p +% m -% 1] == 115] {
        set hit = name_one_edit[p, m -% 1, t, n];
    };
    if[hit == 0] {
        return 0;
    };
    expr w = buf_new[32];
    buf_mem[w, t, n];
    return buf_cstr_copy[w];
}

// a grammar word or lexicon noun word one edit from [p, m), or 0
func d_near_word[p: i64, m: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < sdg_count[]][i +%= 1] {
        mut t: i64 = sdg_tok[sdg_pat[i]];
        limit[byte_of[t] != 0] {
            expr tn = sdg_toklen[t];
            if[byte_of[t] != 123] {
                // each alternative, without ^ and ?
                mut a: i64 = t;
                expr e     = t +% tn;
                if[byte_of[a] == 94] {
                    set a +%= 1;
                };
                limit[a < e] {
                    mut z: i64 = a;
                    limit[z < e && byte_of[z] != 47 && byte_of[z] != 63][z +%= 1] {};
                    expr r = near_one[p, m, a, z -% a];
                    if[r != 0] {
                        return r;
                    };
                    set a = z +% 1;
                };
            };
            set t = sdg_tok[t +% tn];
        };
    };
    set i = 0;
    limit[i < zork_noun_count[]][i +%= 1] {
        expr nt    = cstr_addr[zork_noun_text[i]];
        mut a: i64 = nt;
        limit[byte_of[a] != 0] {
            mut z: i64 = a;
            limit[byte_of[z] != 0 && byte_of[z] != 32][z +%= 1] {};
            expr r = near_one[p, m, a, z -% a];
            if[r != 0] {
                return r;
            };
            set a = z;
            if[byte_of[a] == 32] {
                set a +%= 1;
            };
        };
    };
    return 0;
}

// type arguments: T and T (an "or" ends them)
func d_type_list_and[] return[i64] {
    mut head: i64 = 0;
    mut tail: i64 = 0;
    limit[G_di < G_ndw] {
        expr t = d_type[];
        if[t == 0] {
            return 0;
        };
        if[tail == 0] {
            set head = t;
        } else {
            sd_set_next[tail, t];
        };
        set tail = t;
        if[dw_take[","] == 0 && dw_take["and"] == 0] {
            break;
        };
    };
    return head;
}

// "x as T", "x as T" ... for parameters
func d_params[] return[i64] {
    mut head: i64 = 0;
    mut tail: i64 = 0;
    limit[G_di < G_ndw && dw_is[G_di, "returning"] == 0] {
        if[G_di +% 1 >= G_ndw || dw_is[G_di +% 1, "as"] == 0] {
            return d_fail["expected 'NAME as TYPE' for a parameter"];
        };
        expr r = d_named[SD_PARAM, dw_p[G_di], dw_n[G_di]];
        set G_di +%= 2;
        expr t = d_type[];
        if[t == 0] {
            return 0;
        };
        sd_set_a[r, t];
        if[tail == 0] {
            set head = r;
        } else {
            sd_set_next[tail, r];
        };
        set tail = r;
        if[dw_take[","] == 0 && dw_take["and"] == 0] {
            break;
        };
    };
    return head;
}

// expect the words of the C string ws (space-separated) in order
func dw_words[ws_text: cstr] return[i64] {
    expr ws    = cstr_addr[ws_text];
    expr at    = G_di;
    mut t: i64 = sdg_tok[ws];
    limit[byte_of[t] != 0] {
        expr n = sdg_toklen[t];
        if[dw_pat[G_di, t, n] == 0] {
            d_expect_word[t, n];
            set G_di = at;
            return 0;
        };
        set G_di +%= 1;
        set t = sdg_tok[t +% n];
    };
    return 1;
}

// "x (a T), y (a T) and z (a T)": fields or parameters of kind k
func d_named_list[k: i64] return[i64] {
    mut head: i64 = 0;
    mut tail: i64 = 0;
    limit[G_di < G_ndw] {
        if[G_di +% 1 >= G_ndw || dw_is[G_di +% 1, "("] == 0] {
            return d_fail["expected 'NAME (a TYPE)'"];
        };
        expr r = d_named[k, dw_p[G_di], dw_n[G_di]];
        set G_di +%= 2;
        expr t = d_type[];
        if[t == 0] {
            return 0;
        };
        if[dw_take[")"] == 0] {
            return d_fail["expected ')' after the type"];
        };
        sd_set_a[r, t];
        if[tail == 0] {
            set head = r;
        } else {
            sd_set_next[tail, r];
        };
        set tail = r;
        // "and returns" ends a parameter list
        if[dw_is[G_di, ","] == 1 && dw_is[G_di +% 1, "and"] == 1 && dw_is[G_di +% 2, "returns"] == 1] {
            break;
        };
        if[dw_is[G_di, "and"] == 1 && dw_is[G_di +% 1, "returns"] == 1] {
            break;
        };
        if[dw_take[","] == 0 && dw_take["and"] == 0] {
            break;
        };
    };
    return head;
}

// the modifiers explain writes before "function"
func d_func_mods[] return[i64] {
    mut f: i64 = 0;
    limit[G_di < G_ndw] {
        if[dw_take["public"] == 1] {
            set f = f | SDF_PUBLIC;
        } elif[dw_take["exported"] == 1] {
            set f = f | SDF_EXPORT;
        } elif[dw_take["compile-time"] == 1] {
            set f = f | SDF_COMPTIME;
        } elif[dw_take["pure"] == 1] {
            set f = f | SDF_PURE;
        } elif[dw_take["read-only"] == 1] {
            set f = f | SDF_READONLY;
        } elif[dw_take["isolated"] == 1] {
            set f = f | SDF_ISOLATED;
        } elif[dw_take["unsafe"] == 1] {
            set f = f | SDF_UNSAFE;
        } elif[dw_take["foreign"] == 1] {
            set f = f | SDF_FOREIGN;
        } elif[dw_take["generic"] == 1] {
            set f = f | SDF_GENERIC;
        } else {
            break;
        };
    };
    return f;
}

/*
 * the sentences sigdecl explain writes, read back:
 *   NAME is a mutable / an immutable binding holding T
 *   NAME is a parameter holding T
 *   NAME is a constant: T known at compile time
 *   NAME is another name for T
 *   NAME is a store with no fields / with N fields, x (a T) and y (a T)
 *   NAME is a [MODS] function|predicate [with declared side effects]
 *        that takes nothing|x (a T) and y (a T), and returns nothing|T
 */
func d_sentence[] return[i64] {
    expr np = dw_p[G_di];
    expr nn = dw_n[G_di];
    set G_di +%= 2;
    if[dw_words["another name for"] == 1] {
        expr r = d_named[SD_ALIAS, np, nn];
        expr t = d_type[];
        if[t == 0] {
            return 0;
        };
        sd_set_a[r, t];
        return r;
    };
    dw_articles[];
    mut r: i64 = 0;
    if[dw_words["mutable binding holding"] == 1] {
        set r = d_named[SD_BINDING, np, nn];
        sd_set_flags[r, SDF_MUT];
    } elif[dw_words["immutable binding holding"] == 1] {
        set r = d_named[SD_BINDING, np, nn];
    } elif[dw_words["parameter holding"] == 1] {
        set r = d_named[SD_PARAM, np, nn];
    } elif[dw_words["constant"] == 1] {
        set r = d_named[SD_CONST, np, nn];
    };
    if[r != 0] {
        expr t = d_type[];
        if[t == 0] {
            return 0;
        };
        sd_set_a[r, t];
        if[sd_kind[r] == SD_BINDING && dw_is[G_di, ","] == 1 && dw_is[G_di +% 1, "initially"] == 1 && G_di +% 2 < G_ndw] {
            sd_set_c[r, d_named[SDT_LIT, dw_p[G_di +% 2], dw_n[G_di +% 2]]];
            set G_di +%= 3;
        };
        if[sd_kind[r] == SD_CONST] {
            if[dw_words["equal to"] == 1 && G_di < G_ndw] {
                sd_set_c[r, d_named[SDT_LIT, dw_p[G_di], dw_n[G_di]]];
                set G_di +%= 1;
            };
            dw_take[","];
            dw_words["known at compile time"];
        };
        return r;
    };
    if[dw_words["store with"] == 1] {
        set r = d_named[SD_STORE, np, nn];
        if[dw_words["no fields"] == 1] {
            return r;
        };
        if[dw_digits[G_di] == 0 || dw_is[G_di +% 1, "field"] == 0] {
            return d_fail["expected 'N fields' after 'store with'"];
        };
        set G_di +%= 2;
        dw_take[","];
        expr fs = d_named_list[SD_FIELD];
        if[fs == 0] {
            return 0;
        };
        sd_set_b[r, fs];
        return r;
    };
    mut f: i64 = d_func_mods[];
    if[dw_take["predicate"] == 1] {
        set f = f | SDF_PRED;
    } elif[dw_take["function"] == 0] {
        d_expect["expected 'binding', 'constant', 'store', 'function' or 'another name for'"];
        return d_fail["expected what NAME is: a binding, a constant, a store, a function or another name for a type"];
    };
    if[dw_words["with declared side effects"] == 1] {
        set f = f | SDF_EFFECT;
    };
    set r = d_named[SD_FUNC, np, nn];
    sd_set_flags[r, f];
    if[dw_words["that takes"] == 0] {
        return d_fail["expected 'that takes'"];
    };
    if[dw_take["nothing"] == 0] {
        expr ps = d_named_list[SD_PARAM];
        if[ps == 0] {
            return 0;
        };
        sd_set_b[r, ps];
    };
    dw_take[","];
    if[dw_words["and returns"] == 0] {
        return d_fail["expected 'and returns'"];
    };
    if[dw_take["nothing"] == 0] {
        expr t = d_type[];
        if[t == 0] {
            return 0;
        };
        sd_set_a[r, t];
    };
    return r;
}

/*
 * ── conditions and adjectives (Inform's "Definition:") ──────────────────
 *
 *   a signed 64-bit integer is even rather than odd if it mod 2 is 0.
 *   -> pure func is_even[it: i64] return[bool] { return (it % 2 == 0); }
 *      pure func is_odd[it: i64] return[bool] { return !(is_even[it]); }
 *   x is even and y is at least 1      -> (is_even[x]) && (y >= 1)
 *
 * A condition is clauses joined by "and" / "or"; a clause is
 *   SUBJECT is [not] (ADJECTIVE | greater than E | less than E | at least E
 *                     | at most E | equal to E | between E and E | E)
 * and E is a sum of products over numbers, names, "it", "its FIELD" and
 * "the FIELD of X": plus minus times "divided by" mod. Adjectives are the
 * ones defined so far, plus positive, negative and zero.
 */

const ADJ_MAX: i64 = 128;
mut G_adj: i64     = 0; // [p, n] x ADJ_MAX
mut G_nadj: i64    = 0;

export func sd_adjectives_reset[] {
    set G_nadj = 0;
}

func adj_add[p: i64, n: i64] {
    @unsafe {
        if[G_adj == 0] {
            fe_perm_begin[];
            set G_adj = fe_alloc[ADJ_MAX *% 16];
            fe_perm_end[];
        };
        if[G_nadj < ADJ_MAX] {
            set deref[bitcast[G_adj +% G_nadj *% 16, rawptr], i64]      = p;
            set deref[bitcast[G_adj +% G_nadj *% 16 +% 8, rawptr], i64] = n;
            set G_nadj +%= 1;
        };
    };
}

// is word i an adjective defined so far?
func dw_adj[i: i64] return[i64] {
    if[i >= G_ndw] {
        return 0;
    };
    @unsafe {
        mut k: i64 = 0;
        limit[k < G_nadj][k +%= 1] {
            expr ap = deref[bitcast[G_adj +% k *% 16, rawptr], i64];
            expr an = deref[bitcast[G_adj +% k *% 16 +% 8, rawptr], i64];
            if[an == dw_n[i] && mem_same[ap, dw_p[i], an] == 1] {
                return 1;
            };
        };
    };
    return 0;
}

func mem_same[a: i64, b: i64, n: i64] return[i64] {
    mut j: i64 = 0;
    limit[j < n][j +%= 1] {
        if[byte_of[a +% j] != byte_of[b +% j]] {
            return 0;
        };
    };
    return 1;
}

// the adjective one edit from word i, or -1
func adj_near[i: i64] return[i64] {
    if[i >= G_ndw || dw_n[i] < 3] {
        return 0 -% 1;
    };
    @unsafe {
        mut k: i64 = 0;
        limit[k < G_nadj][k +%= 1] {
            expr ap = deref[bitcast[G_adj +% k *% 16, rawptr], i64];
            expr an = deref[bitcast[G_adj +% k *% 16 +% 8, rawptr], i64];
            if[name_one_edit[dw_p[i], dw_n[i], ap, an] == 1] {
                return k;
            };
        };
    };
    return 0 -% 1;
}

// a name as Sigma: '-' becomes '_' (a string literal is kept as written)
func w_name[b: i64, i: i64] {
    if[byte_of[dw_p[i]] == 34] {
        buf_mem[b, dw_p[i], dw_n[i]];
        return;
    };
    mut j: i64 = 0;
    limit[j < dw_n[i]][j +%= 1] {
        expr c = byte_of[dw_p[i] +% j];
        if[c == 45] {
            buf_byte[b, 95];
        } else {
            buf_byte[b, c];
        };
    };
}

// a word a condition reserves: never a name
func dw_cond_word[i: i64] return[i64] {
    if[i >= G_ndw] {
        return 1;
    };
    return dw_is[
        i,
        "and",
    ] | dw_is[
        i,
        "or",
    ] | dw_is[
        i,
        "is",
    ] | dw_is[
        i,
        "plus",
    ] | dw_is[
        i,
        "minus",
    ] | dw_is[
        i,
        "times",
    ] | dw_is[
        i,
        "mod",
    ] | dw_is[i, "divided"] | dw_is[i, "if"] | dw_is[i, "rather"] | dw_is[i, ","];
}

// does word i end in "'s" (the tokenizer splits "p's" into "p" "s")?
func dw_possessive[i: i64] return[i64] {
    if[i +% 1 >= G_ndw || dw_is[i +% 1, "s"] == 0] {
        return 0;
    };
    return (byte_of[dw_p[i] +% dw_n[i]] == 39) as i64;
}

// 1 once a condition names the result or an old value: it is a post[...]
mut G_cpost: i64 = 0;

export func sd_condition_is_post[] return[i64] {
    return G_cpost;
}

// "X" and then any "'s FIELD": p's x, its x
func c_fields[b: i64] {
    limit[G_di < G_ndw && dw_possessive[G_di -% 1] == 1 && dw_is[
        G_di,
        "s",
    ] == 1 && G_di +% 1 < G_ndw && dw_cond_word[G_di +% 1] == 0] {
        buf_byte[b, 46];
        w_name[b, G_di +% 1];
        set G_di +%= 2;
    };
}

/*
 * an atom:
 *   a number, zero, it, a name           its FIELD, NAME's FIELD
 *   the result, the old ATOM             (a postcondition)
 *   the length of ATOM                   -> ATOM.len
 *   item E of ATOM, the first / last item of ATOM -> ATOM[E] ...
 *   the F of ATOM                        -> F[ATOM]
 */
func c_atom[b: i64] return[i64] {
    if[G_di >= G_ndw || dw_cond_word[G_di] == 1] {
        d_expect["expected a value"];
        return d_fail["expected a value"];
    };
    if[dw_is[G_di, "its"] == 1] {
        if[G_di +% 1 >= G_ndw || dw_cond_word[G_di +% 1] == 1] {
            set G_di +%= 1;
            return d_fail["expected a field after 'its'"];
        };
        buf_cstr[b, "it."];
        w_name[b, G_di +% 1];
        set G_di +%= 2;
        return 1;
    };
    if[dw_is[G_di, "item"] == 1] {
        set G_di +%= 1;
        expr e = buf_new[32];
        if[c_sum[e] == 0] {
            return 0;
        };
        if[dw_take["of"] == 0] {
            d_expect["expected 'of' in 'item N of X'"];
            return d_fail["expected 'of' in 'item N of X'"];
        };
        if[c_atom[b] == 0] {
            return 0;
        };
        buf_byte[b, 91];
        buf_mem[b, buf_data[e], buf_len[e]];
        buf_byte[b, 93];
        return 1;
    };
    if[dw_is[G_di, "the"] == 1] {
        if[dw_is[G_di +% 1, "result"] == 1] {
            set G_di +%= 2;
            set G_cpost = 1;
            buf_cstr[b, "result"];
            c_fields[b];
            return 1;
        };
        if[dw_is[G_di +% 1, "old"] == 1] {
            set G_di +%= 2;
            set G_cpost = 1;
            buf_cstr[b, "old["];
            if[c_atom[b] == 0] {
                return 0;
            };
            buf_byte[b, 93];
            return 1;
        };
        if[(dw_is[G_di +% 1, "first"] == 1 || dw_is[G_di +% 1, "last"] == 1) && dw_is[G_di +% 2, "item"] == 1 && dw_is[G_di +% 3, "of"] == 1] {
            expr last = dw_is[G_di +% 1, "last"];
            set G_di +%= 4;
            expr x = buf_new[32];
            if[c_atom[x] == 0] {
                return 0;
            };
            buf_mem[b, buf_data[x], buf_len[x]];
            if[last == 1] {
                buf_byte[b, 91];
                buf_mem[b, buf_data[x], buf_len[x]];
                buf_cstr[b, ".len - 1]"];
            } else {
                buf_cstr[b, "[0]"];
            };
            return 1;
        };
        if[dw_is[G_di +% 2, "of"] == 1] {
            expr f = G_di +% 1;
            set G_di +%= 3;
            expr x = buf_new[32];
            if[dw_take["("] == 1] {
                // the F of (A, B, C)
                limit[G_di < G_ndw] {
                    if[c_sum[x] == 0] {
                        return 0;
                    };
                    if[dw_take[","] == 0] {
                        break;
                    };
                    buf_cstr[x, ", "];
                };
                if[dw_take[")"] == 0] {
                    d_expect["expected ')' after the arguments"];
                    return d_fail["expected ')' after the arguments"];
                };
            } elif[c_atom[x] == 0] {
                return 0;
            };
            // the F of A with B [with C]
            limit[dw_is[G_di, "with"] == 1] {
                set G_di +%= 1;
                buf_cstr[x, ", "];
                if[c_atom[x] == 0] {
                    return 0;
                };
            };
            if[dw_is[f, "length"] == 1 || dw_is[f, "count"] == 1] {
                buf_mem[b, buf_data[x], buf_len[x]];
                buf_cstr[b, ".len"];
            } else {
                w_name[b, f];
                buf_byte[b, 91];
                buf_mem[b, buf_data[x], buf_len[x]];
                buf_byte[b, 93];
            };
            return 1;
        };
    };
    if[dw_is[G_di, "zero"] == 1] {
        buf_byte[b, 48];
        set G_di +%= 1;
        return 1;
    };
    w_name[b, G_di];
    set G_di +%= 1;
    c_fields[b];
    return 1;
}

func c_product[b: i64] return[i64] {
    if[c_atom[b] == 0] {
        return 0;
    };
    limit[G_di < G_ndw] {
        if[dw_take["times"] == 1] {
            buf_cstr[b, " * "];
        } elif[dw_take["mod"] == 1] {
            buf_cstr[b, " % "];
        } elif[dw_is[G_di, "divided"] == 1 && dw_is[G_di +% 1, "by"] == 1] {
            set G_di +%= 2;
            buf_cstr[b, " / "];
        } else {
            break;
        };
        if[c_atom[b] == 0] {
            return 0;
        };
    };
    return 1;
}

func c_sum[b: i64] return[i64] {
    if[c_product[b] == 0] {
        return 0;
    };
    limit[G_di < G_ndw] {
        if[dw_take["plus"] == 1] {
            buf_cstr[b, " + "];
        } elif[dw_take["minus"] == 1] {
            buf_cstr[b, " - "];
        } else {
            break;
        };
        if[c_product[b] == 0] {
            return 0;
        };
    };
    return 1;
}

/*
 * ── phrases: functions named by their @zork frame (Cucumber expressions) ──
 *
 *   @zork frame["{s} holds {n} items"] func holds[s: Stock, n: i64] return[bool]
 *   "the stock holds 3 items"   -> holds[it, 3]
 *
 * A pattern is fixed words and {param} slots. A slot reads a value (c_sum).
 * A parameter no slot names is the scenario's value, `it` (the first one
 * only). Recorded by features/decl/english from the frames of this module
 * and its imports.
 */

const PH_MAX: i64 = 256;
mut G_ph: i64     = 0; // [pattern, callee, params ("a,b"), returns bool] x PH_MAX
mut G_nph: i64    = 0;

// the patterns known, "a; b; c" (for a note), or 0 when there are none
export func sd_phrase_list[] return[i64] {
    if[G_nph == 0] {
        return 0;
    };
    expr b     = buf_new[128];
    mut i: i64 = 0;
    limit[i < G_nph && i < 6][i +%= 1] {
        if[i > 0] {
            buf_cstr[b, "; "];
        };
        buf_cstr[b, "'"];
        buf_cstr[b, cstr_at[ph_get[i, 0]]];
        buf_cstr[b, "'"];
    };
    if[G_nph > 6] {
        buf_cstr[b, "; ..."];
    };
    return buf_cstr_copy[b];
}

export func sd_phrases_reset[] {
    set G_nph = 0;
}

// ret: 0 nothing, 1 bool, 2 another value
export func sd_phrase_add[pat: i64, callee: i64, params: i64, isbool: i64] {
    @unsafe {
        if[G_ph == 0] {
            fe_perm_begin[];
            set G_ph = fe_alloc[PH_MAX *% 32];
            fe_perm_end[];
        };
        if[G_nph >= PH_MAX] {
            return;
        };
        expr at                                   = G_ph +% G_nph *% 32;
        set deref[bitcast[at, rawptr], i64]       = pat;
        set deref[bitcast[at +% 8, rawptr], i64]  = callee;
        set deref[bitcast[at +% 16, rawptr], i64] = params;
        set deref[bitcast[at +% 24, rawptr], i64] = isbool;
        set G_nph +%= 1;
    };
}

func ph_get[i: i64, f: i64] return[i64] {
    @unsafe {
        return deref[bitcast[G_ph +% i *% 32 +% f *% 8, rawptr], i64];
    };
}

// the index of parameter [p, n) in the comma list ps, or -1
func ph_param_index[ps: i64, p: i64, n: i64] return[i64] {
    mut k: i64 = 0;
    mut q: i64 = ps;
    limit[byte_of[q] != 0] {
        mut e: i64 = q;
        limit[byte_of[e] != 0 && byte_of[e] != 44][e +%= 1] {};
        if[e -% q == n && mem_same[q, p, n] == 1] {
            return k;
        };
        set k +%= 1;
        set q = e;
        if[byte_of[q] == 44] {
            set q +%= 1;
        };
    };
    return 0 -% 1;
}

func ph_param_count[ps: i64] return[i64] {
    if[byte_of[ps] == 0] {
        return 0;
    };
    mut k: i64 = 1;
    mut q: i64 = ps;
    limit[byte_of[q] != 0][q +%= 1] {
        if[byte_of[q] == 44] {
            set k +%= 1;
        };
    };
    return k;
}

/*
 * phrase i at G_di, ending where a clause ends (stop 1: the end, "and",
 * "or") or at the end only (stop 0): appends the call to b and returns 1;
 * 0 with G_di unchanged when it does not fit
 */
func ph_match[i: i64, b: i64, stop: i64] return[i64] {
    mut neg: i64 = 0;
    expr at      = G_di;
    expr ps      = ph_get[i, 2];
    expr np      = ph_param_count[ps];
    expr args    = fe_alloc[(np +% 1) *% 8];
    mut t: i64   = sdg_tok[ph_get[i, 0]];
    limit[byte_of[t] != 0] {
        expr n = sdg_toklen[t];
        // a slot may carry punctuation after it: "{a}," is {a} then ","
        mut sn: i64 = 0;
        if[byte_of[t] == 123] {
            limit[sn < n && byte_of[t +% sn] != 125][sn +%= 1] {};
            set sn +%= 1;
        };
        if[byte_of[t] == 123 && sn <= n] {
            expr k = ph_param_index[ps, t +% 1, sn -% 2];
            expr v = buf_new[32];
            set G_probe +%= 1;
            expr ok = c_sum[v];
            set G_probe -%= 1;
            if[k < 0 || ok == 0] {
                set G_di   = at;
                set G_derr = 0;
                return 0;
            };
            @unsafe {
                set deref[bitcast[args +% k *% 8, rawptr], i64] = v;
            };
            if[sn < n] {
                if[dw_pat[G_di, t +% sn, n -% sn] == 0] {
                    set G_di = at;
                    return 0;
                };
                set G_di +%= 1;
            };
        } elif[dw_pat[G_di, t, n] == 1] {
            set G_di +%= 1;
            // "is not" where the phrase says "is": the phrase, negated
            if[(range_is[t, n, "is"] == 1 || range_is[t, n, "are"] == 1) && dw_is[G_di, "not"] == 1] {
                set G_di +%= 1;
                set neg = 1 -% neg;
            };
        } else {
            // the furthest a phrase got says what was missing ("stok")
            if[G_di > at] {
                d_expect_word[t, n];
            };
            set G_di = at;
            return 0;
        };
        set t = sdg_tok[t +% n];
    };
    if[!(G_di >= G_ndw || (stop == 1 && (dw_is[G_di, "and"] == 1 || dw_is[G_di, "or"] == 1)))] {
        set G_di = at;
        return 0;
    };
    if[neg == 1] {
        buf_byte[b, 33];
    };
    buf_cstr[b, cstr_at[ph_get[i, 1]]];
    buf_byte[b, 91];
    mut used_it: i64 = 0;
    mut k: i64       = 0;
    limit[k < np][k +%= 1] {
        if[k > 0] {
            buf_cstr[b, ", "];
        };
        mut v: i64 = 0;
        @unsafe {
            set v = deref[bitcast[args +% k *% 8, rawptr], i64];
        };
        if[v != 0] {
            buf_mem[b, buf_data[v], buf_len[v]];
        } elif[used_it == 0] {
            buf_cstr[b, "it"];
            set used_it = 1;
        } else {
            set G_di = at;
            return 0;
        };
    };
    buf_byte[b, 93];
    return 1;
}

mut G_phhit: i64 = 0; // the phrase ph_any read

// the first phrase (of those returning bool when want_bool) that reads here
func ph_any[b: i64, stop: i64, want_bool: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < G_nph][i +%= 1] {
        if[want_bool == 1 && ph_get[i, 3] != 1] {
            continue;
        };
        expr c = buf_new[64];
        if[ph_match[i, c, stop] == 1] {
            buf_mem[b, buf_data[c], buf_len[c]];
            set G_phhit = i;
            return 1;
        };
    };
    return 0;
}

/*
 * one Gherkin step (book 23.22.3) as a Sigma statement appended to b:
 *   kind 1 given  PHRASE       -> mut it = CALL; (the first given)
 *   kind 2 when   PHRASE       -> CALL; / set it = CALL; when the
 *                                 function returns a value
 *   kind 3 then   CONDITION    -> test::check[COND, "TEXT"];
 * returns 1, or 0 with sd_declare_error[]
 */
export func sd_step[p: i64, n: i64, kind: i64, b: i64] return[i64] {
    dw_split[p, n];
    set G_cpost = 0;
    if[kind == 3] {
        expr c = buf_new[128];
        if[c_condition[c] == 0] {
            return 0;
        };
        if[G_di < G_ndw] {
            return d_fail["unexpected words after the condition"];
        };
        buf_cstr[b, "test::check["];
        buf_mem[b, buf_data[c], buf_len[c]];
        buf_cstr[b, ", \"Then "];
        mut j: i64 = 0;
        limit[j < n][j +%= 1] {
            expr ch = byte_of[p +% j];
            if[ch == 34 || ch == 92] {
                buf_byte[b, 92];
            };
            if[ch != 10 && ch != 13] {
                buf_byte[b, ch];
            };
        };
        buf_cstr[b, "\"];"];
        return 1;
    };
    expr c = buf_new[128];
    if[ph_any[c, 0, 0] == 0] {
        return d_fail["no @zork frame phrase reads this step"];
    };
    if[kind == 1 && ph_get[G_phhit, 3] != 2] {
        return d_fail["a Given step makes the scenario's value: its function must return one"];
    };
    if[kind == 1] {
        buf_cstr[b, "mut it = "];
    } elif[ph_get[G_phhit, 3] == 2] {
        buf_cstr[b, "set it = "];
    } else {
        buf_cstr[b, ""];
    };
    buf_mem[b, buf_data[c], buf_len[c]];
    buf_byte[b, 59];
    return 1;
}

// SUBJECT is [not] PREDICATE, as one parenthesized Sigma condition
func c_clause[b: i64] return[i64] {
    mut neg: i64 = dw_take["not"];
    // a predicate phrase: "the stock holds 3 items" -> holds[it, 3]
    expr pb = buf_new[64];
    if[ph_any[pb, 1, 1] == 1] {
        if[neg == 1] {
            buf_cstr[b, "!("];
        } else {
            buf_byte[b, 40];
        };
        buf_mem[b, buf_data[pb], buf_len[pb]];
        buf_byte[b, 41];
        return 1;
    };
    expr subj = buf_new[32];
    if[c_sum[subj] == 0] {
        return 0;
    };
    if[dw_take["is"] == 0 && dw_take["are"] == 0] {
        d_expect["expected 'is'"];
        return d_fail["expected 'is'"];
    };
    if[dw_take["not"] == 1] {
        set neg = 1 -% neg;
    };
    // "is an even ..." skips the article; "is a" with a value named a does not
    if[(dw_is[G_di, "a"] == 1 || dw_is[G_di, "an"] == 1) && (dw_adj[G_di +% 1] == 1 || dw_is[G_di +% 1, "positive"] == 1 || dw_is[G_di +% 1, "negative"] == 1)] {
        set G_di +%= 1;
    };
    if[neg == 1] {
        buf_cstr[b, "!("];
    } else {
        buf_byte[b, 40];
    };
    expr sp = buf_data[subj];
    expr sn = buf_len[subj];
    // a lone word one edit from an adjective is a misspelling of it
    expr near = adj_near[G_di];
    if[dw_adj[G_di] == 0 && near >= 0 && (G_di +% 1 >= G_ndw || dw_is[G_di +% 1, "and"] == 1 || dw_is[G_di +% 1, "or"] == 1)] {
        expr w = buf_new[48];
        buf_cstr[w, "did you mean the adjective '"];
        @unsafe {
            buf_mem[
                w,
                deref[
                    bitcast[G_adj +% near *% 16, rawptr],
                    i64,
                ],
                deref[bitcast[G_adj +% near *% 16 +% 8, rawptr], i64],
            ];
        };
        buf_cstr[w, "'?"];
        return d_fail[cstr_at[buf_cstr_copy[w]]];
    };
    if[dw_adj[G_di] == 1] {
        buf_cstr[b, "is_"];
        w_name[b, G_di];
        buf_byte[b, 91];
        buf_mem[b, sp, sn];
        buf_byte[b, 93];
        set G_di +%= 1;
    } elif[dw_take["positive"] == 1] {
        buf_mem[b, sp, sn];
        buf_cstr[b, " > 0"];
    } elif[dw_take["negative"] == 1] {
        buf_mem[b, sp, sn];
        buf_cstr[b, " < 0"];
    } elif[dw_is[G_di, "between"] == 1] {
        set G_di +%= 1;
        buf_mem[b, sp, sn];
        buf_cstr[b, " >= "];
        if[c_sum[b] == 0] {
            return 0;
        };
        if[dw_take["and"] == 0] {
            d_expect["expected 'and' in 'between A and B'"];
            return d_fail["expected 'and' in 'between A and B'"];
        };
        buf_cstr[b, " && "];
        buf_mem[b, sp, sn];
        buf_cstr[b, " <= "];
        if[c_sum[b] == 0] {
            return 0;
        };
    } else {
        mut cmp: i64 = cstr_addr[" == "];
        if[dw_words["greater than or equal to"] == 1 || dw_words["at least"] == 1] {
            set cmp = cstr_addr[" >= "];
        } elif[dw_words["less than or equal to"] == 1 || dw_words["at most"] == 1] {
            set cmp = cstr_addr[" <= "];
        } elif[dw_words["greater than"] == 1 || dw_words["more than"] == 1] {
            set cmp = cstr_addr[" > "];
        } elif[dw_words["less than"] == 1 || dw_words["fewer than"] == 1] {
            set cmp = cstr_addr[" < "];
        } else {
            dw_words["equal to"];
        };
        buf_mem[b, sp, sn];
        buf_cstr[b, cstr_at[cmp]];
        if[c_sum[b] == 0] {
            return 0;
        };
    };
    buf_byte[b, 41];
    return 1;
}

func c_condition[b: i64] return[i64] {
    if[c_clause[b] == 0] {
        return 0;
    };
    limit[G_di < G_ndw] {
        if[dw_take["and"] == 1] {
            buf_cstr[b, " && "];
        } elif[dw_take["or"] == 1] {
            buf_cstr[b, " || "];
        } else {
            break;
        };
        if[c_clause[b] == 0] {
            return 0;
        };
    };
    return 1;
}

// the English condition [p, n) as a Sigma expression appended to b: 1, or
// 0 with sd_declare_error[]
export func sd_condition[p: i64, n: i64, b: i64] return[i64] {
    dw_split[p, n];
    set G_cpost = 0;
    if[c_condition[b] == 0] {
        return 0;
    };
    if[G_di < G_ndw] {
        return d_fail["unexpected words after the condition"];
    };
    return 1;
}

/*
 * "a T is ADJ [rather than ADJ2] if CONDITION": appends the pure functions
 * to b and returns 1; 0 when the text is not a definition at all; -1 with
 * sd_declare_error[] when it is one that does not read
 */
export func sd_adjective[p: i64, n: i64, b: i64] return[i64] {
    dw_split[p, n];
    if[dw_is[0, "a"] == 0 && dw_is[0, "an"] == 0] {
        return 0;
    };
    // find "is ADJ [rather than ADJ2] if"
    mut at: i64 = 0 -% 1;
    mut k: i64  = 1;
    limit[k +% 2 < G_ndw][k +%= 1] {
        if[dw_is[k, "is"] == 1 && (dw_is[k +% 2, "if"] == 1 || (dw_is[k +% 2, "rather"] == 1 && dw_is[k +% 5, "if"] == 1))] {
            set at = k;
            break;
        };
    };
    if[at < 0] {
        return 0;
    };
    expr whole = G_ndw;
    set G_ndw  = at;
    set G_di   = 0;
    expr t     = d_type[];
    set G_ndw  = whole;
    if[t == 0 || G_di != at] {
        if[G_derr == 0] {
            d_fail["expected the type the adjective is about"];
        };
        return 0 -% 1;
    };
    expr adj     = at +% 1;
    mut neg: i64 = 0 -% 1;
    set G_di     = at +% 2;
    if[dw_is[G_di, "rather"] == 1] {
        set neg = G_di +% 2;
        set G_di +%= 3;
    };
    set G_di +%= 1; // if
    adj_add[dw_p[adj], dw_n[adj]];
    if[neg >= 0] {
        adj_add[dw_p[neg], dw_n[neg]];
    };
    expr cond = buf_new[128];
    if[c_condition[cond] == 0] {
        return 0 -% 1;
    };
    if[G_di < G_ndw] {
        d_fail["unexpected words after the condition"];
        return 0 -% 1;
    };
    expr ty = buf_new[64];
    sd_print_type[ty, t];
    buf_cstr[b, "pure func is_"];
    w_name[b, adj];
    buf_cstr[b, "[it: "];
    buf_mem[b, buf_data[ty], buf_len[ty]];
    buf_cstr[b, "] return[bool] { return "];
    buf_mem[b, buf_data[cond], buf_len[cond]];
    buf_cstr[b, "; }"];
    if[neg >= 0] {
        buf_cstr[b, " pure func is_"];
        w_name[b, neg];
        buf_cstr[b, "[it: "];
        buf_mem[b, buf_data[ty], buf_len[ty]];
        buf_cstr[b, "] return[bool] { return !(is_"];
        w_name[b, adj];
        buf_cstr[b, "[it]); }"];
    };
    return 1;
}

// the declaration the English text [p, n) describes, or 0 (sd_declare_error)
export func sd_declare[p: i64, n: i64] return[i64] {
    dw_split[p, n];
    dw_take["declare"];
    mut r: i64 = 0;
    if[G_di +% 1 < G_ndw && dw_is[G_di +% 1, "is"] == 1] {
        set r = d_sentence[];
        if[r == 0] {
            return 0;
        };
        if[G_di < G_ndw] {
            return d_fail["unexpected words after the declaration"];
        };
        return r;
    };
    // a bare type, as a sentence: "An owned, mutable slice of bytes."
    if[G_ndw > 0 && (G_ndw < 2 || dw_is[1, "as"] == 0) && dw_is[0, "function"] == 0 && dw_is[0, "type"] == 0] {
        expr at = G_di;
        expr t  = d_type[];
        if[t != 0 && G_di >= G_ndw] {
            set r = sd_new[SD_TYPE];
            sd_set_a[r, t];
            return r;
        };
        set G_di   = at;
        set G_derr = 0;
    };
    // function modifiers
    mut f: i64 = 0;
    limit[G_di < G_ndw] {
        if[dw_take["pure"] == 1] {
            set f = f | SDF_PURE;
        } elif[dw_take["unsafe"] == 1] {
            set f = f | SDF_UNSAFE;
        } elif[dw_is[G_di, "isolated"] == 1 && dw_is[G_di +% 1, "function"] == 1] {
            set G_di +%= 1;
            set f = f | SDF_ISOLATED;
        } elif[dw_is[G_di, "public"] == 1] {
            set G_di +%= 1;
            set f = f | SDF_PUBLIC;
        } else {
            break;
        };
    };
    if[dw_take["function"] == 1] {
        if[G_di >= G_ndw] {
            return d_fail["expected the function's name"];
        };
        set r = d_named[SD_FUNC, dw_p[G_di], dw_n[G_di]];
        set G_di +%= 1;
        if[dw_take["taking"] == 1 && dw_take["nothing"] == 0] {
            expr ps = d_params[];
            if[ps == 0 && G_derr != 0] {
                return 0;
            };
            sd_set_b[r, ps];
        };
        if[dw_take["returning"] == 1] {
            expr t = d_type[];
            if[t == 0] {
                return 0;
            };
            sd_set_a[r, t];
        };
        sd_set_flags[r, f];
    } elif[dw_take["type"] == 1] {
        if[G_di +% 1 >= G_ndw || dw_is[G_di +% 1, "as"] == 0] {
            return d_fail["expected 'type NAME as TYPE'"];
        };
        set r = d_named[SD_ALIAS, dw_p[G_di], dw_n[G_di]];
        set G_di +%= 2;
        expr t = d_type[];
        if[t == 0] {
            return 0;
        };
        sd_set_a[r, t];
    } else {
        mut bf: i64   = 0;
        mut kind: i64 = SD_BINDING;
        if[dw_take["mutable"] == 1 || dw_take["mut"] == 1] {
            set bf = SDF_MUT;
        } elif[dw_take["constant"] == 1 || dw_take["const"] == 1] {
            set kind = SD_CONST;
        };
        if[G_di +% 1 >= G_ndw || dw_is[G_di +% 1, "as"] == 0] {
            return d_fail["expected 'NAME as TYPE', 'type NAME as TYPE' or 'function NAME ...'"];
        };
        set r = d_named[kind, dw_p[G_di], dw_n[G_di]];
        set G_di +%= 2;
        // "x as mutable binding of T" reads as a mut binding
        if[dw_is[G_di, "mutable"] == 1 && dw_is[G_di +% 1, "binding"] == 1] {
            set G_di +%= 2;
            set bf = SDF_MUT;
            dw_take["of"];
            dw_take["holding"];
        };
        mut t: i64 = d_type[];
        if[t == 0] {
            return 0;
        };
        // "x as mutable array of ..." is a mut binding; only a slice (or a
        // pointer's view) is itself a mutable type
        if[sd_kind[t] == SDT_QUAL && sd_c[t] == SDQ_MUT && sd_a[t] != 0 && sd_kind[sd_a[t]] != SDT_SLICE && kind == SD_BINDING] {
            set bf = SDF_MUT;
            set t  = sd_a[t];
        };
        sd_set_a[r, t];
        sd_set_flags[r, bf];
    };
    if[G_di < G_ndw] {
        return d_fail["unexpected words after the declaration"];
    };
    return r;
}
