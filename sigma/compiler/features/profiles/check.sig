/*
 * features/profiles/check — resource profiles in a function's body (book 17.9.3).
 *
 * A profile is a promise in the signature, checked in the body, as the
 * effect levels are (17.9.1): a call needs a callee that promises at least
 * the caller's profile, so the promise holds through every module without
 * whole-program analysis. On top of the call rule, each profile forbids the
 * constructs that break it in the body itself:
 *
 *   no_alloc       a closure whose environment goes on the heap
 *   no_panic       panic[...], a contract or refinement checked at run time,
 *                  checked + - * ^ and negation, / and % without a constant
 *                  divisor, an index or slice without a proof, `as` on a
 *                  union or any
 *   no_recursion   being in a call cycle (profile_check_cycles, once every
 *                  body is checked: the unit's cycle among annotated
 *                  functions; a callee in another unit promised it there)
 *   bounded_stack  no_recursion, and no call through a function value
 *   constant_time  no branch, loop bound, match, short-circuit, index,
 *                  slice bound, / or %, or checked arithmetic that depends
 *                  on a secret. Every parameter is secret but those named
 *                  in public[...]: a scalar's value, the contents behind a
 *                  slice, pointer, array or store (its address and length
 *                  are public). Secrecy flows through bindings, assignments,
 *                  loads and call results to a fixed point.
 *
 * Inside @unsafe { } a call's callee is not held to the profile: the
 * block is the author's promise (the asm/C a std wrapper reaches).
 */

use[
    AK_ANYAS,
    AK_CALL,
    AK_FIELD,
    AK_INDEX,
    AK_LEN,
    AK_OPCALL,
    AK_PANIC,
    AK_SIZEOF,
    AK_SLICE,
    F_CONTRACT_OFF,
    F_NOCHECK,
    F_STACKENV,
    F_UNCHECKED,
    F_UNSAFE,
    F_UNSAFE_USED,
    OPT_CONTRACT_OFF,
    OPT_NO_BOUNDS,
    PROF_BOUNDED_STACK,
    PROF_CONSTANT_TIME,
    PROF_NO_ALLOC,
    PROF_NO_PANIC,
    PROF_NO_RECURSION,
    SK_LOCAL,
    SK_PARAM,
    TY_ANY,
    TY_ARRAY,
    TY_BOOL,
    TY_CHAR,
    TY_CLOSURE,
    TY_F32,
    TY_F64,
    TY_FUNC,
    TY_INT,
    TY_SLICE,
    TY_STR,
    TY_UNION,
    T_ANDAND,
    T_ASSIGN_OFS,
    T_CARET,
    T_EQ,
    T_MINUS,
    T_OROR,
    T_PERCENT,
    T_PLUS,
    T_SLASH,
    T_STAR,
    from defs
];
use[
    KW_AND,
    KW_OR,
    N_ADDR,
    N_APPLY,
    N_ARRAYLIT,
    N_AS,
    N_ASSERT,
    N_ASSIGN,
    N_BINARY,
    N_BIND,
    N_BLOCK,
    N_BLOCKEXPR,
    N_CATCH,
    N_CLOSURE,
    N_DEFER,
    N_DEREF,
    N_EXPRSTMT,
    N_GUARD,
    N_HANDLE,
    N_IDENT,
    N_IF,
    N_LIMIT,
    N_MATCH,
    N_MEMBER,
    N_NAMEDARG,
    N_OVER,
    N_RETURN,
    N_SET,
    N_TRY,
    N_TUPLE,
    N_UNARY,
    from syntax
];
use[buf_cstr, buf_cstr_copy, buf_mem, buf_new, cstr_at, fe_alloc, opt_on, range_is from rt];
use[
    node_a,
    node_b,
    node_c,
    node_con,
    node_d,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_set_flags,
    node_ty,
    from node
];
use[as_sym, as_ty, sym_h, sym_some, symbol from records];
use[zork_ref from sigma::zork::context];
use[msg_name, sem_err from sigma::compiler::infrastructure::sema::report];
use[profile_bit_names, profile_bits, profile_runtime_check from sigma::compiler::features::profiles::bits];
use[sf_callee_decl from sigma::compiler::features::ownership::safety];
use[eval_const, gget_G_cv from sigma::compiler::features::comptime::check];
use[assign_operator, assign_value, bind_init from sigma::compiler::features::bindings::ast];
use[closure_body, closure_captures from sigma::compiler::features::closures::ast];
use[
    block_statements,
    guard_condition,
    guard_failure,
    if_cond,
    if_else,
    if_then,
    return_value,
    from sigma::compiler::features::controlflow::ast
];
use[catch_handler, catch_operand from sigma::compiler::features::errors::ast];
use[
    apply_args,
    apply_callee,
    arraylit_elements,
    binary_lhs,
    binary_operator,
    binary_rhs,
    member_object,
    namedarg_value,
    unary_operand,
    unary_operator,
    from sigma::compiler::features::expressions::ast
];
use[func_body, func_name, func_name_len, func_params from sigma::compiler::features::functions::ast];
use[
    limit_body,
    limit_cond,
    limit_init,
    limit_step,
    over_body,
    over_from,
    over_step,
    over_to,
    from sigma::compiler::features::loops::ast
];
use[match_arms, match_scrutinee from sigma::compiler::features::match::ast];
use[node_binding from node];
use[
    ct_add_mem,
    ct_add_val,
    ct_flow,
    ct_grew,
    ct_grow_clear,
    ct_list_mem,
    ct_list_val,
    ct_mem,
    ct_reset,
    ct_scalar_ty,
    ct_store,
    ct_val,
    from sigma::compiler::features::profiles::secret
];
use[handle_arms, handle_body, harm_block from sigma::compiler::features::effects::ast];

mut G_pf_fn: i64     = 0; // the function being checked
mut G_pf_bits: i64   = 0; // its profile
mut G_pf_unsafe: i64 = 0; // depth of @unsafe { } blocks around the walk
mut G_pf_ublk: i64   = 0; // the innermost of them
mut G_pf_report: i64 = 0; // 1 on the reporting pass (constant_time runs to a fixed point first)

// no_recursion: call edges [caller, callee] of the unit's annotated functions
mut G_pf_edges: i64 = 0;
mut G_pf_nedge: i64 = 0;
mut G_pf_ecap: i64  = 0;

// ── reporting ───────────────────────────────────────────────────────────

func pf_err[code_text: cstr, n: i64, what_text: cstr, prof: i64] {
    expr mb = buf_new[128];
    buf_cstr[mb, "A "];
    profile_bit_names[mb, prof];
    buf_cstr[mb, " function cannot do this: it "];
    buf_cstr[mb, what_text];
    zork_ref["17.9.3"];
    sem_err[code_text, n, cstr_at[buf_cstr_copy[mb]]];
}

// a construct that depends on secret value v (the reporting pass only)
func ct_need_public[v: i64, at: i64, what_text: cstr] {
    if[G_pf_report == 0 || (G_pf_bits & PROF_CONSTANT_TIME) == 0 || v == 0] {
        return;
    };
    if[ct_val[v] == 1] {
        pf_err["S123", at, what_text, PROF_CONSTANT_TIME];
    };
}

// ── the body walk ───────────────────────────────────────────────────────

func pf_list[first: i64] {
    mut x: i64 = first;
    limit[x != 0] {
        pf_node[x];
        set x = node_next[x];
    };
}

func pf_is_checked_op[o: i64] return[i64] {
    return (o == T_PLUS || o == T_MINUS || o == T_STAR || o == T_CARET) as i64;
}

func pf_is_int[n: i64] return[i64] {
    expr t = node_ty[n];
    if[t == 0] {
        return 0;
    };
    return (as_ty[t].kind == TY_INT) as i64;
}

// / or % by divisor d: no check when d is a constant other than 0 and -1
func pf_div_checked[d: i64] return[i64] {
    if[eval_const[d] == 1] {
        expr v = gget_G_cv[];
        if[v != 0 && v != 0 -% 1] {
            return 0;
        };
    };
    return 1;
}

func pf_binary[n: i64] {
    expr o = binary_operator[n];
    expr l = binary_lhs[n];
    expr r = binary_rhs[n];
    pf_node[l];
    pf_node[r];
    if[G_pf_report == 0] {
        return;
    };
    expr is_int = pf_is_int[n];
    if[(G_pf_bits & PROF_NO_PANIC) != 0 && is_int == 1] {
        if[pf_is_checked_op[o] == 1 && eval_const[n] == 0] {
            pf_err[
                "S121",
                n,
                "does checked arithmetic, which traps on overflow (use +% -% *% or +| -| *|)",
                PROF_NO_PANIC,
            ];
        } elif[(o == T_SLASH || o == T_PERCENT) && pf_div_checked[r] == 1] {
            pf_err["S121", n, "divides by a value that may be 0 (or -1), which traps", PROF_NO_PANIC];
        };
    };
    if[(G_pf_bits & PROF_CONSTANT_TIME) != 0] {
        if[o == T_ANDAND || o == T_OROR || o == KW_AND || o == KW_OR] {
            ct_need_public[l, n, "short-circuits on a secret (and / or branch; use & and |)"];
            ct_need_public[r, n, "short-circuits on a secret (and / or branch; use & and |)"];
        } elif[(o == T_SLASH || o == T_PERCENT) && is_int == 1] {
            ct_need_public[l, n, "divides a secret (division time depends on its operands)"];
            ct_need_public[r, n, "divides by a secret (division time depends on its operands)"];
        } elif[pf_is_checked_op[o] == 1 && is_int == 1] {
            ct_need_public[
                l,
                n,
                "does checked arithmetic on a secret: the overflow check branches on it (use +% -% *%)",
            ];
            ct_need_public[
                r,
                n,
                "does checked arithmetic on a secret: the overflow check branches on it (use +% -% *%)",
            ];
        };
    };
}

func pf_call[n: i64] {
    expr d = sf_callee_decl[n];
    if[d == 0] {
        // a call through a function value or closure: its profile is unknown
        expr c = apply_callee[n];
        if[c != 0 && node_ty[c] != 0 && (as_ty[node_ty[c]].kind == TY_FUNC || as_ty[node_ty[c]].kind == TY_CLOSURE)] {
            if[G_pf_report == 1] {
                pf_err["S119", n, "calls through a function value, whose profile is unknown", G_pf_bits];
            };
        };
        return;
    };
    if[d == G_pf_fn && (G_pf_bits & PROF_NO_RECURSION) != 0] {
        if[G_pf_report == 1] {
            pf_err["S122", n, "calls itself", PROF_NO_RECURSION];
        };
        return;
    };
    expr have = profile_bits[d];
    if[(G_pf_bits & PROF_NO_RECURSION) != 0 && (have & PROF_NO_RECURSION) != 0 && G_pf_report == 1] {
        pf_edge[G_pf_fn, d, n];
    };
    if[G_pf_report == 0] {
        return;
    };
    mut need: i64 = G_pf_bits;
    if[(need & PROF_CONSTANT_TIME) != 0 && ct_list_val[apply_args[n]] == 0 && ct_list_mem[apply_args[n]] == 0 && pf_receiver_secret[n] == 0] {
        // a callee given only public data cannot make the caller's timing
        // depend on a secret
        set need = need & (0 -% 1 -% PROF_CONSTANT_TIME);
    };
    expr missing = need & (0 -% 1 -% have);
    if[missing == 0] {
        return;
    };
    if[G_pf_unsafe > 0] {
        // vouched for: the block is what makes the call acceptable (nit
        // needless-unsafe leaves it alone)
        node_set_flags[G_pf_ublk, node_flags[G_pf_ublk] | F_UNSAFE_USED];
        return;
    };
    expr mb = buf_new[128];
    buf_cstr[mb, "A "];
    profile_bit_names[mb, G_pf_bits];
    buf_cstr[mb, " function cannot do this: it calls '"];
    buf_mem[mb, func_name[d], func_name_len[d]];
    buf_cstr[mb, "', which does not promise "];
    profile_bit_names[mb, missing];
    buf_cstr[mb, " (give it @profile[...], or call it inside @unsafe { } if you vouch for it)"];
    zork_ref["17.9.3"];
    sem_err["S119", n, cstr_at[buf_cstr_copy[mb]]];
}

func pf_receiver_secret[n: i64] return[i64] {
    expr c = apply_callee[n];
    if[c != 0 && node_kind[c] == N_MEMBER] {
        return (ct_val[member_object[c]] == 1 || ct_mem[member_object[c]] == 1) as i64;
    };
    return 0;
}

func pf_index[n: i64] {
    expr b = apply_callee[n];
    pf_node[b];
    pf_list[apply_args[n]];
    if[G_pf_report == 0] {
        return;
    };
    expr idx = apply_args[n];
    ct_need_public[idx, n, "indexes with a secret (the address it reads depends on it)"];
    if[(G_pf_bits & PROF_NO_PANIC) == 0] {
        return;
    };
    expr bt = node_ty[b];
    if[bt == 0 || as_ty[bt].kind == TY_FUNC] {
        return;
    };
    expr bk = as_ty[bt].kind;
    if[(node_flags[n] & F_NOCHECK) != 0 || opt_on[OPT_NO_BOUNDS] == 1 || (node_flags[G_pf_fn] & F_UNCHECKED) != 0] {
        return;
    };
    if[bk == TY_ARRAY && eval_const[idx] == 1 && gget_G_cv[] >= 0 && gget_G_cv[] < as_ty[bt].b] {
        return;
    };
    if[bk == TY_ARRAY || ct_is_viewlike[bt] == 1] {
        pf_err["S121", n, "indexes without a proof that the index is in bounds (a bounds check traps)", PROF_NO_PANIC];
    };
}

// a slice or string: indexing it is bounds checked
func ct_is_viewlike[t: i64] return[i64] {
    expr k = as_ty[t].kind;
    return (k == TY_STR || k == TY_SLICE) as i64;
}

func pf_apply[n: i64] {
    expr f = node_f[n];
    if[f == AK_INDEX] {
        pf_index[n];
        return;
    };
    expr c = apply_callee[n];
    if[c != 0 && node_kind[c] != N_IDENT] {
        pf_node[c];
    };
    pf_list[apply_args[n]];
    if[f == AK_CALL] {
        pf_call[n];
        return;
    };
    if[G_pf_report == 0] {
        return;
    };
    if[f == AK_PANIC && (G_pf_bits & PROF_NO_PANIC) != 0] {
        pf_err["S121", n, "panics", PROF_NO_PANIC];
    } elif[f == AK_SLICE] {
        if[(G_pf_bits & PROF_NO_PANIC) != 0 && opt_on[OPT_NO_BOUNDS] == 0] {
            pf_err["S121", n, "slices, and the slice bounds are checked at run time", PROF_NO_PANIC];
        };
        ct_need_public[apply_args[n], n, "slices with a secret bound"];
    } elif[f == AK_ANYAS && (G_pf_bits & PROF_NO_PANIC) != 0] {
        pf_err["S121", n, "takes `any as T`, which traps on the wrong type", PROF_NO_PANIC];
    };
}

func pf_closure[n: i64] {
    if[G_pf_report == 1 && (G_pf_bits & PROF_NO_ALLOC) != 0 && closure_captures[n] != 0 && (node_flags[n] & F_STACKENV) == 0] {
        pf_err[
            "S120",
            n,
            "makes a closure whose captures go in a heap environment (pass it straight to a noescape parameter to keep it in the frame)",
            PROF_NO_ALLOC,
        ];
    };
    pf_node[closure_body[n]];
}

func pf_as[n: i64] {
    pf_node[node_a[n]];
    if[G_pf_report == 0 || (G_pf_bits & PROF_NO_PANIC) == 0] {
        return;
    };
    expr src = node_ty[node_a[n]];
    if[src != 0 && (as_ty[src].kind == TY_UNION || as_ty[src].kind == TY_ANY)] {
        pf_err["S121", n, "converts a union or any with `as`, which traps on the wrong variant", PROF_NO_PANIC];
    };
}

func pf_block[n: i64] {
    if[(node_flags[n] & F_UNSAFE) != 0] {
        expr outer    = G_pf_ublk;
        set G_pf_ublk = n;
        set G_pf_unsafe += 1;
        pf_list[block_statements[n]];
        set G_pf_unsafe -= 1;
        set G_pf_ublk = outer;
        return;
    };
    pf_list[block_statements[n]];
}

func pf_node[n: i64] {
    if[n == 0] {
        return;
    };
    expr k = node_kind[n];
    if[k == N_BLOCK] {
        pf_block[n];
    } elif[k == N_BIND] {
        pf_node[bind_init[n]];
        expr bs = node_binding[n];
        if[sym_some[bs]] {
            ct_flow[sym_h[bs], bind_init[n]];
        };
    } elif[k == N_SET || k == N_ASSIGN] {
        pf_node[node_a[n]];
        pf_node[assign_value[n]];
        expr aop = assign_operator[n];
        ct_store[node_a[n], assign_value[n], aop];
        if[G_pf_report == 1 && aop > T_ASSIGN_OFS] {
            expr bo = aop -% T_ASSIGN_OFS;
            if[(G_pf_bits & PROF_NO_PANIC) != 0 && pf_is_int[node_a[n]] == 1] {
                if[pf_is_checked_op[bo] == 1] {
                    pf_err[
                        "S121",
                        n,
                        "does checked arithmetic, which traps on overflow (use +%= -%= *%=)",
                        PROF_NO_PANIC,
                    ];
                } elif[(bo == T_SLASH || bo == T_PERCENT) && pf_div_checked[assign_value[n]] == 1] {
                    pf_err["S121", n, "divides by a value that may be 0 (or -1), which traps", PROF_NO_PANIC];
                };
            };
            if[pf_is_int[node_a[n]] == 1 && (pf_is_checked_op[bo] == 1 || bo == T_SLASH || bo == T_PERCENT)] {
                ct_need_public[node_a[n], n, "does checked or variable-time arithmetic on a secret (use +%= -%= *%=)"];
                ct_need_public[
                    assign_value[n],
                    n,
                    "does checked or variable-time arithmetic on a secret (use +%= -%= *%=)",
                ];
            };
        };
    } elif[k == N_RETURN] {
        pf_node[return_value[n]];
    } elif[k == N_IF] {
        ct_need_public[if_cond[n], n, "branches on a secret"];
        pf_node[if_cond[n]];
        pf_node[if_then[n]];
        pf_node[if_else[n]];
    } elif[k == N_GUARD] {
        ct_need_public[guard_condition[n], n, "branches on a secret"];
        pf_node[guard_condition[n]];
        pf_node[guard_failure[n]];
    } elif[k == N_LIMIT] {
        pf_node[limit_init[n]];
        ct_need_public[limit_cond[n], n, "loops on a secret condition"];
        pf_node[limit_cond[n]];
        pf_node[limit_body[n]];
        pf_node[limit_step[n]];
    } elif[k == N_OVER] {
        ct_need_public[over_from[n], n, "loops over a secret range"];
        ct_need_public[over_to[n], n, "loops over a secret range"];
        ct_need_public[over_step[n], n, "loops over a secret range"];
        pf_node[over_from[n]];
        pf_node[over_to[n]];
        pf_node[over_step[n]];
        pf_node[over_body[n]];
    } elif[k == N_MATCH] {
        ct_need_public[match_scrutinee[n], n, "matches on a secret"];
        pf_node[match_scrutinee[n]];
        mut arm: i64 = match_arms[n];
        limit[arm != 0] {
            pf_node[node_b[arm]];
            pf_node[node_c[arm]];
            set arm = node_next[arm];
        };
    } elif[k == N_CLOSURE] {
        pf_closure[n];
    } elif[k == N_ASSERT] {
        pf_node[node_a[n]];
        if[G_pf_report == 1 && opt_on[OPT_CONTRACT_OFF] == 0 && (node_flags[G_pf_fn] & F_CONTRACT_OFF) == 0] {
            profile_runtime_check[n, "a refinement checked at run time"];
        };
    } elif[k == N_AS] {
        pf_as[n];
    } elif[k == N_EXPRSTMT || k == N_DEFER || k == N_ADDR || k == N_DEREF || k == N_TRY || k == N_BLOCKEXPR] {
        pf_node[node_a[n]];
        if[k == N_DEREF] {
            ct_need_public[node_a[n], n, "loads through a secret address"];
        };
    } elif[k == N_MEMBER] {
        if[node_f[n] == AK_FIELD || node_f[n] == AK_LEN || node_f[n] == AK_OPCALL] {
            pf_node[member_object[n]];
        };
    } elif[k == N_UNARY] {
        pf_node[unary_operand[n]];
        if[G_pf_report == 1 && unary_operator[n] == T_MINUS && pf_is_int[n] == 1] {
            if[(G_pf_bits & PROF_NO_PANIC) != 0 && eval_const[n] == 0] {
                pf_err["S121", n, "negates with a check, which traps on overflow (use -% x)", PROF_NO_PANIC];
            };
            ct_need_public[unary_operand[n], n, "negates a secret with an overflow check (use -% x)"];
        };
    } elif[k == N_BINARY] {
        pf_binary[n];
    } elif[k == N_HANDLE] {
        // the arms' environments live in the frame (book 17.9.5)
        pf_node[handle_body[n]];
        mut h: i64 = handle_arms[n];
        limit[h != 0] {
            pf_node[harm_block[h]];
            set h = node_next[h];
        };
    } elif[k == N_CATCH] {
        pf_node[catch_operand[n]];
        pf_node[catch_handler[n]];
    } elif[k == N_TUPLE || k == N_ARRAYLIT] {
        pf_list[arraylit_elements[n]];
    } elif[k == N_NAMEDARG] {
        pf_node[namedarg_value[n]];
    } elif[k == N_APPLY] {
        pf_apply[n];
    };
}

// ── no_recursion: the unit's call graph ─────────────────────────────────

func pf_edge[src: i64, dst: i64, at: i64] {
    @unsafe {
        if[G_pf_nedge == G_pf_ecap] {
            expr nc    = G_pf_ecap *% 2 +% 64;
            expr ne    = fe_alloc[nc *% 24];
            mut i: i64 = 0;
            limit[i < G_pf_nedge *% 3][i +%= 1] {
                set deref[bitcast[ne +% i *% 8, rawptr], i64] = deref[bitcast[G_pf_edges +% i *% 8, rawptr], i64];
            };
            set G_pf_edges = ne;
            set G_pf_ecap  = nc;
        };
        expr e                                   = G_pf_edges +% G_pf_nedge *% 24;
        set deref[bitcast[e, rawptr], i64]       = src;
        set deref[bitcast[e +% 8, rawptr], i64]  = dst;
        set deref[bitcast[e +% 16, rawptr], i64] = at;
        set G_pf_nedge += 1;
    };
}

func pf_edge_at[i: i64, w: i64] return[i64] {
    @unsafe {
        return deref[bitcast[G_pf_edges +% i *% 24 +% w *% 8, rawptr], i64];
    };
}

// is `to` reachable from `from` along the edges (visited marks in seen[])?
func pf_reaches[src: i64, target: i64, seen: i64, depth: i64] return[i64] {
    if[depth > 4096] {
        return 0;
    };
    mut i: i64 = 0;
    limit[i < G_pf_nedge][i +%= 1] {
        if[pf_edge_at[i, 0] == src] {
            expr dst = pf_edge_at[i, 1];
            if[dst == target] {
                return 1;
            };
            @unsafe {
                if[deref[bitcast[seen +% i *% 8, rawptr], i64] == 0] {
                    set deref[bitcast[seen +% i *% 8, rawptr], i64] = 1;
                    if[pf_reaches[dst, target, seen, depth +% 1] == 1] {
                        return 1;
                    };
                };
            };
        };
    };
    return 0;
}

// after every body of the unit is checked: S122 on each call that closes a
// cycle among functions that promised no_recursion
export func profile_check_cycles[] {
    if[G_pf_nedge == 0] {
        return;
    };
    mut i: i64 = 0;
    limit[i < G_pf_nedge][i +%= 1] {
        expr src  = pf_edge_at[i, 0];
        expr dst  = pf_edge_at[i, 1];
        expr seen = fe_alloc[G_pf_nedge *% 8 +% 8];
        if[pf_reaches[dst, src, seen, 0] == 1] {
            zork_ref["17.9.3"];
            sem_err[
                "S122",
                pf_edge_at[i, 2],
                msg_name[
                    "A no_recursion function cannot do this: calling '",
                    func_name[dst],
                    func_name_len[dst],
                    "' closes a call cycle back to this function",
                ],
            ];
        };
    };
    set G_pf_nedge = 0;
}

// ── a function ──────────────────────────────────────────────────────────

func ct_seed[fn: i64] {
    ct_reset[];
    if[(G_pf_bits & PROF_CONSTANT_TIME) == 0] {
        return;
    };
    mut p: i64 = func_params[fn];
    limit[p != 0] {
        expr ps = node_e[p];
        if[ps != 0 && ct_named_public[fn, node_a[p], node_b[p]] == 0] {
            if[ct_scalar_ty[node_ty[p]] == 1] {
                ct_add_val[ps];
            } else {
                ct_add_mem[ps];
            };
        };
        set p = node_next[p];
    };
    ct_grow_clear[];
}

// is parameter name p[0, n) in a public[...] of fn's @profile clauses?
func ct_named_public[fn: i64, p: i64, n: i64] return[i64] {
    mut c: i64 = node_con[fn];
    limit[c != 0] {
        if[range_is[node_a[c], node_b[c], "profile"] == 1] {
            mut x: i64 = node_c[c];
            limit[x != 0] {
                if[range_is[node_a[x], node_b[x], "public"] == 1] {
                    mut q: i64 = node_d[x];
                    limit[q != 0] {
                        if[node_b[q] == n && ct_same[node_a[q], p, n] == 1] {
                            return 1;
                        };
                        set q = node_next[q];
                    };
                };
                set x = node_next[x];
            };
        };
        set c = node_next[c];
    };
    return 0;
}

func ct_same[a: i64, b: i64, n: i64] return[i64] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < n][i +%= 1] {
            if[deref[bitcast[a +% i, rawptr], u8] != deref[bitcast[b +% i, rawptr], u8]] {
                return 0;
            };
        };
    };
    return 1;
}

// check one function's body against its profile (after its type check)
export func profile_check_fn[fn: i64] {
    expr bits = profile_bits[fn];
    if[bits == 0] {
        return;
    };
    expr body = func_body[fn];
    if[body == 0] {
        return;
    };
    set G_pf_fn     = fn;
    set G_pf_bits   = bits;
    set G_pf_unsafe = 0;
    if[(bits & PROF_NO_PANIC) != 0 && opt_on[OPT_CONTRACT_OFF] == 0 && (node_flags[fn] & F_CONTRACT_OFF) == 0] {
        mut c: i64 = node_con[fn];
        limit[c != 0] {
            if[range_is[node_a[c], node_b[c], "pre"] == 1 || range_is[node_a[c], node_b[c], "post"] == 1] {
                set G_pf_report = 1;
                pf_err[
                    "S121",
                    c,
                    "has a contract, which is checked at run time and traps when it fails (`@unsafe contract_off`, or a refinement the caller proves)",
                    PROF_NO_PANIC,
                ];
            };
            set c = node_next[c];
        };
    };
    ct_seed[fn];
    if[(bits & PROF_CONSTANT_TIME) != 0] {
        // secrecy to a fixed point: each pass may only add secrets
        set G_pf_report = 0;
        mut rounds: i64 = 0;
        limit[rounds < 64][rounds +%= 1] {
            ct_grow_clear[];
            pf_node[body];
            if[ct_grew[] == 0] {
                break;
            };
        };
    };
    set G_pf_report = 1;
    pf_node[body];
    set G_pf_report = 0;
    set G_pf_fn     = 0;
}
