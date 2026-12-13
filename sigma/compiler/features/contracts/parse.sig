// features/contracts/parse — contracts and refinements (book ch. 17): `requires`,
// `ensures`, invariants on stores and loops, and predicate declarations.

use[tok_pos from sigma::compiler::infrastructure::lexer::scanner];
use[
    F_C_ENUM,
    F_FOREIGN,
    F_PACKED,
    F_PRED,
    F_PURE,
    F_TRACK_CALLER,
    F_UNCHECKED,
    F_UNSAFE_FFI,
    NC,
    T_EQ,
    T_LBRACK,
    T_RBRACK,
    T_SEMI,
    from defs
];
use[
    N_APPLY,
    N_AS,
    N_ATTR,
    N_BINARY,
    N_BLOCK,
    N_FIELD,
    N_FUNC,
    N_IDENT,
    N_MEMBER,
    N_OPDECL,
    N_PARAM,
    N_RETURN,
    N_STORE,
    N_UNARY,
    from syntax
];
use[cstr_addr, cstr_at, fe_alloc, mem_eq, range_is, str_of from rt];
use[
    node_a,
    node_b,
    node_c,
    node_clone,
    node_con_at,
    node_d,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_set_a,
    node_set_b,
    node_set_c,
    node_set_con,
    node_set_d,
    node_set_e,
    node_set_f,
    node_set_flags,
    node_set_next,
    node_set_pos,
    node_set_toki,
    node_set_tokn,
    node_set_toks,
    from node
];
use[as_tok, tok_txt from records];
use[gget_G_attr_flags, gset_G_attr_flags from sigma::compiler::core::hooks];
use[
    accept,
    advance,
    cur_tok,
    expect,
    expect_ident,
    gget_G_ntoks,
    gget_G_pos,
    gget_G_toks,
    list_append,
    list_first,
    node_at,
    node_text,
    peek_kind,
    sync_stmt,
    tok_at,
    word_n,
    word_p,
    from sigma::compiler::infrastructure::parser::cursor
];
use[parse_expr from sigma::compiler::features::expressions::parse];
use[parse_params from sigma::compiler::core::hooks];
use[zl_is_form from sigma::compiler::features::zork::check];
use[block_set_statements, return_set_value from sigma::compiler::features::controlflow::ast];
use[store_members from sigma::compiler::features::declarations::ast];
use[apply_args, ident_set_name, ident_set_name_len from sigma::compiler::features::expressions::ast];
use[
    func_set_body,
    func_set_name,
    func_set_name_len,
    func_set_params,
    func_set_ret,
    from sigma::compiler::features::functions::ast
];

mut G_pend_derive: i64 = 0; // derive[...] generators waiting for the next store

// per-source parser state: parse_program starts each source with nothing pending
export func contracts_reset[] {
    set G_pend_derive = 0;
}

// a derive[...] still waiting for its store (1/0)
export func contracts_pending[] return[i64] {
    if[G_pend_derive != 0] {
        return 1;
    };
    return 0;
}

// pre[...] / post[...] / inv[...] at the current token
export func is_contract_word[] return[i64] {
    if[peek_kind[1] != T_LBRACK] {
        return 0;
    };
    return match str_of[word_p[], word_n[]] {
        "pre" => 1,
        "post" => 1,
        "inv" => 1,
        "invariant" => 1,
        _ => 0,
    };
}

// does the current token start on a later line than the previous one?
export func on_new_line[] return[i64] {
    if[gget_G_pos[] == 0] {
        return 1;
    };
    expr prev = tok_at[gget_G_pos[] -% 1];
    expr cur  = cur_tok[];
    if[(tok_pos[cur] >> 24) > (tok_pos[prev] >> 24)] {
        return 1;
    };
    return 0;
}

// is token i on a later line than token i - 1?
export func on_new_line_at[i: i64] return[i64] {
    if[i <= 0] {
        return 1;
    };
    if[(tok_pos[tok_at[i]] >> 24) > (tok_pos[tok_at[i -% 1]] >> 24)] {
        return 1;
    };
    return 0;
}

// pre[cond] / post[cond] / inv[cond]: an N_ATTR whose (a, b) is the
// keyword and c the condition
export func parse_contract[] return[i64] {
    expr t = advance[];
    expr n = node_text[N_ATTR, t];
    expect[T_LBRACK, "'['"];
    node_set_c[n, parse_expr[0]];
    expect[T_RBRACK, "']' after the contract"];
    accept[T_SEMI];
    return n;
}

// contracts written before a function attach to it (book 17.2): a copy
// of each pending clause joins the function's own list
export func attach_contracts[pending: i64, item: i64] {
    @unsafe {
        if[item == 0] {
            return;
        };
        if[node_kind[item] == N_ATTR && node_d[item] != 0 && range_is[node_a[item], node_b[item], "derive"] == 1] {
            set G_pend_derive = node_d[item];
            return;
        };
        if[node_kind[item] == N_STORE && G_pend_derive != 0] {
            // the store's generators run once it is collected (book 22.8)
            node_set_con[item, G_pend_derive];
            set G_pend_derive = 0;
        };
        if[node_kind[item] == N_ATTR && node_c[item] == 0] {
            // #[foreign("C")] and #[unsafe_ffi] qualify the next function
            if[range_is[node_a[item], node_b[item], "foreign"] == 1] {
                gset_G_attr_flags[gget_G_attr_flags[] | F_FOREIGN];
            } elif[range_is[node_a[item], node_b[item], "unsafe_ffi"] == 1] {
                gset_G_attr_flags[gget_G_attr_flags[] | F_UNSAFE_FFI];
            } elif[range_is[node_a[item], node_b[item], "unchecked"] == 1] {
                gset_G_attr_flags[gget_G_attr_flags[] | F_UNCHECKED];
            } elif[range_is[node_a[item], node_b[item], "track_caller"] == 1] {
                // a panic inside the next function reports its caller's
                // location (book 23.9): require, unreachable, checked APIs
                gset_G_attr_flags[gget_G_attr_flags[] | F_TRACK_CALLER];
            } elif[range_is[node_a[item], node_b[item], "packed"] == 1] {
                // #[packed] on the next store (book 26.5); parse_store consumes
                // it before the store's members are parsed
                gset_G_attr_flags[gget_G_attr_flags[] | F_PACKED];
            } elif[range_is[node_a[item], node_b[item], "c_enum"] == 1] {
                // C permits distinct enumerator names to share one value.
                gset_G_attr_flags[gget_G_attr_flags[] | F_C_ENUM];
            };
            return;
        };
        if[(node_kind[item] == N_FUNC || node_kind[item] == N_OPDECL) && gget_G_attr_flags[] != 0] {
            node_set_flags[item, node_flags[item] | gget_G_attr_flags[]];
            gset_G_attr_flags[0];
        } elif[node_kind[item] != N_FUNC && node_kind[item] != N_OPDECL && node_kind[item] != N_ATTR] {
            gset_G_attr_flags[0];
        };
        if[node_kind[item] == N_ATTR && node_c[item] != 0 && range_is[node_a[item], node_b[item], "inv"] == 1] {
            // a store invariant belongs to the store, not the next op
            return;
        };
        if[node_kind[item] == N_ATTR && range_is[node_a[item], node_b[item], "zork"] == 1 && zl_is_form[item, "misuse"] == 0 && zl_is_form[item, "deprecated"] == 0 && zl_is_form[item, "frame"] == 0] {
            // @zork domain / code / explain / idiom describe the module, not
            // the next declaration (book 23.21): they stay top-level items
            return;
        };
        if[node_kind[item] == N_ATTR && node_c[item] != 0] {
            /*
             * Expression-valued declaration attributes (including #[zork
             * ...]) share the function's clause list. Contract checking only
             * consumes pre/post/inv; other feature metadata stays attached
             * to the declaration and is retained by module interfaces.
             */
            expr c = node_clone[item];
            node_set_next[c, 0];
            list_append[pending, c];
            return;
        };
        if[(node_kind[item] == N_FUNC || node_kind[item] == N_OPDECL) && list_first[pending] != 0] {
            mut x: i64 = list_first[pending];
            limit[x != 0] {
                expr nx = node_next[x];
                node_set_next[x, 0];
                list_append[node_con_at[item], x];
                set x = nx;
            };
            set deref[bitcast[pending, rawptr], i64] = 0;
            return;
        };
        set deref[bitcast[pending, rawptr], i64] = 0;
    };
}

// inv[...] after a loop header (book 17.8): the loop's clause list
export func parse_loop_invariants[n: i64] {
    limit[is_contract_word[] == 1] {
        list_append[node_con_at[n], parse_contract[]];
    };
}

// store invariants (book 17.6): each op of the store gets every inv[...]
// as a postcondition, with the store's field names read through its self
export func store_invariants[st: i64] {
    add_inv_op[st];
    mut m: i64 = store_members[st];
    limit[m != 0] {
        if[node_kind[m] == N_ATTR && node_c[m] != 0 && range_is[node_a[m], node_b[m], "inv"] == 1] {
            mut om: i64 = store_members[st];
            limit[om != 0] {
                expr sp = node_c[om];
                if[node_kind[om] == N_OPDECL && sp != 0 && node_e[om] != 0] {
                    expr c = node_clone[m];
                    node_set_next[c, 0];
                    node_set_a[c, "post"];
                    node_set_b[c, cstr_at[4]];
                    node_set_c[c, cstr_addr[inv_rewrite[node_c[m], st, sp]]];
                    list_append[node_con_at[om], c];
                };
                set om = node_next[om];
            };
        };
        set m = node_next[m];
    };
}

// a copy of expression n in which a bare field name of store st reads
// self.field (self = the op's first parameter sp)
export func inv_rewrite[n: i64, st: i64, sp: i64] return[cstr] {
    @unsafe {
        if[n == 0] {
            return cstr_at[0];
        };
        expr c = node_clone[n];
        expr k = node_kind[n];
        if[k == N_IDENT && store_has_field[st, node_a[n], node_b[n]] == 1] {
            expr obj = node_clone[n];
            node_set_a[obj, cstr_at[node_a[sp]]];
            node_set_b[obj, cstr_at[node_b[sp]]];
            set deref[bitcast[c, rawptr], i64] = N_MEMBER;
            node_set_a[c, cstr_at[obj]];
            node_set_b[c, cstr_at[node_a[n]]];
            node_set_c[c, node_b[n]];
            return cstr_at[c];
        };
        if[k == N_BINARY] {
            node_set_b[c, inv_rewrite[node_b[n], st, sp]];
            node_set_c[c, cstr_addr[inv_rewrite[node_c[n], st, sp]]];
        } elif[k == N_UNARY] {
            node_set_b[c, inv_rewrite[node_b[n], st, sp]];
        } elif[k == N_MEMBER || k == N_AS] {
            node_set_a[c, inv_rewrite[node_a[n], st, sp]];
        } elif[k == N_APPLY] {
            node_set_a[c, inv_rewrite[node_a[n], st, sp]];
            expr head  = fe_alloc[8];
            mut a: i64 = apply_args[n];
            limit[a != 0] {
                expr ac = cstr_addr[inv_rewrite[a, st, sp]];
                node_set_next[ac, 0];
                list_append[head, ac];
                set a = node_next[a];
            };
            node_set_b[c, cstr_at[list_first[head]]];
        };
        return cstr_at[c];
    };
}

export func store_has_field[st: i64, p: i64, n: i64] return[i64] {
    mut m: i64 = node_c[st];
    limit[m != 0] {
        if[node_kind[m] == N_FIELD && mem_eq[node_a[m], node_b[m], cstr_at[p], n] == 1] {
            return 1;
        };
        set m = node_next[m];
    };
    return 0;
}

// a store with invariants gets a hidden op __inv[self: S] {}: the
// invariants become its postconditions, and construction calls it
// (book 17.6: "construction is checked too")
export func add_inv_op[st: i64] {
    @unsafe {
        mut has: i64 = 0;
        mut m: i64   = store_members[st];
        limit[m != 0] {
            if[node_kind[m] == N_ATTR && node_c[m] != 0 && range_is[node_a[m], node_b[m], "inv"] == 1] {
                set has = 1;
            };
            set m = node_next[m];
        };
        if[has == 0] {
            return;
        };
        expr tn                             = node_clone[st];
        set deref[bitcast[tn, rawptr], i64] = N_IDENT;
        node_set_c[tn, 0];
        node_set_d[tn, 0];
        node_set_e[tn, 0];
        node_set_f[tn, 0];
        node_set_next[tn, 0];
        node_set_con[tn, 0];
        node_set_flags[tn, 0];
        // generic store box[T, U]: self is box[T, U], one __inv per instance
        mut st_ty: i64 = tn;
        if[node_f[st] != 0] {
            expr targs  = fe_alloc[8];
            mut gp: i64 = node_f[st];
            limit[gp != 0] {
                expr ga = node_clone[tn];
                node_set_a[ga, cstr_at[node_a[gp]]];
                node_set_b[ga, cstr_at[node_b[gp]]];
                list_append[targs, ga];
                set gp = node_next[gp];
            };
            expr ap                             = node_clone[tn];
            set deref[bitcast[ap, rawptr], i64] = N_APPLY;
            node_set_a[ap, cstr_at[tn]];
            node_set_b[ap, cstr_at[list_first[targs]]];
            set st_ty = ap;
        };
        expr pm                             = node_clone[tn];
        set deref[bitcast[pm, rawptr], i64] = N_PARAM;
        node_set_a[pm, "self"];
        node_set_b[pm, cstr_at[4]];
        node_set_c[pm, st_ty];
        expr body                             = node_clone[tn];
        set deref[bitcast[body, rawptr], i64] = N_BLOCK;
        node_set_a[body, cstr_at[0]];
        node_set_b[body, cstr_at[0]];
        expr fnode                             = node_clone[tn];
        set deref[bitcast[fnode, rawptr], i64] = N_OPDECL;
        node_set_a[fnode, "__inv"];
        node_set_b[fnode, cstr_at[5]];
        node_set_c[fnode, pm];
        node_set_e[fnode, body];
        list_append[st +% NC, fnode];
    };
}

export func is_builtin_refinement[p: i64, n: i64] return[i64] {
    return match str_of[p, n] {
        // of a number
        "positive" => 1,
        "nonnegative" => 1,
        "even" => 1,
        "prime" => 1,
        "composite" => 1,
        // of a str or slice
        "empty" => 1,
        "nonempty" => 1,
        "ascii" => 1,
        "utf8_valid" => 1,
        "printable" => 1,
        _ => 0,
    };
}

// pred even[n: i64] = n % 2 == 0;  /  predicate Positive[x: i64] = x > 0;
// (book 13.7, 2.3.3): a pure function returning bool { return cond; }
export func parse_pred[] return[i64] {
    expr kt = advance[];
    expr n  = node_at[N_FUNC, kt];
    node_set_toks[n, gget_G_toks[]];
    node_set_toki[n, gget_G_pos[] -% 1];
    node_set_tokn[n, gget_G_ntoks[]];
    expr nm = expect_ident["a predicate name"];
    if[nm == 0] {
        sync_stmt[];
        return n;
    };
    func_set_name[n, tok_txt[nm]];
    func_set_name_len[n, as_tok[nm].len];
    node_set_pos[n, tok_pos[nm]];
    func_set_params[n, parse_params[]];
    expr bt = node_at[N_IDENT, kt];
    ident_set_name[bt, "bool"];
    ident_set_name_len[bt, 4];
    func_set_ret[n, bt];
    expect[T_EQ, "'=' and the predicate's condition"];
    expr ret = node_at[N_RETURN, kt];
    return_set_value[ret, parse_expr[0]];
    accept[T_SEMI];
    expr body = node_at[N_BLOCK, kt];
    block_set_statements[body, ret];
    func_set_body[n, body];
    node_set_flags[n, F_PURE | F_PRED];
    return n;
}
