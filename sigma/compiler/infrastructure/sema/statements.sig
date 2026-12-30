// infrastructure/sema/statements — checking a block of statements; each statement
// is routed to the feature that owns it.

use[
    F_FOREIGN,
    F_NOSEMI,
    F_PURE,
    F_RAW,
    F_UNSAFE,
    F_UNSAFE_SEEN,
    F_UNSAFE_USED,
    PH_SEMANTIC,
    SK_CONST,
    SK_FUNC,
    SK_LOCAL,
    TN_I64,
    TY_CODE,
    TY_META,
    TY_VOID,
    from defs
];
use[
    KW_INOUT,
    N_APPLY,
    N_ASSERT,
    N_ASSIGN,
    N_ATTR,
    N_BINARY,
    N_BIND,
    N_BLOCK,
    N_BLOCKEXPR,
    N_BREAK,
    N_COMPTIME,
    N_CONST,
    N_CONTINUE,
    N_DEFER,
    N_EXPRSTMT,
    N_FLOAT,
    N_FUNC,
    N_GUARD,
    N_HALT,
    N_IDENT,
    N_IF,
    N_INT,
    N_LIMIT,
    N_MATCH,
    N_MEMBER,
    N_OPAQUE,
    N_OVER,
    N_PARAM,
    N_RAWBLOCK,
    N_RESUME,
    N_RETURN,
    N_SET,
    N_STR,
    N_UNARY,
    N_USE,
    from syntax
];
use[buf_cstr, buf_cstr_copy, buf_new, cstr_at, range_is from rt];
use[
    node_a,
    node_b,
    node_binding,
    node_c,
    node_copy,
    node_d,
    node_e,
    node_flags,
    node_kind,
    node_next,
    node_set_binding,
    node_set_e,
    node_set_flags,
    node_set_next,
    node_set_ty,
    from node
];
use[as_sym, as_ty, as_variant, sym_h, sym_some from records];
use[zork_reason, zork_ref from sigma::zork::context];
use[
    assignable,
    ty_default,
    ty_is_int,
    ty_named,
    ty_unify_num,
    ty_void,
    from sigma::compiler::infrastructure::types::database
];
use[ty_is_result from sigma::compiler::infrastructure::types::unions];
use[scope_mark, scope_reset from sigma::compiler::infrastructure::types::scope];
use[sem_use_local from sigma::compiler::features::use::check];
use[msg_types, sem_actual, sem_err, sem_types, sem_warn from sigma::compiler::infrastructure::sema::report];
use[ctx_depth, ctx_enter_part, ctx_enter_part_named, ctx_leave from sigma::compiler::infrastructure::context::scope];
use[check_loop_invariants, gget_G_nsafe, gset_G_nsafe from sigma::compiler::features::contracts::check];
use[check_comptime from sigma::compiler::features::comptime::check];
use[gen_stmt_splice from sigma::compiler::features::comptime::generate];
use[is_typeof_node from sigma::compiler::meta::ladder::typeof];
use[check_expr, check_value, concretize from sigma::compiler::features::expressions::check];
use[check_match from sigma::compiler::core::hooks];
use[check_limit_init, over_range_fact, over_set_sym from sigma::compiler::features::loops::check];
use[check_cond, check_guard_stmt, check_if_stmt from sigma::compiler::features::controlflow::check];
use[check_bind, check_set, new_local from sigma::compiler::features::bindings::check];
use[deduce_return, gget_G_fn from sigma::compiler::core::hooks];
use[resolve_const from sigma::compiler::features::declarations::resolve];
use[assert_refinement from sigma::compiler::features::contracts::ast];
use[block_statements, blockexpr_block, return_value from sigma::compiler::features::controlflow::ast];
use[const_name, const_name_len from sigma::compiler::features::declarations::ast];
use[defer_stmt from sigma::compiler::features::defer::ast];
use[
    apply_args,
    apply_callee,
    binary_lhs,
    binary_rhs,
    exprstmt_expr,
    unary_operand,
    from sigma::compiler::features::expressions::ast
];
use[
    limit_body,
    limit_cond,
    limit_init,
    limit_step,
    over_body,
    over_from,
    over_name,
    over_name_len,
    over_step,
    over_to,
    from sigma::compiler::features::loops::ast
];
use[effect_defer_handled, effect_set_defer_handled from sigma::compiler::features::effects::infer];
use[check_arm_return, check_resume from sigma::compiler::features::effects::handle];

mut G_defer: i64 = 0; // nesting depth of the defers being checked

export func gget_G_defer[] return[i64] {
    return G_defer;
}

export func gset_G_defer[v: i64] {
    set G_defer = v;
}

mut G_unsafe_depth: i64 = 0; // nesting depth of @unsafe { } blocks being checked
mut G_unsafe_block: i64 = 0; // the innermost of them
mut G_ret_deduced: i64  = 0; // the function whose return type a body fixed
mut G_loop: i64         = 0; // loop nesting depth
mut G_onerror: i64      = 0; // inside an onerror body (book 23.7.3)
mut G_fn_ret: i64       = 0; // its return type

// check a statement list; top = 1 for a function body (its last
// expression without ';' is the implicit return)
export func check_block_stmts[first: i64, top: i64] {
    mut s: i64 = first;
    limit[s != 0] {
        if[top == 1 && node_next[s] == 0 && node_kind[s] == N_EXPRSTMT && (node_flags[s] & F_NOSEMI) != 0 && node_kind[node_a[s]] != N_RAWBLOCK] {
            // implicit return (book 10.4)
            expr e = exprstmt_expr[s];
            if[as_ty[G_fn_ret].kind == TY_VOID] {
                check_value[e, 0];
            } elif[as_ty[G_fn_ret].kind == TY_META] {
                deduce_return[e];
            } else {
                expr t = check_value[e, G_fn_ret];
                if[assignable[t, G_fn_ret] == 0] {
                    sem_types[G_fn_ret, t];
                    sem_err[
                        "S006",
                        e,
                        msg_types["Implicit return of ", t, " where ", G_fn_ret, " is expected"],
                    ];
                };
                node_set_flags[s, node_flags[s] | F_RAW];
            };
        } else {
            check_stmt[s];
        };
        set s = node_next[s];
    };
}

export func check_block[b: i64] {
    expr mark = scope_mark[];
    check_block_stmts[block_statements[b], 0];
    scope_reset[mark];
}

// check_stmt: the construct is on the sema context stack for Zork while checked
export func check_stmt[s: i64] {
    mut pd: i64 = ctx_depth[];
    if[node_kind[s] == N_RETURN] {
        set pd = ctx_enter_part[PH_SEMANTIC, "the return value"];
    } elif[node_kind[s] == N_CONST] {
        set pd = ctx_enter_part_named[PH_SEMANTIC, "the constant", const_name[s], const_name_len[s]];
    };
    check_stmt_in[s];
    ctx_leave[pd];
}

// return; / return v; against the function's return type
func check_return[s: i64] {
    if[check_arm_return[s]] {
        return;
    };
    if[G_fn_ret == 0] {
        // module-level code (a top-level initializer's block or match arm):
        // there is no function to return from, and no return type to check
        // against (S124)
        zork_ref["10.4"];
        sem_err["S124", s, "return used outside a function"];
        return;
    };
    if[G_onerror == 1] {
        onerror_leaves[s, "return"];
    };
    expr value = return_value[s];
    if[value == 0] {
        check_bare_return[s];
        return;
    };
    if[as_ty[G_fn_ret].kind == TY_META] {
        deduce_return[value];
        return;
    };
    expr t = check_value[value, G_fn_ret];
    if[assignable[t, G_fn_ret] == 1] {
        return;
    };
    if[as_ty[G_fn_ret].kind == TY_CODE] {
        // a generator returns code (book 22.4, 22.14)
        sem_err[
            "S062",
            value,
            msg_types[
                "A generator returns code (@ast { ... }, a code parameter or another generator's result), not ",
                t,
                "",
                ty_void[],
                "",
            ],
        ];
        return;
    };
    if[G_ret_deduced == gget_G_fn[] && gget_G_fn[] != 0] {
        sem_err[
            "S047",
            value,
            msg_types[
                "Ambiguous return type: this return is ",
                t,
                ", an earlier one fixed ",
                G_fn_ret,
                "",
            ],
        ];
        return;
    };
    sem_types[G_fn_ret, t];
    sem_err[
        "S006",
        value,
        msg_types["Return value of type ", t, " where ", G_fn_ret, " is expected"],
    ];
}

// return; is fine in a void function and in main
func check_bare_return[s: i64] {
    expr fn = gget_G_fn[];
    if[as_ty[G_fn_ret].kind == TY_VOID || range_is[node_a[fn], node_b[fn], "main"] == 1] {
        return;
    };
    sem_actual[G_fn_ret];
    zork_reason["return-in-void"];
    sem_err[
        "S006",
        s,
        msg_types["'return;' in a function returning ", G_fn_ret, "", ty_void[], ""],
    ];
}

// limit[init][cond][step] { body }: a scope of its own around the loop
func check_limit_stmt[s: i64] {
    expr mark = scope_mark[];
    if[limit_init[s] != 0] {
        check_limit_init[limit_init[s]];
    };
    if[limit_cond[s] != 0] {
        check_cond[limit_cond[s]];
    };
    if[limit_step[s] != 0] {
        check_stmt[limit_step[s]];
    };
    check_loop_invariants[s];
    set G_loop += 1;
    check_block[limit_body[s]];
    set G_loop -= 1;
    scope_reset[mark];
}

// over[i = a until b] { body }: integer bounds, i a fresh local
func check_over_stmt[s: i64] {
    expr mark  = scope_mark[];
    expr ft    = check_expr[over_from[s], 0];
    expr tt    = check_expr[over_to[s], ft];
    mut u: i64 = ty_unify_num[ft, tt];
    if[u == 0 || ty_is_int[u] == 0] {
        sem_types[ft, tt];
        sem_err[
            "S004",
            s,
            msg_types["over needs integer bounds, found ", ft, " and ", tt, ""],
        ];
        set u = ty_named[TN_I64];
    };
    set u = ty_default[u];
    concretize[over_from[s], u];
    concretize[over_to[s], u];
    if[over_step[s] != 0] {
        check_value[over_step[s], u];
    };
    expr vs = new_local[SK_LOCAL, over_name[s], over_name_len[s], u, s, 0];
    node_set_ty[s, u];
    over_set_sym[s, sym_h[vs]];
    check_loop_invariants[s];
    expr safe_mark = gget_G_nsafe[];
    over_range_fact[s, sym_h[vs]];
    set G_loop += 1;
    check_block[over_body[s]];
    set G_loop -= 1;
    gset_G_nsafe[safe_mark];
    scope_reset[mark];
}

// an expression as a statement: a match, a @sigil block, or a value dropped
func check_expr_stmt[s: i64] {
    if[node_a[s] != 0 && node_kind[node_a[s]] == N_MATCH && is_typeof_node[node_a[node_a[s]]] == 1] {
        // match typeof[T] { ... } as a statement: it becomes the chosen arm
        expr mnx = node_next[s];
        node_copy[s, exprstmt_expr[s]];
        node_set_next[s, mnx];
        check_match[s, 0, 0];
    } elif[node_a[s] != 0 && node_kind[node_a[s]] == N_RAWBLOCK] {
        // a @sigil block among statements (book 31.2): sigIL, unchecked
        expr rb = exprstmt_expr[s];
        if[range_is[node_a[node_a[rb]], node_b[node_a[rb]], "@asm"] == 1] {
            sem_err[
                "C080",
                rb,
                "@asm is an op body (op f[...] = @asm { ... }): sigil cannot place raw assembly among statements; use a @sigil block",
            ];
        };
    } elif[node_a[s] != 0 && node_kind[node_a[s]] == N_MATCH] {
        // a match statement: its arms may be blocks
        check_match[exprstmt_expr[s], 0, 0];
    } else {
        check_value[exprstmt_expr[s], 0];
        if[discard_pure[exprstmt_expr[s]] == 1] {
            zork_ref["10.2"];
            sem_warn["W026", exprstmt_expr[s], "Expression statement with no side effects (value discarded)"];
        };
    };
}

/*
 * W026 (book 10.2): a statement whose value is discarded and that does
 * nothing else: a literal, a name, an operator over such, or a call to a
 * pure function (no inout parameter) on such
 */
func discard_pure[e: i64] return[i64] {
    if[e == 0] {
        return 0;
    };
    expr k = node_kind[e];
    if[k == N_INT || k == N_FLOAT || k == N_STR || k == N_IDENT] {
        return 1;
    };
    if[k == N_BINARY] {
        return discard_pure[binary_lhs[e]] & discard_pure[binary_rhs[e]];
    };
    if[k == N_UNARY] {
        return discard_pure[unary_operand[e]];
    };
    if[k != N_APPLY] {
        return 0;
    };
    expr callee = apply_callee[e];
    if[node_kind[callee] != N_IDENT && node_kind[callee] != N_MEMBER] {
        return 0;
    };
    expr fs = node_binding[callee];
    if[!sym_some[fs] || fs.kind != SK_FUNC || fs.decl == 0] {
        return 0;
    };
    expr d = fs.decl;
    if[node_kind[d] != N_FUNC || (node_flags[d] & F_PURE) == 0 || (node_flags[d] & F_FOREIGN) != 0] {
        return 0;
    };
    mut pp: i64 = node_c[d];
    limit[pp != 0] {
        if[node_kind[pp] == N_PARAM && node_d[pp] == KW_INOUT] {
            return 0;
        };
        set pp = node_next[pp];
    };
    mut a: i64 = apply_args[e];
    limit[a != 0] {
        if[discard_pure[a] == 0] {
            return 0;
        };
        set a = node_next[a];
    };
    return 1;
}

// a block statement; an @unsafe { } one is the unsafe context of what it holds
func check_block_stmt[s: i64] {
    if[(node_flags[s] & F_UNSAFE) == 0] {
        check_block[s];
        return;
    };
    node_set_flags[s, node_flags[s] | F_UNSAFE_SEEN];
    expr outer         = G_unsafe_block;
    set G_unsafe_block = s;
    set G_unsafe_depth += 1;
    check_block[s];
    set G_unsafe_depth -= 1;
    set G_unsafe_block = outer;
}

// something needed the unsafe context: the innermost @unsafe { } is not needless
export func unsafe_block_used[] {
    if[G_unsafe_block != 0] {
        node_set_flags[G_unsafe_block, node_flags[G_unsafe_block] | F_UNSAFE_USED];
    };
}

func check_stmt_in[s: i64] {
    if[(node_kind[s] == N_EXPRSTMT) && gen_stmt_splice[s] == 1] {
        // a generator's statements took the call's place (book 22.15)
        check_stmt[s];
        return;
    };
    expr k = node_kind[s];
    match k {
        N_BIND => { check_bind[s]; },
        N_USE => { sem_use_local[s]; },
        N_CONST => {
            expr cs = new_local[SK_CONST, cstr_at[const_name[s]], const_name_len[s], 0, s, 0];
            node_set_binding[s, cs];
            resolve_const[s, cs];
        },
        N_SET => { check_set[s]; },
        N_ASSIGN => { check_set[s]; },
        N_RETURN => { check_return[s]; },
        N_BREAK => {
            if[G_loop == 0 && G_onerror == 1] {
                onerror_leaves[s, "break"];
            } elif[G_loop == 0] {
                sem_err["S010", s, "break used outside a loop"];
            };
        },
        N_CONTINUE => {
            if[G_loop == 0 && G_onerror == 1] {
                onerror_leaves[s, "continue"];
            } elif[G_loop == 0] {
                sem_err["S010", s, "continue used outside a loop"];
            };
        },
        N_RESUME => { check_resume[s]; },
        N_GUARD => { check_guard_stmt[s]; },
        N_HALT => {},
        N_IF => { check_if_stmt[s]; },
        N_LIMIT => { check_limit_stmt[s]; },
        N_OVER => { check_over_stmt[s]; },
        N_MATCH => { check_match[s, 0, 0]; },
        N_EXPRSTMT => { check_expr_stmt[s]; },
        N_BLOCK => { check_block_stmt[s]; },
        N_BLOCKEXPR => { check_block[blockexpr_block[s]]; },
        N_ATTR => {},
        N_OPAQUE => {},
        N_DEFER => {
            set G_defer += 1;
            expr handled = effect_defer_handled[];
            effect_set_defer_handled[0];
            if[node_c[s] != 0] {
                check_onerror[s];
            } else {
                // defer / errdefer (book 23.7): the statement runs at scope exit
                check_stmt[defer_stmt[s]];
            };
            effect_set_defer_handled[handled];
            set G_defer -= 1;
        },
        N_ASSERT => { check_cond[assert_refinement[s]]; },
        N_COMPTIME => {
            // a comptime block as a statement: run at compile time (book 22.1)
            check_comptime[s, ty_void[]];
        },
        _ => {
            zork_reason["unsupported"];
            sem_err["S006", s, "This statement is not supported yet"];
        },
    };
}

// shared state: reads of G_fn_ret from other modules
// onerror[e] { body } (book 23.7.3): e is the function's error, read only;
// the body runs as the error leaves the scope and may not leave itself
func check_onerror[s: i64] {
    expr b = node_c[s];
    if[G_fn_ret == 0 || ty_is_result[G_fn_ret] == 0] {
        zork_ref["23.7.3"];
        zork_reason["onerror-result"];
        sem_err[
            "S105",
            s,
            msg_types[
                "onerror needs a function that returns T!E, not ",
                G_fn_ret,
                "",
                ty_void[],
                "",
            ],
        ];
        return;
    };
    expr errt = as_variant[as_variant[as_ty[G_fn_ret].a].next].payload;
    expr mark = scope_mark[];
    expr bs   = new_local[SK_LOCAL, cstr_at[node_a[b]], node_b[b], errt, b, 0];
    node_set_binding[b, bs];
    expr sl       = G_loop;
    expr so       = G_onerror;
    set G_loop    = 0;
    set G_onerror = 1;
    check_stmt[defer_stmt[s]];
    set G_loop    = sl;
    set G_onerror = so;
    scope_reset[mark];
}

// S105: return / break / continue / ? inside an onerror body
export func onerror_leaves[s: i64, what_text: cstr] {
    zork_ref["23.7.3"];
    zork_reason["onerror-leaves"];
    expr b = buf_new[96];
    buf_cstr[b, "An onerror body cannot "];
    buf_cstr[b, what_text];
    buf_cstr[b, ": the error is already leaving the scope"];
    sem_err["S105", s, cstr_at[buf_cstr_copy[b]]];
}

export func gget_G_onerror[] return[i64] {
    return G_onerror;
}

export func gget_G_fn_ret[] return[i64] {
    return G_fn_ret;
}

export func gset_G_fn_ret[v: i64] {
    set G_fn_ret = v;
}

// shared state: reads of G_loop from other modules
export func gget_G_loop[] return[i64] {
    return G_loop;
}

export func gset_G_loop[v: i64] {
    set G_loop = v;
}

export func gset_G_ret_deduced[v: i64] {
    set G_ret_deduced = v;
}

// the @unsafe { } block being checked, or 0
export func gget_G_unsafe_block[] return[i64] {
    return G_unsafe_block;
}

// shared state: reads of G_unsafe_depth from other modules
export func gget_G_unsafe_depth[] return[i64] {
    return G_unsafe_depth;
}
