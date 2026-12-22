/*
 * features/effects/handle — typing handlers (book 17.9.5).
 *
 *   handle { body } with { E.op[x] => { ... resume v; }, ... }
 *
 * An arm is a closure with the operation's signature: it captures what it
 * names from the enclosing function by address, on first use, and its
 * environment lives in the enclosing frame. `resume v;` is that closure's
 * return, which is why nothing can follow it and why it is one-shot. An arm
 * of an `abort op` may instead end with a value: the value of the whole
 * handle expression, which then leaves the body.
 */

use[
    F_ABORT,
    F_RAW,
    SF_CAPTURE,
    SF_MUT,
    SK_LOCAL,
    SK_PARAM,
    TY_VOID,
    from defs
];
use[N_BLOCK, N_CLOSURE, N_HARM, N_MEMBER, N_OPDECL, N_RETURN from syntax];
use[cstr_at, fe_alloc, mem_eq from rt];
use[
    node_a,
    node_b,
    node_con,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_set_binding,
    node_set_con,
    node_set_d,
    node_set_e,
    node_set_f,
    node_set_flags,
    node_set_next,
    node_set_symbol,
    node_set_ty,
    node_symbol,
    node_ty,
    from node
];
use[as_sym, as_ty, sym_h, sym_none, sym_some, symbol, ty_h from records];
use[zork_ref, zork_symbol, zork_what from sigma::zork::context];
use[ty_default, ty_void from sigma::compiler::infrastructure::types::database];
use[cur_module, local_find, scope_mark, scope_reset, sym_new from sigma::compiler::infrastructure::types::scope];
use[check_stmt, gget_G_defer from sigma::compiler::infrastructure::sema::statements];
use[msg_name, sem_err from sigma::compiler::infrastructure::sema::report];
use[mk_ident, mk_node from sigma::compiler::features::contracts::check];
use[block_terminates, check_value_block from sigma::compiler::features::controlflow::check];
use[block_result, block_set_statements, block_statements from sigma::compiler::features::controlflow::ast];
use[check_value, gget_G_fn_mark, set_ty from sigma::compiler::features::expressions::check];
use[gget_G_fn from sigma::compiler::features::functions::check];
use[check_closure from sigma::compiler::features::closures::check];
use[
    closure_body,
    closure_captures,
    closure_set_body,
    closure_set_captures,
    closure_set_params,
    from sigma::compiler::features::closures::ast
];
use[store_members from sigma::compiler::features::declarations::ast];
use[exprstmt_expr, member_name, member_name_len, member_object from sigma::compiler::features::expressions::ast];
use[func_name, func_name_len, func_params from sigma::compiler::features::functions::ast];
use[
    handle_arms,
    handle_body,
    harm_block,
    harm_decl,
    harm_op,
    harm_params,
    harm_result,
    harm_set_closure,
    harm_set_decl,
    harm_set_result,
    from sigma::compiler::features::effects::ast
];
use[effect_decl_bit, effect_decl_named from sigma::compiler::features::effects::sets];
use[
    effect_defer_handled,
    effect_handled,
    effect_set_defer_handled,
    effect_set_handled,
    from sigma::compiler::features::effects::infer
];

// an arm being checked: where the names it captures come from
store arm_scope {
    mut node: i64; // its N_CLOSURE
    mut fn:   i64; // the enclosing function or closure
    mut mark: i64; // that function's scope mark
    mut next: i64; // the arm around this one, or 0
}

mut G_arm: i64 = 0; // the innermost arm being checked

func as_arm[h: i64] return[ptr[arm_scope]] {
    @unsafe {
        return bitcast[h, ptr[arm_scope]];
    };
}

// the handler arm closure c is made of, or 0
export func closure_arm[c: i64] return[i64] {
    if[c == 0 || node_kind[c] != N_CLOSURE || node_con[c] == 0 || node_kind[node_con[c]] != N_HARM] {
        return 0;
    };
    return node_con[c];
}

// the effect arm h belongs to
export func effect_of_arm[h: i64] return[i64] {
    return node_symbol[harm_decl[h]].owner;
}

/*
 * the enclosing local an arm names: found through G_arm, captured by
 * address the first time. `stop` 0 means the arm being checked now. The
 * symbol stands for the binding inside the arm.
 */
export func arm_local[name: i64, nlen: i64] return[ptr[symbol]] {
    if[G_arm == 0 || gget_G_fn[] != as_arm[G_arm].node] {
        return sym_none[];
    };
    return arm_capture[G_arm, name, nlen];
}

func arm_capture[a: i64, name: i64, nlen: i64] return[ptr[symbol]] {
    expr clo      = as_arm[a].node;
    mut c: i64    = closure_captures[clo];
    mut last: i64 = 0;
    limit[c != 0] {
        if[mem_eq[node_a[c], node_b[c], cstr_at[name], nlen] == 1] {
            return node_symbol[c];
        };
        set last = c;
        set c    = node_next[c];
    };
    mut s: ptr[symbol] = local_find[name, nlen, as_arm[a].mark];
    if[!sym_some[s]] {
        if[as_arm[a].next == 0 || as_arm[a].fn != as_arm[as_arm[a].next].node] {
            return sym_none[];
        };
        // a local of the function around an arm this arm is written in
        set s = arm_capture[as_arm[a].next, name, nlen];
        if[!sym_some[s]] {
            return sym_none[];
        };
    };
    if[s.kind != SK_LOCAL && s.kind != SK_PARAM] {
        return sym_none[];
    };
    // a borrow[x] capture: an N_IDENT, d = 1, f = its field's offset
    expr cap = mk_ident[cstr_at[s.name], s.len, clo];
    node_set_binding[cap, s];
    node_set_ty[cap, ty_h[s.ty]];
    node_set_d[cap, 1];
    node_set_f[cap, node_e[clo]];
    node_set_e[clo, node_e[clo] +% 8];
    expr cs      = sym_new[SK_LOCAL, s.name, s.len, ty_h[s.ty], cap];
    set cs.flags = SF_CAPTURE | (s.flags & SF_MUT);
    set cs.aux   = node_f[cap];
    set cs.id    = 0 -% 1; // the field holds an address
    node_set_symbol[cap, cs];
    if[last == 0] {
        closure_set_captures[clo, cap];
    } else {
        node_set_next[last, cap];
    };
    return cs;
}

/*
 * check_closure on arm c calls this for its body: the statements, then for
 * an abort op an optional last expression, the value of the handle.
 */
export func check_handler_arm[c: i64] {
    expr h  = closure_arm[c];
    expr d  = harm_decl[h];
    expr b  = closure_body[c];
    expr rt = harm_result[h];
    if[(node_flags[d] & F_ABORT) == 0] {
        mut st: i64 = block_statements[b];
        limit[st != 0] {
            check_stmt[st];
            set st = node_next[st];
        };
        if[block_terminates[b] == 0] {
            arm_err[
                h,
                d,
                "Every path of the arm for '",
                "' must end in resume: only an `abort op` may leave its handler with a value",
            ];
        };
        return;
    };
    if[as_ty[rt].kind == TY_VOID] {
        mut st: i64 = block_statements[b];
        limit[st != 0] {
            check_stmt[st];
            set st = node_next[st];
        };
        return;
    };
    check_value_block[b, rt];
    if[block_result[b] == 0 && block_terminates[b] == 0] {
        arm_err[h, d, "The arm for '", "' ends without resume and without a value: the handle expression needs one"];
    };
}

func arm_err[at: i64, d: i64, before: cstr, after: cstr] {
    zork_ref["17.9.5"];
    zork_what["handler arm"];
    zork_symbol[cstr_at[func_name[d]], func_name_len[d]];
    sem_err["S127", at, msg_name[before, func_name[d], func_name_len[d], after]];
}

// resume v; -> the arm's return; checked as one from here on
export func check_resume[s: i64] {
    if[closure_arm[gget_G_fn[]] == 0] {
        zork_ref["17.9.5"];
        zork_what["resume"];
        sem_err[
            "S128",
            s,
            "resume belongs to a handler's arm: outside one, or in a closure inside it, there is no operation to resume",
        ];
        return;
    };
    if[gget_G_defer[] > 0] {
        zork_ref["17.9.5"];
        zork_what["resume"];
        sem_err["S128", s, "resume cannot run in a defer: the arm has already resumed by then"];
        return;
    };
    @unsafe {
        set deref[bitcast[s, rawptr], i64] = N_RETURN;
    };
    set G_resuming = s;
    check_stmt[s];
    set G_resuming = 0;
}

mut G_resuming: i64 = 0; // the resume check_stmt is checking as a return

// a written `return` in an arm: it would leave the arm, not the function
export func check_arm_return[s: i64] return[bool] {
    if[s == G_resuming || closure_arm[gget_G_fn[]] == 0] {
        return false;
    };
    zork_ref["17.9.5"];
    zork_what["return"];
    sem_err["S127", s, "return cannot leave a handler's arm: use resume v; to continue the operation"];
    return true;
}

// the operation arm h names, its effect and the parameters checked; 0 after an error
func arm_decl[h: i64] return[i64] {
    expr path = harm_op[h];
    if[path == 0 || node_kind[path] != N_MEMBER] {
        zork_ref["17.9.5"];
        sem_err["S127", h, "A handler arm names an operation: EFFECT.op[x] => { ... }"];
        return 0;
    };
    expr d = effect_decl_named[member_object[path], cur_module[]];
    if[d == 0] {
        zork_ref["17.9.5"];
        zork_what["handler arm"];
        sem_err["S127", path, "A handler arm names an operation of an effect: this is not an effect"];
        return 0;
    };
    mut m: i64 = store_members[d];
    limit[m != 0] {
        if[node_kind[m] == N_OPDECL && mem_eq[func_name[m], func_name_len[m], cstr_at[member_name[path]], member_name_len[path]] == 1] {
            break;
        };
        set m = node_next[m];
    };
    if[m == 0] {
        zork_symbol[cstr_at[member_name[path]], member_name_len[path]];
        zork_what["operation"];
        sem_err["C018", path, msg_name["The effect has no operation '", member_name[path], member_name_len[path], "'"]];
        return 0;
    };
    mut a: i64 = harm_params[h];
    mut p: i64 = func_params[m];
    limit[a != 0 && p != 0] {
        // the arm's names take the operation's types
        node_set_ty[a, node_ty[p]];
        set a = node_next[a];
        set p = node_next[p];
    };
    if[a != 0 || p != 0] {
        arm_err[h, m, "The arm for '", "' does not take the operation's parameters: name each one"];
        return 0;
    };
    harm_set_decl[h, m];
    return d;
}

// handle { } with { } -> its value's type; want is the expected type or 0
export func check_handle[n: i64, want: i64] return[i64] {
    // the arms' operations: which effects this handles
    mut ok: i64   = 1;
    mut bits: i64 = 0;
    mut h: i64    = handle_arms[n];
    limit[h != 0] {
        expr d = arm_decl[h];
        if[d == 0] {
            set ok = 0;
        } else {
            set bits   = bits | effect_decl_bit[d];
            mut o: i64 = handle_arms[n];
            limit[o != h] {
                if[harm_decl[o] == harm_decl[h]] {
                    arm_err[h, harm_decl[h], "Two arms handle '", "': an operation has one arm"];
                    set ok = 0;
                };
                set o = node_next[o];
            };
        };
        set h = node_next[h];
    };
    if[handle_arms[n] == 0] {
        zork_ref["17.9.5"];
        sem_err["S127", n, "A handler without arms handles nothing"];
        return set_ty[n, ty_void[]];
    };
    if[ok == 1] {
        check_complete[n];
    };
    // the body, its uses of those effects handled here
    expr outer = effect_handled[];
    expr inner = effect_defer_handled[];
    effect_set_handled[outer | bits];
    effect_set_defer_handled[inner | bits];
    expr mark   = scope_mark[];
    expr b      = handle_body[n];
    mut t: i64  = ty_void[];
    mut st: i64 = block_statements[b];
    expr gives  = (block_result[b] != 0) as i64;
    limit[st != 0] {
        if[gives == 1 && node_next[st] == 0] {
            if[want != 0 && as_ty[want].kind != TY_VOID] {
                set t = want;
                check_last[st, want];
            } else {
                set t = ty_default[check_value[exprstmt_expr[st], 0]];
                if[as_ty[t].kind != TY_VOID] {
                    node_set_flags[st, node_flags[st] | F_RAW];
                };
            };
        } else {
            check_stmt[st];
        };
        set st = node_next[st];
    };
    if[gives == 0 && want != 0 && block_terminates[b] == 1] {
        // the body always leaves: only an aborting arm gives a value
        set t = want;
    };
    scope_reset[mark];
    effect_set_handled[outer];
    effect_set_defer_handled[inner];
    // the arms, outside this handler
    set h = handle_arms[n];
    limit[h != 0 && ok == 1] {
        harm_set_result[h, t];
        expr clo = mk_node[N_CLOSURE, h];
        node_set_con[clo, h];
        closure_set_params[clo, harm_params[h]];
        closure_set_body[clo, harm_block[h]];
        harm_set_closure[h, clo];
        expr sc             = fe_alloc[sizeof[arm_scope] as i64];
        set as_arm[sc].node = clo;
        set as_arm[sc].fn   = gget_G_fn[];
        set as_arm[sc].mark = gget_G_fn_mark[];
        set as_arm[sc].next = G_arm;
        set G_arm           = sc;
        check_closure[clo];
        set G_arm = as_arm[sc].next;
        set h     = node_next[h];
    };
    return set_ty[n, t];
}

func check_last[st: i64, want: i64] {
    // check_value_block on the last statement alone
    expr one = mk_node[N_BLOCK, st];
    block_set_statements[one, st];
    check_value_block[one, want];
}

// every operation of each effect the arms name has one
func check_complete[n: i64] {
    mut h: i64 = handle_arms[n];
    limit[h != 0] {
        expr d     = effect_decl_named[member_object[harm_op[h]], cur_module[]];
        mut m: i64 = store_members[d];
        limit[m != 0] {
            if[node_kind[m] == N_OPDECL && handles_op[n, m] == 0] {
                arm_err[
                    h,
                    m,
                    "This handler has no arm for '",
                    "': it must cover every operation of an effect it handles",
                ];
                return;
            };
            set m = node_next[m];
        };
        set h = node_next[h];
    };
}

func handles_op[n: i64, m: i64] return[i64] {
    mut h: i64 = handle_arms[n];
    limit[h != 0] {
        if[harm_decl[h] == m] {
            return 1;
        };
        set h = node_next[h];
    };
    return 0;
}
