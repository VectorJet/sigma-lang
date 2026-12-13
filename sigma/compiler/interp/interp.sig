/*
 * compiler/interp/interp — the SigScript interpreter (docs/internals/sigscript-interp.md).
 *
 * It runs a program's sigIL, the same text sigil compiles: the program's
 * modules (std included) and runtime/sigma_rt.sigil. Nothing is compiled to
 * machine code, so a program runs on any host sigc runs on.
 *
 *   load    every line of the sources once: types, data (allocated and
 *           filled), function headers, the labels of @asm-only functions
 *   decode  a function the first time it is called: its instructions into
 *           fixed 8-word records (IW), its temporaries into frame slots
 *   run     a register machine over a frame per call: slots of 64 bits for
 *           scalars, and fixed frame space for each aggregate value and
 *           alloca; phis are taken on the edge into their block
 *
 * The program's memory is the host's: a pointer in the program is an
 * address, and a syscall is sigc's own std::platform::syscall::calls::sys_NAME
 * (interp/syscalls). A function pointer is FPTR_BASE + 16 * index. An @asm
 * function whose body is one move of a constant into the return register is
 * that constant; the atomics are done in place (one thread); task switching
 * and threads are not supported yet.
 *
 * The modules, each importing only the ones above it:
 *
 *   text        bytes and cells, errors (ierr), the line cursor, numbers
 *   types       sigIL types and their layout, values of a type (mem_ld,
 *               mem_st), floats, the symbol and function tables
 *   ops         the opcodes (O_*), the frame stack, binop / fbinop / cast,
 *               the intrinsics and atomics, @asm constants
 *   load        interp_init, interp_load / interp_reload, interp_link
 *   decode_ins  the decoder's state, operands, one instruction line
 *   decode      a function: decode, fuse, specialise
 *   run         interp_main, run_at, calls
 *   interp      this file: the REPL's session (interp_step)
 */

use[cstr_at, cstr_len, fe_alloc, fe_perm_begin, fe_perm_end, range_is from rt];
use[isys_id from sigma::compiler::interp::syscalls];
use[at8, ib, ierr, ld, st from sigma::compiler::interp::text];
use[G_sk, G_sname, G_sv, SYM_FUNC, sym_find from sigma::compiler::interp::types];
use[
    G_abort,
    G_depth,
    G_repl,
    G_sp,
    G_stk,
    G_sys_exit,
    G_sys_exit_group,
    O_CALL,
    O_CALLF,
    from sigma::compiler::interp::ops
];
use[D_CODE, D_LOCS, D_NINS, D_NLOC, D_NPARAM, D_SCR from sigma::compiler::interp::decode_ins];
use[decoded from sigma::compiler::interp::decode];
use[frame_at, run_at from sigma::compiler::interp::run];

// ── the REPL's session ──────────────────────────────────────────────────

const SESSION_SCR: i64 = 16777216; // 16 MiB: main's allocas, fixed across steps

mut G_sscr: i64 = 0;

// the instruction where the code of root line `line` (and later) starts in
// function fi, or -1 when there is none
func line_pc[fi: i64, line: i64] return[i64] {
    expr d     = decoded[fi];
    expr locs  = at8[d, D_LOCS];
    expr n     = at8[d, D_NLOC];
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        if[at8[locs, i *% 2 +% 1] >= line] {
            return at8[locs, i *% 2];
        };
    };
    return 0 -% 1;
}

// run one REPL step: the program's body function from the code of root line
// `line` on (from its start when first is 1); its result
export func interp_step[first: i64, line: i64, argc: i64, argv: i64] return[i64] {
    mut s: i64 = sym_find["__sigma_main", 12];
    if[s < 0] {
        set s = sym_find["main", 4];
    };
    if[s < 0 || at8[G_sk, s] != SYM_FUNC] {
        ierr["the session has no main"];
    };
    if[G_sscr == 0] {
        fe_perm_begin[];
        set G_sscr = fe_alloc[SESSION_SCR];
        fe_perm_end[];
    };
    expr fi = at8[G_sv, s];
    expr d  = decoded[fi];
    if[at8[d, D_SCR] > SESSION_SCR] {
        ierr["the session's locals outgrew the REPL's frame"];
    };
    set G_sp    = G_stk;
    expr fr     = frame_at[fi, G_sp];
    set G_repl  = 1;
    set G_abort = 0;
    if[G_sys_exit < 0 -% 1] {
        set G_sys_exit       = isys_id["exit", 4];
        set G_sys_exit_group = isys_id["exit_group", 10];
    };
    if[first == 1] {
        if[at8[d, D_NPARAM] >= 1] {
            st[fr, argc];
        };
        if[at8[d, D_NPARAM] >= 2] {
            st[fr +% 8, argv];
        };
        return step_result[s, run_at[fi, fr, G_sscr, 0]];
    };
    expr pc = line_pc[fi, line];
    if[pc < 0] {
        // the input made no code (a declaration): nothing to run
        return 0;
    };
    return step_result[s, run_at[fi, fr, G_sscr, pc]];
}

// after a step of a body that returns T!E: an Err goes to the glue main's
// report (std::zork's boundary), entered just after its call of the body
func step_result[s: i64, r: i64] return[i64] {
    set G_depth = 0;
    if[G_abort == 1] {
        set G_abort = 0;
        return 1;
    };
    if[at8[G_sk, s] != SYM_FUNC || range_is[at8[G_sname, s], cstr_len[cstr_at[at8[G_sname, s]]], "__sigma_main"] == 0] {
        return 0;
    };
    if[r == 0 || ib[r] != 1] {
        return 0;
    };
    expr m = sym_find["main", 4];
    if[m < 0] {
        return 1;
    };
    expr mfi   = at8[G_sv, m];
    expr d     = decoded[mfi];
    expr code  = at8[d, D_CODE];
    mut q: i64 = 0;
    limit[q < at8[d, D_NINS]][q +%= 1] {
        expr qi = code +% q *% 64;
        if[(ld[qi] == O_CALL || ld[qi] == O_CALLF) && ld[qi +% 24] == s] {
            set G_sp = G_stk;
            expr fr  = frame_at[mfi, G_sp];
            st[fr +% ld[qi +% 16] *% 8, r];
            run_at[mfi, fr, 0, q +% 1];
            set G_abort = 0;
            set G_depth = 0;
            return 1;
        };
    };
    return 1;
}
