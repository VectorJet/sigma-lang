// infrastructure/sigil/statements — lowering a statement list; each statement is
// routed to the feature that owns it.

use[as_sym from records];
use[F_RAW, NA, NB, ND, NE, NFLAGS, NNEXT, STYPE, TY_SYM from defs];
use[
    N_ASSERT,
    N_ASSIGN,
    N_BIND,
    N_BLOCK,
    N_BLOCKEXPR,
    N_BREAK,
    N_CONST,
    N_CONTINUE,
    N_DEFER,
    N_EXPRSTMT,
    N_GUARD,
    N_HALT,
    N_IF,
    N_LIMIT,
    N_MATCH,
    N_OVER,
    N_RAWBLOCK,
    N_RETURN,
    N_SET,
    from syntax
];
use[_ra, fe_grow from rt];
use[call_void0, check_contract, e, gget_G_term, gset_G_term, jmp, ln from sigma::compiler::infrastructure::sigil::emit];
use[gen_raw_inline from sigma::compiler::features::asm::lower];
use[gen_posts from sigma::compiler::features::contracts::lower];
use[gen_expr from sigma::compiler::features::expressions::lower];
use[
    gget_G_defers,
    gget_G_ndefer,
    gset_G_defers,
    gset_G_ndefer,
    run_defers,
    run_defers_from,
    from sigma::compiler::features::defer::lower
];
use[gen_match from sigma::compiler::core::hooks];
use[
    G_loop_break_at,
    G_loop_continue_at,
    G_loop_depth_at,
    gen_limit,
    gen_over,
    from sigma::compiler::features::loops::lower
];
use[gen_guard, gen_if from sigma::compiler::features::controlflow::lower];
use[declare_local, gen_init, gen_set, gen_zero from sigma::compiler::features::bindings::lower];
use[gen_return_value, gget_G_gmain, sym_slot from sigma::compiler::core::hooks];

mut G_depth: i64    = 0; // block nesting depth in the current function
mut G_defercap: i64 = 0;

export func gen_stmts[first: i64, top: i64] {
    @unsafe {
        mut s: i64 = first;
        limit[s != 0] {
            if[top == 1 && deref[_ra[s +% NNEXT], i64] == 0 && deref[_ra[s], i64] == N_EXPRSTMT && (deref[_ra[s +% NFLAGS], i64] & F_RAW) != 0] {
                // the implicit return
                gen_return_value[deref[_ra[s +% NA], i64]];
            } else {
                gen_stmt[s];
            };
            set s = deref[_ra[s +% NNEXT], i64];
        };
    };
}

export func gen_stmt[s: i64] {
    @unsafe {
        expr k = deref[_ra[s], i64];
        match k {
            N_BIND => {
                // a formula: compile time only (book 21.4)
                if[deref[_ra[s +% NE], i64] != 0 && deref[_ra[deref[_ra[deref[_ra[s +% NE], i64] +% STYPE], i64]], i64] == TY_SYM] {
                    return;
                };
                expr ls = deref[_ra[s +% NE], i64];
                declare_local[ls];
                if[deref[_ra[s +% ND], i64] != 0] {
                    gen_init[sym_slot[as_sym[ls]], deref[_ra[ls +% STYPE], i64], deref[_ra[s +% ND], i64]];
                } else {
                    gen_zero[sym_slot[as_sym[ls]], deref[_ra[ls +% STYPE], i64]];
                };
            },
            N_CONST => {},
            N_SET => { gen_set[s]; },
            N_ASSIGN => {
                if[(deref[_ra[s +% NFLAGS], i64] & F_RAW) != 0] {
                    // limit[i = 0]: declares i
                    expr id = deref[_ra[s +% NA], i64];
                    expr ls = deref[_ra[id +% NE], i64];
                    declare_local[ls];
                    gen_init[sym_slot[as_sym[ls]], deref[_ra[ls +% STYPE], i64], deref[_ra[s +% NB], i64]];
                } else {
                    gen_set[s];
                };
            },
            N_RETURN => {
                if[deref[_ra[s +% NA], i64] == 0] {
                    gen_posts[0];
                    run_defers[0, 0];
                    ln[];
                    if[gget_G_gmain[] == 1] {
                        e["ret i64 0\n"];
                    } else {
                        e["ret void\n"];
                    };
                    gset_G_term[1];
                } else {
                    gen_return_value[deref[_ra[s +% NA], i64]];
                };
            },
            N_BREAK => {
                run_defers[G_loop_depth_at[], 0];
                jmp[G_loop_break_at[]];
            },
            N_CONTINUE => {
                run_defers[G_loop_depth_at[], 0];
                jmp[G_loop_continue_at[]];
            },
            N_HALT => {
                call_void0["__sigma_halt"];
                ln[];
                e["halt\n"];
                gset_G_term[1];
            },
            N_IF => { gen_if[s]; },
            N_GUARD => { gen_guard[s]; },
            N_LIMIT => { gen_limit[s]; },
            N_OVER => { gen_over[s]; },
            N_MATCH => { gen_match[s, 0]; },
            N_EXPRSTMT => {
                if[deref[_ra[s +% NA], i64] != 0 && deref[_ra[deref[_ra[s +% NA], i64]], i64] == N_RAWBLOCK] {
                    gen_raw_inline[deref[_ra[s +% NA], i64]];
                } else {
                    gen_expr[deref[_ra[s +% NA], i64]];
                };
            },
            N_BLOCK => { gen_block[s]; },
            N_DEFER => {
                // defer / errdefer (book 23.7): remembered, run at scope exit
                if[gget_G_ndefer[] >= G_defercap] {
                    gset_G_defers[fe_grow[gget_G_defers[], G_defercap *% 16]];
                    set G_defercap = G_defercap *% 2;
                };
                set deref[_ra[gget_G_defers[] +% gget_G_ndefer[] *% 16], i64]      = s;
                set deref[_ra[gget_G_defers[] +% gget_G_ndefer[] *% 16 +% 8], i64] = G_depth;
                gset_G_ndefer[gget_G_ndefer[] + (1)];
            },
            N_BLOCKEXPR => { gen_block[deref[_ra[s +% NA], i64]]; },
            N_ASSERT => {
                // a refinement check (book 2.3.3): R011 when it fails
                expr av = gen_expr[deref[_ra[s +% NA], i64]];
                check_contract[av, s];
            },
            _ => {},
        };
    };
}

// a block: its statements, then the defers it registered (reverse order)
export func gen_block[b: i64] {
    @unsafe {
        set G_depth += 1;
        expr start = gget_G_ndefer[];
        gen_stmts[deref[_ra[b +% NA], i64], 0];
        if[gget_G_term[] == 0] {
            run_defers_from[start, 0];
        };
        gset_G_ndefer[start];
        set G_depth -= 1;
    };
}

export func gset_G_defercap[v: i64] {
    set G_defercap = v;
}

// shared state: reads of G_depth from other modules
export func gget_G_depth[] return[i64] {
    return G_depth;
}

export func gset_G_depth[v: i64] {
    set G_depth = v;
}
