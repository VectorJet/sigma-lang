/*
 * features/match/check — match on integers, chars, bools and unions.
 *
 * Arm bodies, variant patterns and their payload bindings, and the warning for a
 * capitalized binding that reads like a constant.
 */

use[AK_VARIANT, F_PATH, F_RAW, SK_LOCAL, TN_NULL, TY_BOOL, TY_ERROR, TY_NULL, TY_TUPLE, TY_UNION, TY_VOID from defs];
use[
    N_APPLY,
    N_BLOCK,
    N_BREAK,
    N_CONTINUE,
    N_GUARD,
    N_HALT,
    N_IDENT,
    N_IF,
    N_MATCH,
    N_MEMBER,
    N_NAMEDARG,
    N_NULL,
    N_RANGE,
    N_RETURN,
    N_SET,
    N_TUPLE,
    N_TYPEUNION,
    N_WILD,
    from syntax
];
use[buf_cstr, buf_cstr_copy, buf_data, buf_len, buf_mem, buf_new, byte_at, cstr_at, fe_alloc, range_is from rt];
use[
    node_a,
    node_b,
    node_c,
    node_e,
    node_flags,
    node_kind,
    node_next,
    node_set_binding,
    node_set_e,
    node_set_f,
    node_set_flags,
    node_set_ty,
    node_set_variant,
    from node
];
use[as_sym, as_ty, as_variant, sym_some from records];
use[zork_actual, zork_reason, zork_ref from sigma::zork::context];
use[assignable, ty_name, ty_named, ty_void from sigma::compiler::infrastructure::types::database];
use[union_find_named, union_find_type from sigma::compiler::infrastructure::types::unions];
use[lookup, scope_mark, scope_reset from sigma::compiler::infrastructure::types::scope];
use[check_block, check_stmt from sigma::compiler::infrastructure::sema::statements];
use[msg_name, msg_types, sem_actual, sem_err, sem_types, sem_warn from sigma::compiler::infrastructure::sema::report];
use[fold_type_match from sigma::compiler::meta::ladder::match];
use[is_typeof_node from sigma::compiler::meta::ladder::typeof];
use[gbind_find from sigma::compiler::features::generics::check];
use[resolve_type from sigma::compiler::features::types::check];
use[check_value, gget_G_fn_mark, is_type_expr, set_ty from sigma::compiler::features::expressions::check];
use[block_terminates, check_cond from sigma::compiler::features::controlflow::check];
use[new_local from sigma::compiler::features::bindings::check];
use[
    apply_args,
    apply_callee,
    ident_name,
    ident_name_len,
    namedarg_value,
    range_hi,
    range_lo,
    from sigma::compiler::features::expressions::ast
];
use[match_arms, match_scrutinee from sigma::compiler::features::match::ast];
use[typeunion_member from sigma::compiler::features::types::ast];

// match on an integer/char/bool (unions are book ch. 12, B5)
export func check_match[s: i64, want: i64, is_value: i64] return[i64] {
    if[is_typeof_node[match_scrutinee[s]] == 1] {
        return fold_type_match[s, want, is_value];
    };
    expr st = check_value[match_scrutinee[s], 0];
    if[as_ty[st].kind == TY_UNION] {
        return check_match_union[s, st, want, is_value];
    };
    mut result: i64      = 0;
    mut has_default: i64 = 0;
    mut narm: i64        = 0;
    mut arm: i64         = match_arms[s];
    limit[arm != 0] {
        set narm += 1;
        expr mark = scope_mark[];
        expr pat  = node_a[arm];
        expr pk   = node_kind[pat];
        if[pk == N_WILD] {
            set has_default = 1;
        } elif[pk == N_RANGE] {
            if[range_lo[pat] != 0] {
                check_value[range_lo[pat], st];
            };
            if[range_hi[pat] != 0] {
                check_value[range_hi[pat], st];
            };
        } elif[pk == N_IDENT && !sym_some[lookup[node_a[pat], node_b[pat], gget_G_fn_mark[]]]] {
            // a binding pattern: names the scrutinee
            expr bs = new_local[SK_LOCAL, cstr_at[ident_name[pat]], ident_name_len[pat], st, pat, 0];
            node_set_binding[pat, bs];
            set bs.because = pat;
            node_set_ty[pat, st];
            node_set_flags[pat, node_flags[pat] | F_RAW];
            if[node_b[arm] == 0] {
                set has_default = 1;
            };
        } elif[pk == N_TUPLE && as_ty[st].kind == TY_TUPLE] {
            // (p1, p2, ...): each element a pattern for its slot
            if[check_tuple_pattern[pat, st] == 1 && node_b[arm] == 0] {
                set has_default = 1;
            };
        } elif[pk == N_TYPEUNION] {
            mut alt: i64 = typeunion_member[pat];
            limit[alt != 0] {
                check_value[alt, st];
                set alt = node_next[alt];
            };
        } else {
            expr pt = check_value[pat, st];
            if[assignable[pt, st] == 0 && as_ty[pt].kind != TY_ERROR && as_ty[st].kind != TY_ERROR] {
                sem_types[st, pt];
                zork_reason["pattern-mismatch"];
                sem_err[
                    "S006",
                    pat,
                    msg_types["Pattern of type ", pt, " cannot match a value of type ", st, ""],
                ];
            };
        };
        if[node_b[arm] != 0] {
            check_cond[node_b[arm]];
        };
        set result = check_arm_body[node_c[arm], want, result, is_value];
        scope_reset[mark];
        set arm = node_next[arm];
    };
    if[narm == 0] {
        sem_err["S016", s, "Empty match statement"];
    };
    warn_match_arms[s];
    if[has_default == 0 && as_ty[st].kind != TY_BOOL && as_ty[st].kind != TY_ERROR] {
        sem_err["S041", s, "Non-exhaustive match: add a _ arm"];
    };
    node_set_e[s, st];
    if[result == 0] {
        set result = ty_void[];
    };
    return set_ty[s, result];
}

// a tuple pattern against a tuple type (book 10.9.1): every element is a
// pattern for its slot (wildcard, binding, constant, range, or a nested
// tuple). Returns 1 when it matches every value (only wildcards/bindings).
export func check_tuple_pattern[pat: i64, st: i64] return[i64] {
    mut all: i64 = 1;
    mut x: i64   = node_a[pat];
    mut m: i64   = as_ty[st].a;
    mut nx: i64  = 0;
    mut nm: i64  = 0;
    mut c: i64   = x;
    limit[c != 0] {
        set nx += 1;
        set c = node_next[c];
    };
    set c = m;
    limit[c != 0] {
        set nm += 1;
        set c = as_ty[c].b;
    };
    if[nx != nm] {
        sem_actual[st];
        zork_reason["tuple-pattern-arity"];
        sem_err[
            "S006",
            pat,
            msg_types[
                "This tuple pattern has the wrong number of elements for ",
                st,
                "",
                ty_void[],
                "",
            ],
        ];
        return 0;
    };
    limit[x != 0 && m != 0] {
        expr mt = as_ty[m].a;
        expr xk = node_kind[x];
        if[xk == N_WILD || (xk == N_IDENT && range_is[ident_name[x], ident_name_len[x], "_"] == 1)] {
            node_set_ty[x, mt];
            node_set_flags[x, node_flags[x] | F_RAW];
        } elif[xk == N_IDENT && !sym_some[lookup[node_a[x], node_b[x], gget_G_fn_mark[]]]] {
            // a binding: the slot's value
            expr bs = new_local[SK_LOCAL, cstr_at[ident_name[x]], ident_name_len[x], mt, x, 0];
            node_set_binding[x, bs];
            node_set_ty[x, mt];
            node_set_flags[x, node_flags[x] | F_RAW];
        } elif[xk == N_TUPLE && as_ty[mt].kind == TY_TUPLE] {
            if[check_tuple_pattern[x, mt] == 0] {
                set all = 0;
            };
        } elif[xk == N_RANGE] {
            set all = 0;
            if[range_lo[x] != 0] {
                check_value[range_lo[x], mt];
            };
            if[range_hi[x] != 0] {
                check_value[range_hi[x], mt];
            };
        } else {
            set all = 0;
            expr pt = check_value[x, mt];
            if[assignable[pt, mt] == 0 && as_ty[pt].kind != TY_ERROR && as_ty[mt].kind != TY_ERROR] {
                sem_types[mt, pt];
                zork_reason["pattern-mismatch"];
                sem_err[
                    "S006",
                    x,
                    msg_types["Pattern of type ", pt, " cannot match a slot of type ", mt, ""],
                ];
            };
        };
        set x = node_next[x];
        set m = as_ty[m].b;
    };
    return all;
}

// arguments of a variant constructor against its payload
export func check_variant_args[n: i64, v: i64, ut: i64] return[i64] {
    node_set_f[n, AK_VARIANT];
    node_set_e[n, v];
    expr pay  = as_variant[v].payload;
    expr args = apply_args[n];
    if[pay == 0] {
        if[args != 0] {
            sem_err[
                "S008",
                n,
                msg_name[
                    "Variant '",
                    as_variant[v].name,
                    as_variant[v].len,
                    "' carries no payload",
                ],
            ];
        };
        return set_ty[n, ut];
    };
    if[as_ty[pay].kind == TY_TUPLE] {
        mut m: i64 = as_ty[pay].a;
        mut a: i64 = args;
        limit[m != 0 && a != 0] {
            mut av: i64 = a;
            if[node_kind[a] == N_NAMEDARG] {
                set av = namedarg_value[a];
            };
            expr at = check_value[av, as_ty[m].a];
            if[assignable[at, as_ty[m].a] == 0] {
                sem_types[as_ty[m].a, at];
                zork_reason["match-payload"];
                sem_err[
                    "S007",
                    av,
                    msg_types[
                        "Payload of type ",
                        at,
                        " where ",
                        as_ty[m].a,
                        " is expected",
                    ],
                ];
            };
            set m = as_ty[m].b;
            set a = node_next[a];
        };
        if[m != 0 || a != 0] {
            sem_err["S008", n, "Wrong number of payload values for this variant"];
        };
        return set_ty[n, ut];
    };
    if[args == 0 || node_next[args] != 0] {
        sem_err["S008", n, "This variant takes exactly one payload value"];
        return set_ty[n, ut];
    };
    expr at = check_value[args, pay];
    if[assignable[at, pay] == 0] {
        sem_types[pay, at];
        zork_reason["match-payload"];
        sem_err[
            "S007",
            args,
            msg_types["Payload of type ", at, " where ", pay, " is expected"],
        ];
    };
    return set_ty[n, ut];
}

// the variant a pattern names, or 0: a variant name (Red, Ok[v]) or a
// variant's type (i64, str, null, i64[n])
export func pattern_variant[st: i64, pat: i64] return[i64] {
    mut head: i64 = pat;
    if[node_kind[pat] == N_APPLY] {
        set head = apply_callee[pat];
    };
    if[node_kind[head] == N_NULL] {
        return union_find_type[st, ty_named[TN_NULL]];
    };
    if[node_kind[head] == N_MEMBER && (node_kind[node_a[head]] == N_IDENT || (node_kind[node_a[head]] == N_MEMBER && (node_flags[node_a[head]] & F_PATH) != 0))] {
        // Color.Red, or mod::Color.Red from another module, as a pattern
        return union_find_named[st, node_b[head], node_c[head]];
    };
    if[node_kind[head] == N_APPLY && as_ty[st].c == 0 && is_type_expr[head] == 1] {
        // ptr[T][p]: a variant named by a constructed type
        return union_find_type[st, resolve_type[head]];
    };
    if[node_kind[head] != N_IDENT] {
        return 0;
    };
    expr byname = union_find_named[st, node_a[head], node_b[head]];
    if[byname != 0] {
        return byname;
    };
    if[as_ty[st].c == 0 && (is_type_expr[head] == 1 || gbind_find[node_a[head], node_b[head]] != 0)] {
        expr pt    = resolve_type[head];
        mut v: i64 = as_ty[st].a;
        limit[v != 0] {
            if[as_variant[v].payload == pt] {
                return v;
            };
            set v = as_variant[v].next;
        };
    };
    return 0;
}

// The exhaustiveness bitmap is indexed by VORD, not VIDX: aliases share a
// tag but retain distinct declaration-order slots.
private @unsafe func variant_seen[seen: i64, v: i64] return[i64] {
    @unsafe {
        return deref[bitcast[seen +% as_variant[v].ordinal *% 8, rawptr], i64];
    };
}

private @unsafe func mark_variant_seen[seen: i64, v: i64] {
    @unsafe {
        set deref[bitcast[seen +% as_variant[v].ordinal *% 8, rawptr], i64] = 1;
    };
}

private @unsafe func mark_variant_aliases[st: i64, v: i64, seen: i64] {
    mut alias: i64 = as_ty[st].a;
    limit[alias != 0] {
        if[as_variant[alias].discriminant == as_variant[v].discriminant] {
            mark_variant_seen[seen, alias];
        };
        set alias = as_variant[alias].next;
    };
}

export func check_match_union[s: i64, st: i64, want: i64, is_value: i64] return[i64] {
    @unsafe {
        mut result: i64      = 0;
        mut has_default: i64 = 0;
        expr seen            = fe_alloc[as_ty[st].b *% 8 +% 8];
        mut arm: i64         = match_arms[s];
        if[arm == 0] {
            sem_err["S016", s, "Empty match statement"];
        };
        expr scrut = match_scrutinee[s];
        limit[arm != 0] {
            expr mark = scope_mark[];
            expr pat  = node_a[arm];
            expr pk   = node_kind[pat];
            if[pk == N_WILD] {
                set has_default = 1;
            } else {
                expr v = pattern_variant[st, pat];
                if[v == 0] {
                    if[pk == N_IDENT && node_b[arm] == 0 && !sym_some[lookup[node_a[pat], node_b[pat], gget_G_fn_mark[]]]] {
                        /*
                         * a catch-all binding. When the earlier arms leave one
                         * variant with a payload, it binds that payload
                         * (book 12.5): null => ..., v => (v is the T of T | null).
                         * Only a structural union (no enum store, errset or result
                         * behind it) narrows: a nominal enum binding stays the enum.
                         */
                        mut only: i64 = 0;
                        if[as_ty[st].c == 0] {
                            set only = only_unseen_variant[st, seen];
                        };
                        if[only != 0 && as_variant[only].payload != 0 && as_ty[as_variant[only].payload].kind != TY_NULL && as_ty[as_variant[only].payload].kind != TY_TUPLE] {
                            expr pt = as_variant[only].payload;
                            expr bs = new_local[SK_LOCAL, cstr_at[ident_name[pat]], ident_name_len[pat], pt, pat, 0];
                            node_set_binding[pat, bs];
                            set bs.because = pat;
                            node_set_variant[pat, only];
                        } else {
                            // the whole union
                            expr bs = new_local[SK_LOCAL, cstr_at[ident_name[pat]], ident_name_len[pat], st, pat, 0];
                            node_set_binding[pat, bs];
                            set bs.because = pat;
                            node_set_flags[pat, node_flags[pat] | F_RAW];
                        };
                        set has_default = 1;
                    } else {
                        sem_err[
                            "S041",
                            pat,
                            msg_types["This pattern names no variant of ", st, "", ty_void[], ""],
                        ];
                    };
                } else {
                    node_set_variant[pat, v];
                    if[variant_seen[seen, v] == 1 && node_b[arm] == 0] {
                        sem_err["S042", pat, "Duplicate variant arm in match"];
                    };
                    if[node_b[arm] == 0] {
                        mark_variant_aliases[st, v, seen];
                    };
                    bind_variant_payload[pat, v, scrut];
                };
            };
            if[node_b[arm] != 0] {
                check_cond[node_b[arm]];
            };
            set result = check_arm_body[node_c[arm], want, result, is_value];
            scope_reset[mark];
            set arm = node_next[arm];
        };
        warn_match_arms[s];
        if[has_default == 0] {
            // exhaustiveness (S041): every variant needs an arm
            expr mb          = buf_new[64];
            mut missing: i64 = 0;
            mut v: i64       = as_ty[st].a;
            limit[v != 0] {
                if[variant_seen[seen, v] == 0] {
                    if[missing > 0] {
                        buf_cstr[mb, ", "];
                    };
                    if[as_variant[v].name != 0] {
                        buf_mem[
                            mb,
                            as_variant[v].name,
                            as_variant[v].len,
                        ];
                    } else {
                        buf_cstr[mb, ty_name[as_variant[v].payload]];
                    };
                    set missing += 1;
                };
                set v = as_variant[v].next;
            };
            if[missing > 0] {
                expr m2 = buf_new[96];
                buf_cstr[m2, "Non-exhaustive match: missing variants: "];
                buf_mem[m2, buf_data[mb], buf_len[mb]];
                sem_err["S041", s, cstr_at[buf_cstr_copy[m2]]];
            };
        };
        node_set_e[s, st];
        if[result == 0] {
            set result = ty_void[];
        };
        return set_ty[s, result];
    };
}

// the one variant of union st no earlier arm has matched (seen is indexed
// by VORD; aliases of a variant share its VIDX), or 0 when none or several
export func only_unseen_variant[st: i64, seen: i64] return[i64] {
    @unsafe {
        mut only: i64 = 0;
        mut v: i64    = as_ty[st].a;
        limit[v != 0] {
            if[variant_seen[seen, v] == 0] {
                if[only == 0] {
                    set only = v;
                } elif[as_variant[only].discriminant != as_variant[v].discriminant] {
                    return 0;
                };
            };
            set v = as_variant[v].next;
        };
        return only;
    };
}

// the payload bindings of a variant pattern: T[n] / Ok[v] / Node[a, b];
// a bare type pattern (i64 =>) rebinds the scrutinee's own name to the
// payload snapshot (book 12.5)
export func bind_variant_payload[pat: i64, v: i64, scrut: i64] {
    expr pay = as_variant[v].payload;
    if[node_kind[pat] == N_APPLY] {
        mut a: i64 = apply_args[pat];
        if[pay == 0] {
            if[a != 0] {
                sem_err["S008", pat, "This variant carries no payload to bind"];
            };
            return;
        };
        if[as_ty[pay].kind == TY_TUPLE] {
            mut m: i64 = as_ty[pay].a;
            limit[a != 0 && m != 0] {
                bind_one[a, as_ty[m].a];
                set a = node_next[a];
                set m = as_ty[m].b;
            };
            return;
        };
        if[a != 0] {
            bind_one[a, pay];
        };
        return;
    };
    if[pay != 0 && as_variant[v].name == 0 && node_kind[scrut] == N_IDENT] {
        // i64 => : the scrutinee's name now means the payload
        expr bs = new_local[SK_LOCAL, cstr_at[ident_name[scrut]], ident_name_len[scrut], pay, pat, 0];
        node_set_binding[pat, bs];
        set bs.because = pat;
    };
}

export func bind_one[a: i64, t: i64] {
    if[node_kind[a] == N_WILD] {
        return;
    };
    if[node_kind[a] != N_IDENT] {
        zork_reason["payload-binding"];
        sem_err["S006", a, "A payload binding must be a name or _"];
        return;
    };
    expr bs = new_local[SK_LOCAL, cstr_at[node_a[a]], node_b[a], t, a, 0];
    node_set_binding[a, bs];
    set bs.because = a;
    node_set_ty[a, t];
}

// W039: a bare identifier pattern binds (book 10.9.1), so a misspelled
// constant matches everything. Warn on an ALL-CAPS binding, which reads
// as a constant, and on any arm after an unguarded catch-all.
export func warn_match_arms[s: i64] {
    mut arm: i64      = match_arms[s];
    mut catchall: i64 = 0;
    limit[arm != 0] {
        expr pat = node_a[arm];
        if[catchall != 0] {
            if[node_kind[catchall] == N_WILD] {
                zork_actual["the earlier _ arm"];
                sem_warn[
                    "W039",
                    pat,
                    "This arm is unreachable: an earlier _ arm matches everything",
                ];
            } else {
                zork_actual[msg_name[
                    "the earlier binding '",
                    node_a[catchall],
                    node_b[catchall],
                    "'",
                ]];
                sem_warn[
                    "W039",
                    pat,
                    msg_name[
                        "This arm is unreachable: the earlier pattern '",
                        node_a[catchall],
                        node_b[catchall],
                        "' is a binding that matches everything",
                    ],
                ];
            };
            return;
        };
        mut binds: i64 = 0;
        if[node_kind[pat] == N_IDENT && (node_flags[pat] & F_RAW) != 0 && node_e[pat] != 0] {
            set binds = 1;
        };
        if[binds == 1 && name_is_caps[node_a[pat], node_b[pat]] == 1] {
            sem_warn[
                "W039",
                pat,
                msg_name[
                    "Pattern '",
                    node_a[pat],
                    node_b[pat],
                    "' binds a new name: no constant of that name is in scope",
                ],
            ];
        };
        if[node_b[arm] == 0 && (node_kind[pat] == N_WILD || binds == 1)] {
            set catchall = pat;
        };
        set arm = node_next[arm];
    };
}

/*
 * one match arm's body; returns the match's type so far. A match used
 * as a value needs a value from every arm that does not leave: a block
 * or an `if` is a statement (book 10.7, 10.12), so it is S006 there
 * rather than an arm with no value in it
 */
export func check_arm_body[body: i64, want: i64, result: i64, is_value: i64] return[i64] {
    expr bk        = node_kind[body];
    mut needs: i64 = 0;
    if[is_value == 1 && ((want != 0 && as_ty[want].kind != TY_VOID) || (result != 0 && as_ty[result].kind != TY_VOID))] {
        set needs = 1;
    };
    if[bk == N_BLOCK] {
        check_block[body];
        if[needs == 1 && block_terminates[body] == 0] {
            zork_ref["10.12"];
            zork_reason["match-arm-no-value"];
            sem_err[
                "S006",
                body,
                "A block arm yields no value: blocks are statements; write the value as the arm's expression",
            ];
        };
        return result;
    };
    if[bk == N_RETURN || bk == N_BREAK || bk == N_CONTINUE || bk == N_HALT || bk == N_GUARD] {
        check_stmt[body];
        if[bk == N_GUARD && needs == 1] {
            zork_reason["match-arm-no-value"];
            sem_err["S006", body, "A guard statement does not produce a match-arm value"];
        };
        return result;
    };
    if[bk == N_SET] {
        check_stmt[body];
        if[needs == 1] {
            zork_reason["match-arm-no-value"];
            sem_err["S006", body, "A statement arm yields no value where the match needs one"];
        };
        return result;
    };
    if[bk == N_MATCH && is_value == 0] {
        // a match arm of a match statement is a statement too
        check_match[body, 0, 0];
        return result;
    };
    mut w: i64 = want;
    if[w == 0 && result != 0] {
        set w = result;
    };
    expr bt = check_value[body, w];
    if[is_value == 0 || as_ty[bt].kind == TY_ERROR] {
        return result;
    };
    if[as_ty[bt].kind == TY_VOID && needs == 1] {
        if[bk == N_IF] {
            zork_ref["10.7"];
            zork_reason["match-arm-no-value"];
            sem_err[
                "S006",
                body,
                "An if arm yields no value: if is a statement; use a nested match or a mut binding",
            ];
        } else {
            zork_reason["match-arm-no-value"];
            sem_err["S006", body, "This match arm yields no value where the match needs one"];
        };
        return result;
    };
    if[result == 0] {
        return bt;
    };
    if[as_ty[result].kind == TY_VOID && as_ty[bt].kind != TY_VOID] {
        sem_actual[bt];
        zork_reason["match-arm-no-value"];
        sem_err[
            "S006",
            body,
            msg_types[
                "Match arm of type ",
                bt,
                " after an arm with no value (an if or a block is a statement, book 10.7)",
                ty_void[],
                "",
            ],
        ];
        return result;
    };
    if[assignable[bt, result] == 0] {
        sem_types[result, bt];
        sem_err[
            "S006",
            body,
            msg_types["Match arm of type ", bt, " where ", result, " is expected"],
        ];
    };
    return result;
}

// an identifier with an upper-case letter and no lower-case one (K_A, X)
export func name_is_caps[p: i64, n: i64] return[i64] {
    mut upper: i64 = 0;
    mut i: i64     = 0;
    limit[i < n][i +%= 1] {
        expr c = byte_at[p, i];
        if[c >= 97 && c <= 122] {
            return 0;
        };
        if[c >= 65 && c <= 90] {
            set upper = 1;
        };
    };
    return upper;
}
