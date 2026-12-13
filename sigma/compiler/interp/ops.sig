/*
 * compiler/interp/ops — part of the SigScript interpreter (see interp.sig).
 */

use[
    cstr_addr,
    cstr_at,
    cstr_len,
    err_cstr,
    fe_alloc,
    fe_exit,
    fe_perm_begin,
    fe_perm_end,
    mem_eq,
    range_is,
    from rt
];
use[
    G_e,
    G_nval,
    G_p,
    at8,
    cat_mem,
    eat,
    ib,
    ierr,
    is_num_start,
    ld,
    line_end_of,
    lshr,
    put8,
    rdnum,
    rdword,
    starts,
    want,
    word_is,
    ws,
    from sigma::compiler::interp::text
];
use[
    FMAX,
    G_ns,
    G_sk,
    G_sname,
    G_sv,
    SYM_FUNC,
    TK_FLT,
    norm,
    of_f64,
    sext_bits,
    tbits_of,
    tkind,
    to_f64,
    zext_bits,
    from sigma::compiler::interp::types
];

// instruction records: IW words
export const IW: i64 = 8;

public const O_COPY: i64    = 1;
public const O_ADD: i64     = 2;
public const O_SUB: i64     = 3;
public const O_MUL: i64     = 4;
public const O_DIV: i64     = 5;
public const O_UDIV: i64    = 6;
public const O_REM: i64     = 7;
public const O_UREM: i64    = 8;
public const O_AND: i64     = 9;
public const O_OR: i64      = 10;
public const O_XOR: i64     = 11;
public const O_SHL: i64     = 12;
public const O_SHR: i64     = 13;
public const O_SAR: i64     = 14;
public const O_NOT: i64     = 15;
public const O_NEG: i64     = 16;
public const O_CEQ: i64     = 17;
public const O_CNE: i64     = 18;
public const O_CSLT: i64    = 19;
public const O_CSLE: i64    = 20;
public const O_CSGT: i64    = 21;
public const O_CSGE: i64    = 22;
public const O_CULT: i64    = 23;
public const O_CULE: i64    = 24;
public const O_CUGT: i64    = 25;
public const O_CUGE: i64    = 26;
public const O_SMULH: i64   = 27;
public const O_UMULH: i64   = 28;
public const O_LOAD: i64    = 29;
public const O_STORE: i64   = 30;
public const O_ALLOCA: i64  = 31;
public const O_OFFSET: i64  = 32;
public const O_FIELD: i64   = 33;
public const O_ELEM: i64    = 34;
public const O_CAST: i64    = 35;
public const O_PHI: i64     = 36;
public const O_CALL: i64    = 37;
public const O_CALLI: i64   = 38;
public const O_JMP: i64     = 39;
public const O_JNZ: i64     = 40;
public const O_SWITCH: i64  = 41;
public const O_RET: i64     = 42;
public const O_HALT: i64    = 43;
public const O_CHK: i64     = 44;
public const O_SYSCALL: i64 = 45;
public const O_CAS: i64     = 46;
public const O_NOP: i64     = 47;
public const O_CTZ: i64     = 48;
public const O_CLZ: i64     = 49;
public const O_POPCNT: i64  = 50;
public const O_AGGCOPY: i64 = 51;
// specialised at decode (specialise): never in sigIL. A 64-bit integer
// binop is its opcode + O_FAST; loads and stores by width; branches to
// phi-free blocks with their target pcs resolved
export const O_FAST: i64   = 64;
export const O_LD64: i64   = 100;
export const O_LDI32: i64  = 101;
export const O_LDU32: i64  = 102;
export const O_LDU8: i64   = 103;
export const O_LDB: i64    = 107; // an i1: the byte's low bit
export const O_ST64: i64   = 104;
export const O_ST32: i64   = 105;
export const O_ST8: i64    = 106;
export const O_JMPF: i64   = 110; // pc at +32
export const O_JNZF: i64   = 111; // pcs at +48 (true), +56 (false)
export const O_CASTI: i64  = 113; // an int / ptr cast: pre-extend (+32) and post-normalize (+40) codes
export const O_ADDV: i64   = 115; // a checked add and its jnz: add, xor, xor, and, cslt 0, jnz (fuse)
export const O_CMPJ: i64   = 116; // a 64-bit compare and the jnz on it; the compare at +48
export const O_MULV: i64   = 117; // a checked mul and its jnz: mul, smulh, sar 63, cne, jnz
export const O_SUBV: i64   = 118; // a checked sub and its jnz: sub, xor a b, xor a r, and, cslt 0, jnz
export const O_DIVG: i64   = 119; // div / rem's MIN / -1 guard: ceq a MIN, ceq b -1, and i1, jnz
export const O_CALLF: i64  = 112; // a call of a SYM_FUNC with a 64-bit or no result: its index at +48
export const O_CALLIF: i64 = 114; // the same through a pointer: call_direct when it names a SYM_FUNC

// ── running ─────────────────────────────────────────────────────────────

export const STACK_BYTES: i64 = 268435456; // 256 MiB of frames, allocas and aggregates

export mut G_stk: i64     = 0;
export mut G_sp: i64      = 0;
export mut G_stk_end: i64 = 0;
export mut G_phit: i64    = 0;
export mut G_depth: i64   = 0;

export func chk_fail[msg_text: cstr, code: i64] {
    err_cstr[msg_text];
    if[G_repl == 1] {
        set G_abort = 1;
        return;
    };
    fe_exit[code];
}

export mut G_repl: i64           = 0; // 1 while the REPL runs a step
export mut G_abort: i64          = 0; // 1: the step ended (exit, a failed check): unwind
export mut G_sys_exit: i64       = 0 -% 2;
export mut G_sys_exit_group: i64 = 0 -% 2;

export func umulh[a: i64, b: i64] return[i64] {
    expr m   = 4294967295;
    expr alo = a & m;
    expr ahi = lshr[a, 32];
    expr blo = b & m;
    expr bhi = lshr[b, 32];
    expr p0  = alo *% blo;
    expr p1  = alo *% bhi;
    expr p2  = ahi *% blo;
    expr p3  = ahi *% bhi;
    expr mid = lshr[p0, 32] +% (p1 & m) +% (p2 & m);
    return p3 +% lshr[p1, 32] +% lshr[p2, 32] +% lshr[mid, 32];
}

export func smulh[a: i64, b: i64] return[i64] {
    mut h: i64 = umulh[a, b];
    if[a < 0] {
        set h = h -% b;
    };
    if[b < 0] {
        set h = h -% a;
    };
    return h;
}

export func ucmp_lt[a: i64, b: i64] return[i64] {
    @unsafe {
        if[bitcast[a, u64] < bitcast[b, u64]] {
            return 1;
        };
        return 0;
    };
}

export func binop[opc: i64, t: i64, a: i64, b: i64] return[i64] {
    expr k = tkind[t];
    if[k == TK_FLT] {
        return fbinop[opc, t, a, b];
    };
    expr bits = tbits_of[t];
    if[opc == O_ADD] { return norm[a +% b, t]; };
    if[opc == O_SUB] { return norm[a -% b, t]; };
    if[opc == O_MUL] { return norm[a *% b, t]; };
    if[opc == O_AND] { return a & b; };
    if[opc == O_OR] { return a | b; };
    if[opc == O_XOR] { return norm[a ^^ b, t]; };
    if[opc == O_SHL] { return norm[a << (b & 63), t]; };
    if[opc == O_SHR] { return norm[lshr[zext_bits[a, bits], b & 63], t]; };
    if[opc == O_SAR] { return norm[sext_bits[a, bits] >> (b & 63), t]; };
    if[opc >= O_CEQ && opc <= O_CUGE] {
        expr sa    = sext_bits[a, bits];
        expr sb    = sext_bits[b, bits];
        expr ua    = zext_bits[a, bits];
        expr ub    = zext_bits[b, bits];
        mut r: i64 = 0;
        if[opc == O_CEQ && ua == ub] { set r = 1; };
        if[opc == O_CNE && ua != ub] { set r = 1; };
        if[opc == O_CSLT && sa < sb] { set r = 1; };
        if[opc == O_CSLE && sa <= sb] { set r = 1; };
        if[opc == O_CSGT && sa > sb] { set r = 1; };
        if[opc == O_CSGE && sa >= sb] { set r = 1; };
        if[opc == O_CULT && ucmp_lt[ua, ub] == 1] { set r = 1; };
        if[opc == O_CULE && ucmp_lt[ub, ua] == 0] { set r = 1; };
        if[opc == O_CUGT && ucmp_lt[ub, ua] == 1] { set r = 1; };
        if[opc == O_CUGE && ucmp_lt[ua, ub] == 0] { set r = 1; };
        return r;
    };
    if[opc == O_DIV || opc == O_REM] {
        expr sa = sext_bits[a, bits];
        expr sb = sext_bits[b, bits];
        if[sb == 0] {
            chk_fail["Division by zero\n", 1];
            return 0;
        };
        if[sb == 0 -% 1] {
            if[opc == O_DIV] {
                return norm[0 -% sa, t];
            };
            return 0;
        };
        if[opc == O_DIV] {
            return norm[sa / sb, t];
        };
        return norm[sa % sb, t];
    };
    if[opc == O_UDIV || opc == O_UREM] {
        @unsafe {
            expr ua = bitcast[zext_bits[a, bits], u64];
            expr ub = bitcast[zext_bits[b, bits], u64];
            if[ub == 0 as u64] {
                chk_fail["Division by zero\n", 1];
                return 0;
            };
            if[opc == O_UDIV] {
                return norm[bitcast[ua / ub, i64], t];
            };
            return norm[bitcast[ua % ub, i64], t];
        };
    };
    if[opc == O_SMULH] { return smulh[a, b]; };
    if[opc == O_UMULH] { return umulh[a, b]; };
    ierr["a binary operation on the wrong type"];
    return 0;
}

func fbinop[opc: i64, t: i64, a: i64, b: i64] return[i64] {
    expr x = to_f64[a, t];
    expr y = to_f64[b, t];
    if[opc == O_ADD] { return of_f64[x + y, t]; };
    if[opc == O_SUB] { return of_f64[x - y, t]; };
    if[opc == O_MUL] { return of_f64[x * y, t]; };
    if[opc == O_DIV] { return of_f64[x / y, t]; };
    mut r: i64 = 0;
    if[opc == O_CEQ && x == y] { set r = 1; };
    if[opc == O_CNE && x != y] { set r = 1; };
    if[(opc == O_CSLT || opc == O_CULT) && x < y] { set r = 1; };
    if[(opc == O_CSLE || opc == O_CULE) && x <= y] { set r = 1; };
    if[(opc == O_CSGT || opc == O_CUGT) && x > y] { set r = 1; };
    if[(opc == O_CSGE || opc == O_CUGE) && x >= y] { set r = 1; };
    if[opc >= O_CEQ && opc <= O_CUGE] {
        return r;
    };
    ierr["a float operation the interpreter does not know"];
    return 0;
}

export func cast[kind: i64, t: i64, u: i64, v: i64] return[i64] {
    expr sb = tbits_of[t];
    if[kind == 1] {
        return norm[zext_bits[v, sb], u];
    };
    if[kind == 2] {
        return norm[sext_bits[v, sb], u];
    };
    if[kind == 3] {
        return norm[v, u];
    };
    if[kind == 4] {
        return norm[v, u];
    };
    if[kind == 5 || kind == 6] {
        expr f = to_f64[v, t];
        return norm[f as i64, u];
    };
    if[kind == 7] {
        return of_f64[sext_bits[v, sb] as f64, u];
    };
    if[kind == 8] {
        @unsafe {
            return of_f64[bitcast[zext_bits[v, sb], u64] as f64, u];
        };
    };
    return of_f64[to_f64[v, t], u];
}

export func rd[fr: i64, cp: i64, x: i64] return[i64] {
    @unsafe {
        return at8[fr, x];
    };
}

// the program's main: argv as the program gets it
export mut G_fsym: i64 = 0;

export func sym_find_func[fi: i64] return[i64] {
    if[G_fsym == 0] {
        fe_perm_begin[];
        set G_fsym = fe_alloc[FMAX *% 8];
        fe_perm_end[];
        mut s: i64 = 0;
        limit[s < G_ns][s +%= 1] {
            if[at8[G_sk, s] == SYM_FUNC] {
                put8[G_fsym, at8[G_sv, s], s];
            };
        };
    };
    return at8[G_fsym, fi];
}

// an @asm function, called with its args in the first slots at a
export func intrinsic[s: i64, a: i64, n: i64] return[i64] {
    expr a0 = ld[a];
    expr a1 = ld[a +% 8];
    expr a2 = ld[a +% 16];
    if[name_has[s, "atomic.ops."] == 1] {
        return atomic_op[s, a0, a1, a2];
    };
    // a constant: one move of an immediate into the result register
    expr c = asm_const[at8[G_sv, s]];
    if[G_asm_ok == 1] {
        return c;
    };
    err_cstr["sigc run: interpreter: "];
    err_cstr[cstr_at[at8[G_sname, s]]];
    err_cstr[" is machine code (@asm) the interpreter cannot run; compile the program instead (sigc run without --interp)\n"];
    fe_exit[70];
    return 0;
}

mut G_asm_ok: i64 = 0;

func name_has[s: i64, w_text: cstr] return[i64] {
    expr nm: cstr = cstr_at[at8[G_sname, s]];
    expr n        = cstr_len[nm];
    expr m        = cstr_len[w_text];
    mut i: i64    = 0;
    limit[i +% m <= n][i +%= 1] {
        if[mem_eq[cstr_addr[nm] +% i, m, w_text, m] == 1] {
            return 1;
        };
    };
    return 0;
}

// std::platform::atomic::ops::<op><32|64>_<order>, done in place: the
// interpreter runs one thread, so every order is the same
func atomic_op[s: i64, a0: i64, a1: i64, a2: i64] return[i64] {
    @unsafe {
        expr nm    = at8[G_sname, s];
        mut i: i64 = cstr_len[cstr_at[nm]];
        limit[i > 0 && ib[nm +% i -% 1] != 46][i -%= 1] {};
        expr w  = nm +% i;
        expr wn = cstr_len[cstr_at[w]];
        if[range_is[w, wn, "lse_probe"] == 1] {
            return 0;
        };
        if[wn >= 5 && mem_eq[w, 5, "fence", 5] == 1] {
            return 0;
        };
        mut k: i64 = 0;
        limit[k < wn && (ib[w +% k] < 48 || ib[w +% k] > 57)][k +%= 1] {};
        expr is32    = mem_eq[w +% k, 2, "32", 2];
        mut old: i64 = 0;
        if[is32 == 1] {
            set old = deref[bitcast[a0, rawptr], u32] as i64;
        } else {
            set old = deref[bitcast[a0, rawptr], i64];
        };
        if[range_is[w, k, "load"] == 1] {
            return old;
        };
        mut nv: i64 = old;
        if[range_is[w, k, "store"] == 1 || range_is[w, k, "xchg"] == 1] {
            set nv = a1;
        } elif[range_is[w, k, "fetch_add"] == 1] {
            set nv = old +% a1;
        } elif[range_is[w, k, "fetch_sub"] == 1] {
            set nv = old -% a1;
        } elif[range_is[w, k, "fetch_and"] == 1] {
            set nv = old & a1;
        } elif[range_is[w, k, "fetch_or"] == 1] {
            set nv = old | a1;
        } elif[range_is[w, k, "fetch_xor"] == 1] {
            set nv = old ^^ a1;
        } elif[range_is[w, k, "cas"] == 1] {
            mut e: i64 = a1;
            if[is32 == 1] {
                set e = a1 & 4294967295;
            };
            if[old == e] {
                set nv = a2;
            };
        } else {
            ierr[cat_mem["an atomic operation the interpreter does not know", w, wn]];
        };
        if[is32 == 1] {
            set deref[bitcast[a0, rawptr], u32] = (nv & 4294967295) as u32;
        } else {
            set deref[bitcast[a0, rawptr], i64] = nv;
        };
        return old;
    };
}

// the lines after an @asm label: "mov x0, #N" / "movz x0, #N" / "mov rax, N" /
// "mov eax, N" / "li a0, N", then "ret" -> N (G_asm_ok 1)
func asm_const[p0: i64] return[i64] {
    set G_asm_ok   = 0;
    expr pre: cstr = "# sigma-asm:";
    mut p: i64     = p0;
    expr e         = line_end_of[p, p +% 100000];
    if[starts[p, e, pre] == 0] {
        return 0;
    };
    set G_p = p +% 12;
    set G_e = e;
    rdword[];
    if[word_is["mov"] == 0 && word_is["movz"] == 0 && word_is["li"] == 0] {
        return 0;
    };
    rdword[];
    if[word_is["x0"] == 0 && word_is["w0"] == 0 && word_is["rax"] == 0 && word_is["eax"] == 0 && word_is["a0"] == 0] {
        return 0;
    };
    want[44];
    eat[35];
    if[is_num_start[] == 0] {
        return 0;
    };
    rdnum[];
    expr v = G_nval;
    ws[];
    if[G_p != G_e] {
        return 0;
    };
    set p   = e +% 1;
    expr e2 = line_end_of[p, p +% 100000];
    set G_p = p +% 12;
    set G_e = e2;
    if[starts[p, e2, pre] == 0 || rdword[] == 0 || word_is["ret"] == 0] {
        return 0;
    };
    set G_asm_ok = 1;
    return v;
}
