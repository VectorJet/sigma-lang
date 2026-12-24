/*
 * compiler/interp/decode_ins — part of the SigScript interpreter (see interp.sig).
 */

use[cstr_addr, cstr_at, fe_alloc, fe_cstr_of from rt];
use[smap_get, smap_put from util];
use[isys_id from sigma::compiler::interp::syscalls];
use[
    K_ADD,
    K_ADDR,
    K_ALIGN,
    K_ALLOCA,
    K_AND,
    K_ATOMIC,
    K_BARRIER,
    K_BITCAST,
    K_BOUNDS,
    K_CALL,
    K_CEQ,
    K_CHK,
    K_CLZ,
    K_CNE,
    K_COMPARE_EXCHANGE,
    K_COPY,
    K_CSGE,
    K_CSGT,
    K_CSLE,
    K_CSLT,
    K_CTZ,
    K_CUGE,
    K_CUGT,
    K_CULE,
    K_CULT,
    K_DIV,
    K_ELEM,
    K_ENV,
    K_FEXT,
    K_FIELD,
    K_FPTOSI,
    K_FPTOUI,
    K_FTRUNC,
    K_HLT,
    K_JMP,
    K_JNZ,
    K_LOAD,
    K_LOC,
    K_MUL,
    K_NEG,
    K_NOT,
    K_NULL,
    K_OFFSET,
    K_OR,
    K_PHI,
    K_POPCNT,
    K_PREFETCH,
    K_PROV,
    K_RANGE,
    K_REM,
    K_RET,
    K_SAR,
    K_SEXT,
    K_SHL,
    K_SHR,
    K_SITOFP,
    K_SMULH,
    K_STORE,
    K_SUB,
    K_SWITCH,
    K_SYSCALL,
    K_TO,
    K_TRAP,
    K_TRUNC,
    K_UDIV,
    K_UITOFP,
    K_UMULH,
    K_UNION,
    K_UREM,
    K_XOR,
    K_ZEXT,
    from sigma::compiler::interp::sigil_kw
];
use[
    G_e,
    G_nfloat,
    G_nval,
    G_p,
    G_wn,
    G_wp,
    at8,
    at_c,
    cat_mem,
    eat,
    eat_kw,
    ierr,
    is_num_start,
    put8,
    rdnum,
    want,
    want_word,
    word_kw,
    from sigma::compiler::interp::text
];
use[
    G_t_i64,
    G_t_ptr,
    G_tel,
    G_tk,
    G_toff,
    TK_ARR,
    TK_FLT,
    TK_INT,
    TK_PTR,
    TK_ST,
    TK_VOID,
    align_up,
    iparse_type,
    lay,
    norm,
    of_f64,
    sym_find,
    tagg,
    talign,
    tbits_of,
    tkind,
    tres,
    tsize,
    from sigma::compiler::interp::types
];
use[
    O_ADD,
    O_ALLOCA,
    O_AND,
    O_CALL,
    O_CALLI,
    O_CAS,
    O_CAST,
    O_CEQ,
    O_CHK,
    O_CLZ,
    O_CNE,
    O_COPY,
    O_CSGE,
    O_CSGT,
    O_CSLE,
    O_CSLT,
    O_CTZ,
    O_CUGE,
    O_CUGT,
    O_CULE,
    O_CULT,
    O_DIV,
    O_ELEM,
    O_FAST,
    O_FIELD,
    O_HALT,
    O_JMP,
    O_JNZ,
    O_LOAD,
    O_MUL,
    O_NEG,
    O_NOP,
    O_NOT,
    O_OFFSET,
    O_OR,
    O_PHI,
    O_POPCNT,
    O_REM,
    O_RET,
    O_SAR,
    O_SHL,
    O_SHR,
    O_SMULH,
    O_STORE,
    O_SUB,
    O_SWITCH,
    O_SYSCALL,
    O_UDIV,
    O_UMULH,
    O_UREM,
    O_XOR,
    from sigma::compiler::interp::ops
];
use[sym_value from sigma::compiler::interp::load];

// ── decoding a function ─────────────────────────────────────────────────

// the function being decoded
export mut G_dtemps: i64     = 0; // temp name -> slot + 1
export mut G_dnslot: i64     = 0;
export mut G_dconst: i64     = 0; // the constant pool
export mut G_dnconst: i64    = 0;
export mut G_dlabels: i64    = 0; // label -> block + 1
export mut G_dnblk: i64      = 0;
export mut G_dbpc: i64       = 0; // block -> its first instruction
export mut G_dscr: i64       = 0; // frame bytes after the slots
export const DCONST_MAX: i64 = 65536;
export const DLOC_MAX: i64   = 65536;
export mut G_dlocs: i64      = 0; // [pc, line] of each loc of file 1
export mut G_dnloc: i64      = 0;
export mut G_ni: i64         = 0; // the index of the instruction being decoded
export const DBLK_MAX: i64   = 65536;

export func temp_slot[p: i64, n: i64] return[i64] {
    expr key = fe_cstr_of[p, n];
    expr got = smap_get[G_dtemps, key];
    // a slot s is kept as s + 1, a constant's slot (< 0) as itself
    if[got > 0] {
        return got -% 1;
    };
    if[got < 0] {
        return got;
    };
    expr s = G_dnslot;
    set G_dnslot += 1;
    smap_put[G_dtemps, key, s +% 1];
    return s;
}

// a constant: a frame slot of its own, filled from the function's frame
// template on entry, so every operand is a slot (one load, no branch)
func konst[v: i64] return[i64] {
    if[G_dnconst >= DCONST_MAX] {
        ierr["too many constants in one function"];
    };
    put8[G_dconst, G_dnconst, v];
    set G_dnconst += 1;
    return 0 -% G_dnconst;
}

export func block_of[p_text: cstr, n: i64] return[i64] {
    expr p   = cstr_addr[p_text];
    expr key = fe_cstr_of[p, n];
    expr got = smap_get[G_dlabels, key];
    if[got != 0] {
        return got -% 1;
    };
    if[G_dnblk >= DBLK_MAX] {
        ierr["too many blocks in one function"];
    };
    expr b = G_dnblk;
    set G_dnblk += 1;
    put8[G_dbpc, b, 0 -% 1];
    smap_put[G_dlabels, key, b +% 1];
    return b;
}

// frame space of n bytes aligned to al: its offset from the frame's scratch
func scratch[n: i64, al: i64] return[i64] {
    mut a: i64 = al;
    if[a < 8] {
        set a = 8;
    };
    set G_dscr = align_up[G_dscr, a];
    expr o     = G_dscr;
    set G_dscr += align_up[n, 8];
    return o;
}

// an operand of type t: a slot (>= 0) or a constant (< 0)
func operand[t: i64] return[i64] {
    if[eat[37] == 1] {
        want_word[];
        return temp_slot[G_wp, G_wn];
    };
    if[eat[64] == 1] {
        want_word[];
        return konst[sym_value[G_wp, G_wn]];
    };
    if[is_num_start[] == 0] {
        ierr["expected an operand"];
    };
    rdnum[];
    mut v: i64 = G_nval;
    if[t != 0 && tkind[t] == TK_FLT] {
        @unsafe {
            if[G_nfloat == 0] {
                set v = of_f64[v as f64, t];
            } else {
                set v = of_f64[bitcast[v, f64], t];
            };
        };
    } elif[t != 0 && tkind[t] == TK_INT] {
        set v = norm[v, t];
    };
    return konst[v];
}

func label[] return[i64] {
    want[64];
    want_word[];
    return block_of[cstr_at[G_wp], G_wn];
}

// an argument list "(T a, T b)" into a fresh array of [type, operand] pairs
func arg_list[] return[i64] {
    set G_envop = 0;
    want[40];
    expr tmp   = fe_alloc[256 *% 16];
    mut n: i64 = 0;
    if[eat[41] == 0] {
        limit {
            if[n >= 256] {
                ierr["a call with over 256 arguments"];
            };
            // a closure's environment (env) is no positional argument: it
            // travels on its own, as natively in its own register
            expr is_env = eat_kw[K_ENV];
            expr t      = iparse_type[];
            expr o      = operand[t];
            if[is_env == 1] {
                set G_envop = (o << 1) | 1;
            } else {
                put8[tmp, n *% 2, t];
                put8[tmp, n *% 2 +% 1, o];
                set n += 1;
            };
            if[eat[44] == 0] {
                break;
            };
        };
        want[41];
    };
    set G_nargs = n;
    return tmp;
}

mut G_nargs: i64 = 0;
mut G_envop: i64 = 0; // the env argument of the last arg list: (operand << 1) | 1, or 0
export mut G_env: i64   = 0; // the env register: set by a call, read by the callee's env parameter

func binop_of[k: i64] return[i64] {
    if[k == K_ADD] { return O_ADD; };
    if[k == K_SUB] { return O_SUB; };
    if[k == K_MUL] { return O_MUL; };
    if[k == K_DIV] { return O_DIV; };
    if[k == K_UDIV] { return O_UDIV; };
    if[k == K_REM] { return O_REM; };
    if[k == K_UREM] { return O_UREM; };
    if[k == K_AND] { return O_AND; };
    if[k == K_OR] { return O_OR; };
    if[k == K_XOR] { return O_XOR; };
    if[k == K_SHL] { return O_SHL; };
    if[k == K_SHR] { return O_SHR; };
    if[k == K_SAR] { return O_SAR; };
    if[k == K_CEQ] { return O_CEQ; };
    if[k == K_CNE] { return O_CNE; };
    if[k == K_CSLT] { return O_CSLT; };
    if[k == K_CSLE] { return O_CSLE; };
    if[k == K_CSGT] { return O_CSGT; };
    if[k == K_CSGE] { return O_CSGE; };
    if[k == K_CULT] { return O_CULT; };
    if[k == K_CULE] { return O_CULE; };
    if[k == K_CUGT] { return O_CUGT; };
    if[k == K_CUGE] { return O_CUGE; };
    if[k == K_SMULH] { return O_SMULH; };
    if[k == K_UMULH] { return O_UMULH; };
    return 0;
}

func cast_of[k: i64] return[i64] {
    if[k == K_ZEXT] { return 1; };
    if[k == K_SEXT] { return 2; };
    if[k == K_TRUNC] { return 3; };
    if[k == K_BITCAST] { return 4; };
    if[k == K_FPTOSI] { return 5; };
    if[k == K_FPTOUI] { return 6; };
    if[k == K_SITOFP] { return 7; };
    if[k == K_UITOFP] { return 8; };
    if[k == K_FEXT] { return 9; };
    if[k == K_FTRUNC] { return 10; };
    return 0;
}

// decoded record words
export const D_CODE: i64   = 0;
export const D_NINS: i64   = 1;
export const D_NSLOT: i64  = 2;
export const D_FRAME: i64  = 3;
export const D_CONST: i64  = 4;
export const D_NPARAM: i64 = 5;
export const D_RET: i64    = 6;
export const D_BPC: i64    = 7;
export const D_PTYPES: i64 = 8;
export const D_ENV: i64    = 9;
export const D_LOCS: i64   = 10;
export const D_NLOC: i64   = 11;
export const D_SCR: i64    = 12;
export const D_NBLK: i64   = 13;
export const D_NCONST: i64 = 14;


func set_ins[ins: i64, opc: i64, ty: i64, dst: i64, a: i64, b: i64, c: i64, x: i64, y: i64] {
    put8[ins, 0, opc];
    mut rt: i64 = ty;
    if[ty > 0] {
        set rt = tres[ty];
    };
    put8[ins, 1, rt];
    put8[ins, 2, dst];
    put8[ins, 3, a];
    put8[ins, 4, b];
    put8[ins, 5, c];
    put8[ins, 6, x];
    put8[ins, 7, y];
}

// ── decode: one instruction line ────────────────────────────────────────
// decode_ins reads the line's keyword and dispatches on it, in the order
// below (the order matters: the first match wins). Each dec_* handler decodes
// one family of instructions into ins and returns 1. The keyword is already
// read when a handler runs: word_kw classifies it (sigma/sigil/sigil_kw.h, the
// table sigil's parser reads too), it does not consume it.

// after "%t =": a copy / addr of a %t not yet used folds into %t (K's slot,
// no instruction): 1. Otherwise the cursor goes back to save, and 0.
func dec_fold_copy[dp: i64, dn: i64, save: i64] return[i64] {
    want_word[];
    if[(word_kw[] == K_COPY || word_kw[] == K_ADDR) && smap_get[G_dtemps, fe_cstr_of[dp, dn]] == 0] {
        mut c: i64    = 0;
        mut have: i64 = 0;
        if[word_kw[] == K_ADDR] {
            want[64];
            want_word[];
            set c    = konst[sym_value[G_wp, G_wn]];
            set have = 1;
        } else {
            expr t = iparse_type[];
            if[at_c[37] == 0] {
                set c    = operand[t];
                set have = 1;
            };
        };
        if[have == 1] {
            smap_put[G_dtemps, fe_cstr_of[dp, dn], c];
            return 1;
        };
    };
    set G_p = save;
    return 0;
}

// loc FILE LINE COL: the first instruction of each line of file 1 (the
// root), for the REPL's entry into main
func dec_loc[] return[i64] {
    rdnum[];
    if[G_nval == 1 && G_dnloc < DLOC_MAX] {
        rdnum[];
        put8[G_dlocs, G_dnloc *% 2, G_ni];
        put8[G_dlocs, G_dnloc *% 2 +% 1, G_nval];
        set G_dnloc += 1;
    };
    return 0;
}

// T a, b: bo is the binop
func dec_binop[ins: i64, dst: i64, bo: i64] return[i64] {
    expr t = iparse_type[];
    expr a = operand[t];
    want[44];
    expr b = operand[t];
    // y: 1 when this is a plain 64-bit integer op (run_fn's fast path)
    mut fast: i64 = 0;
    if[tkind[t] == TK_PTR || (tkind[t] == TK_INT && tbits_of[t] == 64)] {
        set fast = 1;
    };
    mut opn: i64 = bo;
    if[fast == 1 && bo != O_NOT && bo != O_NEG && bo >= O_ADD && bo <= O_UMULH] {
        set opn = bo +% O_FAST;
    };
    set_ins[ins, opn, t, dst, a, b, 0, 0, fast];
    return 1;
}

// T a to U: co is the cast's kind
func dec_cast[ins: i64, dst: i64, co: i64] return[i64] {
    expr t = iparse_type[];
    expr a = operand[t];
    if[eat_kw[K_TO] == 0] {
        ierr["expected 'to'"];
    };
    expr u = iparse_type[];
    set_ins[ins, O_CAST, t, dst, a, 0, 0, co, u];
    return 1;
}

// copy T a
func dec_copy[ins: i64, dst: i64] return[i64] {
    expr t = iparse_type[];
    expr a = operand[t];
    set_ins[ins, O_COPY, t, dst, a, 0, 0, 0, 0];
    return 1;
}

// load T, T* p: an aggregate gets its scratch space
func dec_load[ins: i64, dst: i64] return[i64] {
    expr t = iparse_type[];
    want[44];
    iparse_type[];
    expr a      = operand[0];
    mut x: i64  = 0;
    mut sz: i64 = 0;
    if[tagg[t] == 1] {
        set sz = tsize[t];
        set x  = scratch[sz, talign[t]];
    };
    set_ins[ins, O_LOAD, t, dst, a, 0, sz, x, 0];
    return 1;
}

// store T a, T* p
func dec_store[ins: i64] return[i64] {
    expr t = iparse_type[];
    expr a = operand[t];
    want[44];
    iparse_type[];
    expr b      = operand[0];
    mut sz: i64 = 0;
    if[tagg[t] == 1] {
        set sz = tsize[t];
    };
    set_ins[ins, O_STORE, t, 0 -% 1, a, b, sz, 0, 0];
    return 1;
}

// alloca T, [N]: a constant-size alloca gets its slot now
func dec_alloca[ins: i64, dst: i64] return[i64] {
    expr t = iparse_type[];
    if[eat[44] == 1] {
        iparse_type[];
        if[is_num_start[] == 1] {
            rdnum[];
            expr x = scratch[tsize[t] *% G_nval, talign[t]];
            set_ins[ins, O_ALLOCA, t, dst, 0, 0, 0, x, 0];
            return 1;
        };
        expr n = operand[G_t_i64];
        set_ins[ins, O_ALLOCA, t, dst, n, 0, 0, 0 -% 1, 0];
        return 1;
    };
    expr x = scratch[tsize[t], talign[t]];
    set_ins[ins, O_ALLOCA, t, dst, 0, 0, 0, x, 0];
    return 1;
}

// addr @g: the constant's slot, copied
func dec_addr[ins: i64, dst: i64] return[i64] {
    want[64];
    want_word[];
    set_ins[ins, O_COPY, G_t_ptr, dst, konst[sym_value[G_wp, G_wn]], 0, 0, 0, 0];
    return 1;
}

// offset T* p, i64 n
func dec_offset[ins: i64, dst: i64] return[i64] {
    iparse_type[];
    expr a = operand[0];
    want[44];
    iparse_type[];
    expr b = operand[G_t_i64];
    set_ins[ins, O_OFFSET, G_t_ptr, dst, a, b, 0, 0, 0];
    return 1;
}

// field T* p, N: the field's offset in the struct
func dec_field[ins: i64, dst: i64] return[i64] {
    expr pt = iparse_type[];
    expr a  = operand[0];
    want[44];
    iparse_type[];
    rdnum[];
    expr st_t = tres[at8[G_tel, tres[pt]]];
    if[at8[G_tk, st_t] != TK_ST] {
        ierr["field of a pointer to something not a struct"];
    };
    lay[st_t];
    expr off = at8[at8[G_toff, st_t], G_nval];
    set_ins[ins, O_FIELD, G_t_ptr, dst, a, 0, 0, off, 0];
    return 1;
}

// elem T* p, i64 n: the element's size
func dec_elem[ins: i64, dst: i64] return[i64] {
    expr pt = iparse_type[];
    expr a  = operand[0];
    want[44];
    iparse_type[];
    expr b      = operand[G_t_i64];
    mut el: i64 = tres[at8[G_tel, tres[pt]]];
    if[at8[G_tk, el] == TK_ARR] {
        set el = at8[G_tel, el];
    };
    set_ins[ins, O_ELEM, G_t_ptr, dst, a, b, 0, tsize[el], 0];
    return 1;
}

// prov T* p, N: a provenance copy
func dec_prov[ins: i64, dst: i64] return[i64] {
    iparse_type[];
    expr a = operand[0];
    want[44];
    rdnum[];
    set_ins[ins, O_COPY, G_t_ptr, dst, a, 0, 0, 0, 0];
    return 1;
}

// not / neg / ctz / clz / popcnt T a
func dec_unary[ins: i64, dst: i64] return[i64] {
    mut opc: i64 = O_NOT;
    if[word_kw[] == K_NEG] {
        set opc = O_NEG;
    } elif[word_kw[] == K_CTZ] {
        set opc = O_CTZ;
    } elif[word_kw[] == K_CLZ] {
        set opc = O_CLZ;
    } elif[word_kw[] == K_POPCNT] {
        set opc = O_POPCNT;
    };
    expr t = iparse_type[];
    expr a = operand[t];
    set_ins[ins, opc, t, dst, a, 0, 0, 0, 0];
    return 1;
}

// phi [T] @block value, ...: the pairs, up to 256
func dec_phi[ins: i64, dst: i64] return[i64] {
    // the type comes first, then @block value pairs
    mut t: i64 = 0;
    if[at_c[64] == 0] {
        set t = iparse_type[];
    };
    expr tmp   = fe_alloc[256 *% 16];
    mut n: i64 = 0;
    limit {
        if[n >= 256] {
            ierr["a phi with over 256 entries"];
        };
        put8[tmp, n *% 2, label[]];
        put8[tmp, n *% 2 +% 1, operand[t]];
        set n += 1;
        if[eat[44] == 0] {
            break;
        };
    };
    set_ins[ins, O_PHI, t, dst, 0, 0, 0, tmp, n];
    return 1;
}

// call T @f(...) (O_CALL), or call T ptr(func) %fp(...) (O_CALLI)
func dec_call[ins: i64, dst: i64] return[i64] {
    expr rt    = iparse_type[];
    mut x: i64 = 0;
    if[tagg[rt] == 1] {
        set x = scratch[tsize[rt], talign[rt]];
    };
    if[eat[64] == 1] {
        want_word[];
        expr s = sym_find[cstr_at[G_wp], G_wn];
        if[s < 0] {
            ierr[cat_mem["a call of a function no source defines", G_wp, G_wn]];
        };
        expr args = arg_list[];
        set_ins[ins, O_CALL, rt, dst, s, args, G_nargs, x, G_envop];
        return 1;
    };
    iparse_type[];
    expr fp   = operand[0];
    expr args = arg_list[];
    set_ins[ins, O_CALLI, rt, dst, fp, args, G_nargs, x, G_envop];
    return 1;
}

// ret T a (a void ret has no value)
func dec_ret[ins: i64] return[i64] {
    expr t = iparse_type[];
    if[tkind[t] == TK_VOID] {
        set_ins[ins, O_RET, t, 0 -% 1, 0, 0, 0, 0, 0];
        return 1;
    };
    set_ins[ins, O_RET, t, 0 -% 1, operand[t], 0, 0, 1, 0];
    return 1;
}

// jmp @block
func dec_jmp[ins: i64] return[i64] {
    set_ins[ins, O_JMP, 0, 0 -% 1, label[], 0, 0, 0, 0];
    return 1;
}

// jnz c, @then, @else
func dec_jnz[ins: i64] return[i64] {
    expr c = operand[0];
    want[44];
    expr lt = label[];
    want[44];
    expr lf = label[];
    set_ins[ins, O_JNZ, 0, 0 -% 1, c, lt, lf, 0, 0];
    return 1;
}

// switch T i, @default, @block, ... (up to 4096)
func dec_switch[ins: i64] return[i64] {
    expr ix = operand[G_t_i64];
    want[44];
    expr dflt  = label[];
    expr tmp   = fe_alloc[4096 *% 8];
    mut n: i64 = 0;
    limit[eat[44] == 1 && n < 4096][n +%= 1] {
        put8[tmp, n, label[]];
    };
    set_ins[ins, O_SWITCH, 0, 0 -% 1, ix, dflt, 0, tmp, n];
    return 1;
}

// chk range / null / bounds / align / union
func dec_chk[ins: i64] return[i64] {
    want_word[];
    if[word_kw[] == K_RANGE] {
        expr t = iparse_type[];
        expr a = operand[t];
        want[44];
        iparse_type[];
        expr lo = operand[t];
        want[44];
        iparse_type[];
        expr hi = operand[t];
        set_ins[ins, O_CHK, t, 0 -% 1, a, lo, hi, 1, 0];
        return 1;
    };
    mut kind: i64 = 0;
    if[word_kw[] == K_NULL] {
        set kind = 2;
    } elif[word_kw[] == K_BOUNDS] {
        set kind = 3;
    } elif[word_kw[] == K_ALIGN] {
        set kind = 4;
    } elif[word_kw[] == K_UNION] {
        set kind = 5;
    };
    iparse_type[];
    expr a     = operand[0];
    mut b: i64 = 0;
    if[eat[44] == 1] {
        iparse_type[];
        set b = operand[G_t_i64];
    };
    set_ins[ins, O_CHK, 0, 0 -% 1, a, b, 0, kind, 0];
    return 1;
}

// syscall NAME a, b  or  syscall NAME, T a, T b (up to 6 arguments)
func dec_syscall[ins: i64, dst: i64] return[i64] {
    want_word[];
    expr id = isys_id[cstr_at[G_wp], G_wn];
    if[id < 0] {
        ierr[cat_mem["a syscall the interpreter does not know", G_wp, G_wn]];
    };
    expr args  = fe_alloc[8 *% 8];
    mut n: i64 = 0;
    eat[44];
    if[G_p < G_e] {
        limit[n < 6] {
            if[at_c[37] == 0 && is_num_start[] == 0 && at_c[64] == 0] {
                iparse_type[];
            };
            put8[args, n, operand[G_t_i64]];
            set n += 1;
            if[eat[44] == 0] {
                break;
            };
        };
    };
    set_ins[ins, O_SYSCALL, G_t_i64, dst, 0, args, n, id, 0];
    return 1;
}

// atomic compare_exchange T p, e, v
func dec_atomic[ins: i64, dst: i64] return[i64] {
    want_word[];
    if[word_kw[] != K_COMPARE_EXCHANGE] {
        ierr[cat_mem["an atomic operation the interpreter does not know", G_wp, G_wn]];
    };
    expr t = iparse_type[];
    expr p = operand[0];
    want[44];
    expr e = operand[t];
    want[44];
    expr v = operand[t];
    set_ins[ins, O_CAS, t, dst, p, e, v, 0, 0];
    return 1;
}

// one instruction line at the cursor into ins; 0 when it makes none
export func decode_ins[ins: i64] return[i64] {
    mut dst: i64 = 0 -% 1;
    if[eat[37] == 1] {
        want_word[];
        expr dp = G_wp;
        expr dn = G_wn;
        want[61];
        expr save = G_p;
        if[dec_fold_copy[dp, dn, save] == 1] {
            return 0;
        };
        set dst = temp_slot[dp, dn];
    };
    want_word[];
    expr k = word_kw[];
    if[k == K_LOC] {
        return dec_loc[];
    };
    expr bo = binop_of[k];
    if[bo != 0] {
        return dec_binop[ins, dst, bo];
    };
    expr co = cast_of[k];
    if[co != 0] {
        return dec_cast[ins, dst, co];
    };
    if[k == K_COPY] {
        return dec_copy[ins, dst];
    };
    if[k == K_LOAD] {
        return dec_load[ins, dst];
    };
    if[k == K_STORE] {
        return dec_store[ins];
    };
    if[k == K_ALLOCA] {
        return dec_alloca[ins, dst];
    };
    if[k == K_ADDR] {
        return dec_addr[ins, dst];
    };
    if[k == K_OFFSET] {
        return dec_offset[ins, dst];
    };
    if[k == K_FIELD] {
        return dec_field[ins, dst];
    };
    if[k == K_ELEM] {
        return dec_elem[ins, dst];
    };
    if[k == K_PROV] {
        return dec_prov[ins, dst];
    };
    if[k == K_NOT || k == K_NEG || k == K_CTZ || k == K_CLZ || k == K_POPCNT] {
        return dec_unary[ins, dst];
    };
    if[k == K_PHI] {
        return dec_phi[ins, dst];
    };
    if[k == K_CALL] {
        return dec_call[ins, dst];
    };
    if[k == K_RET] {
        return dec_ret[ins];
    };
    if[k == K_JMP] {
        return dec_jmp[ins];
    };
    if[k == K_JNZ] {
        return dec_jnz[ins];
    };
    if[k == K_SWITCH] {
        return dec_switch[ins];
    };
    if[k == K_HLT || k == K_TRAP] {
        set_ins[ins, O_HALT, 0, 0 -% 1, 0, 0, 0, 0, 0];
        return 1;
    };
    if[k == K_BARRIER || k == K_PREFETCH] {
        set_ins[ins, O_NOP, 0, 0 -% 1, 0, 0, 0, 0, 0];
        return 1;
    };
    if[k == K_CHK] {
        return dec_chk[ins];
    };
    if[k == K_SYSCALL] {
        return dec_syscall[ins, dst];
    };
    if[k == K_ATOMIC] {
        return dec_atomic[ins, dst];
    };
    ierr[cat_mem["an instruction the interpreter does not know", G_wp, G_wn]];
    return 0;
}
