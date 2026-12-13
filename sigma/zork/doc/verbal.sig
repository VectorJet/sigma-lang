/*
 * zork/doc/verbal — a condition (a contract's expression) in English.
 *
 *   pre[n > 0 && n <= cap]          n is positive and at most cap
 *   post[result >= lo && result <= hi]
 *                                   the result is between lo and hi
 *   inv[self.len <= self.cap]       its len is at most its cap
 *   pre[is_sorted[v] || len[v] < 2] either v is sorted or the length of v
 *                                   is less than 2
 *
 * The phrasing is the one zork/sigdecl/declare reads (`is at least`,
 * `is between A and B`, `is positive`, adjectives from is_X predicates,
 * `the F of X`), so a sentence written here reads back as the same
 * condition. Clauses with one subject share it, the way SimpleNLG
 * coordinates verb phrases: "x is positive and at most 10". What has no
 * English (a call to an unknown function, a bit operation) is quoted as
 * code instead: `crc[s] == want` -> `crc[s]` is want.
 *
 * zv_say[b, n] writes condition n; zv_code[b, n] writes n as Sigma code.
 * zv_set_self[1] reads `self.F` as "its F" (store invariants).
 */

use[
    T_ANDAND,
    T_BANG,
    T_EQEQ,
    T_GE,
    T_GT,
    T_LE,
    T_LT,
    T_MINUS,
    T_NE,
    T_OROR,
    T_PERCENT,
    T_PLUS,
    T_SLASH,
    T_STAR,
    from defs
];
use[
    KW_AND,
    KW_NOT,
    KW_OR,
    N_APPLY,
    N_AS,
    N_BINARY,
    N_BOOL,
    N_CHAR,
    N_FLOAT,
    N_IDENT,
    N_INT,
    N_MEMBER,
    N_NULL,
    N_RANGE,
    N_STR,
    N_TUPLE,
    N_UNARY,
    from syntax
];
use[buf_byte, buf_cstr, buf_data, buf_len, buf_mem, buf_new, byte_of, cstr_at, mem_eq, range_is from rt];
use[node_a, node_b, node_c, node_kind, node_next from node];

mut G_self: i64 = 0; // 1: self.F is "its F"

export func zv_set_self[on: i64] {
    set G_self = on;
}

func is_cmp[o: i64] return[i64] {
    return (o == T_LT || o == T_GT || o == T_LE || o == T_GE || o == T_EQEQ || o == T_NE) as i64;
}

func is_and[o: i64] return[i64] {
    return (o == T_ANDAND || o == KW_AND) as i64;
}

func is_or[o: i64] return[i64] {
    return (o == T_OROR || o == KW_OR) as i64;
}

// the Sigma spelling of a binary operator token
func op_text[o: i64] return[cstr] {
    if[o == T_PLUS] { return "+"; };
    if[o == T_MINUS] { return "-"; };
    if[o == T_STAR] { return "*"; };
    if[o == T_SLASH] { return "/"; };
    if[o == T_PERCENT] { return "%"; };
    if[o == T_LT] { return "<"; };
    if[o == T_GT] { return ">"; };
    if[o == T_LE] { return "<="; };
    if[o == T_GE] { return ">="; };
    if[o == T_EQEQ] { return "=="; };
    if[o == T_NE] { return "!="; };
    if[is_and[o] == 1] { return "&&"; };
    if[is_or[o] == 1] { return "||"; };
    if[o == T_BANG || o == KW_NOT] { return "!"; };
    // the rest are rare in a contract: written by kind number would be
    // worse than this
    return "?";
}

/*
 * ── code: an expression as Sigma text ───────────────────────────────────
 */

func code_args[b: i64, l: i64] {
    mut it: i64 = l;
    limit[it != 0] {
        zv_code[b, it];
        set it = node_next[it];
        if[it != 0] {
            buf_cstr[b, ", "];
        };
    };
}

// does n need parentheses as an operand of a binary expression?
func code_operand[b: i64, n: i64] {
    if[node_kind[n] == N_BINARY] {
        buf_byte[b, 40];
        zv_code[b, n];
        buf_byte[b, 41];
    } else {
        zv_code[b, n];
    };
}

export func zv_code[b: i64, n: i64] {
    if[n == 0] {
        return;
    };
    expr k = node_kind[n];
    if[k == N_IDENT || k == N_INT || k == N_FLOAT || k == N_STR || k == N_CHAR] {
        buf_mem[b, node_a[n], node_b[n]];
    } elif[k == N_BOOL] {
        if[node_a[n] != 0] {
            buf_cstr[b, "true"];
        } else {
            buf_cstr[b, "false"];
        };
    } elif[k == N_NULL] {
        buf_cstr[b, "null"];
    } elif[k == N_MEMBER] {
        zv_code[b, node_a[n]];
        buf_byte[b, 46];
        buf_mem[b, node_b[n], node_c[n]];
    } elif[k == N_APPLY] {
        zv_code[b, node_a[n]];
        buf_byte[b, 91];
        code_args[b, node_b[n]];
        buf_byte[b, 93];
    } elif[k == N_BINARY] {
        code_operand[b, node_b[n]];
        buf_byte[b, 32];
        buf_cstr[b, op_text[node_a[n]]];
        buf_byte[b, 32];
        code_operand[b, node_c[n]];
    } elif[k == N_UNARY] {
        buf_cstr[b, op_text[node_a[n]]];
        code_operand[b, node_b[n]];
    } elif[k == N_AS] {
        code_operand[b, node_a[n]];
        buf_cstr[b, " as ..."];
    } elif[k == N_RANGE] {
        zv_code[b, node_a[n]];
        buf_cstr[b, " until "];
        zv_code[b, node_b[n]];
    } elif[k == N_TUPLE] {
        buf_byte[b, 40];
        code_args[b, node_a[n]];
        buf_byte[b, 41];
    } else {
        buf_cstr[b, "..."];
    };
}

// n quoted as code: `x`
func quoted[b: i64, n: i64] {
    buf_byte[b, 96];
    zv_code[b, n];
    buf_byte[b, 96];
}

/*
 * ── noun phrases: the values a condition talks about ────────────────────
 */

func ident_is[n: i64, w_text: cstr] return[i64] {
    return (node_kind[n] == N_IDENT && range_is[node_a[n], node_b[n], w_text] == 1) as i64;
}

// "first", "second", ... for an index literal 0..9, else 0
func ordinal[n: i64] return[cstr] {
    if[node_kind[n] != N_INT || node_b[n] != 1] {
        return null;
    };
    expr d = byte_of[node_a[n]] -% 48;
    if[d == 0] { return "first"; };
    if[d == 1] { return "second"; };
    if[d == 2] { return "third"; };
    if[d == 3] { return "fourth"; };
    return null;
}

// a field name as words: len -> length, snake_case -> snake case
func field_words[b: i64, p: i64, n: i64] {
    if[range_is[p, n, "len"] == 1 || range_is[p, n, "count"] == 1] {
        buf_cstr[b, "length"];
        return;
    };
    if[range_is[p, n, "cap"] == 1] {
        buf_cstr[b, "capacity"];
        return;
    };
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        expr c = byte_of[p +% i];
        if[c == 95] {
            buf_byte[b, 32];
        } else {
            buf_byte[b, c];
        };
    };
}

// can n be said as a noun phrase (np)? (else it is quoted)
func has_np[n: i64] return[i64] {
    expr k = node_kind[n];
    if[k == N_IDENT || k == N_INT || k == N_FLOAT || k == N_STR || k == N_CHAR || k == N_BOOL || k == N_NULL] {
        return 1;
    };
    if[k == N_MEMBER] {
        return has_np[node_a[n]];
    };
    if[k == N_BINARY] {
        expr o = node_a[n];
        if[o == T_PLUS || o == T_MINUS || o == T_STAR || o == T_SLASH || o == T_PERCENT] {
            return has_np[node_b[n]] & has_np[node_c[n]];
        };
        return 0;
    };
    if[k == N_UNARY && node_a[n] == T_MINUS] {
        return has_np[node_b[n]];
    };
    if[k == N_APPLY] {
        expr c = node_a[n];
        expr a = node_b[n];
        if[a == 0 || node_next[a] != 0] {
            return 0;
        };
        if[ident_is[c, "len"] == 1 || ident_is[c, "old"] == 1 || ident_is[c, "abs"] == 1] {
            return has_np[a];
        };
        // result[1]: an element (f[x] is a call as often as an index, so
        // only the result and a literal index are read as one)
        if[node_kind[c] == N_IDENT && (ident_is[c, "result"] == 1 || node_kind[a] == N_INT)] {
            return has_np[c];
        };
    };
    return 0;
}

// the noun phrase for n (has_np[n] == 1), else n quoted
export func zv_np[b: i64, n: i64] {
    if[has_np[n] == 0] {
        quoted[b, n];
        return;
    };
    expr k = node_kind[n];
    if[k == N_IDENT] {
        if[ident_is[n, "result"] == 1] {
            buf_cstr[b, "the result"];
        } elif[ident_is[n, "self"] == 1] {
            buf_cstr[b, "the value"];
        } else {
            buf_mem[b, node_a[n], node_b[n]];
        };
    } elif[k == N_MEMBER] {
        expr o = node_a[n];
        if[G_self == 1 && ident_is[o, "self"] == 1] {
            buf_cstr[b, "its "];
            field_words[b, node_b[n], node_c[n]];
        } else {
            buf_cstr[b, "the "];
            field_words[b, node_b[n], node_c[n]];
            buf_cstr[b, " of "];
            zv_np[b, o];
        };
    } elif[k == N_BINARY] {
        expr o = node_a[n];
        np_operand[b, node_b[n]];
        if[o == T_PLUS] {
            buf_cstr[b, " plus "];
        } elif[o == T_MINUS] {
            buf_cstr[b, " minus "];
        } elif[o == T_STAR] {
            buf_cstr[b, " times "];
        } elif[o == T_SLASH] {
            buf_cstr[b, " divided by "];
        } else {
            buf_cstr[b, " mod "];
        };
        np_operand[b, node_c[n]];
    } elif[k == N_UNARY] {
        buf_cstr[b, "minus "];
        zv_np[b, node_b[n]];
    } elif[k == N_APPLY] {
        expr c = node_a[n];
        expr a = node_b[n];
        if[ident_is[c, "len"] == 1] {
            buf_cstr[b, "the length of "];
            zv_np[b, a];
        } elif[ident_is[c, "old"] == 1] {
            zv_np[b, a];
            buf_cstr[b, " before the call"];
        } elif[ident_is[c, "abs"] == 1] {
            buf_cstr[b, "the absolute value of "];
            zv_np[b, a];
        } else {
            expr ord = ordinal[a];
            if[ord != null] {
                buf_cstr[b, "the "];
                buf_cstr[b, ord];
                buf_cstr[b, " element of "];
            } else {
                buf_cstr[b, "element "];
                zv_np[b, a];
                buf_cstr[b, " of "];
            };
            zv_np[b, c];
        };
    } else {
        zv_code[b, n];
    };
}

// an operand of arithmetic: a nested sum is quoted, so "a plus b times c"
// cannot be read two ways
func np_operand[b: i64, n: i64] {
    if[node_kind[n] == N_BINARY] {
        quoted[b, n];
    } else {
        zv_np[b, n];
    };
}

/*
 * ── clauses ─────────────────────────────────────────────────────────────
 */

// the predicate words of an is_X / has_X call with one argument, else 0
// ("sorted" for is_sorted); has gets "has" in *verb
func pred_word[n: i64] return[i64] {
    if[node_kind[n] != N_APPLY] {
        return 0;
    };
    expr c = node_a[n];
    expr a = node_b[n];
    if[node_kind[c] != N_IDENT || a == 0 || node_next[a] != 0] {
        return 0;
    };
    if[node_b[c] > 3 && range_is[node_a[c], 3, "is_"] == 1] {
        return 1;
    };
    if[node_b[c] > 4 && range_is[node_a[c], 4, "has_"] == 1] {
        return 2;
    };
    return 0;
}

// the subject of a clause, for coordination: its text in a buffer
func subject_text[n: i64] return[i64] {
    expr t = buf_new[32];
    expr k = node_kind[n];
    if[k == N_BINARY && is_cmp[node_a[n]] == 1] {
        zv_np[t, node_b[n]];
    } elif[pred_word[n] != 0] {
        zv_np[t, node_b[n]];
    } elif[k == N_UNARY && pred_word[node_b[n]] != 0] {
        zv_np[t, node_b[node_b[n]]];
    };
    return t;
}

func same_text[a: i64, b: i64] return[i64] {
    if[buf_len[a] == 0 || buf_len[a] != buf_len[b]] {
        return 0;
    };
    return mem_eq[buf_data[a], buf_len[a], cstr_at[buf_data[b]], buf_len[b]];
}

func is_zero[n: i64] return[i64] {
    return (node_kind[n] == N_INT && node_b[n] == 1 && byte_of[node_a[n]] == 48) as i64;
}

// "is less than X" and the rest: the verb phrase of a comparison, negated
// when neg is 1 (bare: no leading "is", for a coordinated clause)
func cmp_vp[b: i64, o: i64, rhs: i64, neg: i64, bare: i64] {
    mut co: i64 = o;
    if[neg == 1] {
        if[co == T_LT] { set co = T_GE; } elif[co == T_GE] { set co = T_LT; } elif[co == T_GT] { set co = T_LE; } elif[co == T_LE] { set co = T_GT; } elif[co == T_EQEQ] { set co = T_NE; } else { set co = T_EQEQ; };
    };
    if[bare == 0] {
        buf_cstr[b, "is "];
    };
    if[is_zero[rhs] == 1 && co == T_GT] {
        buf_cstr[b, "positive"];
        return;
    };
    if[is_zero[rhs] == 1 && co == T_LT] {
        buf_cstr[b, "negative"];
        return;
    };
    if[co == T_LT] {
        buf_cstr[b, "less than "];
    } elif[co == T_GT] {
        buf_cstr[b, "greater than "];
    } elif[co == T_LE] {
        buf_cstr[b, "at most "];
    } elif[co == T_GE] {
        buf_cstr[b, "at least "];
    } elif[co == T_NE] {
        buf_cstr[b, "not "];
    };
    zv_np[b, rhs];
}

// one clause (not and/or): its verb phrase only when bare is 1
func clause[b: i64, n: i64, bare: i64] {
    expr k = node_kind[n];
    if[k == N_BINARY && is_cmp[node_a[n]] == 1] {
        if[bare == 0] {
            zv_np[b, node_b[n]];
            buf_byte[b, 32];
        };
        cmp_vp[b, node_a[n], node_c[n], 0, bare];
        return;
    };
    expr pw = pred_word[n];
    if[pw != 0] {
        expr c = node_a[n];
        if[bare == 0] {
            zv_np[b, node_b[n]];
            buf_byte[b, 32];
        };
        if[pw == 1] {
            if[bare == 0] {
                buf_cstr[b, "is "];
            };
            field_words[b, node_a[c] +% 3, node_b[c] -% 3];
        } else {
            buf_cstr[b, "has "];
            field_words[b, node_a[c] +% 4, node_b[c] -% 4];
        };
        return;
    };
    if[k == N_UNARY && (node_a[n] == T_BANG || node_a[n] == KW_NOT)] {
        expr x = node_b[n];
        if[node_kind[x] == N_BINARY && is_cmp[node_a[x]] == 1] {
            if[bare == 0] {
                zv_np[b, node_b[x]];
                buf_byte[b, 32];
            };
            cmp_vp[b, node_a[x], node_c[x], 1, bare];
            return;
        };
        expr xw = pred_word[x];
        if[xw != 0] {
            expr c = node_a[x];
            if[bare == 0] {
                zv_np[b, node_b[x]];
                buf_byte[b, 32];
            };
            if[xw == 1] {
                if[bare == 0] {
                    buf_cstr[b, "is "];
                };
                buf_cstr[b, "not "];
                field_words[b, node_a[c] +% 3, node_b[c] -% 3];
            } else {
                buf_cstr[b, "does not have "];
                field_words[b, node_a[c] +% 4, node_b[c] -% 4];
            };
            return;
        };
        buf_cstr[b, "it is not the case that "];
        zv_say[b, x];
        return;
    };
    if[k == N_IDENT || k == N_MEMBER] {
        // a bool value
        zv_np[b, n];
        buf_cstr[b, " is true"];
        return;
    };
    if[k == N_BOOL] {
        if[node_a[n] != 0] {
            buf_cstr[b, "always"];
        } else {
            buf_cstr[b, "never"];
        };
        return;
    };
    quoted[b, n];
    buf_cstr[b, " holds"];
}

// x >= lo && x <= hi (either order): "x is between lo and hi"
func between[b: i64, l: i64, r: i64] return[i64] {
    if[node_kind[l] != N_BINARY || node_kind[r] != N_BINARY] {
        return 0;
    };
    mut lo: i64 = 0;
    mut hi: i64 = 0;
    if[node_a[l] == T_GE && node_a[r] == T_LE] {
        set lo = l;
        set hi = r;
    } elif[node_a[l] == T_LE && node_a[r] == T_GE] {
        set lo = r;
        set hi = l;
    } else {
        return 0;
    };
    expr sa = buf_new[32];
    expr sb = buf_new[32];
    zv_code[sa, node_b[lo]];
    zv_code[sb, node_b[hi]];
    if[same_text[sa, sb] == 0] {
        return 0;
    };
    zv_np[b, node_b[lo]];
    buf_cstr[b, " is between "];
    zv_np[b, node_c[lo]];
    buf_cstr[b, " and "];
    zv_np[b, node_c[hi]];
    return 1;
}

// the clauses of an and-chain (or an or-chain) in order, into the list
// buffer lb (8-byte node pointers)
func flatten[lb: i64, n: i64, conj: i64] {
    if[node_kind[n] == N_BINARY && ((conj == 1 && is_and[node_a[n]] == 1) || (conj == 0 && is_or[node_a[n]] == 1))] {
        flatten[lb, node_b[n], conj];
        flatten[lb, node_c[n], conj];
        return;
    };
    buf_mem[lb, addr_of_i64[n], 8];
}

mut G_tmp: i64 = 0;

func addr_of_i64[v: i64] return[i64] {
    @unsafe {
        if[G_tmp == 0] {
            set G_tmp = buf_data[buf_new[8]];
        };
        set deref[bitcast[G_tmp, rawptr], i64] = v;
        return G_tmp;
    };
}

func at[lb: i64, i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[buf_data[lb] +% i *% 8, rawptr], i64];
    };
}

// a coordinated list of clauses: subjects shared by neighbours are said
// once ("x is positive and at most 10"), a range test of two neighbours is
// one unit ("x is between 0 and 100"); a final "and" / "or"
func coordinate[b: i64, lb: i64, conj: i64] {
    expr cnt = buf_len[lb] / 8;
    // the units: a clause, or (start, 2) for a between pair
    expr ub    = buf_new[64];
    mut i: i64 = 0;
    limit[i < cnt] {
        expr n = at[lb, i];
        buf_mem[ub, addr_of_i64[n], 8];
        if[conj == 1 && i +% 1 < cnt && between[buf_new[8], n, at[lb, i +% 1]] == 1] {
            buf_mem[ub, addr_of_i64[at[lb, i +% 1]], 8];
            buf_mem[ub, addr_of_i64[1], 8];
            set i +%= 2;
        } else {
            buf_mem[ub, addr_of_i64[0], 8];
            buf_mem[ub, addr_of_i64[0], 8];
            set i +%= 1;
        };
    };
    expr un       = buf_len[ub] / 24;
    mut prev: i64 = 0;
    mut u: i64    = 0;
    limit[u < un][u +%= 1] {
        expr n    = at[ub, u *% 3];
        expr pair = at[ub, u *% 3 +% 2];
        if[u > 0] {
            if[u +% 1 == un] {
                if[un > 2] {
                    buf_byte[b, 44];
                };
                if[conj == 1] {
                    buf_cstr[b, " and "];
                } else {
                    buf_cstr[b, " or "];
                };
            } else {
                buf_cstr[b, ", "];
            };
        };
        if[pair == 1] {
            between[b, n, at[ub, u *% 3 +% 1]];
            set prev = 0;
            continue;
        };
        expr s = subject_text[n];
        if[prev != 0 && same_text[s, prev] == 1] {
            clause[b, n, 1];
        } else {
            expr k = node_kind[n];
            if[k == N_BINARY && (is_and[node_a[n]] == 1 || is_or[node_a[n]] == 1)] {
                // a nested chain of the other kind
                zv_say[b, n];
            } else {
                clause[b, n, 0];
            };
        };
        if[buf_len[s] > 0] {
            set prev = s;
        } else {
            set prev = 0;
        };
    };
}

// condition n in English, into b (no final period)
export func zv_say[b: i64, n: i64] {
    if[n == 0] {
        return;
    };
    if[node_kind[n] == N_BINARY && is_and[node_a[n]] == 1] {
        expr lb = buf_new[64];
        flatten[lb, n, 1];
        coordinate[b, lb, 1];
        return;
    };
    if[node_kind[n] == N_BINARY && is_or[node_a[n]] == 1] {
        expr lb = buf_new[64];
        flatten[lb, n, 0];
        buf_cstr[b, "either "];
        coordinate[b, lb, 0];
        return;
    };
    clause[b, n, 0];
}
