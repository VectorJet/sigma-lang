/*
 * features/effects/lower — handlers in sigIL (book 17.9.5).
 *
 * A handler is a record in the frame of its `handle` expression:
 *
 *   { code, env } per operation, in declaration order
 *   left    1 once an arm has aborted      (effects with an abort op only)
 *   result  the address of the handle's value  (the same)
 *
 * and its address is what a function that uses the effect is given, as one
 * hidden parameter per effect with operations, after the written ones and in
 * order of the effects' canonical names. A closure keeps the addresses in
 * its environment, after its captures. A function whose set has no such
 * effect gets nothing: code without handlers is compiled as before.
 *
 * Performing an operation is a closure call through the record. After a call
 * an abort can come back from, `left` is tested: the handle expression that
 * owns the record goes to its end, any other function runs its defers as for
 * an error and returns.
 */

use[F_ABORT, TY_VOID from defs];
use[N_OPDECL from syntax];
use[buf_cstr, buf_cstr_copy, buf_int, buf_new, byte_at, cstr_at, fe_alloc from rt];
use[node_binding, node_e, node_flags, node_kind, node_next, node_ty from node];
use[as_ty from records];
use[vec_at, vec_len, vec_new, vec_push from util];
use[ty_i64, ty_is_agg, ty_is_float, ty_rawptr from sigma::compiler::infrastructure::types::database];
use[
    e,
    ei,
    ety,
    ev,
    gget_G_term,
    gset_G_term,
    iload,
    imm,
    imm_text,
    ioffset,
    istore,
    jmp,
    jnz,
    label,
    ln,
    nl,
    place_label,
    slot,
    tmp,
    from sigma::compiler::infrastructure::sigil::emit
];
use[gen_stmts, gget_G_depth, gset_G_depth from sigma::compiler::infrastructure::sigil::statements];
use[payload_value, union_typed_addr from sigma::compiler::features::unions::lower];
use[gget_G_ndefer, gset_G_ndefer, run_defers, run_defers_from from sigma::compiler::features::defer::lower];
use[gen_value_block from sigma::compiler::features::controlflow::lower];
use[block_statements from sigma::compiler::features::controlflow::ast];
use[gen_copy from sigma::compiler::features::bindings::lower];
use[gen_closure_value, ty_closure_any from sigma::compiler::features::closures::lower];
use[gget_G_ab, gget_G_gret from sigma::compiler::features::functions::lower];
use[iface_op_index from sigma::compiler::features::generics::check];
use[store_members from sigma::compiler::features::declarations::ast];
use[
    handle_arms,
    handle_body,
    harm_block,
    harm_closure,
    harm_decl,
    harm_result,
    from sigma::compiler::features::effects::ast
];
use[
    effect_bit_decl,
    effect_can_abort,
    effect_canon_to,
    effect_cover,
    effect_op_bits,
    from sigma::compiler::features::effects::sets
];
use[effect_of_use from sigma::compiler::features::effects::infer];
use[closure_arm, effect_of_arm from sigma::compiler::features::effects::handle];
use[effects_have_ops from sigma::compiler::features::effects::sets];

// the handler of an effect in the function being generated
store evidence {
    mut effect_: i64; // the effect's declaration
    mut at:      i64; // the record's address
    mut exit_:   i64; // the label after its handle expression, 0: a caller's
    mut defers:  i64; // the defers pending where that expression starts
}

mut G_ev: i64  = 0; // vec of evidence, innermost last
mut G_nev: i64 = 0; // how many are in scope

func as_ev[h: i64] return[ptr[evidence]] {
    @unsafe {
        return bitcast[h, ptr[evidence]];
    };
}

func ev_push[d: i64, at: i64, exit_: i64, defers: i64] {
    if[G_ev == 0 || G_nev == 0] {
        set G_ev = vec_new[];
    };
    mut r: i64 = 0;
    if[G_nev < vec_len[G_ev]] {
        set r = vec_at[G_ev, G_nev];
    } else {
        set r = fe_alloc[sizeof[evidence] as i64];
        vec_push[G_ev, cstr_at[r]];
    };
    set as_ev[r].effect_ = d;
    set as_ev[r].at      = at;
    set as_ev[r].exit_   = exit_;
    set as_ev[r].defers  = defers;
    set G_nev += 1;
}

func ev_of[d: i64] return[ptr[evidence]] {
    mut i: i64 = G_nev -% 1;
    limit[i >= 0][i -%= 1] {
        if[as_ev[vec_at[G_ev, i]].effect_ == d] {
            return as_ev[vec_at[G_ev, i]];
        };
    };
    return as_ev[0];
}

func op_count[d: i64] return[i64] {
    mut n: i64 = 0;
    mut m: i64 = store_members[d];
    limit[m != 0] {
        if[node_kind[m] == N_OPDECL] {
            set n +%= 1;
        };
        set m = node_next[m];
    };
    return n;
}

// the effects with operations in bits, as declarations in canonical order
func sorted_effects[bits: i64] return[i64] {
    expr v     = vec_new[];
    mut b: i64 = bits;
    limit[b != 0] {
        // pick the smallest name left
        mut best: i64 = 0;
        mut name: i64 = 0;
        mut r: i64    = b;
        limit[r != 0] {
            expr one = r & (0 -% r);
            expr t   = buf_new[64];
            effect_canon_to[t, one];
            expr nm = buf_cstr_copy[t];
            if[best == 0 || name_before[nm, name]] {
                set best = one;
                set name = nm;
            };
            set r = r & (0 -% 1 -% one);
        };
        mut k: i64 = 0;
        limit[(best >> k) != 1] {
            set k +%= 1;
        };
        vec_push[v, cstr_at[effect_bit_decl[k]]];
        set b = b & (0 -% 1 -% best);
    };
    return v;
}

func name_before[a: i64, b: i64] return[bool] {
    mut i: i64 = 0;
    limit[byte_at[a, i] != 0 && byte_at[a, i] == byte_at[b, i]][i +%= 1] {};
    return byte_at[a, i] < byte_at[b, i];
}

// the effects whose handlers d is given (vec of declarations), or 0
export func effect_params[d: i64] return[i64] {
    if[d == 0 || !effects_have_ops[]] {
        return 0;
    };
    expr ops = effect_op_bits[effect_cover[effect_of_use[d]]];
    if[ops == 0] {
        return 0;
    };
    return sorted_effects[ops];
}

// ", ptr(void) %ev0, ..." after a function's written parameters
export func gen_effect_params[h: i64, d: i64, first: i64] {
    expr v     = effect_params[d];
    mut i: i64 = 0;
    limit[v != 0 && i < vec_len[v]][i +%= 1] {
        if[first == 0 || i > 0] {
            buf_cstr[h, ", "];
        };
        buf_cstr[h, "ptr(void) %ev"];
        buf_int[h, i];
    };
}

// the function's body starts: its hidden parameters are its handlers, and
// those of the function before it are gone
export func gen_effect_entry[d: i64] {
    set G_nev  = 0;
    expr v     = effect_params[d];
    mut i: i64 = 0;
    limit[v != 0 && i < vec_len[v]][i +%= 1] {
        expr t = tmp[];
        ln[];
        ev[t];
        e[" = copy ptr(void) %ev"];
        ei[i];
        nl[];
        ev_push[vec_at[v, i], t, 0, 0];
    };
}

// ── closures ────────────────────────────────────────────────────────────

// where closure n's environment keeps handler addresses
func env_base[n: i64] return[i64] {
    return (node_e[n] +% 7) & (0 -% 8);
}

// an arm of an abort op reaches its own record
func arm_leaves[n: i64] return[bool] {
    expr h = closure_arm[n];
    return h != 0 && (node_flags[harm_decl[h]] & F_ABORT) != 0;
}

// the size of closure n's environment with them; its own when there are none
export func effect_env_size[n: i64] return[i64] {
    mut k: i64 = 0;
    expr v     = effect_params[n];
    if[v != 0] {
        set k = vec_len[v];
    };
    if[arm_leaves[n]] {
        set k +%= 1;
    };
    if[k == 0] {
        return node_e[n];
    };
    return env_base[n] +% k *% 8;
}

mut G_arm_record: i64 = 0; // the record an aborting arm's closure is made for

// fill them in, at environment envp
export func gen_effect_env[n: i64, envp: i64] {
    mut at: i64 = env_base[n];
    if[arm_leaves[n]] {
        istore[ty_rawptr[], G_arm_record, union_typed_addr[ioffset[envp, imm[ty_i64[], at]], ty_rawptr[]]];
        set at +%= 8;
    };
    expr v     = effect_params[n];
    mut i: i64 = 0;
    limit[v != 0 && i < vec_len[v]][i +%= 1] {
        istore[
            ty_rawptr[],
            ev_of[vec_at[v, i]].at,
            union_typed_addr[ioffset[envp, imm[ty_i64[], at +% i *% 8]], ty_rawptr[]],
        ];
    };
}

// closure n's body starts: load them
export func gen_effect_env_entry[n: i64, env: i64] {
    set G_nev        = 0;
    set G_arm_record = 0;
    mut at: i64      = env_base[n];
    if[arm_leaves[n]] {
        set G_arm_record = iload[ty_rawptr[], union_typed_addr[ioffset[env, imm[ty_i64[], at]], ty_rawptr[]]];
        set at +%= 8;
    };
    expr v     = effect_params[n];
    mut i: i64 = 0;
    limit[v != 0 && i < vec_len[v]][i +%= 1] {
        ev_push[
            vec_at[
                v,
                i,
            ],
            iload[ty_rawptr[], union_typed_addr[ioffset[env, imm[ty_i64[], at +% i *% 8]], ty_rawptr[]]],
            0,
            0,
        ];
    };
}

/*
 * the body of an abort op's arm: `resume` returns to the operation; falling
 * off the end gives the handle its value and marks the record as left
 */
export func gen_arm_body[n: i64] return[bool] {
    if[!arm_leaves[n]] {
        return false;
    };
    expr h   = closure_arm[n];
    expr t   = harm_result[h];
    expr rec = G_arm_record;
    expr d   = effect_of_arm[h];
    expr off = op_count[d] *% 16;
    if[as_ty[t].kind == TY_VOID] {
        gen_stmts[block_statements[harm_block[h]], 0];
    } else {
        expr rp = iload[ty_rawptr[], union_typed_addr[ioffset[rec, imm[ty_i64[], off +% 8]], ty_rawptr[]]];
        gen_value_block[harm_block[h], rp, t];
    };
    if[gget_G_term[] == 0] {
        run_defers[0, 0];
        istore[ty_i64[], imm[ty_i64[], 1], union_typed_addr[ioffset[rec, imm[ty_i64[], off]], ty_i64[]]];
        gen_empty_return[];
    };
    return true;
}

// return with a value nobody reads: `left` is set
func gen_empty_return[] {
    expr rt = gget_G_gret[];
    if[as_ty[rt].kind == TY_VOID] {
        ln[];
        e["ret void\n"];
        gset_G_term[1];
        return;
    };
    mut v: i64 = 0;
    if[ty_is_agg[rt] == 1] {
        set v = slot[rt];
    } elif[ty_is_float[rt] == 1] {
        set v = imm_text[rt, "0.0", 3];
    } else {
        set v = imm[rt, 0];
    };
    ln[];
    e["ret "];
    ety[rt];
    e[" "];
    ev[v];
    nl[];
    gset_G_term[1];
}

// ── calls ───────────────────────────────────────────────────────────────

// callee of E.op[...]: the operation's { code, env } in the record
export func gen_perform[callee: i64] return[i64] {
    expr s   = node_binding[callee];
    expr rec = ev_of[s.owner].at;
    expr k   = iface_op_index[s.owner, s.decl];
    return union_typed_addr[ioffset[rec, imm[ty_i64[], k *% 16]], ty_closure_any[]];
}

// the handlers a call of d passes, after nh written arguments
export func gen_effect_args[v: i64, nh: i64] {
    mut i: i64 = 0;
    limit[i < vec_len[v]][i +%= 1] {
        if[nh > 0 || i > 0] {
            e[", "];
        };
        e["ptr(void) "];
        ev[ev_of[vec_at[v, i]].at];
    };
}

// after a call given handlers v: leave with the first that aborted
export func gen_abort_checks[v: i64] {
    mut i: i64 = 0;
    limit[i < vec_len[v]][i +%= 1] {
        if[effect_can_abort[vec_at[v, i]]] {
            gen_abort_check[vec_at[v, i]];
        };
    };
}

// E.op[...] was performed: only an `abort op` can come back aborted
export func gen_perform_check[callee: i64] {
    expr s = node_binding[callee];
    if[(node_flags[s.decl] & F_ABORT) != 0] {
        gen_abort_check[s.owner];
    };
}

func gen_abort_check[d: i64] {
    expr r     = ev_of[d];
    expr at    = r.at;
    expr exit_ = r.exit_;
    expr start = r.defers;
    expr left  = iload[ty_i64[], union_typed_addr[ioffset[at, imm[ty_i64[], op_count[d] *% 16]], ty_i64[]]];
    expr lgone = label[];
    expr lok   = label[];
    jnz[left, lgone, lok];
    place_label[lgone];
    if[exit_ != 0] {
        run_defers_from[start, 1];
        if[gget_G_term[] == 0] {
            jmp[exit_];
        };
    } else {
        run_defers[0, 1];
        if[gget_G_term[] == 0] {
            gen_empty_return[];
        };
    };
    place_label[lok];
}

// ── handle ──────────────────────────────────────────────────────────────

func entry_block_words[n: i64] return[i64] {
    expr t = tmp[];
    buf_cstr[gget_G_ab[], "    %t"];
    buf_int[gget_G_ab[], t];
    buf_cstr[gget_G_ab[], " = alloca [i64 x "];
    buf_int[gget_G_ab[], n];
    buf_cstr[gget_G_ab[], "]\n"];
    return t;
}

export func gen_handle[n: i64] return[i64] {
    expr t       = node_ty[n];
    expr nothing = as_ty[t].kind == TY_VOID;
    mut res: i64 = 0;
    if[!nothing] {
        set res = slot[t];
    };
    expr lend  = label[];
    expr outer = G_nev;
    // one record per effect; the arms see only the handlers around this one
    expr effects = vec_new[];
    expr records = vec_new[];
    mut h: i64   = handle_arms[n];
    limit[h != 0] {
        expr d     = effect_of_arm[h];
        mut k: i64 = 0;
        limit[k < vec_len[effects] && vec_at[effects, k] != d][k +%= 1] {};
        if[k == vec_len[effects]] {
            expr ops = op_count[d];
            expr rec = entry_block_words[ops *% 2 +% 2];
            vec_push[effects, cstr_at[d]];
            vec_push[records, cstr_at[rec]];
            if[effect_can_abort[d]] {
                istore[ty_i64[], imm[ty_i64[], 0], union_typed_addr[ioffset[rec, imm[ty_i64[], ops *% 16]], ty_i64[]]];
                if[!nothing] {
                    istore[
                        ty_rawptr[],
                        res,
                        union_typed_addr[ioffset[rec, imm[ty_i64[], ops *% 16 +% 8]], ty_rawptr[]],
                    ];
                };
            };
        };
        expr rec         = vec_at[records, k];
        expr was         = G_arm_record;
        set G_arm_record = rec;
        expr cv          = gen_closure_value[harm_closure[h]];
        set G_arm_record = was;
        gen_copy[
            union_typed_addr[ioffset[rec, imm[ty_i64[], iface_op_index[d, harm_decl[h]] *% 16]], ty_closure_any[]],
            cv,
            ty_closure_any[],
        ];
        set h = node_next[h];
    };
    expr start = gget_G_ndefer[];
    mut i: i64 = 0;
    limit[i < vec_len[effects]][i +%= 1] {
        ev_push[vec_at[effects, i], vec_at[records, i], lend, start];
    };
    // the body, a scope of its own
    gset_G_depth[gget_G_depth[] +% 1];
    if[nothing] {
        gen_stmts[block_statements[handle_body[n]], 0];
    } else {
        gen_value_block[handle_body[n], res, t];
    };
    if[gget_G_term[] == 0] {
        run_defers_from[start, 0];
    };
    gset_G_ndefer[start];
    gset_G_depth[gget_G_depth[] -% 1];
    set G_nev = outer;
    if[gget_G_term[] == 0] {
        jmp[lend];
    };
    place_label[lend];
    if[nothing] {
        return 0;
    };
    return payload_value[res, t];
}
