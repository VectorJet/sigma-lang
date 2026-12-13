// compiler/features/comptime/symbolic.sig — semantic analysis, continued: symbolic
// formulas (book 21.4). Split from sema.sig, which is at the seed's limits.

use[SK_CONST, TY_SYM, T_CARET, T_MINUS, T_MINUSW, T_PLUS, T_SLASH, T_STAR from defs];
use[N_APPLY, N_BINARY, N_FLOAT, N_IDENT, N_INT, N_NAMEDARG, N_UNARY, N_WRT from syntax];
use[buf_cstr_copy, buf_int, buf_len, buf_new, cstr_at, mem_eq from rt];
use[node_a, node_b, node_c, node_copy, node_kind, node_next, node_set_a, node_set_b, node_set_next from node];
use[as_sym, as_ty, sym_h, sym_none, sym_some, ty_h from records];
use[zork_reason from sigma::zork::context];
use[lookup, suggest_skip from sigma::compiler::infrastructure::types::scope];
use[msg_name, node_name_is, sem_err from sigma::compiler::infrastructure::sema::report];
use[mk_bin, mk_ident, mk_node from sigma::compiler::features::contracts::check];
use[ast_subst from sigma::compiler::features::comptime::check];
use[check_expr, lit_int_value, lit_is_wide from sigma::compiler::core::hooks];
use[sema_fn_mark from sigma::compiler::core::hooks];
use[
    apply_args,
    apply_callee,
    ast_int_text,
    binary_lhs,
    binary_operator,
    binary_rhs,
    ident_name,
    ident_name_len,
    int_text_len,
    namedarg_value,
    unary_operand,
    unary_operator,
    from sigma::compiler::features::expressions::ast
];

mut G_symv: i64 = 0; // the integer sym_is_int found

/*
 * A sym value is an expression tree built during checking: literals,
 * symbolic variables (names that are not bindings), + - * / ^ and unary
 * minus. grad differentiates it; @eval substitutes values and hands
 * the tree to ordinary checking, so constant bindings fold at compile
 * time and run-time bindings become straight-line arithmetic.
 */

export func sym_int[v: i64, like: i64] return[i64] {
    expr b = buf_new[24];
    if[v < 0] {
        buf_int[b, 0 -% v];
    } else {
        buf_int[b, v];
    };
    expr x = mk_node[N_INT, like];
    node_set_a[x, cstr_at[buf_cstr_copy[b]]];
    node_set_b[x, cstr_at[buf_len[b]]];
    if[v < 0] {
        expr u = mk_node[N_UNARY, like];
        node_set_a[u, cstr_at[T_MINUS]];
        node_set_b[u, cstr_at[x]];
        return u;
    };
    return x;
}

export func sym_neg[a: i64, like: i64] return[i64] {
    expr x = mk_node[N_UNARY, like];
    node_set_a[x, cstr_at[T_MINUS]];
    node_set_b[x, cstr_at[a]];
    return x;
}

// the integer a sym node is, when it is one (G_symv), else 0
export func sym_is_int[x: i64] return[i64] {
    if[x == 0] {
        return 0;
    };
    if[node_kind[x] == N_INT && lit_is_wide[node_a[x], node_b[x]] == 0] {
        set G_symv = lit_int_value[ast_int_text[x], int_text_len[x]];
        return 1;
    };
    if[node_kind[x] == N_UNARY && node_a[x] == T_MINUS && node_kind[node_b[x]] == N_INT && lit_is_wide[node_a[node_b[x]], node_b[node_b[x]]] == 0] {
        set G_symv = 0 -% lit_int_value[node_a[node_b[x]], node_b[node_b[x]]];
        return 1;
    };
    return 0;
}

// structural equality of two sym trees
export func sym_eq[a: i64, b: i64] return[i64] {
    @unsafe {
        if[a == 0 || b == 0] {
            if[a == b] {
                return 1;
            };
            return 0;
        };
        if[deref[bitcast[a, rawptr], i64] != deref[bitcast[b, rawptr], i64]] {
            return 0;
        };
        expr k = node_kind[a];
        if[k == N_INT || k == N_FLOAT || k == N_IDENT] {
            return mem_eq[node_a[a], node_b[a], cstr_at[node_a[b]], node_b[b]];
        };
        if[k == N_UNARY] {
            if[unary_operator[a] == node_a[b]] {
                return sym_eq[unary_operand[a], node_b[b]];
            };
            return 0;
        };
        if[k == N_BINARY] {
            if[binary_operator[a] == node_a[b] && sym_eq[binary_lhs[a], node_b[b]] == 1] {
                return sym_eq[binary_rhs[a], node_c[b]];
            };
            return 0;
        };
        return 0;
    };
}

// the formula an expression denotes in a sym context
export func sym_build[e: i64] return[i64] {
    if[e == 0] {
        return sym_int[0, 0];
    };
    expr k = node_kind[e];
    if[k == N_INT || k == N_FLOAT] {
        expr c = mk_node[k, e];
        node_set_a[c, cstr_at[node_a[e]]];
        node_set_b[c, cstr_at[node_b[e]]];
        return c;
    };
    if[k == N_IDENT] {
        expr s = lookup[ident_name[e], ident_name_len[e], sema_fn_mark[]];
        if[sym_some[s] && ty_h[s.ty] != 0 && s.ty.kind == TY_SYM] {
            // another formula, inlined
            return s.value;
        };
        if[sym_some[s] && s.kind == SK_CONST && s.known == 1] {
            return sym_int[s.value, e];
        };
        // a symbolic variable
        return mk_ident[cstr_at[ident_name[e]], ident_name_len[e], e];
    };
    if[k == N_UNARY && (node_a[e] == T_MINUS || node_a[e] == T_MINUSW)] {
        return sym_neg[sym_build[node_b[e]], e];
    };
    if[k == N_BINARY] {
        expr o = binary_operator[e];
        if[o == T_PLUS || o == T_MINUS || o == T_STAR || o == T_SLASH || o == T_CARET] {
            return mk_bin[o, sym_build[binary_lhs[e]], sym_build[binary_rhs[e]], e];
        };
    };
    if[k == N_APPLY && node_kind[node_a[e]] == N_IDENT && node_name_is[node_a[e], "grad"] == 1] {
        expr w = apply_args[e];
        if[w == 0 || node_kind[w] != N_WRT || node_kind[node_b[w]] != N_IDENT] {
            zork_reason["grad-form"];
            sem_err["S006", e, "grad takes a formula and a variable: grad[f wrt x]"];
            return sym_int[0, e];
        };
        expr vx = node_b[w];
        return sym_simplify[sym_diff[sym_build[node_a[w]], node_a[vx], node_b[vx]]];
    };
    zork_reason["sym-formula"];
    sem_err["S006", e, "A sym formula holds numbers, variables, + - * / ^, grad[...]"];
    return sym_int[0, e];
}

// d e / d x by the sum, product, quotient and power rules
export func sym_diff[e: i64, xp: i64, xn: i64] return[i64] {
    expr k = node_kind[e];
    if[k == N_INT || k == N_FLOAT] {
        return sym_int[0, e];
    };
    if[k == N_IDENT] {
        if[mem_eq[ident_name[e], ident_name_len[e], cstr_at[xp], xn] == 1] {
            return sym_int[1, e];
        };
        return sym_int[0, e];
    };
    if[k == N_UNARY] {
        return sym_neg[sym_diff[unary_operand[e], xp, xn], e];
    };
    expr o  = node_a[e];
    expr a  = node_b[e];
    expr b  = node_c[e];
    expr da = sym_diff[a, xp, xn];
    expr db = sym_diff[b, xp, xn];
    if[o == T_PLUS || o == T_MINUS] {
        return mk_bin[o, da, db, e];
    };
    if[o == T_STAR] {
        return mk_bin[T_PLUS, mk_bin[T_STAR, da, b, e], mk_bin[T_STAR, a, db, e], e];
    };
    if[o == T_SLASH] {
        expr num0 = mk_bin[T_MINUS, mk_bin[T_STAR, da, b, e], mk_bin[T_STAR, a, db, e], e];
        return mk_bin[T_SLASH, num0, mk_bin[T_CARET, b, sym_int[2, e], e], e];
    };
    // a ^ n with a constant exponent: n * a^(n-1) * da
    if[sym_is_int[b] == 1] {
        expr nv = G_symv;
        return mk_bin[
            T_STAR,
            mk_bin[T_STAR, sym_int[nv, e], mk_bin[T_CARET, a, sym_int[nv -% 1, e], e], e],
            da,
            e,
        ];
    };
    zork_reason["grad-exponent"];
    sem_err["S006", e, "grad needs a constant integer exponent"];
    return sym_int[0, e];
}

// algebraic simplification (book 21.4): constants fold, x+0, x*1, x*0,
// x-x, x+x = 2*x, x^1, x^0
export func sym_simplify[e: i64] return[i64] {
    if[e == 0] {
        return e;
    };
    expr k = node_kind[e];
    if[k == N_UNARY] {
        expr a0 = sym_simplify[unary_operand[e]];
        if[sym_is_int[a0] == 1] {
            return sym_int[0 -% G_symv, e];
        };
        if[node_kind[a0] == N_UNARY && node_a[a0] == T_MINUS] {
            return unary_operand[a0];
        };
        return sym_neg[a0, e];
    };
    if[k != N_BINARY] {
        return e;
    };
    expr o      = node_a[e];
    expr a      = sym_simplify[node_b[e]];
    expr b      = sym_simplify[node_c[e]];
    mut ai: i64 = sym_is_int[a];
    expr av     = G_symv;
    mut bi: i64 = sym_is_int[b];
    expr bv     = G_symv;
    if[ai == 1 && bi == 1] {
        if[o == T_PLUS] { return sym_int[av +% bv, e]; };
        if[o == T_MINUS] { return sym_int[av -% bv, e]; };
        if[o == T_STAR] { return sym_int[av *% bv, e]; };
        if[o == T_SLASH && bv != 0 && av % bv == 0] { return sym_int[av / bv, e]; };
        if[o == T_CARET && bv >= 0 && bv < 63] {
            mut pw: i64 = 1;
            mut i: i64  = 0;
            limit[i < bv][i +%= 1] {
                set pw = pw *% av;
            };
            return sym_int[pw, e];
        };
    };
    if[o == T_PLUS] {
        if[ai == 1 && av == 0] { return b; };
        if[bi == 1 && bv == 0] { return a; };
        if[sym_eq[a, b] == 1] { return mk_bin[T_STAR, sym_int[2, e], a, e]; };
    };
    if[o == T_MINUS] {
        if[bi == 1 && bv == 0] { return a; };
        if[ai == 1 && av == 0] { return sym_neg[b, e]; };
        if[sym_eq[a, b] == 1] { return sym_int[0, e]; };
    };
    if[o == T_STAR] {
        if[(ai == 1 && av == 0) || (bi == 1 && bv == 0)] { return sym_int[0, e]; };
        if[ai == 1 && av == 1] { return b; };
        if[bi == 1 && bv == 1] { return a; };
    };
    if[o == T_SLASH && bi == 1 && bv == 1] {
        return a;
    };
    if[o == T_CARET] {
        if[bi == 1 && bv == 1] { return a; };
        if[bi == 1 && bv == 0] { return sym_int[1, e]; };
    };
    return mk_bin[o, a, b, e];
}

// a fresh copy of formula f with variables bound (named args)
export func sym_subst[f: i64, binds: i64] return[i64] {
    expr k = node_kind[f];
    if[k == N_IDENT] {
        mut a: i64 = binds;
        limit[a != 0] {
            if[node_kind[a] == N_NAMEDARG && mem_eq[node_a[a], node_b[a], cstr_at[ident_name[f]], ident_name_len[f]] == 1] {
                // the bound expression, parenthesized by the tree shape
                return ast_subst[namedarg_value[a], 0, 0];
            };
            set a = node_next[a];
        };
        return mk_ident[cstr_at[ident_name[f]], ident_name_len[f], f];
    };
    if[k == N_INT || k == N_FLOAT] {
        expr c = mk_node[k, f];
        node_set_a[c, cstr_at[node_a[f]]];
        node_set_b[c, cstr_at[node_b[f]]];
        return c;
    };
    if[k == N_UNARY] {
        return sym_neg[sym_subst[unary_operand[f], binds], f];
    };
    return mk_bin[node_a[f], sym_subst[node_b[f], binds], sym_subst[node_c[f], binds], f];
}

// @eval[g] / @eval[g, x = v, ...] (book 21.4)
export func check_sym_eval[n: i64, want: i64] return[i64] {
    expr tgt       = node_a[n];
    mut gid: i64   = tgt;
    mut binds: i64 = 0;
    if[node_kind[tgt] == N_APPLY] {
        set gid   = apply_callee[tgt];
        set binds = apply_args[tgt];
    };
    mut f: i64    = 0;
    mut skip: i64 = 0;
    if[node_kind[gid] == N_IDENT] {
        expr s = lookup[ident_name[gid], ident_name_len[gid], sema_fn_mark[]];
        if[sym_some[s] && ty_h[s.ty] != 0 && s.ty.kind == TY_SYM] {
            set f    = s.value;
            set skip = sym_h[s];
        };
    };
    if[f == 0] {
        // a formula written in place: @eval[x^2, x = 3]
        set f = sym_simplify[sym_build[gid]];
    };
    expr body = sym_subst[f, binds];
    expr nxt  = node_next[n];
    node_copy[n, body];
    node_set_next[n, nxt];
    sym_check_bound[n];
    suggest_skip[as_sym[skip]];
    expr r = check_expr[n, want];
    suggest_skip[sym_none[]];
    return r;
}

// every symbolic variable must be bound by now
export func sym_check_bound[x: i64] {
    expr k = node_kind[x];
    if[k == N_IDENT && !sym_some[lookup[node_a[x], node_b[x], sema_fn_mark[]]]] {
        sem_err[
            "S052",
            x,
            msg_name[
                "@eval: the symbolic variable '",
                ident_name[x],
                ident_name_len[x],
                "' has no value (bind it: g[x = ...])",
            ],
        ];
        return;
    };
    if[k == N_UNARY] {
        sym_check_bound[unary_operand[x]];
    } elif[k == N_BINARY] {
        sym_check_bound[binary_lhs[x]];
        sym_check_bound[binary_rhs[x]];
    };
}
