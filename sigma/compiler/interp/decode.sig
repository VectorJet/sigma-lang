/*
 * compiler/interp/decode — part of the SigScript interpreter (see interp.sig).
 */

use[cstr_at, fe_alloc from rt];
use[smap_new from util];
use[K_ENV, K_FUNC from sigma::compiler::interp::sigil_kw];
use[
    G_e,
    G_fname,
    G_line,
    G_p,
    G_wn,
    G_wp,
    at8,
    eat,
    eat_kw,
    ib,
    ierr,
    line_end_of,
    put8,
    rdword,
    starts,
    want,
    want_word,
    word_kw,
    ws,
    from sigma::compiler::interp::text
];
use[
    G_fdec,
    G_fhdr,
    G_fnm,
    G_sk,
    G_sv,
    G_tsg,
    SYM_FUNC,
    TK_FLT,
    TK_INT,
    TK_PTR,
    align_up,
    iparse_type,
    tbits_of,
    tkind,
    tres,
    from sigma::compiler::interp::types
];
use[
    IW,
    O_ADD,
    O_ADDV,
    O_AND,
    O_CALL,
    O_CALLF,
    O_CALLI,
    O_CALLIF,
    O_CAST,
    O_CASTI,
    O_CEQ,
    O_CMPJ,
    O_CNE,
    O_CSLT,
    O_CUGE,
    O_DIVG,
    O_FAST,
    O_JMP,
    O_JMPF,
    O_JNZ,
    O_JNZF,
    O_LD64,
    O_LDB,
    O_LDI32,
    O_LDU32,
    O_LDU8,
    O_LOAD,
    O_MUL,
    O_MULV,
    O_PHI,
    O_SAR,
    O_SMULH,
    O_ST32,
    O_ST64,
    O_ST8,
    O_STORE,
    O_SUB,
    O_SUBV,
    O_XOR,
    from sigma::compiler::interp::ops
];
use[
    DBLK_MAX,
    DCONST_MAX,
    DLOC_MAX,
    D_BPC,
    D_CODE,
    D_CONST,
    D_ENV,
    D_FRAME,
    D_LOCS,
    D_NBLK,
    D_NCONST,
    D_NINS,
    D_NLOC,
    D_NPARAM,
    D_NSLOT,
    D_PTYPES,
    D_RET,
    D_SCR,
    G_dbpc,
    G_dconst,
    G_dlabels,
    G_dlocs,
    G_dnblk,
    G_dnconst,
    G_dnloc,
    G_dnslot,
    G_dscr,
    G_dtemps,
    G_ni,
    block_of,
    decode_ins,
    temp_slot,
    from sigma::compiler::interp::decode_ins
];

export func decoded[fi: i64] return[i64] {
    expr d = at8[G_fdec, fi];
    if[d != 0] {
        return d;
    };
    return decode[fi];
}

export func decode[fi: i64] return[i64] {
    expr save_name = G_fname;
    set G_fname    = at8[G_fnm, fi];
    set G_dtemps   = smap_new[];
    set G_dnslot   = 0;
    set G_dconst   = fe_alloc[DCONST_MAX *% 8];
    set G_dnconst  = 0;
    set G_dlabels  = smap_new[];
    set G_dnblk    = 0;
    set G_dbpc     = fe_alloc[DBLK_MAX *% 8];
    set G_dscr     = 0;
    set G_dlocs    = fe_alloc[DLOC_MAX *% 16];
    set G_dnloc    = 0;
    // the header: modifiers func RET @name(T %p, ...) {
    expr hp    = at8[G_fhdr, fi];
    set G_line = hp;
    set G_p    = hp;
    set G_e    = line_end_of[hp, hp +% 100000000];
    limit[rdword[] > 0 && word_kw[] != K_FUNC] {};
    expr ret = iparse_type[];
    want[64];
    want_word[];
    want[40];
    expr ptypes   = fe_alloc[256 *% 8];
    mut np: i64   = 0;
    mut envp: i64 = 0;
    mut envn: i64 = 0;
    if[eat[41] == 0] {
        limit {
            expr is_env = eat_kw[K_ENV];
            expr pt     = iparse_type[];
            want[37];
            want_word[];
            if[is_env == 1] {
                set envp = G_wp;
                set envn = G_wn;
            } else {
                // parameters are the first slots, in order
                temp_slot[G_wp, G_wn];
                put8[ptypes, np, pt];
                set np += 1;
            };
            if[eat[44] == 0] {
                break;
            };
        };
        want[41];
    };
    mut envslot: i64 = 0 -% 1;
    if[envn > 0] {
        set envslot = temp_slot[envp, envn];
    };
    // the body: count its lines for the instruction array
    mut q: i64  = G_e +% 1;
    mut nl: i64 = 0;
    limit {
        expr e2 = line_end_of[q, q +% 100000000];
        if[e2 -% q == 1 && ib[q] == 125] {
            break;
        };
        set nl += 1;
        set q = e2 +% 1;
    };
    expr code   = fe_alloc[(nl +% 2) *% IW *% 8];
    mut ni: i64 = 0;
    set q       = G_e +% 1;
    // block 0 is the entry, whatever its label
    mut first_label: i64 = 1;
    limit {
        expr e2 = line_end_of[q, q +% 100000000];
        if[e2 -% q == 1 && ib[q] == 125] {
            break;
        };
        set G_line = q;
        set G_p    = q;
        set G_e    = e2;
        ws[];
        if[G_p >= G_e || starts[G_p, G_e, "//"] == 1 || ib[G_p] == 35] {
            set q = e2 +% 1;
            continue;
        };
        if[ib[G_p] == 64] {
            // @label:
            set G_p +%= 1;
            want_word[];
            expr b = block_of[cstr_at[G_wp], G_wn];
            put8[G_dbpc, b, ni];
            set first_label = 0;
            set q           = e2 +% 1;
            continue;
        };
        if[first_label == 1] {
            // an entry with no label of its own
            expr b0 = block_of["%entry", 6];
            put8[G_dbpc, b0, 0];
            set first_label = 0;
        };
        expr ins = code +% ni *% IW *% 8;
        set G_ni = ni;
        if[decode_ins[ins] == 1] {
            set ni += 1;
        };
        set q = e2 +% 1;
    };
    // every block a branch names must exist
    mut b: i64 = 0;
    limit[b < G_dnblk][b +%= 1] {
        if[at8[G_dbpc, b] < 0] {
            ierr["a branch to a block that does not exist"];
        };
    };
    specialise[code, ni];
    fuse[code, ni];
    expr d = fe_alloc[16 *% 8];
    put8[d, D_CODE, code];
    put8[d, D_NINS, ni];
    put8[d, D_NSLOT, G_dnslot];
    put8[d, D_FRAME, align_up[G_dnslot *% 8, 16] +% align_up[G_dscr, 16]];
    // the constant block, last constant first: copied to fr - 8 * n it puts
    // constant k at fr - 8 * (k + 1)
    expr nk    = G_dnconst;
    expr tmpl  = fe_alloc[(nk +% 1) *% 8];
    mut k: i64 = 0;
    limit[k < nk][k +%= 1] {
        put8[tmpl, nk -% 1 -% k, at8[G_dconst, k]];
    };
    put8[d, D_CONST, tmpl];
    put8[d, D_NCONST, nk];
    put8[d, D_NPARAM, np];
    put8[d, D_RET, ret];
    put8[d, D_BPC, G_dbpc];
    put8[d, D_PTYPES, ptypes];
    put8[d, D_ENV, envslot];
    put8[d, D_LOCS, G_dlocs];
    put8[d, D_NLOC, G_dnloc];
    put8[d, D_SCR, G_dscr];
    put8[d, D_NBLK, G_dnblk];
    put8[G_fdec, fi, d];
    set G_line  = 0;
    set G_fname = save_name;
    return d;
}

/*
 * the scratch offset is kept relative to the slots: the frame's slot area
 * size is known only at the end, so FRAME_SCR marks "slots end + offset"
 * the width of a scalar load or store of t: 64, 32 (signed i32: -32), 8, or
 * 0 when it needs mem_ld / mem_st
 */
func ldst_width[t: i64] return[i64] {
    expr k = tkind[t];
    if[k == TK_PTR] { return 64; };
    if[k != TK_INT && k != TK_FLT] { return 0; };
    expr bits = tbits_of[t];
    if[bits == 64] { return 64; };
    if[bits == 32 && k == TK_INT && at8[G_tsg, tres[t]] == 1] { return 0 -% 32; };
    if[bits == 32] { return 32; };
    if[bits == 8 && k == TK_INT && at8[G_tsg, tres[t]] == 0] { return 8; };
    if[bits == 1 && k == TK_INT && at8[G_tsg, tres[t]] == 0] { return 1; };
    // stores of any other int up to a byte are the low byte
    if[bits < 8 && k == TK_INT] { return 0 -% 8; };
    return 0;
}

// an int / ptr width's normalize code for O_CASTI: 0 none (64 bits), else
// (64 - bits) << 2 | 1 (zero-extend) or | 2 (sign-extend)
func ext_code[bits: i64, signed: i64] return[i64] {
    if[bits >= 64] {
        return 0;
    };
    if[signed == 1] {
        return ((64 -% bits) << 2) | 2;
    };
    return ((64 -% bits) << 2) | 1;
}

func int_or_ptr[t: i64] return[i64] {
    expr k = tkind[t];
    if[k == TK_INT || k == TK_PTR] {
        return 1;
    };
    return 0;
}

// operand x is the constant v (x < 0: constant -x - 1 of the pool)
func is_const[x: i64, v: i64] return[i64] {
    if[x < 0 && at8[G_dconst, 0 -% x -% 1] == v] {
        return 1;
    };
    return 0;
}

// instruction j of code is a phi-free jnz on slot c
func jnz_on[code: i64, j: i64, ni: i64, c: i64] return[i64] {
    if[j < ni && at8[code +% j *% 64, 0] == O_JNZF && at8[code +% j *% 64, 3] == c] {
        return 1;
    };
    return 0;
}

/*
 * superinstructions: the frontend's checked-arithmetic sequences and
 * compare + branch, after specialise (the jnz must be O_JNZF). The first
 * instruction becomes the fused one; it still writes every temp the
 * sequence defines, then branches as the jnz would, past the rest
 */
func fuse[code: i64, ni: i64] {
    mut q: i64 = 0;
    limit[q < ni][q +%= 1] {
        expr i0 = code +% q *% 64;
        expr o0 = at8[i0, 0];
        if[o0 == O_SUB +% O_FAST && q +% 5 < ni] {
            expr i1 = i0 +% 64;
            expr i2 = i0 +% 128;
            expr i3 = i0 +% 192;
            expr i4 = i0 +% 256;
            if[at8[i1, 0] == O_XOR +% O_FAST && at8[i1, 3] == at8[i0, 3] && at8[i1, 4] == at8[i0, 4] && at8[i2, 0] == O_XOR +% O_FAST && at8[i2, 3] == at8[i0, 3] && at8[i2, 4] == at8[i0, 2] && at8[i3, 0] == O_AND +% O_FAST && at8[i3, 3] == at8[i1, 2] && at8[i3, 4] == at8[i2, 2] && at8[i4, 0] == O_CSLT +% O_FAST && at8[i4, 3] == at8[i3, 2] && is_const[at8[i4, 4], 0] == 1 && jnz_on[code, q +% 5, ni, at8[i4, 2]] == 1] {
                put8[i0, 0, O_SUBV];
            };
        } elif[o0 == O_CEQ +% O_FAST && q +% 3 < ni && is_const[at8[i0, 4], 0 -% 9223372036854775807 -% 1] == 1] {
            expr i1 = i0 +% 64;
            expr i2 = i0 +% 128;
            if[at8[i1, 0] == O_CEQ +% O_FAST && is_const[at8[i1, 4], 0 -% 1] == 1 && at8[i2, 0] == O_AND && at8[i2, 3] == at8[i0, 2] && at8[i2, 4] == at8[i1, 2] && jnz_on[code, q +% 3, ni, at8[i2, 2]] == 1] {
                put8[i0, 0, O_DIVG];
            };
        } elif[o0 == O_ADD +% O_FAST && q +% 5 < ni] {
            expr i1 = i0 +% 64;
            expr i2 = i0 +% 128;
            expr i3 = i0 +% 192;
            expr i4 = i0 +% 256;
            expr r  = at8[i0, 2];
            if[at8[i1, 0] == O_XOR +% O_FAST && at8[i1, 3] == at8[i0, 3] && at8[i1, 4] == r && at8[i2, 0] == O_XOR +% O_FAST && at8[i2, 3] == at8[i0, 4] && at8[i2, 4] == r && at8[i3, 0] == O_AND +% O_FAST && at8[i3, 3] == at8[i1, 2] && at8[i3, 4] == at8[i2, 2] && at8[i4, 0] == O_CSLT +% O_FAST && at8[i4, 3] == at8[i3, 2] && is_const[at8[i4, 4], 0] == 1 && jnz_on[code, q +% 5, ni, at8[i4, 2]] == 1] {
                put8[i0, 0, O_ADDV];
            };
        } elif[o0 == O_MUL +% O_FAST && q +% 4 < ni] {
            expr i1 = i0 +% 64;
            expr i2 = i0 +% 128;
            expr i3 = i0 +% 192;
            if[at8[i1, 0] == O_SMULH +% O_FAST && at8[i1, 3] == at8[i0, 3] && at8[i1, 4] == at8[i0, 4] && at8[i2, 0] == O_SAR +% O_FAST && at8[i2, 3] == at8[i0, 2] && is_const[at8[i2, 4], 63] == 1 && at8[i3, 0] == O_CNE +% O_FAST && at8[i3, 3] == at8[i1, 2] && at8[i3, 4] == at8[i2, 2] && jnz_on[code, q +% 4, ni, at8[i3, 2]] == 1] {
                put8[i0, 0, O_MULV];
            };
        } elif[o0 >= O_CEQ +% O_FAST && o0 <= O_CUGE +% O_FAST && jnz_on[code, q +% 1, ni, at8[i0, 2]] == 1] {
            put8[i0, 6, o0 -% O_FAST];
            put8[i0, 0, O_CMPJ];
        };
    };
}

// the phi sources of the edge from block fb to the block at pc: [np,
// src_0 .. src_np-1], the slot each of the target's np phis takes
func phi_moves[code: i64, pc: i64, fb: i64] return[i64] {
    mut np: i64 = 0;
    limit[at8[code +% (pc +% np) *% 64, 0] == O_PHI][np +%= 1] {};
    expr mv = fe_alloc[(np +% 1) *% 8];
    put8[mv, 0, np];
    mut k: i64 = 0;
    limit[k < np][k +%= 1] {
        expr pi        = code +% (pc +% k) *% 64;
        expr pairs     = at8[pi, 6];
        mut j: i64     = 0;
        mut found: i64 = 0;
        limit[j < at8[pi, 7]][j +%= 1] {
            if[at8[pairs, j *% 2] == fb] {
                put8[mv, k +% 1, at8[pairs, j *% 2 +% 1]];
                set found = 1;
                break;
            };
        };
        if[found == 0] {
            return 0; // the generic path reports it, if the edge is taken
        };
    };
    return mv;
}

// rewrite a decoded function's hot instructions into their specialised forms
mut G_sblk: i64 = 0; // specialise: the block of each instruction

func specialise[code: i64, ni: i64] {
    // each instruction's block: a block's first pc is G_dbpc[b]
    set G_sblk = fe_alloc[(ni +% 1) *% 8];
    mut q: i64 = 0;
    limit[q < ni][q +%= 1] {
        put8[G_sblk, q, 0 -% 1];
    };
    mut b: i64 = 0;
    limit[b < G_dnblk][b +%= 1] {
        if[at8[G_dbpc, b] >= 0 && at8[G_dbpc, b] < ni] {
            put8[G_sblk, at8[G_dbpc, b], b];
        };
    };
    mut cb: i64 = 0;
    set q       = 0;
    limit[q < ni][q +%= 1] {
        if[at8[G_sblk, q] >= 0] {
            set cb = at8[G_sblk, q];
        };
        put8[G_sblk, q, cb];
    };
    set q = 0;
    limit[q < ni][q +%= 1] {
        expr ins = code +% q *% 64;
        expr opc = at8[ins, 0];
        if[opc == O_LOAD && at8[ins, 5] == 0] {
            expr w = ldst_width[at8[ins, 1]];
            if[w == 64] { put8[ins, 0, O_LD64]; };
            if[w == 0 -% 32] { put8[ins, 0, O_LDI32]; };
            if[w == 32] { put8[ins, 0, O_LDU32]; };
            if[w == 8] { put8[ins, 0, O_LDU8]; };
            if[w == 1] { put8[ins, 0, O_LDB]; };
        } elif[opc == O_STORE && at8[ins, 5] == 0] {
            expr w = ldst_width[at8[ins, 1]];
            if[w == 64] { put8[ins, 0, O_ST64]; };
            if[w == 32 || w == 0 -% 32] { put8[ins, 0, O_ST32]; };
            if[w == 8 || w == 1 || w == 0 -% 8] { put8[ins, 0, O_ST8]; };
        } elif[opc == O_CALL && at8[G_sk, at8[ins, 3]] == SYM_FUNC && (at8[ins, 2] < 0 || ldst_width[at8[ins, 1]] == 64)] {
            put8[ins, 0, O_CALLF];
            put8[ins, 6, at8[G_sv, at8[ins, 3]]];
        } elif[opc == O_CALLI && (at8[ins, 2] < 0 || ldst_width[at8[ins, 1]] == 64)] {
            put8[ins, 0, O_CALLIF];
        } elif[opc == O_CAST && at8[ins, 6] >= 1 && at8[ins, 6] <= 4 && int_or_ptr[at8[ins, 1]] == 1 && int_or_ptr[at8[ins, 7]] == 1] {
            // cast's kinds 1 zext, 2 sext, 3 / 4 trunc / bitcast; then norm to u
            expr kind    = at8[ins, 6];
            expr u       = tres[at8[ins, 7]];
            mut pre: i64 = 0;
            if[kind == 1] {
                set pre = ext_code[tbits_of[at8[ins, 1]], 0];
            } elif[kind == 2] {
                set pre = ext_code[tbits_of[at8[ins, 1]], 1];
            };
            mut post: i64 = 0;
            if[tkind[u] == TK_INT] {
                set post = ext_code[tbits_of[u], at8[G_tsg, u]];
            };
            put8[ins, 0, O_CASTI];
            put8[ins, 4, pre];
            put8[ins, 5, post];
        } elif[opc == O_JMP] {
            expr pc = at8[G_dbpc, at8[ins, 3]];
            if[at8[code +% pc *% 64, 0] != O_PHI] {
                put8[ins, 0, O_JMPF];
                put8[ins, 4, pc];
            } else {
                put8[ins, 6, phi_moves[code, pc, at8[G_sblk, q]]];
            };
        } elif[opc == O_JNZ] {
            expr pt = at8[G_dbpc, at8[ins, 4]];
            expr pf = at8[G_dbpc, at8[ins, 5]];
            if[at8[code +% pt *% 64, 0] != O_PHI && at8[code +% pf *% 64, 0] != O_PHI] {
                put8[ins, 0, O_JNZF];
                put8[ins, 6, pt];
                put8[ins, 7, pf];
            } else {
                put8[ins, 6, phi_moves[code, pt, at8[G_sblk, q]]];
                put8[ins, 7, phi_moves[code, pf, at8[G_sblk, q]]];
            };
        };
    };
}
