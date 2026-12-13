/*
 * compiler/interp/load — part of the SigScript interpreter (see interp.sig).
 */

use[buf_data, buf_len, cstr_at, err_cstr, fe_alloc, fe_cstr_of, read_file from rt];
use[smap_new from util];
use[isys_call, isys_id from sigma::compiler::interp::syscalls];
use[
    K_ADDR,
    K_B,
    K_CHAR,
    K_DATA,
    K_F32,
    K_F64,
    K_FILE,
    K_FUNC,
    K_PUB,
    K_SKIP,
    K_STATIC,
    K_THREAD,
    K_WEAK,
    from sigma::compiler::interp::sigil_kw
];
use[
    G_e,
    G_lfile,
    G_line,
    G_nfloat,
    G_nval,
    G_p,
    G_wn,
    G_wp,
    at8,
    at_c,
    cat_mem,
    eat,
    ib,
    ierr,
    is_name_char,
    ld,
    line_end_of,
    put8,
    rdnum,
    rdword,
    st,
    starts,
    want,
    want_word,
    word_is,
    word_kw,
    ws,
    from sigma::compiler::interp::text
];
use[
    FMAX,
    FPTR_BASE,
    G_fdec,
    G_fhdr,
    G_fnm,
    G_fs,
    G_nf,
    G_sk,
    G_sname,
    G_sv,
    G_syms,
    G_tbits,
    G_tel,
    SMAX,
    SYM_ASM,
    SYM_DATA,
    SYM_FUNC,
    TK_FLT,
    align_up,
    iparse_type,
    itypes_init,
    named_type,
    new_type,
    of_f64,
    sym_add,
    sym_find,
    from sigma::compiler::interp::types
];
use[
    G_fsym,
    G_phit,
    G_sp,
    G_stk,
    G_stk_end,
    STACK_BYTES,
    chk_fail,
    from sigma::compiler::interp::ops
];

// ── loading ─────────────────────────────────────────────────────────────

mut G_datas: i64   = 0; // data lines, filled once every symbol is known
mut G_ndata: i64   = 0;
mut G_dataddr: i64 = 0;
export func interp_init[] {
    itypes_init[];
    set G_syms    = smap_new[];
    set G_sk      = fe_alloc[SMAX *% 8];
    set G_sv      = fe_alloc[SMAX *% 8];
    set G_sname   = fe_alloc[SMAX *% 8];
    set G_fhdr    = fe_alloc[FMAX *% 8];
    set G_fdec    = fe_alloc[FMAX *% 8];
    set G_fnm     = fe_alloc[FMAX *% 8];
    set G_datas   = fe_alloc[SMAX *% 8];
    set G_dataddr = fe_alloc[SMAX *% 8];
    set G_sloaded = fe_alloc[SMAX *% 8];
    set G_ssize   = fe_alloc[SMAX *% 8];
    set G_fs      = fe_alloc[16];
    set G_stk     = fe_alloc[STACK_BYTES];
    set G_sp      = G_stk;
    set G_stk_end = G_stk +% STACK_BYTES;
    set G_phit    = fe_alloc[4096 *% 8];
    set_host_floor[];
}

// run_at recurses on the host's stack, one level per interpreted call:
// stop at G_host_floor, below which the host stack may run out, with the
// interpreter's stack overflow error instead of a crash
const HOST_MARGIN: i64  = 1048576;   // the stack above here, and below for chk_fail's report
const HOST_MAX: i64     = 268435456; // an unlimited RLIMIT_STACK counts as 256 MiB
const RLIMIT_STACK: i64 = 3;

const HOST_LEVEL: i64   = 512;       // host bytes per level, at most (run_at + do_call: 256)

mut G_host_floor: i64 = 0;
export mut G_host_safe: i64  = 0; // below this depth the host stack cannot run out: not tested

// 1, and the stack overflow reported, when a call now could run the host's
// stack out; run_at tests it past G_host_safe levels
export func host_out[] return[i64] {
    if[host_sp[] < G_host_floor] {
        chk_fail["sigc run: interpreter: stack overflow\n", 70];
        return 1;
    };
    return 0;
}

// about where the host's stack is now: the address of a local
func host_sp[] return[i64] {
    mut x: i64 = 0;
    @unsafe {
        return bitcast[addr[x], i64];
    };
}

func set_host_floor[] {
    expr lim = fe_alloc[16];
    mut bytes: i64 = 8388608;
    if[isys_call[isys_id["getrlimit", 9], RLIMIT_STACK, lim, 0, 0, 0, 0] == 0] {
        set bytes = ld[lim];
        if[bytes < 0 || bytes > HOST_MAX] {
            set bytes = HOST_MAX;
        };
    };
    set G_host_floor = host_sp[] -% bytes +% HOST_MARGIN;
    set G_host_safe  = (bytes -% HOST_MARGIN) / HOST_LEVEL;
}

mut G_reload: i64  = 0; // 1: definitions met again replace the old ones
mut G_gen: i64     = 1; // the load generation (one per interp_reload)
mut G_sloaded: i64 = 0; // the generation that last defined symbol s
mut G_ssize: i64   = 0; // a data symbol's size

func mark_loaded[p: i64, n: i64] {
    expr s = sym_find[cstr_at[p], n];
    if[s >= 0] {
        put8[G_sloaded, s, G_gen];
    };
}

// start a reload: the next interp_load calls replace what they define again
export func interp_reload[] {
    set G_reload = 1;
    set G_gen += 1;
    set G_ndata = 0;
    set G_fsym  = 0;
}

// pass 1 over one source: types, data, function headers, @asm labels
export func interp_load[path: i64] return[i64] {
    expr src = read_file[path];
    if[src == 0] {
        err_cstr["sigc run: interpreter: cannot read "];
        err_cstr[cstr_at[path]];
        err_cstr["\n"];
        return 1;
    };
    set G_lfile = path;
    expr d      = buf_data[src];
    expr se     = d +% buf_len[src];
    mut p: i64  = d;
    limit[p < se] {
        mut e: i64 = line_end_of[p, se];
        set G_line = p;
        set G_p    = p;
        set G_e    = e;
        ws[];
        expr q = G_p;
        if[starts[q, e, "# sigma-asm: "] == 1] {
            asm_label[q +% 13, e, e +% 1];
        } elif[q >= e || starts[q, e, "//"] == 1 || ib[q] == 35] {
            // blank, a comment, or another # line
        } elif[starts[q, e, "type "] == 1] {
            rdword[];
            want[64];
            want_word[];
            expr nt = named_type[G_wp, G_wn];
            want[61];
            put8[G_tel, nt, iparse_type[]];
        } else {
            expr q0 = G_p;
            limit[rdword[] > 0 && (word_kw[] == K_PUB || word_kw[] == K_WEAK || word_kw[] == K_STATIC || word_kw[] == K_THREAD)] {};
            if[word_kw[] == K_FUNC] {
                iparse_type[];
                want[64];
                want_word[];
                expr known = sym_find[cstr_at[G_wp], G_wn];
                if[known < 0] {
                    if[G_nf >= FMAX] {
                        ierr["too many functions"];
                    };
                    expr fi = G_nf;
                    set G_nf += 1;
                    put8[G_fhdr, fi, p];
                    put8[G_fnm, fi, fe_cstr_of[G_wp, G_wn]];
                    sym_add[G_wp, G_wn, SYM_FUNC, fi];
                } elif[G_reload == 1 && at8[G_sk, known] == SYM_FUNC && at8[G_sloaded, known] != G_gen] {
                    // a reload (the REPL): the new body replaces the old one
                    // under the same index, so function pointers stay valid
                    expr fi = at8[G_sv, known];
                    put8[G_fhdr, fi, p];
                    put8[G_fdec, fi, 0];
                };
                mark_loaded[G_wp, G_wn];
                // skip the body: to the line that is "}"
                set p = e +% 1;
                limit[p < se] {
                    expr e2 = line_end_of[p, se];
                    if[e2 -% p == 1 && ib[p] == 125] {
                        set p = e2;
                        break;
                    };
                    set p = e2 +% 1;
                };
                set e = p;
            } elif[word_kw[] == K_DATA] {
                want[64];
                want_word[];
                expr dp = G_wp;
                expr dn = G_wn;
                want[61];
                expr body  = G_p;
                expr sz    = data_items[0, 0];
                expr mem   = fe_alloc[align_up[sz, 16] +% 16];
                expr known = sym_find[cstr_at[dp], dn];
                if[known < 0] {
                    expr ns = sym_add[dp, dn, SYM_DATA, mem];
                    put8[G_ssize, ns, sz];
                    put8[G_datas, G_ndata, body];
                    put8[G_dataddr, G_ndata, mem];
                    set G_ndata += 1;
                } elif[G_reload == 1 && at8[G_sk, known] == SYM_DATA && at8[G_sloaded, known] != G_gen] {
                    // a reload: a global (g.*) of the same size keeps its
                    // memory and its value; anything else (literals) is new
                    if[dn > 2 && ib[dp] == 103 && ib[dp +% 1] == 46 && at8[G_ssize, known] == sz] {
                    } else {
                        put8[G_sv, known, mem];
                        put8[G_ssize, known, sz];
                        put8[G_datas, G_ndata, body];
                        put8[G_dataddr, G_ndata, mem];
                        set G_ndata += 1;
                    };
                };
                mark_loaded[dp, dn];
            } elif[word_kw[] == K_FILE] {
                // source positions: not used yet
            } elif[G_p == q0] {
                ierr["a line the interpreter does not know"];
            };
        };
        set p = e +% 1;
    };
    set G_line = 0;
    return 0;
}

// "# sigma-asm: NAME:" opens an @asm function
func asm_label[q: i64, e: i64, next: i64] {
    if[e -% q < 2 || ib[e -% 1] != 58] {
        return;
    };
    expr c = ib[q];
    if[c == 46 || c == 32 || (c >= 48 && c <= 57)] {
        return;
    };
    mut i: i64 = q;
    limit[i < e -% 1][i +%= 1] {
        if[is_name_char[ib[i]] == 0] {
            return;
        };
    };
    sym_add[q, e -% 1 -% q, SYM_ASM, next];
}

// data items at the cursor ({ ... } to the end of the line): their size;
// written at mem when mem is not 0
func data_items[mem: i64, fill: i64] return[i64] {
    want[123];
    mut o: i64 = 0;
    if[eat[125] == 1] {
        return 0;
    };
    limit {
        want_word[];
        if[word_kw[] == K_SKIP] {
            rdnum[];
            set o +%= G_nval;
        } elif[word_kw[] == K_ADDR] {
            want[64];
            want_word[];
            if[fill == 1] {
                st[mem +% o, sym_value[G_wp, G_wn]];
            };
            set o +%= 8;
        } elif[word_kw[] == K_B && at_c[34] == 1] {
            set G_p +%= 1;
            limit[G_p < G_e && ib[G_p] != 34] {
                mut c: i64 = ib[G_p];
                set G_p +%= 1;
                if[c == 92 && G_p < G_e] {
                    expr x = ib[G_p];
                    set G_p +%= 1;
                    if[x == 110] {
                        set c = 10;
                    } elif[x == 116] {
                        set c = 9;
                    } elif[x >= 48 && x <= 55] {
                        // \NNN: up to three octal digits (buf_sigil_bytes)
                        set c      = x -% 48;
                        mut k: i64 = 1;
                        limit[k < 3 && G_p < G_e && ib[G_p] >= 48 && ib[G_p] <= 55][k +%= 1] {
                            set c = c *% 8 +% (ib[G_p] -% 48);
                            set G_p +%= 1;
                        };
                    } else {
                        set c = x;
                    };
                };
                if[fill == 1] {
                    @unsafe {
                        set deref[bitcast[mem +% o, rawptr], u8] = (c & 255) as u8;
                    };
                };
                set o +%= 1;
            };
            want[34];
        } else {
            // b / i8 .. i64 / u.. / f32 / f64 / char, then a number
            mut w: i64   = 8;
            mut flt: i64 = 0;
            if[word_kw[] == K_B || word_is["i8"] == 1 || word_is["u8"] == 1] {
                set w = 1;
            } elif[word_is["i16"] == 1 || word_is["u16"] == 1] {
                set w = 2;
            } elif[word_is["i32"] == 1 || word_is["u32"] == 1 || word_kw[] == K_CHAR] {
                set w = 4;
            } elif[word_kw[] == K_F32] {
                set w   = 4;
                set flt = 1;
            } elif[word_kw[] == K_F64] {
                set flt = 2;
            };
            if[at_c[64] == 1] {
                set G_p +%= 1;
                want_word[];
                if[fill == 1] {
                    st[mem +% o, sym_value[G_wp, G_wn]];
                };
            } else {
                rdnum[];
                mut v: i64 = G_nval;
                if[flt == 1] {
                    @unsafe {
                        if[G_nfloat == 0] {
                            set v = of_f64[v as f64, int_type_f32[]];
                        } else {
                            set v = of_f64[bitcast[v, f64], int_type_f32[]];
                        };
                    };
                } elif[flt == 2 && G_nfloat == 0] {
                    @unsafe {
                        set v = bitcast[v as f64, i64];
                    };
                };
                if[fill == 1] {
                    @unsafe {
                        if[w == 1] {
                            set deref[bitcast[mem +% o, rawptr], u8] = (v & 255) as u8;
                        } elif[w == 2] {
                            set deref[bitcast[mem +% o, rawptr], u16] = (v & 65535) as u16;
                        } elif[w == 4] {
                            set deref[bitcast[mem +% o, rawptr], u32] = (v & 4294967295) as u32;
                        } else {
                            set deref[bitcast[mem +% o, rawptr], i64] = v;
                        };
                    };
                };
            };
            set o +%= w;
        };
        if[eat[44] == 0] {
            break;
        };
    };
    want[125];
    return o;
}

mut G_t_f32: i64 = 0;

func int_type_f32[] return[i64] {
    if[G_t_f32 == 0] {
        set G_t_f32 = new_type[TK_FLT];
        put8[G_tbits, G_t_f32, 32];
    };
    return G_t_f32;
}

// the value of symbol name: a data address or a function pointer
export func sym_value[p: i64, n: i64] return[i64] {
    expr s = sym_find[cstr_at[p], n];
    if[s < 0] {
        ierr[cat_mem["undefined symbol", p, n]];
    };
    expr k = at8[G_sk, s];
    if[k == SYM_DATA] {
        return at8[G_sv, s];
    };
    if[k == SYM_FUNC] {
        return FPTR_BASE +% at8[G_sv, s] *% 16;
    };
    // an @asm function: a pointer only callable by name; give its symbol
    return FPTR_BASE +% (FMAX +% s) *% 16;
}

// pass 2: fill every data definition (all symbols known now)
export func interp_link[] {
    mut i: i64 = 0;
    limit[i < G_ndata][i +%= 1] {
        expr body  = at8[G_datas, i];
        set G_line = body;
        set G_p    = body;
        set G_e    = line_end_of[body, body +% 100000000];
        data_items[at8[G_dataddr, i], 1];
    };
    set G_line = 0;
}
