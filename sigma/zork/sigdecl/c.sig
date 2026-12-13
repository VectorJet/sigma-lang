/*
 * zork/sigdecl/c — C declarations to and from the sigdecl model.
 *
 *   char *argv[]                  -> expr argv: ptr[ptr[u8]];
 *   int (*cmp)(const void *, const void *)
 *                                 -> expr cmp: func[rawptr, rawptr] return[i32];
 *   size_t strlen(const char *s)  -> func strlen[s: ptr[u8]] return[u64];
 *   and back: sd_to_c writes the C declaration of a model, or says which part
 *   has no C form (a slice, a result, an optional, a closure).
 *
 * The C reader is cdecl's: specifiers, then a declarator read inside out
 * (pointers bind looser than [] and ()). The C sizes are the LP64 ones the
 * targets use: int 32 bits, long 64, a pointer 64. `const` and `volatile` are
 * read and dropped; Sigma's mut is on the binding, not the pointee.
 */

use[T_IDENT from defs];
use[
    SDF_INIT,
    SDF_SIGNED,
    SDT_ARRAY,
    SDT_CLOSURE,
    SDT_FUNC,
    SDT_INT,
    SDT_NAMED,
    SDT_OPTION,
    SDT_PRIM,
    SDT_PTR,
    SDT_QUAL,
    SDT_RANGE,
    SDT_RESULT,
    SDT_SLICE,
    SDT_UNION,
    SD_ALIAS,
    SD_BINDING,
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
    buf_int,
    buf_len,
    buf_mem,
    buf_new,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_len,
    fe_alloc,
    fe_copy,
    fe_perm_begin,
    fe_perm_end,
    range_is,
    str_of,
    from rt
];
use[
    sd_a,
    sd_b,
    sd_c,
    sd_flags,
    sd_int,
    sd_kind,
    sd_name,
    sd_name_len,
    sd_new,
    sd_next,
    sd_set_a,
    sd_set_b,
    sd_set_c,
    sd_set_flags,
    sd_set_name,
    sd_set_next,
    from sigma::zork::sigdecl::model
];
use[lex_kw_find from sigma::compiler::infrastructure::lexer::scanner];

const CT_MAX: i64  = 256;
mut G_ct: i64      = 0; // tokens: [p, n]
mut G_nct: i64     = 0;
mut G_ci: i64      = 0;
mut G_cerr: i64    = 0;
mut G_cname_p: i64 = 0; // the declarator's name, when it has one
mut G_cname_n: i64 = 0;

export func sd_c_error[] return[cstr] {
    return cstr_at[G_cerr];
}

func ct_p[i: i64] return[i64] {
    @unsafe { return deref[bitcast[G_ct +% i *% 16, rawptr], i64]; };
}

func ct_n[i: i64] return[i64] {
    @unsafe { return deref[bitcast[G_ct +% i *% 16 +% 8, rawptr], i64]; };
}

func ct_push[p: i64, n: i64] {
    @unsafe {
        if[G_nct < CT_MAX] {
            set deref[bitcast[G_ct +% G_nct *% 16, rawptr], i64]      = p;
            set deref[bitcast[G_ct +% G_nct *% 16 +% 8, rawptr], i64] = n;
            set G_nct +%= 1;
        };
    };
}

// identifiers and numbers are tokens; so is each of * [ ] ( ) , ;
func ct_split[p: i64, n: i64] {
    if[G_ct == 0] {
        fe_perm_begin[];
        set G_ct = fe_alloc[CT_MAX *% 16];
        fe_perm_end[];
    };
    set G_nct  = 0;
    set G_ci   = 0;
    set G_cerr = 0;
    mut i: i64 = 0;
    limit[i < n] {
        expr c = byte_of[p +% i];
        if[(c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95] {
            expr s = i;
            limit[i < n][i +%= 1] {
                expr d = byte_of[p +% i];
                if[!((d >= 97 && d <= 122) || (d >= 65 && d <= 90) || (d >= 48 && d <= 57) || d == 95)] {
                    break;
                };
            };
            ct_push[p +% s, i -% s];
        } elif[c == 42 || c == 91 || c == 93 || c == 40 || c == 41 || c == 44 || c == 59] {
            ct_push[p +% i, 1];
            set i +%= 1;
        } else {
            set i +%= 1;
        };
    };
}

func ct_is[i: i64, w_text: cstr] return[i64] {
    if[i >= G_nct] {
        return 0;
    };
    return range_is[ct_p[i], ct_n[i], w_text];
}

func ct_take[w_text: cstr] return[i64] {
    if[ct_is[G_ci, w_text] == 1] {
        set G_ci +%= 1;
        return 1;
    };
    return 0;
}

func c_fail[msg_text: cstr] return[i64] {
    expr msg = cstr_addr[msg_text];
    if[G_cerr == 0] {
        set G_cerr = msg;
    };
    return 0;
}

func c_named[k: i64, s_text: cstr] return[i64] {
    expr r = sd_new[k];
    sd_set_name[r, s_text, cstr_len[s_text]];
    return r;
}

// token i as a str (to match on)
func ct_str[i: i64] return[str] {
    return str_of[ct_p[i], ct_n[i]];
}

// is s a qualifier or storage word? the model drops them
func is_dropped_word[s: str] return[i64] {
    return match s {
        "const" => 1,
        "volatile" => 1,
        "restrict" => 1,
        "extern" => 1,
        "static" => 1,
        _ => 0,
    };
}

// is token i a word that can start (or continue) the specifiers?
func ct_spec_word[i: i64] return[i64] {
    if[i >= G_nct] {
        return 0;
    };
    expr w = ct_str[i];
    if[is_dropped_word[w] == 1] {
        return 1;
    };
    return match w {
        "unsigned" => 1,
        "signed" => 1,
        "short" => 1,
        "long" => 1,
        "int" => 1,
        "char" => 1,
        "float" => 1,
        "double" => 1,
        "void" => 1,
        "_Bool" => 1,
        "bool" => 1,
        "struct" => 1,
        "union" => 1,
        "enum" => 1,
        _ => 0,
    };
}

// a typedef name C code commonly uses, as a Sigma type, or 0
func c_typedef[p: i64, n: i64] return[i64] {
    match str_of[p, n] {
        "size_t" => return sd_int[64, 0],
        "uintptr_t" => return sd_int[64, 0],
        "ssize_t" => return sd_int[64, 1],
        "ptrdiff_t" => return sd_int[64, 1],
        "intptr_t" => return sd_int[64, 1],
        "off_t" => return sd_int[64, 1],
        _ => {},
    };
    // int8_t .. uint64_t
    mut q: i64  = p;
    mut m: i64  = n;
    mut sg: i64 = 1;
    if[m > 1 && byte_of[q] == 117] {
        set sg = 0;
        set q +%= 1;
        set m -%= 1;
    };
    if[m >= 6 && range_is[q, 3, "int"] == 1 && range_is[q +% m -% 2, 2, "_t"] == 1] {
        mut bits: i64 = 0;
        mut j: i64    = 3;
        limit[j < m -% 2][j +%= 1] {
            expr c = byte_of[q +% j];
            if[c < 48 || c > 57] {
                return 0;
            };
            set bits = bits *% 10 +% (c -% 48);
        };
        return sd_int[bits, sg];
    };
    return 0;
}

// the specifiers: a base type (const / volatile / storage words dropped)
func c_specs[] return[i64] {
    mut uns: i64   = 0 -% 1;
    mut longs: i64 = 0;
    mut short: i64 = 0;
    mut bt: i64    = 0; // 1 int, 2 char, 3 float, 4 double, 5 void, 6 bool
    mut named: i64 = 0;
    limit[G_ci < G_nct] {
        if[is_dropped_word[ct_str[G_ci]] == 1] {
            set G_ci +%= 1;
        } elif[ct_take["unsigned"] == 1] {
            set uns = 1;
        } elif[ct_take["signed"] == 1] {
            set uns = 0;
        } elif[ct_take["long"] == 1] {
            set longs +%= 1;
        } elif[ct_take["short"] == 1] {
            set short = 1;
        } elif[ct_take["int"] == 1] {
            set bt = 1;
        } elif[ct_take["char"] == 1] {
            set bt = 2;
        } elif[ct_take["float"] == 1] {
            set bt = 3;
        } elif[ct_take["double"] == 1] {
            set bt = 4;
        } elif[ct_take["void"] == 1] {
            set bt = 5;
        } elif[ct_take["_Bool"] == 1 || ct_take["bool"] == 1] {
            set bt = 6;
        } elif[ct_take["struct"] == 1 || ct_take["union"] == 1 || ct_take["enum"] == 1] {
            if[G_ci >= G_nct] {
                return c_fail["expected a name after struct / union / enum"];
            };
            set named = sd_new[SDT_NAMED];
            sd_set_name[named, cstr_at[ct_p[G_ci]], ct_n[G_ci]];
            set G_ci +%= 1;
        } elif[bt == 0 && named == 0 && uns == 0 -% 1 && longs == 0 && short == 0 && G_ci < G_nct && byte_of[ct_p[G_ci]] != 42 && byte_of[ct_p[G_ci]] != 40 && (G_ci +% 1 < G_nct && (byte_of[ct_p[G_ci +% 1]] == 42 || ((byte_of[ct_p[G_ci +% 1]] >= 97 && byte_of[ct_p[G_ci +% 1]] <= 122) || byte_of[ct_p[G_ci +% 1]] == 95 || (byte_of[ct_p[G_ci +% 1]] >= 65 && byte_of[ct_p[G_ci +% 1]] <= 90)) || byte_of[ct_p[G_ci +% 1]] == 40 || byte_of[ct_p[G_ci +% 1]] == 41 || byte_of[ct_p[G_ci +% 1]] == 44) || G_ci +% 1 >= G_nct)] {
            // a typedef name (size_t, uint8_t, FILE) followed by the declarator
            expr td = c_typedef[ct_p[G_ci], ct_n[G_ci]];
            if[td != 0] {
                set named = td;
            } else {
                set named = sd_new[SDT_NAMED];
                sd_set_name[named, cstr_at[ct_p[G_ci]], ct_n[G_ci]];
            };
            set G_ci +%= 1;
        } else {
            break;
        };
    };
    if[named != 0] {
        return named;
    };
    if[bt == 2] {
        // C's char is a byte; signed char / unsigned char say which
        if[uns == 0] {
            return sd_int[8, 1];
        };
        return sd_int[8, 0];
    };
    if[bt == 3] { return c_named[SDT_PRIM, "f32"]; };
    if[bt == 4] { return c_named[SDT_PRIM, "f64"]; };
    if[bt == 5] { return c_named[SDT_PRIM, "void"]; };
    if[bt == 6] { return c_named[SDT_PRIM, "bool"]; };
    if[bt == 0 && uns == 0 -% 1 && longs == 0 && short == 0] {
        return c_fail["expected a C type (int, char, struct name, ...)"];
    };
    mut bits: i64 = 32;
    if[short == 1] {
        set bits = 16;
    } elif[longs > 0] {
        set bits = 64;
    };
    if[uns == 1] {
        return sd_int[bits, 0];
    };
    return sd_int[bits, 1];
}

// ptr[t], or t itself for a function (a Sigma func type is already a pointer)
// and rawptr for void *
func c_ptr[t: i64] return[i64] {
    if[t != 0 && sd_kind[t] == SDT_FUNC] {
        // marked: a pointer to a function is a value, not a declaration
        sd_set_flags[t, sd_flags[t] | SDF_INIT];
        return t;
    };
    if[t != 0 && sd_kind[t] == SDT_PRIM && range_is[sd_name[t], sd_name_len[t], "void"] == 1] {
        return c_named[SDT_PRIM, "rawptr"];
    };
    expr r = sd_new[SDT_PTR];
    sd_set_a[r, t];
    return r;
}

// a C parameter list after '(' up to ')': SD_PARAM records (names p0, p1,
// ... when the C has none)
func c_params[] return[i64] {
    mut head: i64 = 0;
    mut tail: i64 = 0;
    mut k: i64    = 0;
    if[ct_is[G_ci, "void"] == 1 && ct_is[G_ci +% 1, ")"] == 1] {
        set G_ci +%= 2;
        return 0;
    };
    limit[G_ci < G_nct && ct_is[G_ci, ")"] == 0] {
        expr save_p   = G_cname_p;
        expr save_n   = G_cname_n;
        set G_cname_p = 0;
        set G_cname_n = 0;
        expr bt       = c_specs[];
        if[bt == 0] {
            return 0;
        };
        expr t = c_declarator[bt];
        if[t == 0] {
            return 0;
        };
        expr r = sd_new[SD_PARAM];
        if[G_cname_p != 0] {
            c_set_name[r, G_cname_p, G_cname_n];
        } else {
            expr nb = buf_new[8];
            buf_byte[nb, 112];
            buf_int[nb, k];
            expr nm: cstr = cstr_at[buf_cstr_copy[nb]];
            sd_set_name[r, nm, cstr_len[nm]];
        };
        // an array parameter is a pointer in C
        if[sd_kind[t] == SDT_ARRAY] {
            sd_set_a[r, c_ptr[sd_a[t]]];
        } else {
            sd_set_a[r, t];
        };
        set G_cname_p = save_p;
        set G_cname_n = save_n;
        if[tail == 0] {
            set head = r;
        } else {
            sd_set_next[tail, r];
        };
        set tail = r;
        set k +%= 1;
        if[ct_take[","] == 0] {
            break;
        };
    };
    if[ct_take[")"] == 0] {
        return c_fail["expected ')' after the parameters"];
    };
    return head;
}

// the suffixes [N] [] (params) after a direct declarator, applied to t:
// a[2][3] is an array of 2 arrays of 3
func c_suffixes[t: i64] return[i64] {
    if[ct_take["["] == 1] {
        mut cnt_p: i64 = 0;
        mut cnt_n: i64 = 0;
        if[ct_is[G_ci, "]"] == 0] {
            set cnt_p = ct_p[G_ci];
            set cnt_n = ct_n[G_ci];
            set G_ci +%= 1;
        };
        if[ct_take["]"] == 0] {
            return c_fail["expected ']'"];
        };
        expr inner = c_suffixes[t];
        if[inner == 0] {
            return 0;
        };
        if[cnt_p == 0] {
            // T x[]: an array of unknown size, a pointer to its first element
            return c_ptr[inner];
        };
        expr r = sd_new[SDT_ARRAY];
        sd_set_name[r, cstr_at[cnt_p], cnt_n];
        sd_set_a[r, inner];
        return r;
    };
    if[ct_take["("] == 1] {
        expr ps = c_params[];
        if[ps == 0 && G_cerr != 0] {
            return 0;
        };
        expr ret = c_suffixes[t];
        if[ret == 0] {
            return 0;
        };
        expr r = sd_new[SDT_FUNC];
        // the type keeps the parameter types; the names are kept on c for
        // a top-level function declaration
        mut tl: i64 = 0;
        mut th: i64 = 0;
        mut it: i64 = ps;
        limit[it != 0] {
            expr cp = sd_new[sd_kind[sd_a[it]]];
            fe_copy[cp, sd_a[it], 64];
            sd_set_next[cp, 0];
            if[tl == 0] {
                set th = cp;
            } else {
                sd_set_next[tl, cp];
            };
            set tl = cp;
            set it = sd_next[it];
        };
        sd_set_b[r, th];
        sd_set_c[r, ps];
        sd_set_a[r, ret];
        return r;
    };
    return t;
}

// skip a balanced ( ... ) starting at the '(' at G_ci
func c_skip_parens[] {
    mut depth: i64 = 0;
    limit[G_ci < G_nct][G_ci +%= 1] {
        if[ct_is[G_ci, "("] == 1] {
            set depth +%= 1;
        } elif[ct_is[G_ci, ")"] == 1] {
            set depth -%= 1;
            if[depth == 0] {
                set G_ci +%= 1;
                return;
            };
        };
    };
}

// a declarator applied to base, inside out: *s, then a name or ( inner ),
// then the suffixes; the inner declarator applies to what the outside built
func c_declarator[bt: i64] return[i64] {
    mut t: i64 = bt;
    limit[ct_is[G_ci, "*"] == 1] {
        set G_ci +%= 1;
        limit[ct_take["const"] == 1 || ct_take["volatile"] == 1 || ct_take["restrict"] == 1] {
        };
        set t = c_ptr[t];
    };
    // ( inner ): only when it holds a declarator, not a parameter list
    if[ct_is[G_ci, "("] == 1 && (ct_is[G_ci +% 1, "*"] == 1 || (ct_is[G_ci +% 2, ")"] == 1 && ct_spec_word[G_ci +% 1] == 0 && c_typedef[ct_p[G_ci +% 1], ct_n[G_ci +% 1]] == 0))] {
        expr inner_at = G_ci +% 1;
        c_skip_parens[];
        expr outer = c_suffixes[t];
        if[outer == 0] {
            return 0;
        };
        expr after = G_ci;
        set G_ci   = inner_at;
        expr r     = c_declarator[outer];
        if[ct_take[")"] == 0] {
            return c_fail["expected ')'"];
        };
        set G_ci = after;
        return r;
    };
    if[G_ci < G_nct && ct_is[G_ci, "("] == 0 && ct_is[G_ci, "["] == 0 && ct_is[G_ci, ")"] == 0 && ct_is[G_ci, ","] == 0 && ct_is[G_ci, ";"] == 0] {
        set G_cname_p = ct_p[G_ci];
        set G_cname_n = ct_n[G_ci];
        set G_ci +%= 1;
    };
    return c_suffixes[t];
}

// the declaration the C text [p, n) describes, or 0 (sd_c_error)
export func sd_from_c[p: i64, n: i64] return[i64] {
    ct_split[p, n];
    set G_cname_p = 0;
    set G_cname_n = 0;
    expr bt       = c_specs[];
    if[bt == 0] {
        return 0;
    };
    expr t = c_declarator[bt];
    if[t == 0] {
        return 0;
    };
    ct_take[";"];
    if[G_ci < G_nct] {
        return c_fail["unexpected text after the C declarator"];
    };
    if[G_cname_p == 0] {
        expr r = sd_new[SD_TYPE];
        sd_set_a[r, t];
        return r;
    };
    if[sd_kind[t] == SDT_FUNC && (sd_flags[t] & SDF_INIT) == 0] {
        // int f(void) / size_t strlen(const char *s): a function declaration
        expr f = sd_new[SD_FUNC];
        c_set_name[f, G_cname_p, G_cname_n];
        sd_set_b[f, sd_c[t]];
        sd_set_a[f, sd_a[t]];
        return f;
    };
    expr r = sd_new[SD_BINDING];
    c_set_name[r, G_cname_p, G_cname_n];
    sd_set_a[r, t];
    return r;
}

// a C name on r; one that is a Sigma keyword (func, type, mode) gets a '_'
func c_set_name[r: i64, p: i64, n: i64] {
    if[lex_kw_find[p, n] == T_IDENT] {
        sd_set_name[r, cstr_at[p], n];
        return;
    };
    expr b = buf_new[n +% 2];
    buf_mem[b, p, n];
    buf_byte[b, 95];
    expr s: cstr = cstr_at[buf_cstr_copy[b]];
    sd_set_name[r, s, n +% 1];
}

// ── Sigma -> C ──────────────────────────────────────────────────────────

mut G_noc: i64 = 0; // the first part with no C form, or 0

// the C name of a base type, appended to b; 0 when t is not a base type
func c_base_name[b: i64, t: i64] return[i64] {
    expr k = sd_kind[t];
    if[k == SDT_INT || k == SDT_RANGE] {
        mut bits: i64 = 64;
        mut sg: i64   = 1;
        if[k == SDT_INT] {
            set bits = sd_c[t];
            set sg   = (sd_flags[t] & SDF_SIGNED) / SDF_SIGNED;
        };
        if[sg == 0] {
            buf_byte[b, 117];
        };
        buf_cstr[b, "int"];
        buf_int[b, bits];
        buf_cstr[b, "_t"];
        return 1;
    };
    if[k == SDT_PRIM] {
        expr p = sd_name[t];
        expr n = sd_name_len[t];
        if[range_is[p, n, "bool"] == 1] { buf_cstr[b, "bool"]; return 1; };
        if[range_is[p, n, "char"] == 1] { buf_cstr[b, "uint32_t"]; return 1; };
        if[range_is[p, n, "f32"] == 1] { buf_cstr[b, "float"]; return 1; };
        if[range_is[p, n, "f64"] == 1] { buf_cstr[b, "double"]; return 1; };
        if[range_is[p, n, "void"] == 1] { buf_cstr[b, "void"]; return 1; };
        if[range_is[p, n, "byte"] == 1] { buf_cstr[b, "uint8_t"]; return 1; };
        return 0;
    };
    if[k == SDT_NAMED] {
        buf_cstr[b, "struct "];
        buf_mem[b, sd_name[t], sd_name_len[t]];
        return 1;
    };
    return 0;
}

func c_note_noc[what_text: cstr] {
    expr what = cstr_addr[what_text];
    if[G_noc == 0] {
        set G_noc = what;
    };
}

// the C declaration of type t around the declarator text in d
func c_decl_of[out: i64, t: i64, d: i64] {
    mut inner: i64 = d;
    mut ty: i64    = t;
    limit[ty != 0] {
        expr k = sd_kind[ty];
        if[k == SDT_QUAL] {
            set ty = sd_a[ty];
        } elif[k == SDT_PRIM && range_is[sd_name[ty], sd_name_len[ty], "cstr"] == 1] {
            expr nb = buf_new[32];
            buf_cstr[nb, "*"];
            buf_mem[nb, buf_data[inner], buf_len[inner]];
            set inner = nb;
            buf_cstr[out, "char "];
            buf_mem[out, buf_data[inner], buf_len[inner]];
            return;
        } elif[k == SDT_PRIM && range_is[sd_name[ty], sd_name_len[ty], "rawptr"] == 1] {
            expr nb = buf_new[32];
            buf_cstr[nb, "*"];
            buf_mem[nb, buf_data[inner], buf_len[inner]];
            buf_cstr[out, "void "];
            buf_mem[out, buf_data[nb], buf_len[nb]];
            return;
        } elif[k == SDT_PTR] {
            expr nb   = buf_new[32];
            expr next = sd_a[ty];
            expr nk   = sd_kind[next];
            if[nk == SDT_ARRAY || nk == SDT_FUNC] {
                buf_cstr[nb, "(*"];
                buf_mem[nb, buf_data[inner], buf_len[inner]];
                buf_byte[nb, 41];
            } else {
                buf_byte[nb, 42];
                buf_mem[nb, buf_data[inner], buf_len[inner]];
            };
            set inner = nb;
            set ty    = next;
        } elif[k == SDT_ARRAY] {
            expr nb = buf_new[32];
            buf_mem[nb, buf_data[inner], buf_len[inner]];
            buf_byte[nb, 91];
            buf_mem[nb, sd_name[ty], sd_name_len[ty]];
            buf_byte[nb, 93];
            set inner = nb;
            set ty    = sd_a[ty];
        } elif[k == SDT_FUNC] {
            // a Sigma func value is a C function pointer
            expr nb = buf_new[64];
            buf_cstr[nb, "(*"];
            buf_mem[nb, buf_data[inner], buf_len[inner]];
            buf_cstr[nb, ")("];
            mut it: i64 = sd_b[ty];
            if[it == 0] {
                buf_cstr[nb, "void"];
            };
            limit[it != 0] {
                c_decl_of[nb, it, buf_new[1]];
                if[sd_next[it] != 0] {
                    buf_cstr[nb, ", "];
                };
                set it = sd_next[it];
            };
            buf_byte[nb, 41];
            set inner = nb;
            set ty    = sd_a[ty];
            if[ty == 0] {
                set ty = c_named[SDT_PRIM, "void"];
            };
        } else {
            expr bb = buf_new[32];
            if[c_base_name[bb, ty] == 0] {
                if[k == SDT_SLICE] {
                    c_note_noc["a slice (C passes a pointer and a length)"];
                } elif[k == SDT_RESULT] {
                    c_note_noc["a result (C returns an error code)"];
                } elif[k == SDT_OPTION] {
                    c_note_noc["an optional (C uses a null pointer or a flag)"];
                } elif[k == SDT_CLOSURE] {
                    c_note_noc["a closure (C passes a function and a context pointer)"];
                } elif[k == SDT_UNION] {
                    c_note_noc["a union of types (C needs a tag and a union)"];
                } else {
                    c_note_noc["a Sigma type"];
                };
                buf_cstr[bb, "/* no C form */ void"];
            };
            buf_mem[out, buf_data[bb], buf_len[bb]];
            if[buf_len[inner] > 0] {
                buf_byte[out, 32];
                buf_mem[out, buf_data[inner], buf_len[inner]];
            };
            return;
        };
    };
}

// the C declaration of r appended to b; 0, or the C-less part's description
export func sd_to_c[b: i64, r: i64] return[i64] {
    set G_noc = 0;
    expr k    = sd_kind[r];
    expr nm   = buf_new[32];
    if[k != SD_TYPE] {
        buf_mem[nm, sd_name[r], sd_name_len[r]];
    };
    if[k == SD_FUNC] {
        expr d = buf_new[64];
        buf_mem[d, buf_data[nm], buf_len[nm]];
        buf_byte[d, 40];
        mut it: i64 = sd_b[r];
        if[it == 0] {
            buf_cstr[d, "void"];
        };
        limit[it != 0] {
            expr pn = buf_new[16];
            buf_mem[pn, sd_name[it], sd_name_len[it]];
            c_decl_of[d, sd_a[it], pn];
            if[sd_next[it] != 0] {
                buf_cstr[d, ", "];
            };
            set it = sd_next[it];
        };
        buf_byte[d, 41];
        mut ret: i64 = sd_a[r];
        if[ret == 0] {
            set ret = c_named[SDT_PRIM, "void"];
        };
        c_decl_of[b, ret, d];
    } elif[k == SD_STORE] {
        buf_cstr[b, "struct "];
        buf_mem[b, buf_data[nm], buf_len[nm]];
        buf_cstr[b, " { "];
        mut it: i64 = sd_b[r];
        limit[it != 0] {
            expr fnm = buf_new[16];
            buf_mem[fnm, sd_name[it], sd_name_len[it]];
            c_decl_of[b, sd_a[it], fnm];
            buf_cstr[b, "; "];
            set it = sd_next[it];
        };
        buf_byte[b, 125];
    } elif[k == SD_ALIAS] {
        buf_cstr[b, "typedef "];
        c_decl_of[b, sd_a[r], nm];
    } else {
        // Sigma's fixed binding is not C's const, whose place depends on the
        // declarator: the C is the shape, and the caller adds const
        c_decl_of[b, sd_a[r], nm];
    };
    buf_byte[b, 59];
    return G_noc;
}
