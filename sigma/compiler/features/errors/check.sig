// features/errors/check — error propagation (book 23.5).
//
//   e?   e catch[default]   e catch[e] { handler }   e catch[Variant => v, ...]

use[F_EXPORT, F_PUBLIC, SK_LOCAL, TN_NULL, TY_ERROR, TY_INT, TY_UNION from defs];
use[N_ARM, N_BREAK, N_CONTINUE, N_GUARD, N_HALT, N_IDENT, N_RETURN, N_WILD from syntax];
use[cstr_at, fe_alloc from rt];
use[node_flags, node_kind, node_next, node_set_binding, node_set_e, node_set_variant, node_src, node_ty from node];
use[as_ty, as_variant from records];
use[zork_source_path, zork_source_valid from sigma::zork::sources];
use[zork_reason, zork_ref from sigma::zork::context];
use[script_path from sigma::compiler::features::script::script];
use[assignable, ty_error, ty_named, ty_void from sigma::compiler::infrastructure::types::database];
use[is_infer_set, ty_is_result, ty_union_of, union_find_type from sigma::compiler::infrastructure::types::unions];
use[scope_mark, scope_reset from sigma::compiler::infrastructure::types::scope];
use[check_stmt, gget_G_fn_ret, gget_G_onerror, onerror_leaves from sigma::compiler::infrastructure::sema::statements];
use[msg_types, sem_err, sem_types, sem_warn from sigma::compiler::infrastructure::sema::report];
use[list_append_ty from sigma::compiler::features::types::check];
use[check_value, set_ty from sigma::compiler::features::expressions::check];
use[pattern_variant from sigma::compiler::core::hooks];
use[check_value_block from sigma::compiler::features::controlflow::check];
use[new_local from sigma::compiler::features::bindings::check];
use[catch_binding, catch_handler, catch_operand, try_operand from sigma::compiler::features::errors::ast];
use[ident_name, ident_name_len from sigma::compiler::features::expressions::ast];
use[arm_body, arm_pattern from sigma::compiler::features::match::ast];

// e? (book 23.5): the Ok payload, or return the error from this function;
// on T | null, the T, or return null
export func check_try[n: i64] return[i64] {
    if[gget_G_onerror[] == 1] {
        onerror_leaves[n, "use ?"];
    };
    expr t = check_value[try_operand[n], 0];
    if[as_ty[t].kind == TY_ERROR] {
        return set_ty[n, t];
    };
    if[ty_is_result[t] == 1] {
        expr okt  = as_variant[as_ty[t].a].payload;
        expr errt = as_variant[as_variant[as_ty[t].a].next].payload;
        if[gget_G_fn_ret[] == 0 || ty_is_result[gget_G_fn_ret[]] == 0] {
            sem_err[
                "S090",
                n,
                msg_types[
                    "? propagates ",
                    errt,
                    " but the function does not return a Result",
                    ty_void[],
                    "",
                ],
            ];
            return set_ty[n, okt];
        };
        expr fe = as_variant[as_variant[as_ty[gget_G_fn_ret[]].a].next].payload;
        if[assignable[errt, fe] == 0] {
            sem_err[
                "S090",
                n,
                msg_types[
                    "Error type ",
                    errt,
                    " is not assignable to the function's error type ",
                    fe,
                    "",
                ],
            ];
        };
        return set_ty[n, okt];
    };
    if[as_ty[t].kind == TY_UNION && union_find_type[t, ty_named[TN_NULL]] != 0] {
        if[gget_G_fn_ret[] == 0 || as_ty[gget_G_fn_ret[]].kind != TY_UNION || union_find_type[gget_G_fn_ret[], ty_named[TN_NULL]] == 0] {
            sem_err["S090", n, "? on an optional needs a function returning an optional"];
        };
        return set_ty[n, union_non_null[t]];
    };
    sem_err[
        "S090",
        n,
        msg_types["? needs a Result or an optional, not ", t, "", ty_void[], ""],
    ];
    return set_ty[n, ty_error[]];
}

// T | null without its null: T itself, or the smaller union
export func union_non_null[t: i64] return[i64] {
    @unsafe {
        expr head  = fe_alloc[8];
        mut v: i64 = as_ty[t].a;
        limit[v != 0] {
            if[as_variant[v].payload != ty_named[TN_NULL]] {
                list_append_ty[head, as_variant[v].payload];
            };
            set v = as_variant[v].next;
        };
        return ty_union_of[deref[bitcast[head, rawptr], i64]];
    };
}

// e catch[default] / catch[e] { handler } / catch[Variant => v, ...]
// (book 23.6): the Ok payload, or the recovery value
export func check_catch[n: i64, want: i64] return[i64] {
    expr t = check_value[catch_operand[n], 0];
    if[as_ty[t].kind == TY_ERROR] {
        return set_ty[n, t];
    };
    mut okt: i64  = 0;
    mut errt: i64 = 0;
    if[ty_is_result[t] == 1] {
        set okt  = as_variant[as_ty[t].a].payload;
        set errt = as_variant[as_variant[as_ty[t].a].next].payload;
    } elif[as_ty[t].kind == TY_UNION && union_find_type[t, ty_named[TN_NULL]] != 0] {
        set okt  = union_non_null[t];
        set errt = ty_named[TN_NULL];
    } else {
        sem_err[
            "S096",
            n,
            msg_types["catch needs a Result or an optional, not ", t, "", ty_void[], ""],
        ];
        return set_ty[n, ty_error[]];
    };
    node_set_e[n, t];
    expr args = catch_binding[n];
    if[catch_handler[n] != 0] {
        // catch[e] { handler }: e binds the error; the block's value
        expr mark = scope_mark[];
        if[args != 0 && node_kind[args] == N_IDENT] {
            expr bs = new_local[SK_LOCAL, cstr_at[ident_name[args]], ident_name_len[args], errt, args, 0];
            node_set_binding[args, bs];
        };
        check_value_block[catch_handler[n], okt];
        scope_reset[mark];
        return set_ty[n, okt];
    };
    mut a: i64 = args;
    limit[a != 0] {
        if[node_kind[a] == N_ARM] {
            // Variant => value: the pattern names an error variant
            expr pat = arm_pattern[a];
            if[as_ty[errt].kind == TY_UNION] {
                expr v = pattern_variant[errt, pat];
                if[v == 0 && node_kind[pat] != N_WILD] {
                    sem_err[
                        "S041",
                        pat,
                        msg_types["No variant of ", errt, " matches this catch arm", ty_void[], ""],
                    ];
                };
                node_set_variant[pat, v];
            };
            expr body = arm_body[a];
            if[node_kind[body] == N_GUARD] {
                check_stmt[body];
                zork_reason["catch-arm-no-value"];
                sem_err["S006", body, "A guard statement does not produce a catch-arm value"];
            } elif[node_kind[body] == N_RETURN || node_kind[body] == N_HALT || node_kind[body] == N_BREAK || node_kind[body] == N_CONTINUE] {
                check_stmt[body];
            } else {
                expr bt = check_value[body, okt];
                if[assignable[bt, okt] == 0] {
                    sem_types[okt, bt];
                    sem_err[
                        "S006",
                        body,
                        msg_types["catch value of type ", bt, " where ", okt, " is expected"],
                    ];
                };
            };
        } else {
            expr dt = check_value[a, okt];
            if[assignable[dt, okt] == 0] {
                sem_types[okt, dt];
                sem_err[
                    "S006",
                    a,
                    msg_types["catch value of type ", dt, " where ", okt, " is expected"],
                ];
            };
        };
        set a = node_next[a];
    };
    node_set_e[n, t];
    return set_ty[n, okt];
}

export func count_types[l: i64] return[i64] {
    mut n: i64 = 0;
    mut x: i64 = l;
    limit[x != 0] {
        set n += 1;
        set x = as_ty[x].b;
    };
    return n;
}

// the payload type of a union's single integer variant, or 0
export func union_only_int[u: i64] return[i64] {
    mut found: i64 = 0;
    mut v: i64     = as_ty[u].a;
    limit[v != 0] {
        if[as_variant[v].payload != 0 && as_ty[as_variant[v].payload].kind == TY_INT] {
            if[found != 0] {
                return 0;
            };
            set found = as_variant[v].payload;
        };
        set v = as_variant[v].next;
    };
    return found;
}

// the inferred error set of a Result type, or 0
export func result_infer_set[t: i64] return[i64] {
    if[t == 0 || as_ty[t].kind != TY_UNION || as_ty[t].c != 1] {
        return 0;
    };
    expr ev = as_variant[as_ty[t].a].next;
    if[ev != 0 && is_infer_set[as_variant[ev].payload] == 1] {
        return as_variant[ev].payload;
    };
    return 0;
}

// after a T!_ body: an empty set is S099; public API gets W036
export func check_infer_set[fn: i64] {
    expr is = result_infer_set[node_ty[fn]];
    if[is == 0] {
        return;
    };
    if[as_ty[is].b == 0] {
        zork_ref["23.4.3"];
        sem_err["S099", fn, "This T!_ function has no error paths: declare it return[T]"];
        return;
    };
    // a .sigs module is a tool, not a library's API: its exports may keep
    // an inferred set (docs/internals/sigscript-syntax.md)
    expr sid = node_src[fn];
    if[zork_source_valid[sid] == 1 && script_path[zork_source_path[sid]] == 1] {
        return;
    };
    if[(node_flags[fn] & (F_PUBLIC | F_EXPORT)) != 0] {
        sem_warn[
            "W036",
            fn,
            "A public function with an inferred error set (T!_): pin the error type in its signature",
        ];
    };
}
