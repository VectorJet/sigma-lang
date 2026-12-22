/*
 * features/comptime/quote — quoted code (book 22.4, 22.8): @ast trees and their instances.
 *
 * An @ast { ... } block is parsed once, where it is written. A name hole,
 * get_(field) or x.(field), is kept in the tree as a template name whose
 * text holds the parentheses. A generator's result is an instance of the
 * quoted tree: a deep copy in which template names are filled and the
 * identifiers that name its parameters are replaced. Nothing is turned
 * back into tokens (22.6).
 *
 * A substitution is an array of core/records substitution entries
 * (subst_new, subst_at), each a name and what stands for it:
 *   SUB_NAME:  an identifier (value, extra: its text)
 *   SUB_STR:   a string (value, extra: the text without quotes)
 *   SUB_CODE:  code (value: the node, copied in fresh where the name stands)
 *   SUB_VALUE: a compile-time value (value: the CTV, made a literal)
 */

// the fields a-f of kind k that hold nodes (lists, through next): bit 1 a,
// 2 b, 4 c, 8 d, 16 e, 32 f. Mirrors the layouts in core/syntax.sig; the
// other fields hold text, tokens or numbers and are copied as they are.
use[NA, NB, NODE_SIZE, SUB_CODE, SUB_NAME, SUB_STR, SUB_VALUE from defs];
use[
    N_ADDR,
    N_APPLY,
    N_ARM,
    N_ARRAYLIT,
    N_AS,
    N_ASSERT,
    N_ASSIGN,
    N_ATTR,
    N_BASE,
    N_BINARY,
    N_BIND,
    N_BLOCK,
    N_BLOCKEXPR,
    N_CATCH,
    N_CLOSURE,
    N_COMPTIME,
    N_CONST,
    N_CONSTRAINT,
    N_DEFER,
    N_DEREF,
    N_ERRSET,
    N_EXPRSTMT,
    N_FIELD,
    N_FOREIGN,
    N_FUNC,
    N_GUARD,
    N_HANDLE,
    N_HARM,
    N_IDENT,
    N_IF,
    N_LIMIT,
    N_MATCH,
    N_MEMBER,
    N_NAMEDARG,
    N_OPDECL,
    N_OVER,
    N_PARAM,
    N_PROGRAM,
    N_RANGE,
    N_RAWBLOCK,
    N_RESUME,
    N_RETURN,
    N_SET,
    N_STORE,
    N_STR,
    N_SYMEVAL,
    N_SYNTAX,
    N_TIMELINE,
    N_TRY,
    N_TUPLE,
    N_TYPEDEF,
    N_TYPEFUNC,
    N_TYPEUNION,
    N_UNARY,
    N_USE,
    N_VARIANT,
    N_VARIANTPAT,
    N_WRT,
    from syntax
];
use[buf_byte, buf_cstr, buf_cstr_copy, buf_int, buf_len, buf_mem, buf_new, cstr_at, fe_alloc, mem_eq from rt];
use[
    node_a,
    node_b,
    node_c,
    node_clone,
    node_con,
    node_copy,
    node_d,
    node_kind,
    node_next,
    node_set_a,
    node_set_b,
    node_set_c,
    node_set_con,
    node_set_e,
    node_set_f,
    node_set_flags,
    node_set_next,
    node_set_ty,
    from node
];
use[as_subst, subst_at from records];
use[zork_ref from sigma::zork::context];
use[list_append from sigma::compiler::infrastructure::parser::cursor];
use[msg_name, sem_err from sigma::compiler::infrastructure::sema::report];
use[ctx_stamp from sigma::compiler::infrastructure::context::inject];
use[cte_literal from sigma::compiler::core::hooks];

export func quote_child_mask[k: i64] return[i64] {
    if[k == N_FUNC || k == N_OPDECL || k == N_OVER] {
        return 60;
    };
    if[k == N_CLOSURE || k == N_LIMIT] {
        return 15;
    };
    if[k == N_USE || k == N_RAWBLOCK] {
        if[k == N_USE] {
            return 13;
        };
        return 9;
    };
    if[k == N_BIND || k == N_STORE || k == N_FIELD || k == N_CONST || k == N_ATTR] {
        return 12;
    };
    if[k == N_IF || k == N_BASE || k == N_CATCH || k == N_ARM || k == N_HARM] {
        return 7;
    };
    if[k == N_BINARY] {
        return 6;
    };
    if[k == N_SYNTAX] {
        return 52;
    };
    if[k == N_FOREIGN] {
        return 5;
    };
    if[k == N_VARIANT || k == N_TYPEDEF || k == N_ERRSET || k == N_NAMEDARG || k == N_PARAM] {
        return 4;
    };
    if[k == N_SET || k == N_ASSIGN || k == N_GUARD || k == N_APPLY || k == N_DEREF || k == N_AS || k == N_HANDLE] {
        return 3;
    };
    if[k == N_RANGE || k == N_MATCH || k == N_VARIANTPAT || k == N_WRT || k == N_TYPEFUNC] {
        return 3;
    };
    if[k == N_UNARY] {
        return 2;
    };
    if[k == N_COMPTIME || k == N_SYMEVAL || k == N_ASSERT || k == N_BLOCK] {
        return 1;
    };
    if[k == N_RETURN || k == N_RESUME || k == N_BLOCKEXPR || k == N_PROGRAM || k == N_DEFER] {
        return 1;
    };
    if[k == N_TRY || k == N_EXPRSTMT || k == N_MEMBER] {
        return 1;
    };
    if[k == N_ADDR || k == N_TUPLE || k == N_ARRAYLIT || k == N_CONSTRAINT || k == N_TIMELINE] {
        return 1;
    };
    if[k == N_TYPEUNION] {
        return 1;
    };
    return 0;
}

// the entry of sub for text (p, n), or 0
export func quote_sub_find[sub: i64, nsub: i64, p: i64, n: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < nsub][i +%= 1] {
        expr e = subst_at[sub, i];
        if[mem_eq[as_subst[e].name, as_subst[e].len, cstr_at[p], n] == 1] {
            return e;
        };
    };
    return 0;
}

// is there a '(' in text (p, n)? its offset, or -1
export func quote_hole_at[p: i64, n: i64] return[i64] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < n][i +%= 1] {
            if[deref[bitcast[p +% i, rawptr], u8] == 40] {
                return i;
            };
        };
        return 0 -% 1;
    };
}

// a template name filled from sub: prefix(hole)suffix -> prefix value
// suffix. G_qlen gets the length; node n is where an unbound hole is
// reported
export func quote_fill_name[p: i64, n: i64, sub: i64, nsub: i64, at: i64] return[i64] {
    @unsafe {
        expr lp     = quote_hole_at[p, n];
        mut rp: i64 = lp +% 1;
        limit[rp < n && deref[bitcast[p +% rp, rawptr], u8] != 41] {
            set rp += 1;
        };
        expr e      = quote_sub_find[sub, nsub, p +% lp +% 1, rp -% lp -% 1];
        mut vp: i64 = 0;
        mut vn: i64 = 0;
        if[e != 0 && as_subst[e].kind == SUB_CODE] {
            // code that is a name (an ident capture): its text
            expr cn = as_subst[e].value;
            if[cn != 0 && node_kind[cn] == N_IDENT] {
                set vp = node_a[cn];
                set vn = node_b[cn];
            };
        } elif[e != 0] {
            set vp = as_subst[e].value;
            set vn = as_subst[e].extra;
        };
        if[e == 0 || vp == 0] {
            zork_ref["22.4"];
            sem_err[
                "S062",
                at,
                msg_name[
                    "The name hole (",
                    p +% lp +% 1,
                    rp -% lp -% 1,
                    ") in @ast is not a name, a string or a name's code in the generator",
                ],
            ];
            set G_qlen = n;
            return p;
        };
        expr b = buf_new[64];
        buf_mem[b, p, lp];
        buf_mem[b, vp, vn];
        if[rp +% 1 < n] {
            buf_mem[b, p +% rp +% 1, n -% rp -% 1];
        };
        set G_qlen = buf_len[b];
        return buf_cstr_copy[b];
    };
}

// a string literal node for text (p, n), shaped like node like
export func quote_str_node[like: i64, p: i64, n: i64] return[i64] {
    @unsafe {
        expr c = node_clone[like];
        expr b = buf_new[n +% 3];
        buf_byte[b, 34];
        buf_mem[b, p, n];
        buf_byte[b, 34];
        set deref[bitcast[c, rawptr], i64] = N_STR;
        node_set_a[c, cstr_at[buf_cstr_copy[b]]];
        node_set_b[c, cstr_at[buf_len[b]]];
        node_set_c[c, 0];
        node_set_flags[c, 0];
        return c;
    };
}

/*
 * the instance of node n (not its next): children copied deep, names
 * filled from sub, identifiers that name a parameter replaced; every new
 * node is stamped with provenance prov. With no sub (0) it is a plain
 * copy: template names stay templates
 */
// nodes quote_clone has made: running code charges them to the
// compile-time budget, so a generator that doubles its tree each step
// (acc + acc) stops at S053 instead of exhausting memory
mut G_qclone_n: i64 = 0;
// 0, or the count past which quote_clone makes no more nodes (cte_quote
// sets it from the budget left: the copy stops before memory runs out)
mut G_qclone_lim: i64 = 0;

export func gset_G_qclone_lim[v: i64] {
    set G_qclone_lim = v;
}

export func gget_G_qclone_n[] return[i64] {
    return G_qclone_n;
}

export func quote_clone[n: i64, sub: i64, nsub: i64, prov: i64] return[i64] {
    @unsafe {
        if[n == 0] {
            return 0;
        };
        expr k = node_kind[n];
        if[k == N_IDENT && nsub > 0] {
            expr e = quote_sub_find[sub, nsub, node_a[n], node_b[n]];
            if[e != 0] {
                expr ek = as_subst[e].kind;
                if[ek == SUB_CODE] {
                    // the argument's own tree, fresh (its check rewrites
                    // nodes); it is the caller's code and keeps its own
                    // provenance
                    return quote_clone[as_subst[e].value, 0, 0, 0];
                };
                if[ek == SUB_VALUE] {
                    // a compile-time value: its literal
                    expr ln = cte_literal[as_subst[e].value, 0, n];
                    node_set_ty[ln, 0];
                    if[prov != 0] {
                        ctx_stamp[ln, prov];
                    };
                    return ln;
                };
                if[ek == SUB_STR] {
                    expr sn = quote_str_node[
                        n,
                        as_subst[e].value,
                        as_subst[e].extra,
                    ];
                    node_set_next[sn, 0];
                    node_set_ty[sn, 0];
                    if[prov != 0] {
                        ctx_stamp[sn, prov];
                    };
                    return sn;
                };
            };
        };
        if[G_qclone_lim > 0 && G_qclone_n >= G_qclone_lim] {
            return 0;
        };
        expr c = fe_alloc[NODE_SIZE];
        set G_qclone_n +%= 1;
        node_copy[c, n];
        node_set_next[c, 0];
        node_set_ty[c, 0];
        if[prov != 0] {
            // a copy without a record keeps the one it had
            ctx_stamp[c, prov];
        };
        if[k == N_IDENT || k == N_MEMBER || k == N_APPLY] {
            node_set_e[c, 0];
            node_set_f[c, 0];
        };
        // names: a,b on declarations and identifiers, b,c on members
        mut np: i64 = NA;
        if[k == N_MEMBER] {
            set np = NB;
        };
        if[quote_has_name[k] == 1] {
            expr tp = deref[bitcast[c +% np, rawptr], i64];
            expr tn = deref[bitcast[c +% np +% 8, rawptr], i64];
            if[sub != 0 && tp != 0 && tn > 0 && quote_hole_at[tp, tn] >= 0] {
                expr fp                                       = quote_fill_name[tp, tn, sub, nsub, n];
                set deref[bitcast[c +% np, rawptr], i64]      = fp;
                set deref[bitcast[c +% np +% 8, rawptr], i64] = G_qlen;
            } elif[(k == N_IDENT || k == N_BIND) && nsub > 0] {
                expr e1 = quote_sub_find[sub, nsub, tp, tn];
                if[e1 != 0 && as_subst[e1].kind == SUB_NAME] {
                    node_set_a[c, cstr_at[as_subst[e1].value]];
                    node_set_b[c, cstr_at[as_subst[e1].extra]];
                };
            };
        };
        expr m        = quote_child_mask[k];
        mut fbit: i64 = 1;
        mut off: i64  = NA;
        limit[fbit < 64] {
            if[(m & fbit) != 0] {
                set deref[
                    bitcast[
                        c +% off,
                        rawptr,
                    ],
                    i64,
                ] = quote_clone_list[deref[bitcast[n +% off, rawptr], i64], sub, nsub, prov];
            };
            set fbit = fbit *% 2;
            set off  = off +% 8;
        };
        node_set_con[c, quote_clone_list[node_con[n], sub, nsub, prov]];
        if[k == N_USE] {
            // An imported item keeps its local alias in N_IDENT.NC. It is
            // metadata rather than a normal child field, so clone it beside
            // the N_USE item list instead of retaining a pointer to the source.
            mut src_item: i64 = node_d[n];
            mut dst_item: i64 = node_d[c];
            limit[src_item != 0 && dst_item != 0] {
                if[node_c[src_item] != 0] {
                    node_set_c[dst_item, quote_clone[node_c[src_item], sub, nsub, prov]];
                };
                set src_item = node_next[src_item];
                set dst_item = node_next[dst_item];
            };
        };
        return c;
    };
}

// does kind k carry a name (a,b; b,c for a member)?
export func quote_has_name[k: i64] return[i64] {
    if[k == N_IDENT || k == N_MEMBER || k == N_FUNC || k == N_OPDECL || k == N_PARAM || k == N_BIND] {
        return 1;
    };
    if[k == N_STORE || k == N_FIELD || k == N_VARIANT || k == N_CONST || k == N_TYPEDEF || k == N_ERRSET] {
        return 1;
    };
    if[k == N_NAMEDARG || k == N_OVER] {
        return 1;
    };
    return 0;
}

// the instance of list n (n and every node after it)
export func quote_clone_list[n: i64, sub: i64, nsub: i64, prov: i64] return[i64] {
    @unsafe {
        if[n == 0] {
            return 0;
        };
        expr head  = fe_alloc[8];
        mut x: i64 = n;
        limit[x != 0] {
            expr se = quote_stmt_hole[x, sub, nsub];
            if[se != 0] {
                // `name;` where name is statement code: its statements
                // (none for empty code)
                list_append[head, quote_clone_list[as_subst[se].value, 0, 0, 0]];
            } else {
                list_append[head, quote_clone[x, sub, nsub, prov]];
            };
            set x = node_next[x];
        };
        return deref[bitcast[head, rawptr], i64];
    };
}

// is statement x `name;` where name is bound to statements (or
// declarations, or empty code)? The entry (its list at +24), or 0. A
// kind-3 entry keeps its code's category at +32
export func quote_stmt_hole[x: i64, sub: i64, nsub: i64] return[i64] {
    if[nsub == 0 || (node_kind[x] != N_EXPRSTMT)] {
        return 0;
    };
    expr e = node_a[x];
    if[e == 0 || node_kind[e] != N_IDENT] {
        return 0;
    };
    expr se = quote_sub_find[sub, nsub, node_a[e], node_b[e]];
    if[se == 0 || as_subst[se].kind != SUB_CODE] {
        return 0;
    };
    if[as_subst[se].extra < 2 && as_subst[se].value != 0] {
        return 0;
    };
    return se;
}

mut G_qlen: i64 = 0;

mut G_qfresh: i64 = 0;

/*
 * hygiene (book 22.15): the bindings code n declares itself (not inside a
 * function or closure it also declares) get fresh names in each instance,
 * so two splices into one body never clash and spliced code never
 * captures the caller's names. Adds rename entries to sub (40 bytes each,
 * room for cap) after its first ns; returns the new count.
 */
export func quote_hygiene[n: i64, sub: i64, ns: i64, cap: i64] return[i64] {
    mut c: i64 = ns;
    mut x: i64 = n;
    limit[x != 0] {
        set c = quote_hygiene_one[x, sub, c, cap];
        set x = node_next[x];
    };
    return c;
}

func quote_hygiene_one[n: i64, sub: i64, ns: i64, cap: i64] return[i64] {
    @unsafe {
        expr k = node_kind[n];
        if[k == N_FUNC || k == N_CLOSURE || k == N_OPDECL] {
            return ns;
        };
        mut c: i64 = ns;
        if[k == N_BIND && c < cap && quote_sub_find[sub, c, node_a[n], node_b[n]] == 0] {
            set G_qfresh += 1;
            expr b = buf_new[32];
            buf_mem[b, node_a[n], node_b[n]];
            buf_cstr[b, "__g"];
            buf_int[b, G_qfresh];
            expr e                = subst_at[sub, c];
            set as_subst[e].name  = node_a[n];
            set as_subst[e].len   = node_b[n];
            set as_subst[e].kind  = SUB_NAME;
            set as_subst[e].value = buf_cstr_copy[b];
            set as_subst[e].extra = buf_len[b];
            set c += 1;
        };
        expr m       = quote_child_mask[k];
        mut fb: i64  = 1;
        mut off: i64 = NA;
        limit[fb < 64] {
            if[(m & fb) != 0] {
                set c = quote_hygiene[deref[bitcast[n +% off, rawptr], i64], sub, c, cap];
            };
            set fb  = fb *% 2;
            set off = off +% 8;
        };
        return c;
    };
}
