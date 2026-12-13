// compiler/production/semsym.sig — semantic analysis, continued: symbolic
// formulas (book 21.4). Split from sema.sig, which is at the seed's limits.

declare op[semsym_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text
};

expr[G_symv] = 0;   // the integer sym_is_int found

// A sym value is an expression tree built during checking: literals,
// symbolic variables (names that are not bindings), + - * / ^ and unary
// minus. grad differentiates it; eval num substitutes values and hands
// the tree to ordinary checking, so constant bindings fold at compile
// time and run-time bindings become straight-line arithmetic.

declare func[sym_int(v[int], like[ptr])] return[ptr] {
    expr[b] = buf_new[24];
    if[v < 0] {
        eval buf_int[b, 0 - v];
    } else {
        eval buf_int[b, v];
    };
    expr[x] = mk_node[N_INT, like];
    op set[qword[x + NA]] = buf_cstr_copy[b];
    op set[qword[x + NB]] = buf_len[b];
    if[v < 0] {
        expr[u] = mk_node[N_UNARY, like];
        op set[qword[u + NA]] = T_MINUS;
        op set[qword[u + NB]] = x;
        return u;
    };
    return x;
}

declare func[sym_bin(o[int], a[ptr], b[ptr], like[ptr])] return[ptr] {
    expr[x] = mk_node[N_BINARY, like];
    op set[qword[x + NA]] = o;
    op set[qword[x + NB]] = a;
    op set[qword[x + NC]] = b;
    return x;
}

declare func[sym_neg(a[ptr], like[ptr])] return[ptr] {
    expr[x] = mk_node[N_UNARY, like];
    op set[qword[x + NA]] = T_MINUS;
    op set[qword[x + NB]] = a;
    return x;
}

// the integer a sym node is, when it is one (G_symv), else 0
declare func[sym_is_int(x[ptr])] return[int] {
    if[x == 0] {
        return 0;
    };
    if[qword[x] == N_INT && lit_is_wide[qword[x + NA], qword[x + NB]] == 0] {
        op set[G_symv] = lit_int_value[qword[x + NA], qword[x + NB]];
        return 1;
    };
    if[qword[x] == N_UNARY && qword[x + NA] == T_MINUS && qword[qword[x + NB]] == N_INT && lit_is_wide[qword[qword[x + NB] + NA], qword[qword[x + NB] + NB]] == 0] {
        op set[G_symv] = 0 - lit_int_value[qword[qword[x + NB] + NA], qword[qword[x + NB] + NB]];
        return 1;
    };
    return 0;
}

// structural equality of two sym trees
declare func[sym_eq(a[ptr], b[ptr])] return[int] {
    if[a == 0 || b == 0] {
        if[a == b] {
            return 1;
        };
        return 0;
    };
    if[qword[a] != qword[b]] {
        return 0;
    };
    expr[k] = qword[a];
    if[k == N_INT || k == N_FLOAT || k == N_IDENT] {
        return mem_eq[qword[a + NA], qword[a + NB], qword[b + NA], qword[b + NB]];
    };
    if[k == N_UNARY] {
        if[qword[a + NA] == qword[b + NA]] {
            return sym_eq[qword[a + NB], qword[b + NB]];
        };
        return 0;
    };
    if[k == N_BINARY] {
        if[qword[a + NA] == qword[b + NA] && sym_eq[qword[a + NB], qword[b + NB]] == 1] {
            return sym_eq[qword[a + NC], qword[b + NC]];
        };
        return 0;
    };
    return 0;
}

// the formula an expression denotes in a sym context
declare func[sym_build(e[ptr])] return[ptr] {
    if[e == 0] {
        return sym_int[0, 0];
    };
    expr[k] = qword[e];
    if[k == N_INT || k == N_FLOAT] {
        expr[c] = mk_node[k, e];
        op set[qword[c + NA]] = qword[e + NA];
        op set[qword[c + NB]] = qword[e + NB];
        return c;
    };
    if[k == N_IDENT] {
        expr[s] = lookup[qword[e + NA], qword[e + NB], sema_fn_mark[]];
        if[s != 0 && qword[s + STYPE] != 0 && qword[qword[s + STYPE]] == TY_SYM] {
            // another formula, inlined
            return qword[s + SVAL];
        };
        if[s != 0 && qword[s] == SK_CONST && qword[s + SKNOWN] == 1] {
            return sym_int[qword[s + SVAL], e];
        };
        // a symbolic variable
        return mk_ident[qword[e + NA], qword[e + NB], e];
    };
    if[k == N_EVALEXPR] {
        return sym_build[qword[e + NA]];
    };
    if[k == N_UNARY && (qword[e + NA] == T_MINUS || qword[e + NA] == T_MINUSW)] {
        return sym_neg[sym_build[qword[e + NB]], e];
    };
    if[k == N_BINARY] {
        expr[o] = qword[e + NA];
        if[o == T_PLUS || o == T_MINUS || o == T_STAR || o == T_SLASH || o == T_CARET] {
            return sym_bin[o, sym_build[qword[e + NB]], sym_build[qword[e + NC]], e];
        };
    };
    if[k == N_APPLY && qword[qword[e + NA]] == N_IDENT && node_name_is[qword[e + NA], "grad"] == 1] {
        expr[w] = qword[e + NB];
        if[w == 0 || qword[w] != N_WRT || qword[qword[w + NB]] != N_IDENT] {
            eval sem_err["S006", e, "grad takes a formula and a variable: grad[f wrt x]"];
            return sym_int[0, e];
        };
        expr[vx] = qword[w + NB];
        return sym_simplify[sym_diff[sym_build[qword[w + NA]], qword[vx + NA], qword[vx + NB]]];
    };
    eval sem_err["S006", e, "A sym formula holds numbers, variables, + - * / ^, grad[...]"];
    return sym_int[0, e];
}

// d e / d x by the sum, product, quotient and power rules
declare func[sym_diff(e[ptr], xp[ptr], xn[int])] return[ptr] {
    expr[k] = qword[e];
    if[k == N_INT || k == N_FLOAT] {
        return sym_int[0, e];
    };
    if[k == N_IDENT] {
        if[mem_eq[qword[e + NA], qword[e + NB], xp, xn] == 1] {
            return sym_int[1, e];
        };
        return sym_int[0, e];
    };
    if[k == N_UNARY] {
        return sym_neg[sym_diff[qword[e + NB], xp, xn], e];
    };
    expr[o] = qword[e + NA];
    expr[a] = qword[e + NB];
    expr[b] = qword[e + NC];
    expr[da] = sym_diff[a, xp, xn];
    expr[db] = sym_diff[b, xp, xn];
    if[o == T_PLUS || o == T_MINUS] {
        return sym_bin[o, da, db, e];
    };
    if[o == T_STAR] {
        return sym_bin[T_PLUS, sym_bin[T_STAR, da, b, e], sym_bin[T_STAR, a, db, e], e];
    };
    if[o == T_SLASH] {
        expr[num0] = sym_bin[T_MINUS, sym_bin[T_STAR, da, b, e], sym_bin[T_STAR, a, db, e], e];
        return sym_bin[T_SLASH, num0, sym_bin[T_CARET, b, sym_int[2, e], e], e];
    };
    // a ^ n with a constant exponent: n * a^(n-1) * da
    if[sym_is_int[b] == 1] {
        expr[nv] = G_symv;
        return sym_bin[T_STAR, sym_bin[T_STAR, sym_int[nv, e], sym_bin[T_CARET, a, sym_int[nv - 1, e], e], e], da, e];
    };
    eval sem_err["S006", e, "grad needs a constant integer exponent"];
    return sym_int[0, e];
}

// algebraic simplification (book 21.4): constants fold, x+0, x*1, x*0,
// x-x, x+x = 2*x, x^1, x^0
declare func[sym_simplify(e[ptr])] return[ptr] {
    if[e == 0] {
        return e;
    };
    expr[k] = qword[e];
    if[k == N_UNARY] {
        expr[a0] = sym_simplify[qword[e + NB]];
        if[sym_is_int[a0] == 1] {
            return sym_int[0 - G_symv, e];
        };
        if[qword[a0] == N_UNARY && qword[a0 + NA] == T_MINUS] {
            return qword[a0 + NB];
        };
        return sym_neg[a0, e];
    };
    if[k != N_BINARY] {
        return e;
    };
    expr[o] = qword[e + NA];
    expr[a] = sym_simplify[qword[e + NB]];
    expr[b] = sym_simplify[qword[e + NC]];
    mut expr[ai] = sym_is_int[a];
    expr[av] = G_symv;
    mut expr[bi] = sym_is_int[b];
    expr[bv] = G_symv;
    if[ai == 1 && bi == 1] {
        if[o == T_PLUS] { return sym_int[av + bv, e]; };
        if[o == T_MINUS] { return sym_int[av - bv, e]; };
        if[o == T_STAR] { return sym_int[av * bv, e]; };
        if[o == T_SLASH && bv != 0 && av % bv == 0] { return sym_int[av / bv, e]; };
        if[o == T_CARET && bv >= 0 && bv < 63] {
            mut expr[pw] = 1;
            mut expr[i] = 0;
            limit[][i < bv][i += 1] {
                op set[pw] = pw * av;
            };
            return sym_int[pw, e];
        };
    };
    if[o == T_PLUS] {
        if[ai == 1 && av == 0] { return b; };
        if[bi == 1 && bv == 0] { return a; };
        if[sym_eq[a, b] == 1] { return sym_bin[T_STAR, sym_int[2, e], a, e]; };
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
    return sym_bin[o, a, b, e];
}

// a fresh copy of formula f with variables bound (named args)
declare func[sym_subst(f[ptr], binds[ptr])] return[ptr] {
    expr[k] = qword[f];
    if[k == N_IDENT] {
        mut expr[a] = binds;
        limit[][a != 0][] {
            if[qword[a] == N_NAMEDARG && mem_eq[qword[a + NA], qword[a + NB], qword[f + NA], qword[f + NB]] == 1] {
                // the bound expression, parenthesized by the tree shape
                return ast_subst[qword[a + NC], 0, 0];
            };
            op set[a] = qword[a + NNEXT];
        };
        return mk_ident[qword[f + NA], qword[f + NB], f];
    };
    if[k == N_INT || k == N_FLOAT] {
        expr[c] = mk_node[k, f];
        op set[qword[c + NA]] = qword[f + NA];
        op set[qword[c + NB]] = qword[f + NB];
        return c;
    };
    if[k == N_UNARY] {
        return sym_neg[sym_subst[qword[f + NB], binds], f];
    };
    return sym_bin[qword[f + NA], sym_subst[qword[f + NB], binds], sym_subst[qword[f + NC], binds], f];
}

// eval num g / eval num g[x = v, ...] (book 21.4)
declare func[check_sym_eval(n[ptr], want[ptr])] return[ptr] {
    expr[tgt] = qword[n + NA];
    mut expr[gid] = tgt;
    mut expr[binds] = 0;
    if[qword[tgt] == N_APPLY] {
        op set[gid] = qword[tgt + NA];
        op set[binds] = qword[tgt + NB];
    };
    mut expr[f] = 0;
    if[qword[gid] == N_IDENT] {
        expr[s] = lookup[qword[gid + NA], qword[gid + NB], sema_fn_mark[]];
        if[s != 0 && qword[s + STYPE] != 0 && qword[qword[s + STYPE]] == TY_SYM] {
            op set[f] = qword[s + SVAL];
        };
    };
    if[f == 0] {
        // a formula written in place: eval num (x^2)[x = 3]
        op set[f] = sym_simplify[sym_build[gid]];
    };
    expr[body] = sym_subst[f, binds];
    expr[nxt] = qword[n + NNEXT];
    eval fe_copy[n, body, NODE_SIZE];
    op set[qword[n + NNEXT]] = nxt;
    eval sym_check_bound[n];
    return check_expr[n, want];
}

// every symbolic variable must be bound by now
declare func[sym_check_bound(x[ptr])] return[void] {
    expr[k] = qword[x];
    if[k == N_IDENT && lookup[qword[x + NA], qword[x + NB], sema_fn_mark[]] == 0] {
        eval sem_err["S052", x, msg_name["eval num: the symbolic variable '", qword[x + NA], qword[x + NB], "' has no value (bind it: g[x = ...])"]];
        return;
    };
    if[k == N_UNARY] {
        eval sym_check_bound[qword[x + NB]];
    } elif[k == N_BINARY] {
        eval sym_check_bound[qword[x + NB]];
        eval sym_check_bound[qword[x + NC]];
    };
}
