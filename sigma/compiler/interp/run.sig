/*
 * compiler/interp/run — part of the SigScript interpreter (see interp.sig).
 */

use[rt_memcpy from rt];
use[isys_call from sigma::compiler::interp::syscalls];
use[at8, ib, ierr, ld, lshr, ovf_store, put8, st from sigma::compiler::interp::text];
use[
    FMAX,
    FPTR_BASE,
    G_fdec,
    G_sk,
    G_sv,
    G_tsg,
    SYM_FUNC,
    TK_FLT,
    TK_INT,
    align_up,
    mem_ld,
    mem_st,
    norm,
    of_f64,
    sext_bits,
    sym_find,
    tagg,
    tbits_of,
    tkind,
    to_f64,
    tres,
    tsize,
    zext_bits,
    from sigma::compiler::interp::types
];
use[
    G_abort,
    G_depth,
    G_phit,
    G_repl,
    G_sp,
    G_stk_end,
    G_sys_exit,
    G_sys_exit_group,
    O_ALLOCA,
    O_CALL,
    O_CEQ,
    O_CNE,
    O_CSGE,
    O_CSGT,
    O_CSLE,
    O_CSLT,
    O_CTZ,
    O_CUGE,
    O_CUGT,
    O_CULE,
    O_CULT,
    O_FAST,
    O_JMP,
    O_JNZ,
    O_LD64,
    O_LDI32,
    O_LDU32,
    O_LDU8,
    O_PHI,
    O_POPCNT,
    O_ST32,
    O_ST64,
    binop,
    cast,
    chk_fail,
    intrinsic,
    rd,
    smulh,
    sym_find_func,
    ucmp_lt,
    umulh,
    from sigma::compiler::interp::ops
];
use[G_host_safe, host_out from sigma::compiler::interp::load];
use[
    D_BPC,
    D_CODE,
    D_CONST,
    D_ENV,
    D_FRAME,
    D_NBLK,
    D_NCONST,
    D_NINS,
    D_NPARAM,
    D_NSLOT,
    G_env,
    from sigma::compiler::interp::decode_ins
];
use[decode, decoded from sigma::compiler::interp::decode];

export func interp_main[argc: i64, argv: i64] return[i64] {
    expr s = sym_find["main", 4];
    if[s < 0 || at8[G_sk, s] != SYM_FUNC] {
        ierr["the program has no main"];
    };
    expr fi = at8[G_sv, s];
    expr d  = decoded[fi];
    expr fr = frame_at[fi, G_sp];
    expr np = at8[d, D_NPARAM];
    if[np >= 1] {
        st[fr, argc];
    };
    if[np >= 2] {
        st[fr +% 8, argv];
    };
    return run_fn[fi, fr];
}

// where function fi's frame goes when the stack is at sp: its constants
// come first, below the frame pointer
export func frame_at[fi: i64, sp: i64] return[i64] {
    expr d = decoded[fi];
    return align_up[sp +% at8[d, D_NCONST] *% 8, 16];
}

// call function fi (a SYM_FUNC index) whose frame, args in its first slots,
// starts at fr; its result (an aggregate: the address of its bytes)
func run_fn[fi: i64, fr: i64] return[i64] {
    return run_at[fi, fr, 0, 0];
}

// run_fn with the scratch (allocas, aggregates) at scr0 instead of after the
// slots (scr0 != 0), from instruction pc0: the REPL's way into main
export func run_at[fi: i64, fr: i64, scr0: i64, pc0: i64] return[i64] {
    @unsafe {
        mut d: i64 = at8[G_fdec, fi];
        if[d == 0] {
            set d = decode[fi];
        };
        expr code    = at8[d, D_CODE];
        expr cp      = at8[d, D_CONST];
        expr bpc     = at8[d, D_BPC];
        mut scr: i64 = fr +% ((at8[d, D_NSLOT] *% 8 +% 15) & (0 -% 16));
        set G_sp     = fr +% at8[d, D_FRAME];
        if[scr0 != 0] {
            set scr  = scr0;
            set G_sp = fr +% ((at8[d, D_NSLOT] *% 8 +% 15) & (0 -% 16));
        };
        if[G_sp > G_stk_end] {
            chk_fail["sigc run: interpreter: stack overflow\n", 70];
            return 0;
        };
        expr nk = at8[d, D_NCONST];
        // the constants just below the frame (few: a copy loop, no call)
        expr kb    = fr -% nk *% 8;
        mut k: i64 = 0;
        limit[k < nk][k +%= 1] {
            put8[kb, k, at8[cp, k]];
        };
        if[at8[d, D_ENV] >= 0] {
            put8[fr, at8[d, D_ENV], G_env];
        };
        set G_depth +%= 1;
        if[G_depth > G_host_safe && host_out[] == 1] {
            set G_depth -%= 1;
            return 0;
        };
        mut pc: i64  = pc0;
        mut blk: i64 = 0;
        if[pc0 > 0] {
            // entered in the middle: every fixed alloca's slot first (their
            // addresses are the same every step), and the block pc0 is in
            mut q: i64 = 0;
            limit[q < at8[d, D_NINS]][q +%= 1] {
                expr qi = code +% q *% 64;
                if[ld[qi] == O_ALLOCA && ld[qi +% 48] >= 0] {
                    put8[fr, ld[qi +% 16], scr +% ld[qi +% 48]];
                };
            };
            mut b: i64 = 0;
            limit[b < at8[d, D_NBLK]][b +%= 1] {
                if[at8[bpc, b] <= pc0 && at8[bpc, b] >= at8[bpc, blk]] {
                    set blk = b;
                };
            };
        };
        limit {
            // G_abort (the REPL's step ended) is tested where control
            // moves: branches, after calls, before a syscall; never
            // set outside the REPL
            expr ins = code +% pc *% 64;
            expr opc = ld[ins];
            expr ty  = ld[ins +% 8];
            expr dst = ld[ins +% 16];
            set pc +%= 1;
            match opc {
                1 => {
                    put8[fr, dst, at8[fr, ld[ins +% 24]]];
                },
                29 => {
                    expr p = at8[fr, ld[ins +% 24]];
                    if[p == 0] {
                        chk_fail["Null pointer dereference\n", 2];
                        set G_depth -%= 1;
                        return 0;
                    };
                    expr sz = ld[ins +% 40];
                    if[sz != 0] {
                        expr buf = scr +% ld[ins +% 48];
                        rt_memcpy[buf, p, sz];
                        put8[fr, dst, buf];
                    } else {
                        put8[fr, dst, mem_ld[p, ty]];
                    };
                },
                30 => {
                    expr v = at8[fr, ld[ins +% 24]];
                    expr p = at8[fr, ld[ins +% 32]];
                    if[p == 0] {
                        chk_fail["Null pointer dereference\n", 2];
                        set G_depth -%= 1;
                        return 0;
                    };
                    expr sz = ld[ins +% 40];
                    if[sz != 0] {
                        rt_memcpy[p, v, sz];
                    } else {
                        mem_st[p, ty, v];
                    };
                },
                39 | 40 | 41 => {
                    mut tb: i64 = 0;
                    mut mv: i64 = 0; // the edge's phi sources (phi_moves), or 0
                    if[opc == O_JMP] {
                        set tb = ld[ins +% 24];
                        set mv = ld[ins +% 48];
                    } elif[opc == O_JNZ] {
                        if[at8[fr, ld[ins +% 24]] != 0] {
                            set tb = ld[ins +% 32];
                            set mv = ld[ins +% 48];
                        } else {
                            set tb = ld[ins +% 40];
                            set mv = ld[ins +% 56];
                        };
                    } else {
                        expr ix = at8[fr, ld[ins +% 24]];
                        expr n  = ld[ins +% 56];
                        if[ix >= 0 && ix < n] {
                            set tb = at8[ld[ins +% 48], ix];
                        } else {
                            set tb = ld[ins +% 32];
                        };
                    };
                    set pc = at8[bpc, tb];
                    // the phis at the head of the target, from blk, all at once
                    mut np: i64 = 0;
                    if[mv != 0] {
                        set np     = ld[mv];
                        mut m: i64 = 0;
                        limit[m < np][m +%= 1] {
                            put8[G_phit, m, at8[fr, at8[mv, m +% 1]]];
                        };
                    };
                    limit[mv == 0 && ld[code +% (pc +% np) *% 64] == O_PHI][np +%= 1] {
                        expr pi        = code +% (pc +% np) *% 64;
                        expr pairs     = ld[pi +% 48];
                        expr n         = ld[pi +% 56];
                        mut j: i64     = 0;
                        mut found: i64 = 0;
                        limit[j < n][j +%= 1] {
                            if[at8[pairs, j *% 2] == blk] {
                                put8[G_phit, np, at8[fr, at8[pairs, j *% 2 +% 1]]];
                                set found = 1;
                                break;
                            };
                        };
                        if[found == 0] {
                            ierr["a phi with no entry for the block it was reached from"];
                        };
                    };
                    mut k: i64 = 0;
                    limit[k < np][k +%= 1] {
                        expr pi = code +% (pc +% k) *% 64;
                        put8[fr, ld[pi +% 16], at8[G_phit, k]];
                    };
                    set pc +%= np;
                    set blk = tb;
                    if[G_abort == 1] {
                        set G_depth -%= 1;
                        return 0;
                    };
                },
                66 => {
                    // the 64-bit integer ops (O_FAST + op): no type to consult
                    put8[fr, dst, at8[fr, ld[ins +% 24]] +% at8[fr, ld[ins +% 32]]];
                },
                67 => {
                    // sub
                    put8[fr, dst, at8[fr, ld[ins +% 24]] -% at8[fr, ld[ins +% 32]]];
                },
                68 => {
                    // mul
                    put8[fr, dst, at8[fr, ld[ins +% 24]] *% at8[fr, ld[ins +% 32]]];
                },
                69 => {
                    // div: zero and -1 (MIN / -1) go to binop, which traps
                    expr x     = at8[fr, ld[ins +% 24]];
                    expr y     = at8[fr, ld[ins +% 32]];
                    mut r: i64 = 0;
                    if[y != 0 && y != 0 -% 1] {
                        set r = x / y;
                    } else {
                        set r = binop[opc -% O_FAST, ty, x, y];
                    };
                    put8[fr, dst, r];
                },
                71 => {
                    // rem
                    expr x     = at8[fr, ld[ins +% 24]];
                    expr y     = at8[fr, ld[ins +% 32]];
                    mut r: i64 = 0;
                    if[y != 0 && y != 0 -% 1] {
                        set r = x % y;
                    } else {
                        set r = binop[opc -% O_FAST, ty, x, y];
                    };
                    put8[fr, dst, r];
                },
                73 => {
                    // and
                    put8[fr, dst, at8[fr, ld[ins +% 24]] & at8[fr, ld[ins +% 32]]];
                },
                74 => {
                    // or
                    put8[fr, dst, at8[fr, ld[ins +% 24]] | at8[fr, ld[ins +% 32]]];
                },
                75 => {
                    // xor
                    put8[fr, dst, at8[fr, ld[ins +% 24]] ^^ at8[fr, ld[ins +% 32]]];
                },
                76 => {
                    // shl
                    put8[fr, dst, at8[fr, ld[ins +% 24]] << (at8[fr, ld[ins +% 32]] & 63)];
                },
                77 => {
                    // shr
                    put8[fr, dst, lshr[at8[fr, ld[ins +% 24]], at8[fr, ld[ins +% 32]] & 63]];
                },
                78 => {
                    // sar
                    put8[fr, dst, at8[fr, ld[ins +% 24]] >> (at8[fr, ld[ins +% 32]] & 63)];
                },
                81 => {
                    // ceq
                    expr x     = at8[fr, ld[ins +% 24]];
                    expr y     = at8[fr, ld[ins +% 32]];
                    mut r: i64 = 0;
                    if[x == y] {
                        set r = 1;
                    };
                    put8[fr, dst, r];
                },
                82 => {
                    // cne
                    expr x     = at8[fr, ld[ins +% 24]];
                    expr y     = at8[fr, ld[ins +% 32]];
                    mut r: i64 = 0;
                    if[x != y] {
                        set r = 1;
                    };
                    put8[fr, dst, r];
                },
                83 => {
                    // cslt
                    expr x     = at8[fr, ld[ins +% 24]];
                    expr y     = at8[fr, ld[ins +% 32]];
                    mut r: i64 = 0;
                    if[x < y] {
                        set r = 1;
                    };
                    put8[fr, dst, r];
                },
                84 => {
                    // csle
                    expr x     = at8[fr, ld[ins +% 24]];
                    expr y     = at8[fr, ld[ins +% 32]];
                    mut r: i64 = 0;
                    if[x <= y] {
                        set r = 1;
                    };
                    put8[fr, dst, r];
                },
                85 => {
                    // csgt
                    expr x     = at8[fr, ld[ins +% 24]];
                    expr y     = at8[fr, ld[ins +% 32]];
                    mut r: i64 = 0;
                    if[x > y] {
                        set r = 1;
                    };
                    put8[fr, dst, r];
                },
                86 => {
                    // csge
                    expr x     = at8[fr, ld[ins +% 24]];
                    expr y     = at8[fr, ld[ins +% 32]];
                    mut r: i64 = 0;
                    if[x >= y] {
                        set r = 1;
                    };
                    put8[fr, dst, r];
                },
                87 => {
                    // cult
                    expr x     = at8[fr, ld[ins +% 24]];
                    expr y     = at8[fr, ld[ins +% 32]];
                    mut r: i64 = 0;
                    if[bitcast[x, u64] < bitcast[y, u64]] {
                        set r = 1;
                    };
                    put8[fr, dst, r];
                },
                88 => {
                    // cule
                    expr x     = at8[fr, ld[ins +% 24]];
                    expr y     = at8[fr, ld[ins +% 32]];
                    mut r: i64 = 0;
                    if[bitcast[x, u64] <= bitcast[y, u64]] {
                        set r = 1;
                    };
                    put8[fr, dst, r];
                },
                89 => {
                    // cugt
                    expr x     = at8[fr, ld[ins +% 24]];
                    expr y     = at8[fr, ld[ins +% 32]];
                    mut r: i64 = 0;
                    if[bitcast[x, u64] > bitcast[y, u64]] {
                        set r = 1;
                    };
                    put8[fr, dst, r];
                },
                90 => {
                    // cuge
                    expr x     = at8[fr, ld[ins +% 24]];
                    expr y     = at8[fr, ld[ins +% 32]];
                    mut r: i64 = 0;
                    if[bitcast[x, u64] >= bitcast[y, u64]] {
                        set r = 1;
                    };
                    put8[fr, dst, r];
                },
                91 => {
                    // smulh
                    put8[fr, dst, smulh[at8[fr, ld[ins +% 24]], at8[fr, ld[ins +% 32]]]];
                },
                92 => {
                    // umulh
                    put8[fr, dst, umulh[at8[fr, ld[ins +% 24]], at8[fr, ld[ins +% 32]]]];
                },
                70 | 72 => {
                    // udiv, urem
                    put8[fr, dst, binop[opc -% O_FAST, ty, at8[fr, ld[ins +% 24]], at8[fr, ld[ins +% 32]]]];
                },
                2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 | 12 | 13 | 14 | 17 | 18 | 19 | 20 | 21 | 22 | 23 | 24 | 25 | 26 | 27 | 28 => {
                    put8[fr, dst, binop[
                        opc,
                        ty,
                        at8[fr, ld[ins +% 24]],
                        at8[fr, ld[ins +% 32]],
                    ]];
                },
                33 => {
                    put8[fr, dst, at8[fr, ld[ins +% 24]] +% ld[ins +% 48]];
                },
                32 => {
                    put8[fr, dst, at8[fr, ld[ins +% 24]] +% at8[fr, ld[ins +% 32]]];
                },
                34 => {
                    put8[fr, dst, at8[fr, ld[ins +% 24]] +% at8[fr, ld[ins +% 32]] *% ld[ins +% 48]];
                },
                31 => {
                    expr x = ld[ins +% 48];
                    if[x >= 0] {
                        put8[fr, dst, scr +% x];
                    } else {
                        expr n   = at8[fr, ld[ins +% 24]] *% tsize[ty];
                        expr at  = align_up[G_sp, 16];
                        set G_sp = at +% align_up[n, 16];
                        put8[fr, dst, at];
                    };
                },
                35 => {
                    put8[fr, dst, cast[
                        ld[ins +% 48],
                        ty,
                        ld[ins +% 56],
                        at8[fr, ld[ins +% 24]],
                    ]];
                },
                37 | 38 => {
                    do_call[ins, fr, cp, scr];
                    if[G_abort == 1] {
                        set G_depth -%= 1;
                        return 0;
                    };
                },
                42 => {
                    set G_depth -%= 1;
                    if[ld[ins +% 48] == 1] {
                        return at8[fr, ld[ins +% 24]];
                    };
                    return 0;
                },
                45 => {
                    expr args   = ld[ins +% 32];
                    expr n      = ld[ins +% 40];
                    mut a1: i64 = 0;
                    mut a2: i64 = 0;
                    mut a3: i64 = 0;
                    mut a4: i64 = 0;
                    mut a5: i64 = 0;
                    mut a6: i64 = 0;
                    if[n > 0] { set a1 = at8[fr, at8[args, 0]]; };
                    if[n > 1] { set a2 = at8[fr, at8[args, 1]]; };
                    if[n > 2] { set a3 = at8[fr, at8[args, 2]]; };
                    if[n > 3] { set a4 = at8[fr, at8[args, 3]]; };
                    if[n > 4] { set a5 = at8[fr, at8[args, 4]]; };
                    if[n > 5] { set a6 = at8[fr, at8[args, 5]]; };
                    expr sid = ld[ins +% 48];
                    if[G_repl == 1 && (sid == G_sys_exit || sid == G_sys_exit_group)] {
                        // the REPL: the program ending ends this input, not sigc
                        set G_abort = 1;
                        set G_depth -%= 1;
                        return 0;
                    };
                    if[G_abort == 1] {
                        set G_depth -%= 1;
                        return 0;
                    };
                    expr r = isys_call[sid, a1, a2, a3, a4, a5, a6];
                    if[dst >= 0] {
                        put8[fr, dst, r];
                    };
                },
                44 => {
                    do_chk[ins, fr, cp];
                    if[G_abort == 1] {
                        set G_depth -%= 1;
                        return 0;
                    };
                },
                15 => {
                    put8[fr, dst, norm[~at8[fr, ld[ins +% 24]], ty]];
                },
                16 => {
                    expr v = at8[fr, ld[ins +% 24]];
                    if[tkind[ty] == TK_FLT] {
                        put8[fr, dst, of_f64[0.0 - to_f64[v, ty], ty]];
                    } else {
                        put8[fr, dst, norm[0 -% v, ty]];
                    };
                },
                48 | 49 | 50 => {
                    put8[fr, dst, bitcount[
                        opc,
                        ty,
                        at8[fr, ld[ins +% 24]],
                    ]];
                },
                46 => {
                    expr p   = at8[fr, ld[ins +% 24]];
                    expr old = mem_ld[p, ty];
                    if[old == at8[fr, ld[ins +% 32]]] {
                        mem_st[
                            p,
                            ty,
                            at8[fr, ld[ins +% 40]],
                        ];
                    };
                    if[dst >= 0] {
                        put8[fr, dst, old];
                    };
                },
                47 => {
                },
                43 => {
                    chk_fail["sigc run: interpreter: reached code that must never run (sigIL halt)\n", 134];
                    set G_depth -%= 1;
                    return 0;
                },
                36 => {
                    // only reached by falling into a block, never done: an entry phi
                    ierr["a phi reached without a branch"];
                },
                100 | 101 | 102 | 103 | 107 => {
                    expr p = at8[fr, ld[ins +% 24]];
                    if[p == 0] {
                        chk_fail["Null pointer dereference\n", 2];
                        set G_depth -%= 1;
                        return 0;
                    };
                    mut v: i64 = 0;
                    if[opc == O_LD64] {
                        set v = ld[p];
                    } elif[opc == O_LDI32] {
                        set v = deref[bitcast[p, rawptr], i32] as i64;
                    } elif[opc == O_LDU32] {
                        set v = deref[bitcast[p, rawptr], u32] as i64;
                    } elif[opc == O_LDU8] {
                        set v = deref[bitcast[p, rawptr], u8] as i64;
                    } else {
                        set v = (deref[bitcast[p, rawptr], u8] as i64) & 1;
                    };
                    put8[fr, dst, v];
                },
                104 | 105 | 106 => {
                    expr v = at8[fr, ld[ins +% 24]];
                    expr p = at8[fr, ld[ins +% 32]];
                    if[p == 0] {
                        chk_fail["Null pointer dereference\n", 2];
                        set G_depth -%= 1;
                        return 0;
                    };
                    if[opc == O_ST64] {
                        st[p, v];
                    } elif[opc == O_ST32] {
                        set deref[bitcast[p, rawptr], u32] = (v & 4294967295) as u32;
                    } else {
                        set deref[bitcast[p, rawptr], u8] = (v & 255) as u8;
                    };
                },
                112 => {
                    call_direct[ld[ins +% 48], ins, fr, dst];
                    if[G_abort == 1] {
                        set G_depth -%= 1;
                        return 0;
                    };
                },
                114 => {
                    // through a pointer: FPTR_BASE + 16 * index; an index
                    // below FMAX is a SYM_FUNC's
                    expr ix = (at8[fr, ld[ins +% 24]] -% FPTR_BASE) >> 4;
                    if[ix >= 0 && ix < FMAX] {
                        call_direct[ix, ins, fr, dst];
                    } else {
                        do_call[ins, fr, cp, scr];
                    };
                    if[G_abort == 1] {
                        set G_depth -%= 1;
                        return 0;
                    };
                },
                113 => {
                    mut v: i64 = at8[fr, ld[ins +% 24]];
                    expr pre   = ld[ins +% 32];
                    if[pre != 0] {
                        expr sh = pre >> 2;
                        if[(pre & 3) == 2] {
                            set v = (v << sh) >> sh;
                        } else {
                            set v = bitcast[bitcast[v << sh, u64] >> (sh as u64), i64];
                        };
                    };
                    expr post = ld[ins +% 40];
                    if[post != 0] {
                        expr sh = post >> 2;
                        if[(post & 3) == 2] {
                            set v = (v << sh) >> sh;
                        } else {
                            set v = bitcast[bitcast[v << sh, u64] >> (sh as u64), i64];
                        };
                    };
                    put8[fr, dst, v];
                },
                115 => {
                    expr a  = at8[fr, ld[ins +% 24]];
                    expr b  = at8[fr, ld[ins +% 32]];
                    expr r  = a +% b;
                    expr x1 = a ^^ r;
                    expr x2 = b ^^ r;
                    expr m  = x1 & x2;
                    expr c  = ovf_store[fr, ins, dst, r, x1, x2, m];
                    expr j  = ins +% 320;
                    if[c != 0] {
                        set blk = ld[j +% 32];
                        set pc  = ld[j +% 48];
                    } else {
                        set blk = ld[j +% 40];
                        set pc  = ld[j +% 56];
                    };
                    if[G_abort == 1] {
                        set G_depth -%= 1;
                        return 0;
                    };
                },
                117 => {
                    expr a  = at8[fr, ld[ins +% 24]];
                    expr b  = at8[fr, ld[ins +% 32]];
                    expr r  = a *% b;
                    expr sg = r >> 63;
                    // both in [-2^31, 2^31): the product fits, its high
                    // half is r's sign; only otherwise call smulh (a call
                    // here costs the loop its registers)
                    mut h: i64 = sg;
                    if[((a +% 2147483648) >> 32) != 0 || ((b +% 2147483648) >> 32) != 0] {
                        set h = smulh[a, b];
                    };
                    mut c: i64 = 0;
                    if[h != sg] {
                        set c = 1;
                    };
                    put8[fr, dst, r];
                    put8[fr, ld[ins +% 80], h];
                    put8[fr, ld[ins +% 144], sg];
                    put8[fr, ld[ins +% 208], c];
                    expr j = ins +% 256;
                    if[c != 0] {
                        set blk = ld[j +% 32];
                        set pc  = ld[j +% 48];
                    } else {
                        set blk = ld[j +% 40];
                        set pc  = ld[j +% 56];
                    };
                    if[G_abort == 1] {
                        set G_depth -%= 1;
                        return 0;
                    };
                },
                116 => {
                    expr x     = at8[fr, ld[ins +% 24]];
                    expr y     = at8[fr, ld[ins +% 32]];
                    expr bop   = ld[ins +% 48];
                    mut c: i64 = 0;
                    if[bop == O_CSLT] {
                        if[x < y] { set c = 1; };
                    } elif[bop == O_CEQ] {
                        if[x == y] { set c = 1; };
                    } elif[bop == O_CNE] {
                        if[x != y] { set c = 1; };
                    } elif[bop == O_CSGT] {
                        if[x > y] { set c = 1; };
                    } elif[bop == O_CSGE] {
                        if[x >= y] { set c = 1; };
                    } elif[bop == O_CSLE] {
                        if[x <= y] { set c = 1; };
                    } else {
                        expr ux = bitcast[x, u64];
                        expr uy = bitcast[y, u64];
                        if[(bop == O_CULT && ux < uy) || (bop == O_CULE && ux <= uy) || (bop == O_CUGT && ux > uy) || (bop == O_CUGE && ux >= uy)] {
                            set c = 1;
                        };
                    };
                    put8[fr, dst, c];
                    expr j = ins +% 64;
                    if[c != 0] {
                        set blk = ld[j +% 32];
                        set pc  = ld[j +% 48];
                    } else {
                        set blk = ld[j +% 40];
                        set pc  = ld[j +% 56];
                    };
                    if[G_abort == 1] {
                        set G_depth -%= 1;
                        return 0;
                    };
                },
                118 => {
                    expr a  = at8[fr, ld[ins +% 24]];
                    expr b  = at8[fr, ld[ins +% 32]];
                    expr r  = a -% b;
                    expr x1 = a ^^ b;
                    expr x2 = a ^^ r;
                    expr m  = x1 & x2;
                    expr c  = ovf_store[fr, ins, dst, r, x1, x2, m];
                    expr j  = ins +% 320;
                    if[c != 0] {
                        set blk = ld[j +% 32];
                        set pc  = ld[j +% 48];
                    } else {
                        set blk = ld[j +% 40];
                        set pc  = ld[j +% 56];
                    };
                    if[G_abort == 1] {
                        set G_depth -%= 1;
                        return 0;
                    };
                },
                119 => {
                    // a: the dividend (ins), b: the divisor (the next ceq)
                    mut x1: i64 = 0;
                    if[at8[fr, ld[ins +% 24]] == 0 -% 9223372036854775807 -% 1] {
                        set x1 = 1;
                    };
                    mut x2: i64 = 0;
                    if[at8[fr, ld[ins +% 88]] == 0 -% 1] {
                        set x2 = 1;
                    };
                    expr c = x1 & x2;
                    put8[fr, dst, x1];
                    put8[fr, ld[ins +% 80], x2];
                    put8[fr, ld[ins +% 144], c];
                    expr j = ins +% 192;
                    if[c != 0] {
                        set blk = ld[j +% 32];
                        set pc  = ld[j +% 48];
                    } else {
                        set blk = ld[j +% 40];
                        set pc  = ld[j +% 56];
                    };
                    if[G_abort == 1] {
                        set G_depth -%= 1;
                        return 0;
                    };
                },
                110 => {
                    set blk = ld[ins +% 24];
                    set pc  = ld[ins +% 32];
                    if[G_abort == 1] {
                        set G_depth -%= 1;
                        return 0;
                    };
                },
                111 => {
                    if[at8[fr, ld[ins +% 24]] != 0] {
                        set blk = ld[ins +% 32];
                        set pc  = ld[ins +% 48];
                    } else {
                        set blk = ld[ins +% 40];
                        set pc  = ld[ins +% 56];
                    };
                    if[G_abort == 1] {
                        set G_depth -%= 1;
                        return 0;
                    };
                },
                _ => {
                    ierr["an instruction the interpreter cannot run"];
                },
            };
        };
        return 0;
    };
}

func bitcount[opc: i64, t: i64, v0: i64] return[i64] {
    expr bits  = tbits_of[t];
    expr v     = zext_bits[v0, bits];
    mut n: i64 = 0;
    if[opc == O_POPCNT] {
        mut i: i64 = 0;
        limit[i < bits][i +%= 1] {
            if[(lshr[v, i] & 1) == 1] {
                set n += 1;
            };
        };
        return n;
    };
    if[opc == O_CTZ] {
        limit[n < bits && (lshr[v, n] & 1) == 0][n +%= 1] {};
        return n;
    };
    limit[n < bits && (lshr[v, bits -% 1 -% n] & 1) == 0][n +%= 1] {};
    return n;
}

func do_chk[ins: i64, fr: i64, cp: i64] {
    expr kind = ld[ins +% 48];
    expr a    = rd[fr, cp, ld[ins +% 24]];
    if[kind == 1] {
        expr ty      = ld[ins +% 8];
        expr bits    = tbits_of[ty];
        expr lo      = rd[fr, cp, ld[ins +% 32]];
        expr hi      = rd[fr, cp, ld[ins +% 40]];
        mut bad: i64 = 0;
        if[at8[G_tsg, tres[ty]] == 1 || tkind[ty] != TK_INT] {
            expr v = sext_bits[a, bits];
            if[v < sext_bits[lo, bits] || v > sext_bits[hi, bits]] {
                set bad = 1;
            };
        } else {
            if[ucmp_lt[zext_bits[a, bits], zext_bits[lo, bits]] == 1 || ucmp_lt[zext_bits[hi, bits], zext_bits[a, bits]] == 1] {
                set bad = 1;
            };
        };
        if[bad == 1] {
            chk_fail["Cast range check failed\n", 13];
        };
        return;
    };
    if[(kind == 2 || kind == 3) && a == 0] {
        chk_fail["Null pointer dereference\n", 2];
    };
    if[kind == 4] {
        expr al = rd[fr, cp, ld[ins +% 32]];
        if[al > 1 && (a & (al -% 1)) != 0] {
            chk_fail["Misaligned access\n", 8];
        };
    };
    if[kind == 5] {
        expr tag = rd[fr, cp, ld[ins +% 32]];
        if[ib[a] != (tag & 255)] {
            chk_fail["Union tag mismatch\n", 3];
        };
    };
}

// O_CALLF: a direct call; the callee's frame after ours, its constants
// below it, the args in its first slots
func call_direct[cfi: i64, ins: i64, fr: i64, dst: i64] {
    @unsafe {
        mut cd: i64 = deref[bitcast[G_fdec +% cfi *% 8, rawptr], i64];
        if[cd == 0] {
            set cd = decode[cfi];
        };
        expr sp0   = G_sp;
        expr cfr   = (sp0 +% deref[bitcast[cd +% D_NCONST *% 8, rawptr], i64] *% 8 +% 15) & (0 -% 16);
        expr args  = ld[ins +% 32];
        expr n     = ld[ins +% 40];
        mut i: i64 = 0;
        limit[i < n][i +%= 1] {
            set deref[
                bitcast[cfr +% i *% 8, rawptr],
                i64,
            ] = at8[fr, deref[bitcast[args +% (i *% 2 +% 1) *% 8, rawptr], i64]];
        };
        // a closure's environment (+56: its operand << 1 | 1, or 0)
        expr ev = ld[ins +% 56];
        if[ev != 0] {
            set G_env = at8[fr, (ev >> 1)];
        };
        expr r   = run_at[cfi, cfr, 0, 0];
        set G_sp = sp0;
        if[dst >= 0] {
            put8[fr, dst, r];
        };
    };
}

func do_call[ins: i64, fr: i64, cp: i64, scr: i64] {
    @unsafe {
        expr opc   = ld[ins];
        expr rt    = ld[ins +% 8];
        expr dst   = ld[ins +% 16];
        expr args  = ld[ins +% 32];
        expr n     = ld[ins +% 40];
        mut s: i64 = 0 -% 1;
        if[opc == O_CALL] {
            set s = ld[ins +% 24];
        } else {
            expr fp = rd[fr, cp, ld[ins +% 24]];
            expr ix = (fp -% FPTR_BASE) / 16;
            if[fp < FPTR_BASE || ix < 0] {
                ierr["a call through a pointer that is no function of the program"];
            };
            if[ix < FMAX] {
                set s = sym_find_func[ix];
            } else {
                set s = ix -% FMAX;
            };
        };
        expr k = deref[bitcast[G_sk +% s *% 8, rawptr], i64];
        // the callee's frame starts after ours; its first slots hold the args
        expr sp0     = G_sp;
        mut cfr: i64 = align_up[G_sp, 16];
        if[k == SYM_FUNC] {
            set cfr = frame_at[deref[bitcast[G_sv +% s *% 8, rawptr], i64], G_sp];
        };
        mut i: i64 = 0;
        limit[i < n][i +%= 1] {
            st[cfr +% i *% 8, rd[fr, cp, deref[bitcast[args +% (i *% 2 +% 1) *% 8, rawptr], i64]]];
        };
        expr ev = ld[ins +% 56];
        if[ev != 0] {
            set G_env = rd[fr, cp, ev >> 1];
        };
        mut r: i64 = 0;
        if[k == SYM_FUNC] {
            set r = run_fn[deref[bitcast[G_sv +% s *% 8, rawptr], i64], cfr];
        } else {
            set r = intrinsic[s, cfr, n];
        };
        set G_sp = sp0;
        if[dst >= 0] {
            if[tagg[rt] == 1] {
                // the result's bytes are in the callee's frame: copy them now
                expr buf = scr +% ld[ins +% 48];
                rt_memcpy[buf, r, tsize[rt]];
                st[fr +% dst *% 8, buf];
            } else {
                st[fr +% dst *% 8, norm[r, rt]];
            };
        };
    };
}

// the symbol of function index fi
