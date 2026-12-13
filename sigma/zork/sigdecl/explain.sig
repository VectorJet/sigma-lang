/*
 * zork/sigdecl/explain — a sigdecl model in English.
 *
 *   mut buf: array[u8, 16]
 *   -> buf is a mutable binding holding an array of 16 unsigned 8-bit integers.
 *   type Bytes = own mut slice[u8]
 *   -> Bytes is another name for an owned, mutable slice of unsigned 8-bit integers.
 *
 * sd_explain[b, r] appends the sentence for a declaration (or a bare type) to
 * the buffer b. Words are inflected by Zork's morphology (zork/morph) and get
 * their article from zork_article, so the same rules serve every report.
 */

use[
    SDF_COMPTIME,
    SDF_EFFECT,
    SDF_EXPORT,
    SDF_FOREIGN,
    SDF_GENERIC,
    SDF_ISOLATED,
    SDF_MUT,
    SDF_OP,
    SDF_PRED,
    SDF_PUBLIC,
    SDF_PURE,
    SDF_READONLY,
    SDF_SIGNED,
    SDF_UNSAFE,
    SDG_PARSE,
    SDT_APPLY,
    SDT_LIT,
    SDT_NAMED,
    SDT_PRIM,
    SDT_QUAL,
    SD_ALIAS,
    SD_BINDING,
    SD_CONST,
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
    fe_perm_begin,
    fe_perm_end,
    mem_eq,
    range_is,
    from rt
];
use[zork_inflect from sigma::zork::morph];
use[zork_article from sigma::zork::grammar];
use[sd_a, sd_b, sd_c, sd_count, sd_flags, sd_kind, sd_name, sd_name_len, sd_next from sigma::zork::sigdecl::model];
use[sd_from_item, sd_symbol_decl from sigma::zork::sigdecl::build];
use[sdg_count, sdg_kind, sdg_mode, sdg_pat, sdg_sub, sdg_tok, sdg_toklen from sigma::zork::sigdecl::grammar];

const ZF_PL: i64 = 1;

/*
 * ── names: what a named type is ─────────────────────────────────────────
 * A named type is resolved from the declarations read with it (the CLI's
 * input, sd_set_scope) or else from the compiler's own symbols (a report);
 * the English then says what it names: "a Bytes value (an owned, mutable
 * slice of ...)". Depth-limited, so an alias of an alias stops.
 */

const SD_SCOPE_MAX: i64 = 64;
mut G_scope: i64        = 0;
mut G_nscope: i64       = 0;
mut G_rdepth: i64       = 0;

export func sd_scope_reset[] {
    set G_nscope = 0;
}

export func sd_scope_add[r: i64] {
    @unsafe {
        if[G_scope == 0] {
            fe_perm_begin[];
            set G_scope = fe_alloc[SD_SCOPE_MAX *% 8];
            fe_perm_end[];
        };
        if[G_nscope < SD_SCOPE_MAX] {
            set deref[bitcast[G_scope +% G_nscope *% 8, rawptr], i64] = r;
            set G_nscope +%= 1;
        };
    };
}

// the alias or store record [p, n) names, or 0
func sd_resolve[p: i64, n: i64] return[i64] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < G_nscope][i +%= 1] {
            expr r = deref[bitcast[G_scope +% i *% 8, rawptr], i64];
            if[(sd_kind[r] == SD_ALIAS || sd_kind[r] == SD_STORE) && sd_name_len[r] == n && mem_eq[sd_name[r], n, cstr_at[p], n] == 1] {
                return r;
            };
        };
        expr d = sd_symbol_decl[p, n];
        if[d != 0] {
            return sd_from_item[d];
        };
        return 0;
    };
}

// after "Name value": what the name is, in parentheses
func sd_named_what[b: i64, r: i64] {
    if[G_rdepth >= 2] {
        return;
    };
    expr d = sd_resolve[sd_name[r], sd_name_len[r]];
    if[d == 0] {
        return;
    };
    set G_rdepth +%= 1;
    if[sd_kind[d] == SD_ALIAS && sd_a[d] != 0] {
        buf_cstr[b, " ("];
        sd_np_a[b, sd_a[d]];
        buf_byte[b, 41];
    } elif[sd_kind[d] == SD_STORE] {
        expr nf = sd_count[sd_b[d]];
        buf_cstr[b, " (a store with "];
        buf_int[b, nf];
        if[nf == 1] {
            buf_cstr[b, " field)"];
        } else {
            buf_cstr[b, " fields)"];
        };
    };
    set G_rdepth -%= 1;
}

// append a noun, in the plural when pl is 1
func sd_noun[b: i64, w_text: cstr, pl: i64] {
    expr w = cstr_addr[w_text];
    if[pl == 1] {
        zork_inflect[b, w, cstr_len[w_text], ZF_PL];
    } else {
        buf_cstr[b, w_text];
    };
}

// "x, y and z" over a list of noun phrases (with articles)
func sd_np_list[b: i64, l: i64] {
    mut it: i64 = l;
    limit[it != 0] {
        sd_np_a[b, it];
        expr nx = sd_next[it];
        if[nx != 0 && sd_next[nx] != 0] {
            buf_cstr[b, ", "];
        } elif[nx != 0] {
            buf_cstr[b, " or "];
        };
        set it = nx;
    };
}

// the parameter types of a func[...] / closure[...] type, then its result
func sd_callable_tail[b: i64, r: i64] {
    expr ps = sd_b[r];
    if[ps == 0] {
        buf_cstr[b, " taking nothing"];
    } else {
        buf_cstr[b, " taking "];
        mut it: i64 = ps;
        limit[it != 0] {
            sd_np_a[b, it];
            expr nx = sd_next[it];
            if[nx != 0 && sd_next[nx] != 0] {
                buf_cstr[b, ", "];
            } elif[nx != 0] {
                buf_cstr[b, " and "];
            };
            set it = nx;
        };
    };
    sd_returns[b, sd_a[r]];
}

// " and returning X" (nothing for void or no return type)
func sd_returns[b: i64, t: i64] {
    if[t == 0 || (sd_kind[t] == SDT_PRIM && range_is[sd_name[t], sd_name_len[t], "void"] == 1)] {
        buf_cstr[b, " and returning nothing"];
        return;
    };
    buf_cstr[b, " and returning "];
    sd_np_a[b, t];
}

// does the token [t, n) equal the C string w?
func tok_is[t: i64, n: i64, w: i64] return[i64] {
    return range_is[t, n, cstr_at[w]];
}

// the qualifier, primitive or plain row that writes r, or -1
func sd_gen_row[r: i64] return[i64] {
    expr k     = sd_kind[r];
    mut i: i64 = 0;
    limit[i < sdg_count[]][i +%= 1] {
        if[sdg_kind[i] != k || sdg_mode[i] == SDG_PARSE] {
            continue;
        };
        if[k == SDT_QUAL && sdg_sub[i] != sd_c[r]] {
            continue;
        };
        if[k == SDT_PRIM && range_is[sd_name[r], sd_name_len[r], cstr_at[sdg_sub[i]]] == 0] {
            continue;
        };
        return i;
    };
    return 0 -% 1;
}

// write one pattern token (without its ? and with the first alternative)
func sd_gen_word[b: i64, t: i64, n: i64, pl: i64] {
    mut m: i64 = 0;
    limit[m < n && byte_of[t +% m] != 47 && byte_of[t +% m] != 63] {
        set m +%= 1;
    };
    if[byte_of[t] == 94] {
        expr w = buf_new[32];
        buf_mem[w, t +% 1, m -% 1];
        sd_noun[b, cstr_at[buf_cstr_copy[w]], pl];
    } else {
        buf_mem[b, t, m];
    };
}

// write r from its grammar row; 0 when no row writes it
func sd_gen[b: i64, r: i64, pl: i64] return[i64] {
    expr i = sd_gen_row[r];
    if[i < 0] {
        return 0;
    };
    mut t: i64     = sdg_tok[sdg_pat[i]];
    mut first: i64 = 1;
    limit[byte_of[t] != 0] {
        expr n = sdg_toklen[t];
        // "," ":" {Q} and {CALL} bring their own spacing
        expr attach = tok_is[
            t,
            n,
            cstr_addr[",?"],
        ] | tok_is[t, n, cstr_addr[":?"]] | tok_is[t, n, cstr_addr["{Q}"]] | tok_is[t, n, cstr_addr["{CALL}"]];
        if[first == 0 && attach == 0] {
            buf_byte[b, 32];
        };
        set first = 0;
        if[byte_of[t] != 123] {
            sd_gen_word[b, t, n, pl];
        } elif[tok_is[t, n, cstr_addr["{T}"]] == 1] {
            sd_np_a[b, sd_a[r]];
        } elif[tok_is[t, n, cstr_addr["{T*}"]] == 1] {
            sd_np[b, sd_a[r], 1];
        } elif[tok_is[t, n, cstr_addr["{T=}"]] == 1] {
            sd_np[b, sd_a[r], pl];
        } elif[tok_is[t, n, cstr_addr["{T#}"]] == 1] {
            sd_np[b, sd_a[r], 1 -% range_is[sd_name[r], sd_name_len[r], "1"]];
        } elif[tok_is[t, n, cstr_addr["{Q}"]] == 1] {
            // own mut slice -> owned, mutable slice
            expr inner = sd_a[r];
            if[inner != 0 && sd_kind[inner] == SDT_QUAL] {
                buf_cstr[b, ", "];
            } else {
                buf_byte[b, 32];
            };
            sd_np[b, inner, pl];
        } elif[tok_is[t, n, cstr_addr["{E}"]] == 1] {
            expr e = sd_b[r];
            if[e != 0 && sd_kind[e] == SDT_NAMED] {
                buf_mem[b, sd_name[e], sd_name_len[e]];
            } else {
                sd_np_a[b, e];
            };
        } elif[tok_is[t, n, cstr_addr["{L}"]] == 1] {
            sd_np_list[b, sd_b[r]];
        } elif[tok_is[t, n, cstr_addr["{CALL}"]] == 1] {
            sd_callable_tail[b, r];
        } elif[tok_is[t, n, cstr_addr["{N}"]] == 1 || tok_is[t, n, cstr_addr["{W}"]] == 1] {
            buf_mem[b, sd_name[r], sd_name_len[r]];
        } elif[tok_is[t, n, cstr_addr["{HI}"]] == 1] {
            expr hi = sd_c[r];
            buf_mem[b, sd_name[hi], sd_name_len[hi]];
        } elif[tok_is[t, n, cstr_addr["{SIGN}"]] == 1] {
            if[(sd_flags[r] & SDF_SIGNED) != 0] {
                buf_cstr[b, "signed"];
            } else {
                buf_cstr[b, "unsigned"];
            };
        } elif[tok_is[t, n, cstr_addr["{BITS}"]] == 1] {
            buf_int[b, sd_c[r]];
            buf_cstr[b, "-bit"];
        };
        set t = sdg_tok[t +% n];
    };
    return 1;
}

// the noun phrase of a type, without an article; pl 1 for the plural
export func sd_np[b: i64, r: i64, pl: i64] {
    if[r == 0] {
        sd_noun[b, "value", pl];
        buf_cstr[b, " of an inferred type"];
        return;
    };
    if[sd_gen[b, r, pl] == 1] {
        return;
    };
    expr k = sd_kind[r];
    if[k == SDT_PRIM] {
        buf_cstr[b, "nothing"];
    } elif[k == SDT_NAMED] {
        buf_mem[b, sd_name[r], sd_name_len[r]];
        buf_byte[b, 32];
        sd_noun[b, "value", pl];
        sd_named_what[b, r];
    } elif[k == SDT_APPLY] {
        // Vec[i64] -> a Vec of signed 64-bit integers; Map[K, V] -> a Map of K and V
        buf_mem[b, sd_name[r], sd_name_len[r]];
        if[pl == 1] {
            buf_cstr[b, " values"];
        };
        buf_cstr[b, " of "];
        expr args = sd_b[r];
        if[args != 0 && sd_next[args] == 0] {
            sd_np[b, args, 1];
        } else {
            mut it: i64 = args;
            limit[it != 0] {
                sd_np_a[b, it];
                expr nx = sd_next[it];
                if[nx != 0 && sd_next[nx] != 0] {
                    buf_cstr[b, ", "];
                } elif[nx != 0] {
                    buf_cstr[b, " and "];
                };
                set it = nx;
            };
        };
    } elif[k == SDT_LIT] {
        buf_mem[b, sd_name[r], sd_name_len[r]];
    } else {
        sd_noun[b, "value", pl];
        buf_cstr[b, " of a type sigdecl cannot read yet"];
    };
}

// the noun phrase with its article ("an unsigned 8-bit integer")
export func sd_np_a[b: i64, r: i64] {
    expr t = buf_new[64];
    sd_np[t, r, 0];
    if[range_is[buf_data[t], buf_len[t], "nothing"] == 0] {
        buf_cstr[b, zork_article[buf_data[t], buf_len[t]]];
        buf_byte[b, 32];
    };
    buf_mem[b, buf_data[t], buf_len[t]];
}

// the adjectives a function's modifiers give it, in the order the book lists
func sd_func_mods[b: i64, f: i64] {
    if[(f & SDF_PUBLIC) != 0] { buf_cstr[b, "public "]; };
    if[(f & SDF_EXPORT) != 0] { buf_cstr[b, "exported "]; };
    if[(f & SDF_COMPTIME) != 0] { buf_cstr[b, "compile-time "]; };
    if[(f & SDF_PURE) != 0] { buf_cstr[b, "pure "]; };
    if[(f & SDF_READONLY) != 0] { buf_cstr[b, "read-only "]; };
    if[(f & SDF_ISOLATED) != 0] { buf_cstr[b, "isolated "]; };
    if[(f & SDF_UNSAFE) != 0] { buf_cstr[b, "unsafe "]; };
    if[(f & SDF_FOREIGN) != 0] { buf_cstr[b, "foreign "]; };
    if[(f & SDF_GENERIC) != 0] { buf_cstr[b, "generic "]; };
    if[(f & SDF_OP) != 0] {
        buf_cstr[b, "operation"];
    } elif[(f & SDF_PRED) != 0] {
        buf_cstr[b, "predicate"];
    } else {
        buf_cstr[b, "function"];
    };
}

// "name (a T)" items joined by commas and a final "and"
func sd_named_list[b: i64, l: i64] {
    mut it: i64 = l;
    limit[it != 0] {
        buf_mem[b, sd_name[it], sd_name_len[it]];
        buf_cstr[b, " ("];
        sd_np_a[b, sd_a[it]];
        buf_byte[b, 41];
        expr nx = sd_next[it];
        if[nx != 0 && sd_next[nx] != 0] {
            buf_cstr[b, ", "];
        } elif[nx != 0] {
            buf_cstr[b, " and "];
        };
        set it = nx;
    };
}

// the sentence for one declaration (or SD_TYPE) record
export func sd_explain[b: i64, r: i64] {
    expr k = sd_kind[r];
    expr f = sd_flags[r];
    if[k == SD_TYPE] {
        // a bare type is a sentence of its own: "An owned, mutable slice of ..."
        expr t = buf_new[64];
        sd_np_a[t, sd_a[r]];
        expr p  = buf_data[t];
        expr c0 = byte_of[p];
        if[c0 >= 97 && c0 <= 122] {
            buf_byte[b, c0 -% 32];
            buf_mem[b, p +% 1, buf_len[t] -% 1];
        } else {
            buf_mem[b, p, buf_len[t]];
        };
        buf_byte[b, 46];
        return;
    };
    buf_mem[b, sd_name[r], sd_name_len[r]];
    if[k == SD_BINDING] {
        if[(f & SDF_MUT) != 0] {
            buf_cstr[b, " is a mutable binding holding "];
        } else {
            buf_cstr[b, " is an immutable binding holding "];
        };
        sd_np_a[b, sd_a[r]];
        expr iv = sd_c[r];
        if[iv != 0 && sd_kind[iv] == SDT_LIT] {
            buf_cstr[b, ", initially "];
            buf_mem[b, sd_name[iv], sd_name_len[iv]];
        };
    } elif[k == SD_PARAM] {
        buf_cstr[b, " is a parameter holding "];
        sd_np_a[b, sd_a[r]];
    } elif[k == SD_CONST] {
        buf_cstr[b, " is a constant: "];
        sd_np_a[b, sd_a[r]];
        expr v = sd_c[r];
        if[v != 0 && sd_kind[v] == SDT_LIT] {
            buf_cstr[b, " equal to "];
            buf_mem[b, sd_name[v], sd_name_len[v]];
            buf_byte[b, 44];
        };
        buf_cstr[b, " known at compile time"];
    } elif[k == SD_ALIAS] {
        buf_cstr[b, " is another name for "];
        sd_np_a[b, sd_a[r]];
    } elif[k == SD_STORE] {
        expr n = sd_count[sd_b[r]];
        if[n == 0] {
            buf_cstr[b, " is a store with no fields"];
        } else {
            buf_cstr[b, " is a store with "];
            buf_int[b, n];
            if[n == 1] {
                buf_cstr[b, " field, "];
            } else {
                buf_cstr[b, " fields, "];
            };
            sd_named_list[b, sd_b[r]];
        };
    } elif[k == SD_FUNC] {
        expr t = buf_new[32];
        sd_func_mods[t, f];
        buf_cstr[b, " is "];
        buf_cstr[b, zork_article[buf_data[t], buf_len[t]]];
        buf_byte[b, 32];
        buf_mem[b, buf_data[t], buf_len[t]];
        if[(f & SDF_EFFECT) != 0] {
            buf_cstr[b, " with declared side effects"];
        };
        if[sd_b[r] == 0] {
            buf_cstr[b, " that takes nothing"];
        } else {
            buf_cstr[b, " that takes "];
            sd_named_list[b, sd_b[r]];
            buf_byte[b, 44];
        };
        expr ret = sd_a[r];
        if[ret == 0 || (sd_kind[ret] == SDT_PRIM && range_is[sd_name[ret], sd_name_len[ret], "void"] == 1)] {
            buf_cstr[b, " and returns nothing"];
        } else {
            buf_cstr[b, " and returns "];
            sd_np_a[b, ret];
        };
    } else {
        buf_cstr[b, " is a declaration sigdecl cannot read yet"];
    };
    buf_byte[b, 46];
}
