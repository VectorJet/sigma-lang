// features/closures/check — capture analysis and the rules for isolated closures.

use[
    F_ISOLATED,
    F_UNSAFE,
    SF_BYREF,
    SF_CAPTURE,
    SK_CONST,
    SK_GLOBAL,
    SK_LOCAL,
    SK_PARAM,
    TY_ERROR,
    TY_STORE,
    TY_VOID,
    from defs
];
use[N_APPLY, N_CLOSURE, N_IDENT from syntax];
use[cstr_at, fe_alloc from rt];
use[
    node_a,
    node_b,
    node_binding,
    node_c,
    node_closure_id,
    node_d,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_set_binding,
    node_set_closure_id,
    node_set_d,
    node_set_e,
    node_set_f,
    node_set_flags,
    node_set_symbol,
    node_set_ty,
    node_ty,
    from node
];
use[as_sym, as_ty, sym_h, sym_some from records];
use[ty_align, ty_closure, ty_cons, ty_error, ty_size, ty_void from sigma::compiler::infrastructure::types::database];
use[local_find, scope_mark, scope_reset from sigma::compiler::infrastructure::types::scope];
use[
    check_block_stmts,
    gget_G_defer,
    gget_G_fn_ret,
    gget_G_loop,
    gset_G_defer,
    gset_G_fn_ret,
    gset_G_loop,
    from sigma::compiler::infrastructure::sema::statements
];
use[gget_G_nslot, gset_G_nslot from sigma::compiler::infrastructure::sema::driver];
use[msg_name, node_name_is, sem_err from sigma::compiler::infrastructure::sema::report];
use[check_sendable from sigma::compiler::features::ownership::check];
use[list_append_ty, resolve_type from sigma::compiler::features::types::check];
use[
    check_value,
    gget_G_fn_mark,
    gget_G_isolated,
    gset_G_fn_mark,
    gset_G_isolated,
    set_ty,
    from sigma::compiler::features::expressions::check
];
use[block_terminates from sigma::compiler::features::controlflow::check];
use[new_local from sigma::compiler::features::bindings::check];
use[gget_G_fn, gset_G_fn from sigma::compiler::features::functions::check];
use[closure_body, closure_captures, closure_params, closure_ret from sigma::compiler::features::closures::ast];
use[apply_args, apply_callee, ident_name, ident_name_len from sigma::compiler::features::expressions::ast];
use[harm_decl from sigma::compiler::features::effects::ast];
use[check_handler_arm, closure_arm from sigma::compiler::features::effects::handle];
use[effect_closure, effect_handled, effect_set_handled from sigma::compiler::features::effects::infer];

mut G_closure_list: i64 = 0; // TY_LIST of checked closure nodes (codegen lifts them)
mut G_nclo: i64         = 0;

export func sema_closures[] return[i64] {
    return G_closure_list;
}

// closure[captures][params] return[R] { body }: the captures become the
// fields of an environment; the body is checked as its own function, in
// which only parameters and captures are visible (S063 otherwise)
export func check_closure[n: i64] return[i64] {
    @unsafe {
        if[node_closure_id[n] != 0 && node_ty[n] != 0] {
            // checked already (a generic call infers from its arguments
            // first): one closure, one function
            return node_ty[n];
        };
        // spawned code (book 5.13): isolated, with sendable captures
        mut iso: i64 = 0;
        if[(node_flags[n] & F_ISOLATED) != 0] {
            set iso = 1;
        };
        // the captures, evaluated in the enclosing function
        mut off: i64 = 0;
        mut c: i64   = closure_captures[n];
        limit[c != 0] {
            mut mode_: i64 = 0; // 0 value, 1 borrow, 2 move
            mut src: i64   = c;
            if[node_kind[c] == N_APPLY && node_kind[node_a[c]] == N_IDENT && node_b[c] != 0] {
                expr mn = apply_callee[c];
                if[node_name_is[mn, "borrow"] == 1] {
                    set mode_ = 1;
                } elif[node_name_is[mn, "move"] == 1] {
                    set mode_ = 2;
                } elif[node_name_is[mn, "value"] == 0] {
                    sem_err["S063", c, "A capture is value[x], borrow[x], or move[x]"];
                };
                set src = apply_args[c];
            };
            if[node_kind[src] != N_IDENT] {
                sem_err[
                    "S065",
                    src,
                    "A capture names a binding of the enclosing scope; write closure[][] to capture nothing",
                ];
            } else {
                expr ct = check_value[src, 0];
                expr os = node_binding[src];
                if[iso == 1] {
                    check_sendable[c, mode_, ct, sym_h[os]];
                };
                if[!sym_some[os] || (os.kind != SK_LOCAL && os.kind != SK_PARAM && os.kind != SK_CONST && os.kind != SK_GLOBAL)] {
                    sem_err[
                        "S065",
                        src,
                        msg_name[
                            "Capture of '",
                            node_a[src],
                            node_b[src],
                            "', which is not a binding in scope",
                        ],
                    ];
                };
                // the environment field: a copy, or the address for borrow
                mut fsz: i64 = ty_size[ct];
                mut fal: i64 = ty_align[ct];
                if[mode_ == 1] {
                    set fsz = 8;
                    set fal = 8;
                };
                if[fal < 1] {
                    set fal = 1;
                };
                set off = (off +% fal -% 1) / fal *% fal;
                node_set_ty[c, ct];
                node_set_f[c, off];
                node_set_d[c, mode_];
                set off += fsz;
            };
            set c = node_next[c];
        };
        node_set_e[n, off]; // environment size
        // the signature
        mut rt: i64 = ty_void[];
        expr arm    = closure_arm[n];
        if[arm != 0] {
            // a handler's arm has its operation's signature (book 17.9.5)
            set rt = node_ty[harm_decl[arm]];
        } elif[closure_ret[n] != 0] {
            set rt = resolve_type[closure_ret[n]];
        };
        expr ph    = fe_alloc[8];
        mut p: i64 = closure_params[n];
        limit[p != 0] {
            mut pt: i64 = ty_error[];
            if[arm != 0] {
                set pt = node_ty[p];
            } elif[node_c[p] != 0] {
                set pt = resolve_type[node_c[p]];
            };
            node_set_ty[p, pt];
            list_append_ty[ph, pt];
            set p = node_next[p];
        };
        expr cty = ty_closure[deref[bitcast[ph, rawptr], i64], rt];
        // the body, as a function of its own
        expr save_fn    = gget_G_fn[];
        expr save_ret   = gget_G_fn_ret[];
        expr save_mark  = gget_G_fn_mark[];
        expr save_loop  = gget_G_loop[];
        expr save_nslot = gget_G_nslot[];
        expr mark       = scope_mark[];
        if[save_fn != 0 && (node_flags[save_fn] & F_UNSAFE) != 0] {
            // a closure inside the unsafe boundary is inside it too (book 5.15)
            node_set_flags[n, node_flags[n] | F_UNSAFE];
        };
        // the handlers and defers around it are not the closure's own
        expr save_handled = effect_handled[];
        expr save_defer   = gget_G_defer[];
        effect_set_handled[0];
        gset_G_defer[0];
        gset_G_fn[n];
        gset_G_fn_ret[rt];
        gset_G_fn_mark[mark];
        gset_G_loop[0];
        gset_G_nslot[0];
        set c = closure_captures[n];
        limit[c != 0] {
            mut src: i64 = c;
            if[node_kind[c] == N_APPLY] {
                set src = apply_args[c];
            };
            if[node_kind[src] == N_IDENT && node_ty[c] != 0] {
                expr cs      = new_local[SK_LOCAL, cstr_at[ident_name[src]], ident_name_len[src], node_ty[c], c, 0];
                set cs.flags = SF_CAPTURE;
                set cs.aux   = node_f[c];
                if[node_d[c] == 1] {
                    set cs.id = 0 -% 1; // borrow: the field holds an address
                };
                node_set_symbol[c, cs];
            };
            set c = node_next[c];
        };
        set p = closure_params[n];
        limit[p != 0] {
            expr ps = new_local[SK_PARAM, cstr_at[node_a[p]], node_b[p], node_ty[p], p, 0];
            if[as_ty[node_ty[p]].kind == TY_STORE] {
                set ps.flags = SF_BYREF;
            };
            node_set_binding[p, ps];
            set p = node_next[p];
        };
        expr body     = closure_body[n];
        expr save_iso = gget_G_isolated[];
        gset_G_isolated[iso];
        if[arm != 0] {
            check_handler_arm[n];
        } elif[body != 0] {
            check_block_stmts[node_a[body], 1];
            if[as_ty[rt].kind != TY_VOID && as_ty[rt].kind != TY_ERROR && block_terminates[body] == 0] {
                sem_err["S057", n, "This closure can reach its end without returning a value"];
            };
        };
        gset_G_isolated[save_iso];
        node_set_flags[n, gget_G_nslot[]]; // its slot count (flags are unused on closures)
        set G_nclo += 1;
        node_set_closure_id[n, G_nclo];
        scope_reset[mark];
        gset_G_fn[save_fn];
        gset_G_fn_ret[save_ret];
        gset_G_fn_mark[save_mark];
        gset_G_loop[save_loop];
        gset_G_nslot[save_nslot];
        effect_set_handled[save_handled];
        gset_G_defer[save_defer];
        set G_closure_list = ty_cons[n, G_closure_list];
        effect_closure[n];
        return set_ty[n, cty];
    };
}

// a name used in a closure that the closure did not capture (S063)
export func closure_outer_name[n: i64] return[i64] {
    if[gget_G_fn[] == 0 || node_kind[gget_G_fn[]] != N_CLOSURE] {
        return 0;
    };
    expr os = local_find[ident_name[n], ident_name_len[n], 0];
    if[sym_some[os]] {
        return 1;
    };
    return 0;
}
