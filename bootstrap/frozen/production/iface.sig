// compiler/production/iface.sig — module interfaces (book 18.12).
//
// A module compiled on its own writes <module>.sigi: its declarations as
// canonical Sigma text, re-emitted from their tokens (comments and layout
// dropped), which the importer parses like any module. What an importer
// cannot use is left out: function and op bodies (kept only for generics,
// pure and comptime functions, and functions whose signature their body
// decides: T!_ and return[num]), top-level statements, the timeline, and
// declarations generated at compile time (the importer regenerates them).
// Its use declarations are rewritten to canonical module paths with an
// explicit binding, and a selective import names the declaration it
// resolved to, so re-exports are already flattened.

declare op[iface_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text
};

// tokens [i, j) of toks: a newline where the source had one, else a space
declare func[iface_toks(b[ptr], toks[ptr], i[int], j[int])] return[void] {
    mut expr[k] = i;
    mut expr[prev] = 0 - 1;
    limit[][k < j][k += 1] {
        expr[t] = toks + k * TOK_SIZE;
        if[qword[t] == T_EOF] {
            break;
        };
        expr[line] = qword[t + 24] >> 24;
        if[prev >= 0] {
            if[line != prev] {
                eval buf_byte[b, 10];
            } else {
                eval buf_byte[b, 32];
            };
        };
        eval buf_mem[b, qword[t + 8], qword[t + 16]];
        op set[prev] = line;
    };
}

declare func[tok_kind(toks[ptr], k[int])] return[int] {
    return qword[toks + k * TOK_SIZE];
}

// does the interface keep this function's body? (book 18.12.1)
declare func[iface_keeps_body(fn[ptr])] return[int] {
    if[(qword[fn + NFLAGS] & (F_PURE | F_COMPTIME | F_MACRO)) != 0] {
        return 1;
    };
    if[qword[fn + NF] != 0] {
        // its own generic parameters: instantiated by importers
        return 1;
    };
    expr[s] = qword[fn + NSYM];
    if[s != 0 && qword[s + STYPE] != 0 && qword[qword[s + STYPE]] == TY_FUNC] {
        expr[rt] = qword[qword[s + STYPE] + TC];
        if[rt != 0 && (qword[rt] == TY_META || result_infer_set[rt] != 0)] {
            // its signature is decided by its body
            return 1;
        };
    };
    return 0;
}

// a function's body as a token range [a, b), or a = -1 for none: from the
// first '{' or '=' after its signature (outside brackets) to the end of
// the body, its trailing ';' included
declare func[body_range(fn[ptr], lim[int], out[ptr])] return[void] {
    op set[qword[out]] = 0 - 1;
    expr[toks] = qword[fn + NTOKS];
    mut expr[k] = qword[fn + NTOKI];
    mut expr[depth] = 0;
    limit[][k < lim][k += 1] {
        expr[tk] = tok_kind[toks, k];
        if[tk == T_LBRACK || tk == T_LPAREN] {
            op set[depth] += 1;
        } elif[tk == T_RBRACK || tk == T_RPAREN] {
            op set[depth] -= 1;
        } elif[depth == 0 && tk == T_SEMI] {
            return;
        } elif[depth == 0 && (tk == T_LBRACE || tk == T_EQ)] {
            break;
        };
    };
    if[k >= lim] {
        return;
    };
    op set[qword[out]] = k;
    mut expr[e] = k;
    if[tok_kind[toks, k] == T_LBRACE] {
        mut expr[bd] = 0;
        limit[][e < lim][e += 1] {
            expr[tk2] = tok_kind[toks, e];
            if[tk2 == T_LBRACE] {
                op set[bd] += 1;
            } elif[tk2 == T_RBRACE] {
                op set[bd] -= 1;
                if[bd == 0] {
                    op set[e] += 1;
                    break;
                };
            };
        };
    } else {
        // = expression; or = @sigil { ... };
        mut expr[d2] = 0;
        limit[][e < lim][e += 1] {
            expr[tk3] = tok_kind[toks, e];
            if[tk3 == T_LBRACE || tk3 == T_LBRACK || tk3 == T_LPAREN] {
                op set[d2] += 1;
            } elif[tk3 == T_RBRACE || tk3 == T_RBRACK || tk3 == T_RPAREN] {
                op set[d2] -= 1;
            } elif[tk3 == T_SEMI && d2 == 0] {
                break;
            };
        };
    };
    if[e < lim && tok_kind[toks, e] == T_SEMI] {
        op set[e] += 1;
    };
    op set[qword[out + 8]] = e;
}

// an item's tokens with the bodies of `fns` (a list of functions in it)
// that the interface drops replaced by ';'
declare func[iface_item(b[ptr], it[ptr], fns[ptr])] return[void] {
    expr[toks] = qword[it + NSPANT];
    mut expr[k] = qword[it + NSPAN0];
    expr[lim] = qword[it + NSPAN1];
    expr[r] = fe_alloc[16];
    mut expr[f] = fns;
    limit[][f != 0][] {
        expr[fn] = qword[f];
        if[(qword[fn] == N_FUNC || qword[fn] == N_OPDECL) && qword[fn + NE] != 0 && qword[fn + NTOKS] == toks && iface_keeps_body[fn] == 0] {
            eval body_range[fn, lim, r];
            if[qword[r] >= k] {
                eval iface_toks[b, toks, k, qword[r]];
                eval buf_byte[b, 59];
                op set[k] = qword[r + 8];
            };
        };
        op set[f] = qword[f + 8];
    };
    if[k < lim] {
        if[k > qword[it + NSPAN0]] {
            eval buf_byte[b, 10];
        };
        eval iface_toks[b, toks, k, lim];
    };
    eval buf_byte[b, 10];
}

// a constant's folded value as literal text (book 21.3: the importer reads
// the value and never re-runs the evaluation), or 0
declare func[const_literal(v[ptr])] return[ptr] {
    expr[k] = qword[v];
    if[k == N_FLOAT && cstr_has_byte[fe_cstr_of[qword[v + NA], qword[v + NB]], 112] == 1] {
        // an exact hexadecimal float has no Sigma spelling: the importer
        // folds the initializer again
        return 0;
    };
    if[k == N_INT || k == N_FLOAT || k == N_STR] {
        return fe_cstr_of[qword[v + NA], qword[v + NB]];
    };
    if[k == N_BOOL] {
        if[qword[v + NA] != 0] {
            return "true";
        };
        return "false";
    };
    if[k == N_UNARY && qword[v + NA] == T_MINUS && qword[qword[v + NB]] == N_INT] {
        expr[ib] = qword[v + NB];
        return cat2["-", fe_cstr_of[qword[ib + NA], qword[ib + NB]]];
    };
    return 0;
}

declare func[cstr_has_byte(t[ptr], c[int])] return[int] {
    mut expr[i] = 0;
    limit[][deref[t + i] != 0][i += 1] {
        if[deref[t + i] == c] {
            return 1;
        };
    };
    return 0;
}

// const NAME: T = <value>; with the value already computed
declare func[iface_const(b[ptr], it[ptr])] return[void] {
    mut expr[lit] = 0;
    if[qword[it + ND] != 0] {
        op set[lit] = const_literal[qword[it + ND]];
    };
    if[lit == 0] {
        eval iface_item[b, it, 0];
        return;
    };
    expr[toks] = qword[it + NSPANT];
    expr[k0] = qword[it + NSPAN0];
    expr[lim] = qword[it + NSPAN1];
    mut expr[k] = k0;
    mut expr[depth] = 0;
    limit[][k < lim][k += 1] {
        expr[tk] = tok_kind[toks, k];
        if[tk == T_LBRACK || tk == T_LPAREN] {
            op set[depth] += 1;
        } elif[tk == T_RBRACK || tk == T_RPAREN] {
            op set[depth] -= 1;
        } elif[tk == T_EQ && depth == 0] {
            break;
        };
    };
    if[k >= lim] {
        eval iface_item[b, it, 0];
        return;
    };
    eval iface_toks[b, toks, k0, k];
    eval buf_cstr[b, " = "];
    eval buf_cstr[b, lit];
    eval buf_cstr[b, ";\n"];
}

// a canonical module name a.b.c as a module path a::b::c
declare func[iface_path(b[ptr], nm[ptr])] return[void] {
    mut expr[i] = 0;
    limit[][deref[nm + i] != 0][i += 1] {
        if[deref[nm + i] == 46] {
            eval buf_cstr[b, "::"];
        } else {
            eval buf_byte[b, deref[nm + i]];
        };
    };
}

// a use, with canonical paths and explicit bindings
declare func[iface_use(b[ptr], u[ptr])] return[void] {
    if[(qword[u + NFLAGS] & F_FOREIGN) != 0] {
        eval iface_item[b, u, 0];
        return;
    };
    if[qword[u + NE] == 0] {
        // the builtin io namespace needs no import
        return;
    };
    mut expr[ex] = "";
    if[(qword[u + NFLAGS] & F_EXPORT) != 0] {
        op set[ex] = "export ";
    };
    expr[target] = qword[u + NE] - 1;
    if[qword[u + ND] == 0] {
        mut expr[nm] = qword[u + NA];
        limit[][qword[nm + NNEXT] != 0][] {
            op set[nm] = qword[nm + NNEXT];
        };
        if[qword[u + NC] != 0] {
            op set[nm] = qword[u + NC];
        };
        eval buf_cstr[b, ex];
        eval buf_cstr[b, "use["];
        eval iface_path[b, sema_module_sym[target]];
        eval buf_cstr[b, " as "];
        eval buf_mem[b, qword[nm + NA], qword[nm + NB]];
        eval buf_cstr[b, "];\n"];
        return;
    };
    mut expr[it] = qword[u + ND];
    limit[][it != 0][] {
        mut expr[bn] = it;
        if[qword[u + NC] != 0] {
            op set[bn] = qword[u + NC];
        };
        // the binding resolved to a declaration or a namespace: name that
        expr[s] = global_find_mod[0, qword[bn + NA], qword[bn + NB]];
        if[s != 0 && qword[s] == SK_NS] {
            eval buf_cstr[b, ex];
            eval buf_cstr[b, "use["];
            eval iface_path[b, sema_module_sym[qword[s + SAUX]]];
            eval buf_cstr[b, " as "];
            eval buf_mem[b, qword[bn + NA], qword[bn + NB]];
            eval buf_cstr[b, "];\n"];
        } elif[s != 0 && qword[s + SMOD] != 0] {
            eval buf_cstr[b, ex];
            eval buf_cstr[b, "use["];
            eval buf_mem[b, qword[s + SNAME], qword[s + SLEN]];
            eval buf_cstr[b, " from "];
            eval iface_path[b, sema_module_sym[qword[s + SMOD]]];
            eval buf_cstr[b, " as "];
            eval buf_mem[b, qword[bn + NA], qword[bn + NB]];
            eval buf_cstr[b, "];\n"];
        };
        op set[it] = qword[it + NNEXT];
    };
}

// [function, next] cells for an item's functions: itself, or a store's ops
declare func[item_fns(it[ptr])] return[ptr] {
    if[qword[it] == N_FUNC] {
        expr[c] = fe_alloc[16];
        op set[qword[c]] = it;
        return c;
    };
    mut expr[head] = 0;
    mut expr[tail] = 0;
    if[qword[it] == N_STORE] {
        mut expr[m] = qword[it + NC];
        limit[][m != 0][] {
            if[qword[m] == N_OPDECL || qword[m] == N_FUNC] {
                expr[c2] = fe_alloc[16];
                op set[qword[c2]] = m;
                if[tail == 0] {
                    op set[head] = c2;
                } else {
                    op set[qword[tail + 8]] = c2;
                };
                op set[tail] = c2;
            };
            op set[m] = qword[m + NNEXT];
        };
    };
    return head;
}

// iface_write(module program) -> the interface text of module 0
declare func[iface_write(prog[ptr])] return[ptr] {
    expr[b] = buf_new[4096];
    eval buf_cstr[b, "// sigma module interface (book 18.12)\nmode["];
    expr[md] = sema_module_mode[0];
    if[md == 0] {
        eval buf_cstr[b, "mixed"];
    } elif[md == 2] {
        eval buf_cstr[b, "functional"];
    } else {
        eval buf_cstr[b, "classic"];
    };
    eval buf_cstr[b, "];\n"];
    // the module's own tokens: items made from other tokens were generated
    // at compile time, and the importer regenerates them
    mut expr[ref] = 0;
    mut expr[it] = qword[prog + NA];
    limit[][it != 0 && ref == 0][] {
        op set[ref] = qword[it + NSPANT];
        op set[it] = qword[it + NNEXT];
    };
    op set[it] = qword[prog + NA];
    limit[][it != 0][] {
        expr[k] = qword[it];
        if[qword[it + NSPANT] != ref || ref == 0] {
            // generated or synthesized
        } elif[k == N_MODE || k == N_TIMELINE || is_top_stmt[it] == 1] {
            // the mode is above; the rest runs only in this module
        } elif[k == N_USE] {
            eval iface_use[b, it];
        } elif[k == N_CONST] {
            eval iface_const[b, it];
        } elif[is_generic_decl[it] == 1] {
            eval iface_item[b, it, 0];
        } else {
            eval iface_item[b, it, item_fns[it]];
        };
        op set[it] = qword[it + NNEXT];
    };
    return b;
}
