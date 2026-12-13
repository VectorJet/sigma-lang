/*
 * zork/doc/describe — a declaration as a paragraph of English.
 *
 *   @profile[no_alloc, no_panic]
 *   pre[n > 0 && n <= cap]
 *   post[result >= 0]
 *   pure func fill[n: i64, cap: i64, noescape out: mut slice[u8]] return[i64] { ... }
 *
 *   fill is a pure function that takes n (a signed 64-bit integer), cap (a
 *   signed 64-bit integer) and out (a noescape, mutable slice of unsigned
 *   8-bit integers), and returns a signed 64-bit integer. It only borrows
 *   out: no pointer into it outlives the call. It requires that n is
 *   positive and at most cap, and it ensures that the result is at least 0.
 *   It never allocates and never panics.
 *
 * The first sentence is sigdecl's (zork/sigdecl/explain); the rest come from
 * what the parser attached to the declaration: parameter modes, the effect
 * level, pre/post clauses (zork/doc/verbal), @profile entries, a store's
 * invariants and ops. Sentences about one subject are aggregated the way
 * SimpleNLG coordinates clauses ("It requires ..., and it ensures ...";
 * "It never allocates and never panics").
 *
 * zx_describe[b, item] writes the paragraph. zx_concepts[] names the
 * `sig explain` concepts the paragraph leaned on (comma-separated), for a
 * "see also" line. zx_doc[b, text, len, line] reads the comment written
 * directly above a declaration.
 */

use[
    F_EXPORT,
    F_PRIVATE,
    F_PUBLIC,
    from defs
];
use[
    N_ATTR,
    N_BIND,
    N_CONST,
    N_ERRSET,
    N_FUNC,
    N_IDENT,
    N_OPDECL,
    N_STORE,
    N_TYPEDEF,
    N_VARIANT,
    from syntax
];
use[
    buf_byte,
    buf_clear,
    buf_cstr,
    buf_data,
    buf_len,
    buf_mem,
    buf_new,
    byte_of,
    mem_eq,
    range_is,
    from rt
];
use[node_a, node_b, node_c, node_con, node_d, node_f, node_flags, node_kind, node_next, node_pos from node];
use[sd_explain from sigma::zork::sigdecl::explain];
use[sd_from_item from sigma::zork::sigdecl::build];
use[sd_print from sigma::zork::sigdecl::print];
use[sd_a, sd_b, sd_c, sd_flags, sd_kind, sd_name, sd_name_len, sd_next from sigma::zork::sigdecl::model];
use[
    SDF_COMPTIME,
    SDF_FOREIGN,
    SDF_ISOLATED,
    SDF_PURE,
    SDF_READONLY,
    SDF_UNSAFE,
    SDQ_INOUT,
    SDQ_NOESCAPE,
    SDQ_OWN,
    SDT_QUAL,
    from sigma::zork::sigdecl::kinds
];
use[zv_say, zv_set_self from sigma::zork::doc::verbal];

mut G_see: i64   = 0; // the concepts named so far (a buffer)
mut G_store: i64 = 0; // the store of the op being described, or 0
mut G_kept: i64  = 0; // invariant clauses skipped on that op

// describe the ops of store st (0 after): its invariants, which the
// compiler copies onto every op as postconditions, are said once
export func zx_set_store[st: i64] {
    set G_store = st;
}

// is clause c a copy of one of G_store's invariants?
func from_inv[c: i64] return[i64] {
    if[G_store == 0] {
        return 0;
    };
    mut m: i64 = node_c[G_store];
    limit[m != 0] {
        if[(attr_is[m, "inv"] == 1 || attr_is[m, "invariant"] == 1) && node_pos[m] == node_pos[c]] {
            return 1;
        };
        set m = node_next[m];
    };
    return 0;
}

func see[name_text: cstr] {
    if[G_see == 0] {
        set G_see = buf_new[64];
    };
    // once each
    expr n     = buf_len[G_see];
    expr p     = buf_data[G_see];
    mut s: i64 = 0;
    mut i: i64 = 0;
    limit[i <= n][i +%= 1] {
        if[i == n || byte_of[p +% i] == 44] {
            if[range_is[p +% s, i -% s, name_text] == 1] {
                return;
            };
            set s = i +% 1;
        };
    };
    if[n > 0] {
        buf_byte[G_see, 44];
    };
    buf_cstr[G_see, name_text];
}

// the concepts the last paragraphs leaned on, comma-separated (a buffer;
// empty when none), and a fresh list after
export func zx_concepts[] return[i64] {
    if[G_see == 0] {
        set G_see = buf_new[64];
    };
    expr r    = G_see;
    set G_see = buf_new[64];
    return r;
}

// the clause list of a declaration (pre/post/inv/@profile/... N_ATTRs)
func clauses[n: i64] return[i64] {
    return node_con[n];
}

func attr_is[c: i64, w_text: cstr] return[i64] {
    return (node_kind[c] == N_ATTR && range_is[node_a[c], node_b[c], w_text] == 1) as i64;
}

// "" for the first sentence of a run about one subject, else the joiner
func sentence_start[b: i64] {
    if[buf_len[b] > 0 && byte_of[buf_data[b] +% buf_len[b] -% 1] != 32] {
        buf_byte[b, 32];
    };
}

// the visibility of a top-level declaration, as a word
export func zx_visibility[n: i64] return[cstr] {
    expr f = node_flags[n];
    if[(f & F_EXPORT) != 0] {
        return "export";
    };
    if[(f & F_PRIVATE) != 0] {
        return "private";
    };
    if[(f & F_PUBLIC) != 0] {
        return "public";
    };
    return "public";
}

// is n one the compiler made (__inv), not written?
export func zx_hidden[n: i64] return[i64] {
    return (node_b[n] >= 2 && byte_of[node_a[n]] == 95 && byte_of[node_a[n] +% 1] == 95) as i64;
}

// the kind word of a declaration ("func", "store", ...), or null for an
// item that is not one
export func zx_kind_word[n: i64] return[cstr] {
    expr k = node_kind[n];
    if[k == N_FUNC] { return "func"; };
    if[k == N_OPDECL] { return "op"; };
    if[k == N_STORE] { return "store"; };
    if[k == N_CONST] { return "const"; };
    if[k == N_TYPEDEF] { return "type"; };
    if[k == N_BIND] { return "expr"; };
    if[k == N_ERRSET] { return "errset"; };
    return null;
}

/*
 * ── parameters ──────────────────────────────────────────────────────────
 */

// does the parameter record p carry qualifier q (at the top of its type,
// under other qualifiers: noescape mut slice[T])?
func param_has[p: i64, q: i64] return[i64] {
    mut t: i64 = sd_a[p];
    limit[t != 0 && sd_kind[t] == SDT_QUAL] {
        if[sd_c[t] == q] {
            return 1;
        };
        set t = sd_a[t];
    };
    return 0;
}

// the parameters qualified q, as "a, b and c" (the count)
func params_of_mode[b: i64, fnode: i64, q: i64] return[i64] {
    expr r = sd_from_item[fnode];
    if[r == 0] {
        return 0;
    };
    mut cnt: i64 = 0;
    mut it: i64  = sd_b[r];
    limit[it != 0] {
        set cnt +%= param_has[it, q];
        set it = sd_next[it];
    };
    mut k: i64 = 0;
    set it     = sd_b[r];
    limit[it != 0] {
        if[param_has[it, q] == 1] {
            if[k > 0 && k +% 1 == cnt] {
                buf_cstr[b, " and "];
            } elif[k > 0] {
                buf_cstr[b, ", "];
            };
            buf_mem[b, sd_name[it], sd_name_len[it]];
            set k +%= 1;
        };
        set it = sd_next[it];
    };
    return cnt;
}

func param_sentences[b: i64, fnode: i64] {
    expr t = buf_new[64];
    if[params_of_mode[t, fnode, SDQ_OWN] > 0] {
        sentence_start[b];
        buf_cstr[b, "It takes ownership of "];
        buf_mem[b, buf_data[t], buf_len[t]];
        buf_cstr[b, ": the caller's binding is moved and cannot be used after the call."];
        see["own"];
    };
    buf_clear[t];
    expr nn = params_of_mode[t, fnode, SDQ_NOESCAPE];
    if[nn > 0] {
        sentence_start[b];
        buf_cstr[b, "It only borrows "];
        buf_mem[b, buf_data[t], buf_len[t]];
        if[nn == 1] {
            buf_cstr[b, ": no pointer into it outlives the call."];
        } else {
            buf_cstr[b, ": no pointer into them outlives the call."];
        };
        see["noescape"];
    };
    buf_clear[t];
    expr ni = params_of_mode[t, fnode, SDQ_INOUT];
    if[ni > 0] {
        sentence_start[b];
        buf_cstr[b, "It may change "];
        buf_mem[b, buf_data[t], buf_len[t]];
        buf_cstr[b, " in place: the caller sees the new value"];
        if[ni > 1] {
            buf_cstr[b, "s"];
        };
        buf_cstr[b, " after the call."];
        see["exclusivity"];
    };
}

/*
 * ── effects ─────────────────────────────────────────────────────────────
 */

func effect_sentence[b: i64, r: i64] {
    expr f = sd_flags[r];
    if[(f & SDF_PURE) != 0] {
        sentence_start[b];
        buf_cstr[
            b,
            "Being pure, it reads only its arguments and constants, writes only its own locals and does no I/O, so a call with constant arguments can run at compile time.",
        ];
        see["purity"];
    } elif[(f & SDF_READONLY) != 0] {
        sentence_start[b];
        buf_cstr[b, "Being read-only, it may read any memory but writes only its own locals."];
        see["purity"];
    } elif[(f & SDF_ISOLATED) != 0] {
        sentence_start[b];
        buf_cstr[
            b,
            "Being isolated, it touches only memory reachable from its parameters and captures, and immutable globals.",
        ];
        see["purity"];
    };
    if[(f & SDF_UNSAFE) != 0] {
        sentence_start[b];
        buf_cstr[b, "It is unsafe: a caller takes responsibility for its memory rules, inside an @unsafe block."];
        see["unsafe"];
    };
    if[(f & SDF_FOREIGN) != 0] {
        sentence_start[b];
        buf_cstr[b, "Its body is foreign code, called through the C ABI."];
        see["ffi"];
    };
    if[(f & SDF_COMPTIME) != 0] {
        sentence_start[b];
        buf_cstr[b, "It runs at compile time."];
        see["comptime"];
    };
}

/*
 * ── contracts ───────────────────────────────────────────────────────────
 */

// the conditions of every clause named w, "that A, and that B" (the count)
func conditions[b: i64, n: i64, w_text: cstr] return[i64] {
    mut cnt: i64 = 0;
    mut c: i64   = clauses[n];
    limit[c != 0] {
        if[attr_is[c, w_text] == 1 && node_c[c] != 0] {
            if[from_inv[c] == 1] {
                set G_kept +%= 1;
            } else {
                set cnt +%= 1;
            };
        };
        set c = node_next[c];
    };
    mut k: i64 = 0;
    set c      = clauses[n];
    limit[c != 0] {
        if[attr_is[c, w_text] == 1 && node_c[c] != 0 && from_inv[c] == 0] {
            if[k > 0 && k +% 1 == cnt] {
                buf_cstr[b, ", and "];
            } elif[k > 0] {
                buf_cstr[b, ", "];
            };
            buf_cstr[b, "that "];
            zv_say[b, node_c[c]];
            set k +%= 1;
        };
        set c = node_next[c];
    };
    return cnt;
}

func contract_sentence[b: i64, n: i64] {
    expr pre   = buf_new[128];
    expr post  = buf_new[128];
    set G_kept = 0;
    zv_set_self[(G_store != 0) as i64];
    expr np = conditions[pre, n, "pre"];
    expr nq = conditions[post, n, "post"];
    zv_set_self[0];
    if[G_kept > 0] {
        sentence_start[b];
        buf_cstr[b, "It keeps "];
        buf_mem[b, node_a[G_store], node_b[G_store]];
        buf_cstr[b, "'s invariant."];
        see["store-invariants"];
    };
    if[np == 0 && nq == 0] {
        return;
    };
    sentence_start[b];
    if[np > 0] {
        buf_cstr[b, "It requires "];
        buf_mem[b, buf_data[pre], buf_len[pre]];
        see["pre"];
    };
    if[nq > 0] {
        if[np > 0] {
            buf_cstr[b, ", and it ensures "];
        } else {
            buf_cstr[b, "It ensures "];
        };
        buf_mem[b, buf_data[post], buf_len[post]];
        see["post"];
    };
    buf_byte[b, 46];
}

/*
 * ── resource profiles ───────────────────────────────────────────────────
 */

// one profile entry as a verb phrase
func profile_vp[b: i64, e: i64] {
    expr p = node_a[e];
    expr n = node_b[e];
    if[range_is[p, n, "no_alloc"] == 1] {
        buf_cstr[b, "never allocates"];
    } elif[range_is[p, n, "no_panic"] == 1] {
        buf_cstr[b, "never panics"];
    } elif[range_is[p, n, "no_recursion"] == 1] {
        buf_cstr[b, "never recurses"];
    } elif[range_is[p, n, "bounded_stack"] == 1] {
        buf_cstr[b, "uses a stack of bounded size"];
    } elif[range_is[p, n, "constant_time"] == 1] {
        buf_cstr[b, "runs in time that does not depend on its secret inputs"];
    } elif[range_is[p, n, "public"] == 1] {
        buf_cstr[b, "treats "];
        mut it: i64 = node_d[e];
        limit[it != 0] {
            buf_mem[b, node_a[it], node_b[it]];
            set it = node_next[it];
            if[it != 0 && node_next[it] == 0] {
                buf_cstr[b, " and "];
            } elif[it != 0] {
                buf_cstr[b, ", "];
            };
        };
        buf_cstr[b, " as public, not secret"];
    } else {
        buf_cstr[b, "follows the "];
        buf_mem[b, p, n];
        buf_cstr[b, " profile"];
    };
}

func profile_sentence[b: i64, n: i64] {
    // the entries of every @profile clause, in order
    expr lb    = buf_new[64];
    mut c: i64 = clauses[n];
    limit[c != 0] {
        if[attr_is[c, "profile"] == 1] {
            mut e: i64 = node_c[c];
            limit[e != 0] {
                if[node_kind[e] == N_IDENT] {
                    buf_mem[lb, addr_of[e], 8];
                };
                set e = node_next[e];
            };
        };
        set c = node_next[c];
    };
    expr cnt = buf_len[lb] / 8;
    if[cnt == 0] {
        return;
    };
    sentence_start[b];
    buf_cstr[b, "It "];
    mut i: i64 = 0;
    limit[i < cnt][i +%= 1] {
        if[i > 0 && i +% 1 == cnt] {
            buf_cstr[b, " and "];
        } elif[i > 0] {
            buf_cstr[b, ", "];
        };
        profile_vp[b, at[lb, i]];
    };
    buf_byte[b, 46];
    see["profiles"];
}

mut G_cell: i64 = 0;

func addr_of[v: i64] return[i64] {
    @unsafe {
        if[G_cell == 0] {
            set G_cell = buf_data[buf_new[8]];
        };
        set deref[bitcast[G_cell, rawptr], i64] = v;
        return G_cell;
    };
}

func at[lb: i64, i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[buf_data[lb] +% i *% 8, rawptr], i64];
    };
}

/*
 * ── stores ──────────────────────────────────────────────────────────────
 */

// names of the members of kind k, "a, b and c"; the count
func member_names[b: i64, st: i64, k: i64] return[i64] {
    mut cnt: i64 = 0;
    mut it: i64  = node_c[st];
    limit[it != 0] {
        if[node_kind[it] == k && zx_hidden[it] == 0] {
            set cnt +%= 1;
        };
        set it = node_next[it];
    };
    mut i: i64 = 0;
    set it     = node_c[st];
    limit[it != 0] {
        if[node_kind[it] == k && zx_hidden[it] == 0] {
            if[i > 0 && i +% 1 == cnt] {
                buf_cstr[b, " and "];
            } elif[i > 0] {
                buf_cstr[b, ", "];
            };
            buf_mem[b, node_a[it], node_b[it]];
            set i +%= 1;
        };
        set it = node_next[it];
    };
    return cnt;
}

func store_sentences[b: i64, st: i64] {
    // its invariants
    expr ib      = buf_new[128];
    mut cnt: i64 = 0;
    mut it: i64  = node_c[st];
    zv_set_self[1];
    limit[it != 0] {
        if[(attr_is[it, "inv"] == 1 || attr_is[it, "invariant"] == 1) && node_c[it] != 0] {
            if[cnt > 0] {
                buf_cstr[ib, ", and "];
            };
            zv_say[ib, node_c[it]];
            set cnt +%= 1;
        };
        set it = node_next[it];
    };
    zv_set_self[0];
    if[cnt > 0] {
        sentence_start[b];
        buf_cstr[b, "It always holds that "];
        buf_mem[b, buf_data[ib], buf_len[ib]];
        buf_cstr[b, ": every op checks this when it returns."];
        see["store-invariants"];
    };
    expr ob = buf_new[64];
    expr no = member_names[ob, st, N_OPDECL];
    if[no > 0] {
        sentence_start[b];
        if[no == 1] {
            buf_cstr[b, "Its one operation is "];
        } else {
            buf_cstr[b, "Its operations are "];
        };
        buf_mem[b, buf_data[ob], buf_len[ob]];
        buf_byte[b, 46];
        see["ops"];
    };
    expr vb = buf_new[64];
    expr nv = member_names[vb, st, N_VARIANT];
    if[nv > 0] {
        sentence_start[b];
        buf_cstr[b, "Its variants are "];
        buf_mem[b, buf_data[vb], buf_len[vb]];
        buf_byte[b, 46];
        see["unions"];
    };
}

/*
 * ── the paragraph ───────────────────────────────────────────────────────
 */

// the declaration as Sigma (its signature, no body), into b; 0 when
// sigdecl does not read it
export func zx_signature[b: i64, n: i64] return[i64] {
    expr r = sd_from_item[n];
    if[r == 0] {
        return 0;
    };
    sd_print[b, r];
    return 1;
}

export func zx_describe[b: i64, n: i64] {
    expr k = node_kind[n];
    if[k == N_ERRSET] {
        buf_mem[b, node_a[n], node_b[n]];
        buf_cstr[b, " is an error set"];
        expr vb      = buf_new[64];
        mut cnt: i64 = 0;
        mut it: i64  = node_c[n];
        limit[it != 0] {
            set cnt +%= 1;
            set it = node_next[it];
        };
        set it     = node_c[n];
        mut i: i64 = 0;
        limit[it != 0] {
            if[i > 0 && i +% 1 == cnt] {
                buf_cstr[vb, " and "];
            } elif[i > 0] {
                buf_cstr[vb, ", "];
            };
            buf_mem[vb, node_a[it], node_b[it]];
            set i +%= 1;
            set it = node_next[it];
        };
        if[cnt > 0] {
            buf_cstr[b, ": a function returning T!"];
            buf_mem[b, node_a[n], node_b[n]];
            buf_cstr[b, " fails with "];
            if[cnt == 1] {
                buf_cstr[b, "its one error, "];
            } else {
                buf_cstr[b, "one of "];
            };
            buf_mem[b, buf_data[vb], buf_len[vb]];
        };
        buf_byte[b, 46];
        see["result"];
        return;
    };
    expr r = sd_from_item[n];
    if[r == 0] {
        return;
    };
    sd_explain[b, r];
    if[k == N_FUNC || k == N_OPDECL] {
        param_sentences[b, n];
        effect_sentence[b, r];
        contract_sentence[b, n];
        profile_sentence[b, n];
        if[node_f[n] != 0] {
            see["generics"];
        };
    } elif[k == N_STORE] {
        store_sentences[b, n];
        see["stores"];
    } elif[k == N_CONST] {
        see["comptime"];
    };
}

/*
 * ── doc comments ────────────────────────────────────────────────────────
 */

// the line [p, e) without leading blanks: its start
func skip_blank[p: i64, e: i64] return[i64] {
    mut q: i64 = p;
    limit[q < e && (byte_of[q] == 32 || byte_of[q] == 9)][q +%= 1] {};
    return q;
}

// the start of line l (1-based) in [t, t + n), or -1
func line_start[t: i64, n: i64, l: i64] return[i64] {
    if[l < 1] {
        return 0 -% 1;
    };
    mut cur: i64 = 1;
    mut i: i64   = 0;
    limit[i < n && cur < l][i +%= 1] {
        if[byte_of[t +% i] == 10] {
            set cur +%= 1;
        };
    };
    if[cur < l] {
        return 0 -% 1;
    };
    return t +% i;
}

func line_stop[p: i64, e: i64] return[i64] {
    mut q: i64 = p;
    limit[q < e && byte_of[q] != 10][q +%= 1] {};
    return q;
}

// is the line at s (blanks skipped) an attribute or a contract clause,
// which sits between a declaration and its comment?
func is_clause_line[s: i64, e: i64] return[i64] {
    expr c = byte_of[s];
    if[c == 64 || c == 35] {
        return 1; // @profile[...], @zork ..., #[...]
    };
    if[range_is[s, 4, "pre["] == 1 || range_is[s, 4, "inv["] == 1 || range_is[s, 5, "post["] == 1] {
        return (e -% s >= 4) as i64;
    };
    return 0;
}

// the comment block directly above line l of the text [t, t + n), its
// markers stripped, into b (lines joined with '\n'); 1 when there is one.
// A /* */ block that opens on line 1 is the module's header, not the
// declaration's.
export func zx_doc[b: i64, t: i64, n: i64, l: i64] return[i64] {
    expr e      = t +% n;
    mut ln: i64 = l -% 1;
    // over the declaration's clause lines
    limit[ln >= 1] {
        expr s  = line_start[t, n, ln];
        expr le = line_stop[s, e];
        expr f  = skip_blank[s, le];
        if[f >= le || is_clause_line[f, le] == 0] {
            break;
        };
        set ln -%= 1;
    };
    if[ln < 1] {
        return 0;
    };
    expr s0  = line_start[t, n, ln];
    expr le0 = line_stop[s0, e];
    expr f0  = skip_blank[s0, le0];
    // a // block: the run of // lines ending at ln
    if[le0 -% f0 >= 2 && byte_of[f0] == 47 && byte_of[f0 +% 1] == 47] {
        mut top: i64 = ln;
        limit[top > 1] {
            expr s  = line_start[t, n, top -% 1];
            expr le = line_stop[s, e];
            expr f  = skip_blank[s, le];
            if[le -% f < 2 || byte_of[f] != 47 || byte_of[f +% 1] != 47] {
                break;
            };
            set top -%= 1;
        };
        mut i: i64 = top;
        limit[i <= ln][i +%= 1] {
            expr s     = line_start[t, n, i];
            expr le    = line_stop[s, e];
            mut f: i64 = skip_blank[s, le] +% 2;
            if[f < le && byte_of[f] == 47] {
                set f +%= 1; // ///
            };
            if[f < le && byte_of[f] == 32] {
                set f +%= 1;
            };
            if[i > top] {
                buf_byte[b, 10];
            };
            buf_mem[b, f, le -% f];
        };
        return 1;
    };
    // a /* */ block that ends at ln
    if[le0 -% f0 >= 2 && byte_of[le0 -% 1] == 47 && byte_of[le0 -% 2] == 42] {
        mut top: i64 = ln;
        limit[top >= 1] {
            expr s  = line_start[t, n, top];
            expr le = line_stop[s, e];
            expr f  = skip_blank[s, le];
            if[le -% f >= 2 && byte_of[f] == 47 && byte_of[f +% 1] == 42] {
                break;
            };
            set top -%= 1;
        };
        if[top < 1 || top == 1] {
            return 0;
        };
        zx_block_text[b, t, n, top, ln];
        return 1;
    };
    return 0;
}

// lines top..bot of a /* */ comment, the markers and " * " gutters gone
export func zx_block_text[b: i64, t: i64, n: i64, top: i64, bot: i64] {
    expr e         = t +% n;
    mut first: i64 = 1;
    mut i: i64     = top;
    limit[i <= bot][i +%= 1] {
        expr s      = line_start[t, n, i];
        mut le: i64 = line_stop[s, e];
        mut f: i64  = skip_blank[s, le];
        if[i == top && le -% f >= 2 && byte_of[f] == 47 && byte_of[f +% 1] == 42] {
            set f +%= 2;
            limit[f < le && byte_of[f] == 42][f +%= 1] {};
        };
        if[i == bot && le -% f >= 2 && byte_of[le -% 1] == 47 && byte_of[le -% 2] == 42] {
            set le -%= 2;
        };
        if[f < le && byte_of[f] == 42] {
            set f +%= 1;
        };
        if[f < le && byte_of[f] == 32] {
            set f +%= 1;
        };
        limit[le > f && (byte_of[le -% 1] == 32 || byte_of[le -% 1] == 42) && i == bot][le -%= 1] {};
        if[le <= f && (i == top || i == bot)] {
            continue;
        };
        if[first == 0] {
            buf_byte[b, 10];
        };
        set first = 0;
        buf_mem[b, f, le -% f];
    };
}

// the module's header comment (a /* */ block opening on line 1, or a //
// run from line 1), into b; 1 when there is one
export func zx_module_doc[b: i64, t: i64, n: i64] return[i64] {
    expr e  = t +% n;
    expr le = line_stop[t, e];
    expr f  = skip_blank[t, le];
    if[le -% f >= 2 && byte_of[f] == 47 && byte_of[f +% 1] == 42] {
        mut bot: i64 = 1;
        mut s: i64   = t;
        limit[s < e] {
            expr l2 = line_stop[s, e];
            if[l2 -% s >= 2 && mem_eq[l2 -% 2, 2, "*/", 2] == 1] {
                break;
            };
            set bot +%= 1;
            set s = l2 +% 1;
        };
        zx_block_text[b, t, n, 1, bot];
        return 1;
    };
    if[le -% f >= 2 && byte_of[f] == 47 && byte_of[f +% 1] == 47] {
        mut i: i64 = 1;
        mut s: i64 = t;
        limit[s < e] {
            expr l2 = line_stop[s, e];
            expr f2 = skip_blank[s, l2];
            if[l2 -% f2 < 2 || byte_of[f2] != 47 || byte_of[f2 +% 1] != 47] {
                break;
            };
            mut q: i64 = f2 +% 2;
            if[q < l2 && byte_of[q] == 32] {
                set q +%= 1;
            };
            if[i > 1] {
                buf_byte[b, 10];
            };
            buf_mem[b, q, l2 -% q];
            set i +%= 1;
            set s = l2 +% 1;
        };
        return 1;
    };
    return 0;
}
