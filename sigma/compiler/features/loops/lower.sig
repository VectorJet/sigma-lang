// features/loops/lower — loop frames shared by break and continue lowering.

use[as_sym from records];
use[F_REVERSE, F_UNTIL from defs];
use[cstr_addr, cstr_at, fe_grow from rt];
use[node_flags, node_ty from node];
use[ty_signed from sigma::compiler::infrastructure::types::database];
use[gen_block, gen_stmt, gget_G_depth from sigma::compiler::core::hooks];
use[i2, iload, imm, istore, jmp, jnz, label, place_label, slot from sigma::compiler::infrastructure::sigil::emit];
use[gen_loop_invariants from sigma::compiler::features::contracts::lower];
use[gen_expr, gen_value_as from sigma::compiler::features::expressions::lower];
use[declare_local from sigma::compiler::features::bindings::lower];
use[sym_slot from sigma::compiler::core::hooks];
use[
    limit_body,
    limit_cond,
    limit_init,
    limit_step,
    over_body,
    over_from,
    over_name_len,
    over_step,
    over_to,
    from sigma::compiler::features::loops::ast
];

mut G_loopd: i64      = 0;
mut G_loopframes: i64 = 0; // [break target, continue target, defer depth]
mut G_loopcap: i64    = 0;

// Each frame is one indivisible record: the two destinations and the defer
// boundary must always describe the same enclosing loop.
export func push_loop[break_target: i64, continue_target: i64] {
    @unsafe {
        if[G_loopd >= G_loopcap] {
            set G_loopframes = fe_grow[G_loopframes, G_loopcap *% 24];
            set G_loopcap *= 2;
        };
        expr frame                                   = G_loopframes +% G_loopd *% 24;
        set deref[bitcast[frame, rawptr], i64]       = break_target;
        set deref[bitcast[frame +% 8, rawptr], i64]  = continue_target;
        set deref[bitcast[frame +% 16, rawptr], i64] = gget_G_depth[];
        set G_loopd += 1;
    };
}

export func pop_loop[] {
    if[G_loopd > 0] {
        set G_loopd -= 1;
    };
}

export func G_loop_break_at[] return[i64] {
    @unsafe {
        if[G_loopd > 0] {
            return deref[bitcast[G_loopframes +% (G_loopd -% 1) *% 24, rawptr], i64];
        };
        return 0;
    };
}

export func G_loop_continue_at[] return[i64] {
    @unsafe {
        if[G_loopd > 0] {
            return deref[bitcast[G_loopframes +% (G_loopd -% 1) *% 24 +% 8, rawptr], i64];
        };
        return 0;
    };
}

// The body is one scope deeper than the saved boundary. A loop transfer runs
// iteration-local defers, but leaves enclosing scopes' defers pending.
export func G_loop_depth_at[] return[i64] {
    @unsafe {
        if[G_loopd > 0] {
            return deref[bitcast[G_loopframes +% (G_loopd -% 1) *% 24 +% 16, rawptr], i64] +% 1;
        };
        return 0;
    };
}

export func gen_limit[s: i64] {
    if[limit_init[s] != 0] {
        gen_stmt[limit_init[s]];
    };
    expr lc = label[];
    expr lb = label[];
    expr ls = label[];
    expr lx = label[];
    place_label[lc];
    gen_loop_invariants[s];
    if[limit_cond[s] != 0] {
        expr c = gen_expr[limit_cond[s]];
        jnz[c, lb, lx];
    } else {
        jmp[lb];
    };
    place_label[lb];
    push_loop[lx, ls];
    gen_block[limit_body[s]];
    pop_loop[];
    jmp[ls];
    place_label[ls];
    if[limit_step[s] != 0] {
        gen_stmt[limit_step[s]];
    };
    jmp[lc];
    place_label[lx];
}

// over[i = a to b step k reverse]: inclusive bounds (book 10.x)
export func gen_over[s: i64] {
    expr vs = over_name_len[s];
    expr t  = node_ty[s];
    declare_local[vs];
    expr iv        = sym_slot[as_sym[vs]];
    expr from_     = gen_value_as[over_from[s], t];
    expr to_v      = gen_value_as[over_to[s], t];
    mut stepv: i64 = 0;
    if[over_step[s] != 0] {
        set stepv = gen_value_as[over_step[s], t];
    } else {
        set stepv = imm[t, 1];
    };
    // the bound and step are evaluated once
    expr tos = slot[t];
    istore[t, to_v, tos];
    expr sts = slot[t];
    istore[t, stepv, sts];
    istore[t, from_, iv];
    expr lc = label[];
    expr lb = label[];
    expr ls = label[];
    expr lx = label[];
    place_label[lc];
    gen_loop_invariants[s];
    expr cur     = iload[t, iv];
    expr bound   = iload[t, tos];
    mut cmp: i64 = cstr_addr["csle"];
    expr rev     = (node_flags[s] & F_REVERSE);
    expr half    = (node_flags[s] & F_UNTIL);
    if[ty_signed[t] == 0] {
        set cmp = cstr_addr["cule"];
    };
    if[rev != 0] {
        if[ty_signed[t] == 0] {
            set cmp = cstr_addr["cuge"];
        } else {
            set cmp = cstr_addr["csge"];
        };
    };
    if[half != 0] {
        // until: the bound itself is excluded
        if[rev != 0 && ty_signed[t] == 0] {
            set cmp = cstr_addr["cugt"];
        } elif[rev != 0] {
            set cmp = cstr_addr["csgt"];
        } elif[ty_signed[t] == 0] {
            set cmp = cstr_addr["cult"];
        } else {
            set cmp = cstr_addr["cslt"];
        };
    };
    expr c = i2[cstr_at[cmp], t, cur, bound];
    jnz[c, lb, lx];
    place_label[lb];
    push_loop[lx, ls];
    gen_block[over_body[s]];
    pop_loop[];
    jmp[ls];
    place_label[ls];
    // stop at the bound itself, so i never steps past the type's range
    expr cur2 = iload[t, iv];
    if[half == 0] {
        expr bound2 = iload[t, tos];
        expr at_end = i2["ceq", t, cur2, bound2];
        expr lstep  = label[];
        jnz[at_end, lx, lstep];
        place_label[lstep];
    };
    expr st2    = iload[t, sts];
    mut nx: i64 = 0;
    if[rev != 0] {
        set nx = i2["sub", t, cur2, st2];
    } else {
        set nx = i2["add", t, cur2, st2];
    };
    istore[t, nx, iv];
    jmp[lc];
    place_label[lx];
}

// shared state: function and closure lowering reset the loop stack at a
// function boundary so a transfer can never target an enclosing function.
export func gset_G_loopd[v: i64] {
    set G_loopd = v;
}

// shared loop-frame storage and capacity, initialized by program lowering
export func gset_G_loopframes[v: i64] {
    set G_loopframes = v;
}

export func gset_G_loopcap[v: i64] {
    set G_loopcap = v;
}
