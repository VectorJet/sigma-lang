// features/bindings/check — bindings, assignment and mutability (book 6, 15.3).
//
// A binding introduces a local; `set place = v` needs a mutable place (S009).

use[
    AK_FIELD,
    AK_INDEX,
    AK_MODREF,
    F_MUT,
    MF_CALLABLE,
    PH_SEMANTIC,
    SF_MUT,
    SK_FIELD,
    SK_GLOBAL,
    SK_LOCAL,
    SK_PARAM,
    TY_ARRAY,
    TY_ERROR,
    TY_META,
    TY_NS,
    TY_NULL,
    TY_PTR,
    TY_RAWPTR,
    TY_SLICE,
    TY_SYM,
    TY_TUPLE,
    TY_TYPE,
    TY_VOID,
    T_ASSIGN_OFS,
    T_EQ,
    from defs
];
use[KW_INOUT, N_APPLY, N_DEREF, N_IDENT, N_MEMBER, N_PARAM, N_UNARY from syntax];
use[zork_fix from sigma::zork::context];
use[node_a, node_c, node_d from node];
use[cstr_addr, cstr_at from rt];
use[
    node_binding,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_pos,
    node_set_binding,
    node_set_e,
    node_set_ty,
    node_ty,
    from node
];
use[as_sym, as_ty, sym_some, symbol, ty_h from records];
use[zork_line, zork_note, zork_reason, zork_ref, zork_symbol, zork_what from sigma::zork::context];
use[
    assignable,
    ty_default,
    ty_error,
    ty_is_int,
    ty_is_numeric,
    ty_slice_is_mut,
    ty_void,
    from sigma::compiler::infrastructure::types::database
];
use[meta_member from sigma::compiler::meta::types::family];
use[local_add, sym_new from sigma::compiler::infrastructure::types::scope];
use[gget_G_nslot, gset_G_nslot from sigma::compiler::core::hooks];
use[msg_name, msg_types, sem_actual, sem_err, sem_types from sigma::compiler::infrastructure::sema::report];
use[ctx_enter_part, ctx_enter_part_named, ctx_leave from sigma::compiler::infrastructure::context::scope];
use[
    refine_assign,
    refine_binding,
    refine_binding_done,
    refinement_of,
    refsym_find,
    from sigma::compiler::features::contracts::check
];
use[gen_checking from sigma::compiler::core::hooks];
use[resolve_type from sigma::compiler::features::types::check];
use[check_expr, check_value, concretize, is_bit_op from sigma::compiler::core::hooks];
use[gget_G_fn from sigma::compiler::core::hooks];
use[sym_build, sym_simplify from sigma::compiler::features::comptime::symbolic];
use[
    bind_init,
    bind_name,
    bind_name_len,
    bind_set_type,
    bind_type,
    set_operator,
    set_place,
    set_value,
    from sigma::compiler::features::bindings::ast
];
use[
    apply_callee,
    ident_name,
    ident_name_len,
    member_name,
    member_name_len,
    from sigma::compiler::features::expressions::ast
];

export func is_place[n: i64] return[i64] {
    expr k = node_kind[n];
    if[k == N_IDENT] {
        expr s = node_binding[n];
        if[sym_some[s] && (s.kind == SK_LOCAL || s.kind == SK_PARAM || s.kind == SK_GLOBAL)] {
            return 1;
        };
        return 0;
    };
    if[k == N_MEMBER && node_f[n] == AK_FIELD] {
        return 1;
    };
    if[k == N_MEMBER && node_f[n] == AK_MODREF && node_binding[n].kind == SK_GLOBAL] {
        return 1;
    };
    if[k == N_APPLY && node_f[n] == AK_INDEX] {
        return 1;
    };
    if[k == N_DEREF] {
        return 1;
    };
    return 0;
}

// can this place be written? The silent form of check_mutable: slicing a
// mutable place gives a mut slice[T] (book 2.2.4)
export func place_is_mut[n: i64] return[i64] {
    @unsafe {
        expr k = node_kind[n];
        if[k == N_IDENT] {
            expr s = node_binding[n];
            if[!sym_some[s]] {
                return 0;
            };
            if[(s.flags & SF_MUT) != 0] {
                return 1;
            };
            return 0;
        };
        if[k == N_MEMBER && node_f[n] == AK_MODREF] {
            expr gs = node_binding[n];
            if[sym_some[gs] && (gs.flags & SF_MUT) != 0] {
                return 1;
            };
            return 0;
        };
        if[k == N_MEMBER] {
            expr f = node_binding[n];
            if[sym_some[f] && f.kind == SK_FIELD && (f.flags & SF_MUT) == 0] {
                return 0;
            };
            return 1;
        };
        if[k == N_APPLY] {
            expr bt = node_ty[apply_callee[n]];
            if[bt == 0] {
                return 0;
            };
            expr bk = deref[bitcast[bt, rawptr], i64];
            if[bk == TY_ARRAY || bk == TY_TUPLE] {
                return place_is_mut[apply_callee[n]];
            };
            if[bk == TY_SLICE] {
                return ty_slice_is_mut[bt];
            };
            if[bk == TY_PTR || bk == TY_RAWPTR] {
                return 1;
            };
            return 0;
        };
        if[k == N_DEREF] {
            return 1;
        };
        return 0;
    };
}

// is s a parameter written inout whose value is not a pointer?
func is_inout_param[s: ptr[symbol]] return[i64] {
    expr p = s.decl;
    if[s.kind != SK_PARAM || p == 0 || node_kind[p] != N_PARAM || ty_h[s.ty] == 0 || s.ty.kind == TY_PTR] {
        return 0;
    };
    expr tn = node_c[p];
    if[node_d[p] == KW_INOUT || (tn != 0 && node_kind[tn] == N_UNARY && node_a[tn] == KW_INOUT)] {
        return 1;
    };
    return 0;
}

// is the place mutable? (book 15.3) reports S009 when not
export func check_mutable[n: i64] {
    expr k = node_kind[n];
    if[k == N_IDENT] {
        expr s = node_binding[n];
        if[!sym_some[s]] {
            return;
        };
        if[(s.flags & SF_MUT) == 0] {
            zork_note[msg_name["'", ident_name[n], ident_name_len[n], "' is not declared mut."]];
            zork_symbol[cstr_at[ident_name[n]], ident_name_len[n]];
            zork_what["binding"];
            zork_reason["not-mut"];
            // for the aggregated why: what the binding is, and where
            if[ty_h[s.ty] != 0] {
                sem_actual[ty_h[s.ty]];
            };
            expr sd = s.decl;
            if[sd != 0 && node_pos[sd] != 0] {
                zork_line[node_pos[sd] >> 24];
            };
            if[is_inout_param[s] == 1] {
                // declaring it mut would only let the copy change
                zork_fix[msg_name[
                    "inout lends what a pointer points at, and a value is passed as a copy: declare '",
                    ident_name[n],
                    ident_name_len[n],
                    "' as inout ptr[T] and write through deref.",
                ]];
            };
            sem_err["S009", n, "Cannot mutate an immutable binding"];
        };
        return;
    };
    if[k == N_MEMBER && node_f[n] == AK_MODREF] {
        expr gs = node_binding[n];
        if[(gs.flags & SF_MUT) == 0] {
            zork_reason["not-mut"];
            sem_err["S009", n, "Cannot mutate an immutable binding"];
        };
        return;
    };
    if[k == N_MEMBER] {
        expr f = node_binding[n];
        if[sym_some[f] && f.kind == SK_FIELD && (f.flags & SF_MUT) == 0] {
            zork_note[msg_name[
                "field '",
                member_name[n],
                member_name_len[n],
                "' is not declared mut.",
            ]];
            zork_symbol[cstr_at[member_name[n]], member_name_len[n]];
            zork_what["field"];
            zork_reason["not-mut"];
            sem_err["S009", n, "Cannot mutate an immutable field"];
        };
        return;
    };
    if[k == N_APPLY] {
        // an element: the container must be a mutable place, or a pointer
        expr base_n = apply_callee[n];
        expr bt     = node_ty[base_n];
        if[bt != 0 && (as_ty[bt].kind == TY_ARRAY || as_ty[bt].kind == TY_TUPLE)] {
            // a tuple is immutable by default; mut opts in per slot (book 2.2.2)
            check_mutable[base_n];
        };
        if[bt != 0 && as_ty[bt].kind == TY_SLICE && ty_slice_is_mut[bt] == 0] {
            write_through_view[base_n, bt];
        };
        return;
    };
}

// S009 for `set s[i] = v` through a read-only slice[T]
func write_through_view[base_n: i64, bt: i64] {
    zork_note["a slice[T] is a read-only view."];
    zork_reason["write-through-view"];
    if[node_kind[base_n] == N_IDENT && node_e[base_n] != 0 && node_binding[base_n].kind == SK_PARAM] {
        zork_symbol[cstr_at[ident_name[base_n]], ident_name_len[base_n]];
    };
    zork_ref["2.2.4"];
    sem_err["S009", base_n, "Cannot write through a read-only slice"];
}

export func new_local[kind: i64, name_text: cstr, nlen: i64, t: i64, decl: i64, mutable: i64] return[ptr[symbol]] {
    expr name = cstr_addr[name_text];
    expr s    = sym_new[kind, name, nlen, t, decl];
    if[mutable == 1] {
        set s.flags = SF_MUT;
    };
    set s.id = gget_G_nslot[];
    gset_G_nslot[gget_G_nslot[] + (1)];
    local_add[s];
    return s;
}

// check_bind: the construct is on the sema context stack for Zork while checked
export func check_bind[s: i64] {
    expr pd = ctx_enter_part_named[PH_SEMANTIC, "the initializer of", bind_name[s], bind_name_len[s]];
    check_bind_in[s];
    ctx_leave[pd];
}

func check_bind_in[s: i64] {
    @unsafe {
        mut t: i64 = 0;
        if[bind_type[s] != 0] {
            set t = resolve_type[bind_type[s]];
        };
        if[t != 0 && as_ty[t].kind == TY_SYM] {
            // expr f: sym = formula (book 21.4): a formula, not a slot.
            // Build the formula before the binding enters scope, so a typo
            // cannot be "fixed" to a self-reference (x * y -> x * f).
            if[bind_init[s] == 0] {
                zork_reason["sym-binding"];
                sem_err["S006", s, "A sym binding needs a formula"];
                return;
            };
            expr formula = sym_simplify[sym_build[bind_init[s]]];
            expr sls     = new_local[SK_LOCAL, cstr_at[bind_name[s]], bind_name_len[s], t, s, 0];
            node_set_binding[s, sls];
            set sls.because = bind_init[s];
            set sls.value   = formula;
            return;
        };
        if[bind_type[s] != 0 && refinement_of[bind_type[s]] != 0 && gget_G_fn[] != 0] {
            refine_binding[s, refinement_of[bind_type[s]]];
        };
        if[t != 0 && as_ty[t].kind == TY_META] {
            // expr x: num = v (book 1.2 rule 3): no num slot exists; the
            // binding takes v's concrete type, which must belong to num
            expr mt = t;
            set t   = 0;
            if[bind_init[s] == 0] {
                sem_err[
                    "S086",
                    s,
                    msg_types[
                        "A ",
                        mt,
                        " binding needs an initializer: a meta-type cannot be instantiated",
                        ty_void[],
                        "",
                    ],
                ];
                set t = ty_error[];
            } elif[as_ty[mt].a == MF_CALLABLE] {
                zork_ref["1.8"];
                sem_err[
                    "S086",
                    s,
                    "A binding cannot be declared bare callable: give its concrete signature",
                ];
                set t = ty_error[];
            } else {
                expr iv  = check_value[bind_init[s], 0];
                expr ivc = ty_default[iv];
                if[deref[bitcast[iv, rawptr], i64] != ivc] {
                    concretize[bind_init[s], ivc];
                };
                if[meta_member[ivc, mt] == 0] {
                    sem_types[mt, ivc];
                    sem_err[
                        "S005",
                        bind_init[s],
                        msg_types["Initializer of type ", ivc, " is not a member of ", mt, ""],
                    ];
                };
                set t = ivc;
                bind_set_type[s, 0];
            };
        };
        if[bind_init[s] != 0] {
            expr vt = check_value[bind_init[s], t];
            if[t == 0] {
                set t = vt;
                if[as_ty[t].kind == TY_NULL] {
                    sem_err["S046", s, "Ambiguous null: give the binding a type"];
                    set t = ty_error[];
                };
                if[as_ty[t].kind == TY_VOID || as_ty[t].kind == TY_NS || (as_ty[t].kind == TY_TYPE && gen_checking[] == 0)] {
                    // (in a generator a type is a value: book 22.15.6)
                    sem_actual[vt];
                    zork_reason["bind-no-value"];
                    sem_err[
                        "S006",
                        bind_init[s],
                        msg_types["Cannot bind a value of type ", vt, "", ty_void[], ""],
                    ];
                    set t = ty_error[];
                };
            } elif[assignable[vt, t] == 0] {
                sem_types[t, vt];
                sem_err[
                    "S005",
                    bind_init[s],
                    msg_types["Initializer of type ", vt, " is not assignable to ", t, ""],
                ];
            };
        } elif[t == 0] {
            zork_reason["binding-no-init"];
            sem_err["S006", s, "A binding needs a type or an initializer"];
            set t = ty_error[];
        };
        mut m: i64 = 0;
        if[(node_flags[s] & F_MUT) != 0] {
            set m = 1;
        };
        mut why: i64 = bind_init[s];
        if[bind_type[s] != 0] {
            set why = bind_type[s];
        };
        expr ls = new_local[SK_LOCAL, cstr_at[bind_name[s]], bind_name_len[s], t, s, m];
        node_set_binding[s, ls];
        set ls.because = why;
        refine_binding_done[s];
        node_set_ty[s, t];
    };
}

// set place = v / set place op= v
// check_set: the construct is on the sema context stack for Zork while checked
export func check_set[s: i64] {
    expr pd = ctx_enter_part[PH_SEMANTIC, "the assignment"];
    check_set_in[s];
    ctx_leave[pd];
}

func check_set_in[s: i64] {
    expr place = set_place[s];
    expr pt    = check_expr[place, 0];
    if[as_ty[pt].kind == TY_ERROR] {
        check_value[set_value[s], 0];
        return;
    };
    if[is_place[place] == 0] {
        sem_err["S011", place, "The target of set must be a variable, field, or element"];
        check_value[set_value[s], 0];
        return;
    };
    check_mutable[place];
    expr vt = check_value[set_value[s], pt];
    expr o  = set_operator[s];
    if[node_kind[place] == N_IDENT && node_e[place] != 0 && refsym_find[node_e[place]] != 0] {
        refine_assign[s, place, refsym_find[node_e[place]], o];
    };
    if[o == T_EQ] {
        if[assignable[vt, pt] == 0] {
            sem_types[pt, vt];
            sem_err[
                "S011",
                set_value[s],
                msg_types["Cannot assign a value of type ", vt, " to a place of type ", pt, ""],
            ];
        };
        return;
    };
    // compound: the operator applies at the place's type
    expr base_op = o -% T_ASSIGN_OFS;
    if[is_bit_op[base_op] == 1] {
        if[ty_is_int[pt] == 0 || ty_is_int[vt] == 0] {
            sem_types[pt, vt];
            sem_err[
                "S004",
                s,
                msg_types[
                    "Bitwise compound assignment needs integers, found ",
                    pt,
                    " and ",
                    vt,
                    "",
                ],
            ];
        };
        return;
    };
    if[ty_is_numeric[pt] == 0 || ty_is_numeric[vt] == 0] {
        sem_types[pt, vt];
        sem_err[
            "S004",
            s,
            msg_types["Compound assignment needs numbers, found ", pt, " and ", vt, ""],
        ];
        return;
    };
    if[assignable[vt, pt] == 0] {
        sem_types[pt, vt];
        sem_err[
            "S011",
            set_value[s],
            msg_types["Cannot combine a value of type ", vt, " into a place of type ", pt, ""],
        ];
    };
}
