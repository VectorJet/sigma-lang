// features/contracts/check — contract expressions, purity, loop invariants and
// refinement types (a value of type `int where p` carries an assertion).

use[
    AK_CALL,
    AK_IN,
    AK_OLD,
    AK_OUT,
    AK_PANIC,
    AK_PRINT,
    AK_SCAN,
    AK_SWAP,
    AK_TAKE,
    AK_VLOAD,
    AK_VSTORE,
    F_CONTRACT_OFF,
    F_MACRO,
    F_PRED,
    F_PURE,
    F_RAW,
    F_UNCHECKED,
    NODE_SIZE,
    OPT_CONTRACT_OFF,
    OPT_DENY_UNCHECKED,
    OPT_REPORT_CHECKS,
    SF_MUT,
    SK_FUNC,
    SK_LOCAL,
    SK_OP,
    SK_PARAM,
    TY_ARRAY,
    TY_INT,
    TY_VOID,
    T_ANDAND,
    T_BANG,
    T_EQ,
    T_EQEQ,
    T_GE,
    T_GT,
    T_LT,
    T_PERCENT,
    from defs
];
use[N_ADDR, N_APPLY, N_AS, N_ASSERT, N_ATTR, N_BINARY, N_DEREF, N_IDENT, N_INT, N_MEMBER, N_STR, N_UNARY from syntax];
use[
    buf_cstr_copy,
    buf_data,
    buf_int,
    buf_len,
    buf_mem,
    buf_new,
    byte_at,
    cstr_addr,
    cstr_at,
    cstr_len,
    fe_alloc,
    fe_grow,
    fe_perm_begin,
    fe_perm_end,
    opt_on,
    range_is,
    from rt
];
use[
    node_a,
    node_b,
    node_binding,
    node_c,
    node_con,
    node_con_at,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_pos,
    node_set_a,
    node_set_b,
    node_set_binding,
    node_set_c,
    node_set_con,
    node_set_e,
    node_set_flags,
    node_set_next,
    node_set_pos,
    node_set_src,
    node_src,
    from node
];
use[as_sym, as_tok, as_ty, as_variant, sym_h, sym_some, tok_txt, ty_h from records];
use[zork_ref from sigma::zork::context];
use[list_append from sigma::compiler::infrastructure::parser::cursor];
use[ty_is_result from sigma::compiler::infrastructure::types::unions];
use[global_find, scope_mark, scope_reset from sigma::compiler::infrastructure::types::scope];
use[gget_G_fn_ret from sigma::compiler::core::hooks];
use[gset_G_in_post from sigma::compiler::core::hooks];
use[sema_const_value from sigma::compiler::infrastructure::sema::modules];
use[msg_name, node_name_is, sem_err, sem_warn from sigma::compiler::infrastructure::sema::report];
use[eval_const, gget_G_cv from sigma::compiler::features::comptime::check];
use[bool_int, check_value from sigma::compiler::core::hooks];
use[check_cond from sigma::compiler::features::controlflow::check];
use[new_local from sigma::compiler::core::hooks];
use[named_result from sigma::compiler::core::hooks];
use[cte_try_bool from sigma::compiler::core::hooks];
use[decode_string from sigma::compiler::features::expressions::lower];
use[bind_init, bind_name, bind_name_len, set_value from sigma::compiler::features::bindings::ast];
use[
    apply_args,
    apply_callee,
    binary_lhs,
    binary_rhs,
    str_token_len,
    unary_operand,
    from sigma::compiler::features::expressions::ast
];
use[func_params, func_ret from sigma::compiler::features::functions::ast];

mut G_nsafe: i64         = 0;
mut G_safe: i64          = 0; // [index symbol, base symbol or 0, bound]
mut G_pending_ref_s: i64 = 0;
mut G_pending_ref: i64   = 0;
mut G_refcap: i64        = 0;
mut G_nrefsyms: i64      = 0;
mut G_refsyms: i64       = 0; // [symbol, refinement] pairs

// pre / post conditions of a function (book 17.2, 17.3): bool conditions;
// post sees the return value as `result` (or the named return)
export func check_contracts[fn: i64] {
    mut c: i64 = node_con[fn];
    if[(node_flags[fn] & F_CONTRACT_OFF) != 0 && c != 0] {
        zork_ref["17.4"];
        sem_warn["W032", fn, "Contract disabled by unsafe contract_off"];
    };
    if[(node_flags[fn] & F_UNCHECKED) != 0 && opt_on[OPT_REPORT_CHECKS] == 1] {
        zork_ref["27.5.1"];
        sem_warn["W037", fn, "Bounds checks removed by #[unchecked]"];
    };
    limit[c != 0] {
        if[range_is[node_a[c], node_b[c], "post"] == 1 && opt_on[OPT_REPORT_CHECKS] == 1 && opt_on[OPT_CONTRACT_OFF] == 0 && (node_flags[fn] & F_CONTRACT_OFF) == 0] {
            sem_warn["W031", c, "Runtime contract check inserted: postcondition"];
        };
        if[range_is[node_a[c], node_b[c], "post"] == 1] {
            gset_G_in_post[1];
            expr mark = scope_mark[];
            // on a T!E function, result is the Ok payload (book 17.3)
            mut prt: i64 = gget_G_fn_ret[];
            if[ty_is_result[prt] == 1] {
                set prt = as_variant[as_ty[prt].a].payload;
            };
            if[as_ty[prt].kind != TY_VOID] {
                expr rs = new_local[SK_LOCAL, "result", 6, prt, c, 0];
                node_set_binding[c, rs];
                expr rn = named_result[fn];
                if[rn != 0] {
                    expr rs2 = new_local[
                        SK_LOCAL,
                        cstr_at[tok_txt[rn]],
                        as_tok[rn].len,
                        prt,
                        c,
                        0,
                    ];
                    set rs2.id = rs.id;
                };
            };
            check_cond[node_c[c]];
            scope_reset[mark];
            gset_G_in_post[0];
            contract_pure[node_c[c]];
        } elif[range_is[node_a[c], node_b[c], "pre"] == 1] {
            check_cond[node_c[c]];
            contract_pure[node_c[c]];
        };
        set c = node_next[c];
    };
}

// S080: a contract condition is pure (book 17.9): no I/O, no calls of
// functions that are not declared pure
export func contract_pure[n: i64] {
    if[n == 0] {
        return;
    };
    expr k = node_kind[n];
    if[k == N_BINARY] {
        contract_pure[binary_lhs[n]];
        contract_pure[binary_rhs[n]];
        return;
    };
    if[k == N_UNARY] {
        contract_pure[unary_operand[n]];
        return;
    };
    if[k == N_AS || k == N_MEMBER || k == N_DEREF || k == N_ADDR] {
        contract_pure[node_a[n]];
        return;
    };
    if[k == N_APPLY] {
        expr ak = node_f[n];
        if[ak == AK_OUT || ak == AK_PRINT || ak == AK_IN || ak == AK_SCAN || ak == AK_TAKE || ak == AK_SWAP || ak == AK_PANIC || ak == AK_VLOAD || ak == AK_VSTORE] {
            zork_ref["17.9"];
            sem_err["S080", n, "A contract condition must be pure: no I/O or state changes"];
            return;
        };
        if[ak == AK_CALL] {
            expr cl        = apply_callee[n];
            mut pure_: i64 = 0;
            if[(node_kind[cl] == N_IDENT || node_kind[cl] == N_MEMBER) && node_e[cl] != 0 && (node_binding[cl].kind == SK_FUNC || node_binding[cl].kind == SK_OP)] {
                expr cd = node_binding[cl].decl;
                if[cd != 0 && (node_flags[cd] & F_PURE) != 0] {
                    set pure_ = 1;
                };
            };
            if[pure_ == 0] {
                zork_ref["17.9"];
                sem_err["S080", n, "A contract condition may call only functions declared pure"];
                return;
            };
        };
        if[ak != AK_OLD] {
            mut a: i64 = apply_args[n];
            limit[a != 0] {
                contract_pure[a];
                set a = node_next[a];
            };
        };
        return;
    };
}

export func check_loop_invariants[s: i64] {
    mut c: i64 = node_con[s];
    limit[c != 0] {
        check_cond[node_c[c]];
        contract_pure[node_c[c]];
        set c = node_next[c];
    };
}

export func mk_node[kind: i64, like: i64] return[i64] {
    @unsafe {
        expr x = fe_alloc[NODE_SIZE];
        if[like != 0] {
            node_set_pos[x, node_pos[like]];
            node_set_src[x, node_src[like]];
        };
        set deref[bitcast[x, rawptr], i64] = kind;
        return x;
    };
}

export func mk_ident[p_text: cstr, n: i64, like: i64] return[i64] {
    expr x = mk_node[N_IDENT, like];
    node_set_a[x, p_text];
    node_set_b[x, cstr_at[n]];
    return x;
}

export func builtin_refinement_code[p: i64, n: i64] return[i64] {
    if[range_is[p, n, "positive"] == 1] { return 1; };
    if[range_is[p, n, "nonnegative"] == 1] { return 2; };
    if[range_is[p, n, "even"] == 1] { return 3; };
    if[range_is[p, n, "prime"] == 1] { return 4; };
    if[range_is[p, n, "composite"] == 1] { return 5; };
    if[range_is[p, n, "empty"] == 1] { return 6; };
    if[range_is[p, n, "nonempty"] == 1] { return 7; };
    if[range_is[p, n, "ascii"] == 1] { return 8; };
    if[range_is[p, n, "utf8_valid"] == 1] { return 9; };
    if[range_is[p, n, "printable"] == 1] { return 10; };
    return 0;
}

// the refinement a type node P[Base] names, or 0
export func refinement_of[tn: i64] return[i64] {
    @unsafe {
        if[tn == 0 || node_kind[tn] != N_APPLY || node_kind[apply_callee[tn]] != N_IDENT || apply_args[tn] == 0 || node_next[node_b[tn]] != 0] {
            return 0;
        };
        expr cl     = apply_callee[tn];
        expr code   = builtin_refinement_code[node_a[cl], node_b[cl]];
        mut pd: i64 = 0;
        if[code == 0] {
            expr ps = global_find[cstr_at[node_a[cl]], node_b[cl]];
            if[!sym_some[ps] || ps.kind != SK_FUNC || ps.decl == 0 || (node_flags[ps.decl] & F_PRED) == 0] {
                return 0;
            };
            set pd = ps.decl;
        };
        expr r                                   = fe_alloc[32];
        set deref[bitcast[r, rawptr], i64]       = 0 -% 77;
        set deref[bitcast[r +% 8, rawptr], i64]  = code;
        set deref[bitcast[r +% 16, rawptr], i64] = pd;
        set deref[bitcast[r +% 24, rawptr], i64] = apply_args[tn];
        return r;
    };
}

export func refine_same[a: i64, b: i64] return[i64] {
    @unsafe {
        if[a != 0 && b != 0 && deref[bitcast[a +% 8, rawptr], i64] == deref[bitcast[b +% 8, rawptr], i64] && deref[bitcast[a +% 16, rawptr], i64] == deref[bitcast[b +% 16, rawptr], i64]] {
            return 1;
        };
        return 0;
    };
}

export func refsym_add[s: i64, r: i64] {
    @unsafe {
        if[G_refsyms == 0] {
            fe_perm_begin[];
            set G_refsyms = fe_alloc[4096 *% 16];
            fe_perm_end[];
            set G_refcap = 4096;
        };
        if[G_nrefsyms >= G_refcap] {
            set G_refsyms = fe_grow[G_refsyms, G_refcap *% 16];
            set G_refcap  = G_refcap *% 2;
        };
        set deref[bitcast[G_refsyms +% G_nrefsyms *% 16, rawptr], i64]      = s;
        set deref[bitcast[G_refsyms +% G_nrefsyms *% 16 +% 8, rawptr], i64] = r;
        set G_nrefsyms += 1;
    };
}

export func refsym_find[s: i64] return[i64] {
    @unsafe {
        mut i: i64 = G_nrefsyms -% 1;
        limit[i >= 0][i -%= 1] {
            if[deref[bitcast[G_refsyms +% i *% 16, rawptr], i64] == s] {
                return deref[bitcast[G_refsyms +% i *% 16 +% 8, rawptr], i64];
            };
        };
        return 0;
    };
}

export func refine_name[r: i64] return[i64] {
    @unsafe {
        if[deref[bitcast[r +% 16, rawptr], i64] != 0] {
            expr d = deref[bitcast[r +% 16, rawptr], i64];
            expr b = buf_new[32];
            buf_mem[b, node_a[d], node_b[d]];
            return buf_cstr_copy[b];
        };
        expr c = deref[bitcast[r +% 8, rawptr], i64];
        if[c == 1] { return cstr_addr["positive"]; };
        if[c == 2] { return cstr_addr["nonnegative"]; };
        if[c == 3] { return cstr_addr["even"]; };
        if[c == 4] { return cstr_addr["prime"]; };
        if[c == 5] { return cstr_addr["composite"]; };
        if[c == 6] { return cstr_addr["empty"]; };
        if[c == 7] { return cstr_addr["nonempty"]; };
        if[c == 8] { return cstr_addr["ascii"]; };
        if[c == 9] { return cstr_addr["utf8_valid"]; };
        return cstr_addr["printable"];
    };
}

// __sigma_is_prime and friends: 1 prime, 2 ascii, 3 utf8, 4 printable
export func rt_refine_code[callee: i64] return[i64] {
    if[node_name_is[callee, "__sigma_is_prime"] == 1] { return 1; };
    if[node_name_is[callee, "__sigma_is_ascii"] == 1] { return 2; };
    if[node_name_is[callee, "__sigma_is_utf8"] == 1] { return 3; };
    if[node_name_is[callee, "__sigma_is_printable"] == 1] { return 4; };
    if[node_name_is[callee, "__sigma_mkstr"] == 1] { return 5; };
    return 0;
}

export func mk_int_lit[v: i64, like: i64] return[i64] {
    expr b = buf_new[24];
    buf_int[b, v];
    expr x = mk_node[N_INT, like];
    node_set_a[x, cstr_at[buf_cstr_copy[b]]];
    node_set_b[x, cstr_at[buf_len[b]]];
    return x;
}

export func mk_bin[o: i64, a: i64, b: i64, like: i64] return[i64] {
    expr x = mk_node[N_BINARY, like];
    node_set_a[x, cstr_at[o]];
    node_set_b[x, cstr_at[a]];
    node_set_c[x, b];
    return x;
}

export func mk_call1[p_text: cstr, n: i64, arg: i64, like: i64] return[i64] {
    expr x = mk_node[N_APPLY, like];
    node_set_a[x, cstr_at[mk_ident[p_text, n, like]]];
    node_set_b[x, cstr_at[arg]];
    return x;
}

// the condition "v satisfies r" as an unchecked expression tree; v is
// built fresh by mk_v (an identifier name)
export func refine_cond[r: i64, vp_text: cstr, vn: i64, like: i64] return[i64] {
    @unsafe {
        expr v = mk_ident[vp_text, vn, like];
        if[deref[bitcast[r +% 16, rawptr], i64] != 0] {
            expr d = deref[bitcast[r +% 16, rawptr], i64];
            return mk_call1[cstr_at[node_a[d]], node_b[d], v, like];
        };
        expr c = deref[bitcast[r +% 8, rawptr], i64];
        if[c == 1] { return mk_bin[T_GT, v, mk_int_lit[0, like], like]; };
        if[c == 2] { return mk_bin[T_GE, v, mk_int_lit[0, like], like]; };
        if[c == 3] { return mk_bin[
            T_EQEQ,
            mk_bin[T_PERCENT, v, mk_int_lit[2, like], like],
            mk_int_lit[0, like],
            like,
        ]; };
        if[c == 4] { return mk_call1["__sigma_is_prime", 16, v, like]; };
        if[c == 5] {
            expr ng = mk_node[N_UNARY, like];
            node_set_a[ng, cstr_at[T_BANG]];
            node_set_b[ng, cstr_at[mk_call1["__sigma_is_prime", 16, mk_ident[vp_text, vn, like], like]]];
            return mk_bin[T_ANDAND, mk_bin[T_GT, v, mk_int_lit[1, like], like], ng, like];
        };
        if[c == 6 || c == 7] {
            expr ln = mk_node[N_MEMBER, like];
            node_set_a[ln, cstr_at[v]];
            node_set_b[ln, "len"];
            node_set_c[ln, 3];
            if[c == 6] {
                return mk_bin[T_EQEQ, ln, mk_int_lit[0, like], like];
            };
            return mk_bin[T_GT, ln, mk_int_lit[0, like], like];
        };
        if[c == 8] { return mk_call1["__sigma_is_ascii", 16, v, like]; };
        if[c == 9] { return mk_call1["__sigma_is_utf8", 15, v, like]; };
        return mk_call1["__sigma_is_printable", 20, v, like];
    };
}

// the value v flowing into a slot refined by r: proven, constant-checked
// (S087), or needs a runtime check (1)
export func refine_value[r: i64, v: i64, at: i64] return[i64] {
    if[v != 0 && node_kind[v] == N_IDENT && node_e[v] != 0 && refine_same[refsym_find[node_e[v]], r] == 1] {
        return 0;
    };
    expr k = refine_const[r, v];
    if[k == 1] {
        return 0;
    };
    if[k == 0] {
        expr nm: cstr = cstr_at[refine_name[r]];
        zork_ref["2.3.3"];
        sem_err[
            "S087",
            at,
            msg_name["Refinement violated: this value is not ", cstr_addr[nm], cstr_len[nm], ""],
        ];
        return 0;
    };
    return 1;
}

// insert `assert cond` after statement s (checked when the walk reaches it)
export func insert_assert[s: i64, cond: i64] {
    if[opt_on[OPT_DENY_UNCHECKED] == 1 && opt_on[OPT_CONTRACT_OFF] == 0] {
        sem_err[
            "S084",
            s,
            "This refinement cannot be verified here, and -Z deny-unchecked forbids a runtime check",
        ];
    } elif[opt_on[OPT_REPORT_CHECKS] == 1 && opt_on[OPT_CONTRACT_OFF] == 0] {
        sem_warn["W031", s, "Runtime contract check inserted: refinement"];
    };
    expr a = mk_node[N_ASSERT, s];
    node_set_a[a, cstr_at[cond]];
    node_set_next[a, node_next[s]];
    node_set_next[s, a];
}

// expr x: P[T] = v
export func refine_binding[s: i64, r: i64] {
    if[bind_init[s] == 0] {
        sem_err["S087", s, "A refined binding needs a value that satisfies its refinement"];
        return;
    };
    // the binding's symbol is made by check_bind; register after it
    set G_pending_ref   = r;
    set G_pending_ref_s = s;
}

// called once check_bind made the symbol
export func refine_binding_done[s: i64] {
    if[G_pending_ref_s != s || G_pending_ref == 0] {
        return;
    };
    expr r              = G_pending_ref;
    set G_pending_ref   = 0;
    set G_pending_ref_s = 0;
    expr ls             = node_e[s];
    if[ls == 0] {
        return;
    };
    if[refine_value[r, bind_init[s], bind_init[s]] == 1] {
        insert_assert[s, refine_cond[r, cstr_at[bind_name[s]], bind_name_len[s], s]];
    };
    refsym_add[ls, r];
}

// set x = v / set x op= v on a refined binding
export func refine_assign[s: i64, place: i64, r: i64, o: i64] {
    if[o == T_EQ && refine_value[r, set_value[s], set_value[s]] == 0] {
        return;
    };
    insert_assert[s, refine_cond[r, cstr_at[node_a[place]], node_b[place], s]];
}

// refined parameters and returns become pre / post clauses (once)
export func refine_signature[fn: i64] {
    if[(node_flags[fn] & F_MACRO) != 0] {
        return;
    };
    mut p: i64 = func_params[fn];
    limit[p != 0] {
        if[node_con[p] == 0 && node_c[p] != 0] {
            expr r = refinement_of[node_c[p]];
            if[r != 0] {
                node_set_con[p, r];
                expr cl = mk_node[N_ATTR, p];
                node_set_a[cl, "pre"];
                node_set_b[cl, cstr_at[3]];
                node_set_c[cl, refine_cond[r, cstr_at[node_a[p]], node_b[p], p]];
                list_append[node_con_at[fn], cl];
            };
        };
        set p = node_next[p];
    };
    expr rt = func_ret[fn];
    if[rt != 0 && (node_flags[rt] & F_RAW) == 0] {
        expr rr = refinement_of[rt];
        if[rr != 0] {
            node_set_flags[rt, node_flags[rt] | F_RAW];
            expr pc = mk_node[N_ATTR, rt];
            node_set_a[pc, "post"];
            node_set_b[pc, cstr_at[4]];
            node_set_c[pc, refine_cond[rr, "result", 6, rt]];
            list_append[node_con_at[fn], pc];
        };
    };
}

export func safe_push[isym: i64, bsym: i64, bound: i64] {
    @unsafe {
        if[G_safe == 0] {
            fe_perm_begin[];
            set G_safe = fe_alloc[256 *% 24];
            fe_perm_end[];
        };
        if[G_nsafe < 256 && isym != 0] {
            set deref[bitcast[G_safe +% G_nsafe *% 24, rawptr], i64]       = isym;
            set deref[bitcast[G_safe +% G_nsafe *% 24 +% 8, rawptr], i64]  = bsym;
            set deref[bitcast[G_safe +% G_nsafe *% 24 +% 16, rawptr], i64] = bound;
            set G_nsafe += 1;
        };
    };
}

// the immutable binding whose length n reads (b.len, b.length, len[b]),
// or 0
export func length_of_sym[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    mut b: i64 = 0;
    if[node_kind[n] == N_MEMBER && (range_is[node_b[n], node_c[n], "len"] == 1 || range_is[node_b[n], node_c[n], "length"] == 1)] {
        set b = node_a[n];
    } elif[node_kind[n] == N_APPLY && node_kind[node_a[n]] == N_IDENT && node_name_is[node_a[n], "len"] == 1 && node_b[n] != 0 && node_next[node_b[n]] == 0] {
        set b = apply_args[n];
    };
    if[b == 0 || node_kind[b] != N_IDENT || node_e[b] == 0] {
        return 0;
    };
    expr bs = node_binding[b];
    if[(bs.kind != SK_LOCAL && bs.kind != SK_PARAM) || (bs.flags & SF_MUT) != 0] {
        return 0;
    };
    return sym_h[bs];
}

// is parameter symbol ps known non-negative (unsigned, or pre[i >= 0])?
export func nonneg_param[fn: i64, ps: i64] return[i64] {
    expr t = ty_h[as_sym[ps].ty];
    if[t != 0 && as_ty[t].kind == TY_INT && as_ty[t].b == 0] {
        return 1;
    };
    mut c: i64 = node_con[fn];
    limit[c != 0] {
        if[range_is[node_a[c], node_b[c], "pre"] == 1 && nonneg_in[node_c[c], ps] == 1] {
            return 1;
        };
        set c = node_next[c];
    };
    return 0;
}

export func nonneg_in[e: i64, ps: i64] return[i64] {
    if[e == 0 || node_kind[e] != N_BINARY] {
        return 0;
    };
    if[node_a[e] == T_ANDAND] {
        if[nonneg_in[node_b[e], ps] == 1 || nonneg_in[node_c[e], ps] == 1] {
            return 1;
        };
        return 0;
    };
    expr l = node_b[e];
    expr r = node_c[e];
    if[node_a[e] == T_GE && node_kind[l] == N_IDENT && node_e[l] == ps && eval_const[r] == 1 && gget_G_cv[] >= 0] {
        return 1;
    };
    return 0;
}

// i < a.len (and conjunctions) in a precondition
export func pre_fact[fn: i64, e: i64] {
    if[e == 0 || node_kind[e] != N_BINARY] {
        return;
    };
    if[node_a[e] == T_ANDAND] {
        pre_fact[fn, node_b[e]];
        pre_fact[fn, node_c[e]];
        return;
    };
    expr l = node_b[e];
    expr r = node_c[e];
    if[node_a[e] == T_LT && node_kind[l] == N_IDENT && node_e[l] != 0 && node_binding[l].kind == SK_PARAM] {
        expr bs = length_of_sym[r];
        if[bs != 0 && nonneg_param[fn, node_e[l]] == 1] {
            safe_push[node_e[l], bs, 0];
        };
    };
}

export func pre_range_facts[fn: i64] {
    mut c: i64 = node_con[fn];
    limit[c != 0] {
        if[range_is[node_a[c], node_b[c], "pre"] == 1] {
            pre_fact[fn, node_c[c]];
        };
        set c = node_next[c];
    };
}

// a[i] where a fact covers i for a
export func index_proven[bnode: i64, idx: i64, bt: i64] return[i64] {
    @unsafe {
        if[idx == 0 || node_kind[idx] != N_IDENT || node_e[idx] == 0 || bnode == 0 || node_kind[bnode] != N_IDENT || node_e[bnode] == 0] {
            return 0;
        };
        expr is    = node_e[idx];
        expr bs    = node_e[bnode];
        mut i: i64 = 0;
        limit[i < G_nsafe][i +%= 1] {
            expr f = G_safe +% i *% 24;
            if[deref[bitcast[f, rawptr], i64] == is] {
                if[deref[bitcast[f +% 8, rawptr], i64] == bs] {
                    return 1;
                };
                if[deref[bitcast[f +% 8, rawptr], i64] == 0 && as_ty[bt].kind == TY_ARRAY && deref[bitcast[f +% 16, rawptr], i64] <= as_ty[bt].b] {
                    return 1;
                };
            };
        };
        return 0;
    };
}

// the decided truth of r on a constant value node, or -1 when it is not
// known at compile time
export func refine_const[r: i64, v: i64] return[i64] {
    @unsafe {
        expr c = deref[bitcast[r +% 8, rawptr], i64];
        if[c >= 6 && v != 0 && node_kind[v] == N_STR] {
            expr b = buf_new[str_token_len[v] +% 4];
            decode_string[v, b];
            expr bp = buf_data[b];
            expr bl = buf_len[b];
            if[c == 6] { return bool_int[bl == 0]; };
            if[c == 7] { return bool_int[bl > 0]; };
            mut i: i64 = 0;
            limit[i < bl][i +%= 1] {
                expr ch = byte_at[bp, i];
                if[c == 8 && ch >= 128] { return 0; };
                if[c == 10 && (ch < 32 || ch == 127)] { return 0; };
            };
            // utf8_valid: a literal decodes as written
            return 1;
        };
        if[c >= 1 && c <= 5 && eval_const[v] == 1] {
            expr x = sema_const_value[];
            if[c == 1] { return bool_int[x > 0]; };
            if[c == 2] { return bool_int[x >= 0]; };
            if[c == 3] { return bool_int[x % 2 == 0]; };
            mut pr: i64 = 1;
            if[x < 2] {
                set pr = 0;
            };
            mut dv: i64 = 2;
            limit[pr == 1 && dv *% dv <= x][dv +%= 1] {
                if[x % dv == 0] {
                    set pr = 0;
                };
            };
            if[c == 4] { return pr; };
            return bool_int[x > 1 && pr == 0];
        };
        if[deref[bitcast[r +% 16, rawptr], i64] != 0 && eval_const[v] == 1] {
            // a user predicate on a constant: run it at compile time
            expr d    = deref[bitcast[r +% 16, rawptr], i64];
            expr call = mk_call1[cstr_at[node_a[d]], node_b[d], v, v];
            check_value[call, 0];
            return cte_try_bool[call];
        };
        return 0 -% 1;
    };
}

// shared state: reads of G_nsafe from other modules
export func gget_G_nsafe[] return[i64] {
    return G_nsafe;
}

export func gset_G_nsafe[v: i64] {
    set G_nsafe = v;
}
