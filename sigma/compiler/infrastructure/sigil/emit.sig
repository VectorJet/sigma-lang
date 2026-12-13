/*
 * infrastructure/sigil/emit — writing sigIL text: temporaries, labels, jumps, integer
 * conversions, loads and stores, calls. The mechanism every feature's `lower` uses.
 *
 * The function names are short (e, ei, ev, ln, i2, ...) because a lowering function
 * calls them once per emitted line; the comment above each one says what it writes.
 */

use[
    OPT_CONTRACT_OFF,
    OPT_NO_TRACES,
    PH_SEMANTIC,
    TA,
    TB,
    TGT_ARM32,
    TY_BOOL,
    TY_CHAR,
    TY_ERROR,
    TY_FLIT,
    TY_INT,
    TY_NULL,
    TY_ULIT,
    from defs
];
use[
    _ra,
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_data,
    buf_int,
    buf_len,
    buf_mem,
    buf_new,
    buf_sigil_bytes,
    byte_at,
    cstr_addr,
    cstr_at,
    cstr_eq,
    cstr_len,
    fe_alloc,
    fe_grow,
    fe_perm_begin,
    fe_perm_end,
    opt_on,
    from rt
];
use[node_pos, node_src from node];
use[zork_shown_path, zork_source_path from sigma::zork::sources];
use[zork_source_line from sigma::zork::render];
use[zork_report from sigma::zork::zork];
use[ty_bool, ty_i64, ty_name, ty_sig from sigma::compiler::core::hooks];
use[ctx_target_is from sigma::compiler::core::hooks];
use[gget_G_data from sigma::compiler::core::hooks];
use[gget_G_dpfx from sigma::compiler::core::hooks];
use[gget_G_ab, gget_G_tmp, gset_G_tmp from sigma::compiler::core::hooks];

mut G_nmsg: i64      = 0; // zorkmsg.* data symbols emitted
mut G_term: i64      = 0; // the current block has ended
mut G_lbl: i64       = 0;
mut G_fb: i64        = 0; // the current function's body
mut G_trap_src: i64  = 0; // source id of the operation being lowered
mut G_trap_pos: i64  = 0; // its packed line << 24 | column
mut G_path_ids: i64  = 0; // source ids with a path symbol
mut G_path_syms: i64 = 0; // their path symbol names
mut G_npath: i64     = 0;
mut G_pathcap: i64   = 0;
mut G_loc_ids: i64   = 0; // source ids with a sigIL `file` declaration
mut G_nloc: i64      = 0; // their file id is index + 1
mut G_loc_src: i64   = 0; // the last `loc` written in this function
mut G_loc_line: i64  = 0;

const HP: i64 = 2199023255552; // 2 << 40: %p<n> parameters
const HV: i64 = 1099511627776; // 1 << 40: %v<n> local slots

export func e[s_text: cstr] {
    buf_cstr[G_fb, s_text];
}

export func ei[v: i64] {
    buf_int[G_fb, v];
}

export func ev[h: i64] {
    if[h >= HP] {
        buf_cstr[G_fb, "%p"];
        buf_int[G_fb, h -% HP];
    } elif[h >= HV] {
        buf_cstr[G_fb, "%v"];
        buf_int[G_fb, h -% HV];
    } else {
        buf_cstr[G_fb, "%t"];
        buf_int[G_fb, h];
    };
}

export func ety[t: i64] {
    @unsafe {
        expr k = deref[_ra[t], i64];
        if[k == TY_ULIT || k == TY_ERROR || k == TY_NULL] {
            e["i64"];
            return;
        };
        if[k == TY_FLIT] {
            e["f64"];
            return;
        };
        e[ty_sig[t]];
    };
}

// start an instruction line (a new block first if the last one ended),
// with a `loc` first when it starts a new source line (sigil 29.3.1)
export func ln[] {
    if[G_term == 1] {
        set G_lbl += 1;
        e["@D"];
        ei[G_lbl];
        e[":\n"];
        set G_term = 0;
    };
    if[G_trap_pos != 0] {
        expr line = G_trap_pos / 16777216;
        if[line != G_loc_line || G_trap_src != G_loc_src] {
            loc_here[line];
        };
    };
    e["    "];
}

/*
 * S039 (book 1.x): an integer type is ordinary at every width, but one
 * past sigil's 2^24 bits cannot be lowered. Reported once per type at the
 * operation being lowered; i64 stands in so lowering can finish (nothing
 * is emitted after an error).
 */
mut G_s039_seen: i64 = 0;

export func lower_width_unsupported[t: i64] return[i64] {
    @unsafe {
        mut l: i64 = G_s039_seen;
        limit[l != 0] {
            if[deref[bitcast[l, rawptr], i64] == t] {
                return cstr_addr["i64"];
            };
            set l = deref[bitcast[l +% 8, rawptr], i64];
        };
        expr c                                  = fe_alloc[16];
        set deref[bitcast[c, rawptr], i64]      = t;
        set deref[bitcast[c +% 8, rawptr], i64] = G_s039_seen;
        set G_s039_seen                         = c;
        expr m                                  = buf_new[160];
        buf_cstr[m, "Integer width exceeds the compiler's resources: "];
        buf_cstr[m, ty_name[t]];
        buf_cstr[
            m,
            " has no run-time form (sigil lowers at most 2^24 bits); keep its values to compile time",
        ];
        zork_report[PH_SEMANTIC, "S039", cstr_at[buf_cstr_copy[m]], G_trap_src, G_trap_pos];
        return cstr_addr["i64"];
    };
}

// a new output: no source file is declared yet
export func loc_reset[] {
    set G_nloc     = 0;
    set G_loc_src  = 0;
    set G_loc_line = 0;
}

// a new function body, whose code before its first expression (parameter
// slots) comes from (src, pos); 0, 0 for generated functions
export func loc_begin[src: i64, pos: i64] {
    set G_loc_src  = 0;
    set G_loc_line = 0;
    trap_at[src, pos];
}

// `loc <file> <line> <col>` for the current position. One per source line,
// not per expression, keeps the sigIL small; the column is the line's first.
func loc_here[line: i64] {
    expr id = loc_file[G_trap_src];
    if[id == 0] {
        return;
    };
    e["    loc "];
    ei[id];
    e[" "];
    ei[line];
    e[" "];
    ei[G_trap_pos % 16777216];
    e["\n"];
    set G_loc_src  = G_trap_src;
    set G_loc_line = line;
}

// the sigIL file id of source `src`, declared at the top level the first
// time (`file <id> "<path>"`), or 0 when it has no path
func loc_file[src: i64] return[i64] {
    @unsafe {
        if[G_loc_ids == 0] {
            fe_perm_begin[];
            set G_loc_ids = fe_alloc[8 *% 4095];
            fe_perm_end[];
        };
        mut i: i64 = 0;
        limit[i < G_nloc][i +%= 1] {
            if[deref[bitcast[G_loc_ids +% i *% 8, rawptr], i64] == src] {
                return i + 1;
            };
        };
        if[G_nloc >= 4095] {
            return 0;
        };
        expr path = cstr_addr[zork_shown_path[zork_source_path[src]]];
        if[path == 0] {
            return 0;
        };
        expr d = gget_G_data[];
        buf_cstr[d, "file "];
        buf_int[d, G_nloc + 1];
        buf_cstr[d, " \""];
        mut b: i64 = 0;
        limit[byte_at[path, b] != 0][b +%= 1] {
            expr c = deref[bitcast[path +% b, rawptr], u8] as i64;
            if[c == 34 || c == 92] {
                buf_byte[d, 92];
            };
            buf_byte[d, c];
        };
        buf_cstr[d, "\"\n"];
        set deref[bitcast[G_loc_ids +% G_nloc *% 8, rawptr], i64] = src;
        set G_nloc += 1;
        return G_nloc;
    };
}

export func nl[] {
    e["\n"];
}

export func tmp[] return[i64] {
    gset_G_tmp[gget_G_tmp[] + (1)];
    return gget_G_tmp[];
}

export func label[] return[i64] {
    set G_lbl += 1;
    return G_lbl;
}

export func place_label[l: i64] {
    if[G_term == 0] {
        e["    jmp @L"];
        ei[l];
        nl[];
    };
    e["@L"];
    ei[l];
    e[":\n"];
    set G_term = 0;
}

export func jmp[l: i64] {
    if[G_term == 1] {
        return;
    };
    ln[];
    e["jmp @L"];
    ei[l];
    nl[];
    set G_term = 1;
}

export func jnz[c: i64, a: i64, b: i64] {
    ln[];
    e["jnz "];
    ev[c];
    e[", @L"];
    ei[a];
    e[", @L"];
    ei[b];
    nl[];
    set G_term = 1;
}

// %d = op T a, b
export func i2[op_name_text: cstr, t: i64, a: i64, b: i64] return[i64] {
    expr d = tmp[];
    ln[];
    ev[d];
    e[" = "];
    e[op_name_text];
    e[" "];
    ety[t];
    e[" "];
    ev[a];
    e[", "];
    ev[b];
    nl[];
    return d;
}

// %d = op T a
export func i1[op_name_text: cstr, t: i64, a: i64] return[i64] {
    expr d = tmp[];
    ln[];
    ev[d];
    e[" = "];
    e[op_name_text];
    e[" "];
    ety[t];
    e[" "];
    ev[a];
    nl[];
    return d;
}

// %d = op S a to D
export func iconv[op_name_text: cstr, s: i64, a: i64, dt: i64] return[i64] {
    expr d = tmp[];
    ln[];
    ev[d];
    e[" = "];
    e[op_name_text];
    e[" "];
    ety[s];
    e[" "];
    ev[a];
    e[" to "];
    ety[dt];
    nl[];
    return d;
}

// %d = copy T <integer>
export func imm[t: i64, v: i64] return[i64] {
    expr d = tmp[];
    ln[];
    ev[d];
    e[" = copy "];
    ety[t];
    e[" "];
    ei[v];
    nl[];
    return d;
}

// %d = copy T <text>
export func imm_text[t: i64, p_text: cstr, n: i64] return[i64] {
    expr p = cstr_addr[p_text];
    expr d = tmp[];
    ln[];
    ev[d];
    e[" = copy "];
    ety[t];
    e[" "];
    buf_mem[G_fb, p, n];
    nl[];
    return d;
}

export func iload[t: i64, a: i64] return[i64] {
    expr d = tmp[];
    ln[];
    ev[d];
    e[" = load "];
    ety[t];
    e[", ptr("];
    ety[t];
    e[") "];
    ev[a];
    nl[];
    return d;
}

// volatile forms: sigil keeps these exactly as written
export func ivload[t: i64, a: i64] return[i64] {
    expr d = tmp[];
    ln[];
    ev[d];
    e[" = load volatile "];
    ety[t];
    e[", ptr("];
    ety[t];
    e[") "];
    ev[a];
    nl[];
    return d;
}

export func ivstore[t: i64, v: i64, a: i64] {
    ln[];
    e["store volatile "];
    ety[t];
    e[" "];
    ev[v];
    e[", ptr("];
    ety[t];
    e[") "];
    ev[a];
    nl[];
}

export func istore[t: i64, v: i64, a: i64] {
    ln[];
    e["store "];
    ety[t];
    e[" "];
    ev[v];
    e[", ptr("];
    ety[t];
    e[") "];
    ev[a];
    nl[];
}

// field i of the aggregate of type t at address a
export func ifield[t: i64, a: i64, idx: i64] return[i64] {
    expr d = tmp[];
    ln[];
    ev[d];
    e[" = field ptr("];
    ety[t];
    e[") "];
    ev[a];
    e[", i32 "];
    ei[idx];
    nl[];
    return d;
}

export func ioffset[a: i64, bytes: i64] return[i64] {
    expr d     = tmp[];
    expr base8 = tmp[];
    ln[];
    ev[base8];
    e[" = bitcast ptr(void) "];
    ev[a];
    e[" to ptr(u8)\n"];
    ln[];
    ev[d];
    e[" = offset ptr(u8) "];
    ev[base8];
    e[", i64 "];
    ev[bytes];
    nl[];
    return d;
}

export func iaddr[symname: i64] return[i64] {
    expr d = tmp[];
    ln[];
    ev[d];
    e[" = addr @"];
    e[cstr_at[symname]];
    nl[];
    return d;
}

// an entry-block slot of type t -> handle
export func slot[t: i64] return[i64] {
    @unsafe {
        expr d = tmp[];
        buf_cstr[gget_G_ab[], "    %t"];
        buf_int[gget_G_ab[], d];
        buf_cstr[gget_G_ab[], " = alloca "];
        if[deref[_ra[t], i64] == TY_ULIT] {
            buf_cstr[gget_G_ab[], "i64"];
        } else {
            buf_cstr[gget_G_ab[], ty_sig[t]];
        };
        buf_cstr[gget_G_ab[], "\n"];
        return d;
    };
}

// call a runtime/void function with typed handles
export func call_void1[fn_text: cstr, t1: i64, a1: i64] {
    ln[];
    e["call void @"];
    e[fn_text];
    e["("];
    ety[t1];
    e[" "];
    ev[a1];
    e[")\n"];
}

export func call_void0[fn_text: cstr] {
    ln[];
    e["call void @"];
    e[fn_text];
    e["()\n"];
}

// remember the source position of the operation being lowered; check_trap
// uses it for the runtime's `--> file:line:column` row
export func trap_at[src: i64, pos: i64] {
    set G_trap_src = src;
    set G_trap_pos = pos;
}

func path_ensure_cap[need: i64] {
    if[G_pathcap == 0] {
        set G_pathcap   = 64;
        set G_path_ids  = fe_alloc[G_pathcap *% 8];
        set G_path_syms = fe_alloc[G_pathcap *% 8];
        set G_npath     = 0;
    };
    limit[G_pathcap < need] {
        expr old_bytes  = G_pathcap *% 8;
        set G_path_ids  = fe_grow[G_path_ids, old_bytes];
        set G_path_syms = fe_grow[G_path_syms, old_bytes];
        set G_pathcap   = G_pathcap *% 2;
    };
}

/*
 * the data symbol holding source path `src`, or 0. One symbol per source
 * keeps runtime locations compact: traps pass its address plus the packed
 * line << 24 | column, so a trap adds no per-site data.
 * fills a lasting cache: its allocations outlive the function being generated
 */
export func trap_path[src: i64] return[i64] {
    fe_perm_begin[];
    expr r = trap_path_perm_in[src];
    fe_perm_end[];
    return r;
}

func trap_path_perm_in[src: i64] return[i64] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < G_npath][i +%= 1] {
            if[deref[bitcast[G_path_ids +% i *% 8, rawptr], i64] == src] {
                return deref[bitcast[G_path_syms +% i *% 8, rawptr], i64];
            };
        };
        expr path = cstr_addr[zork_shown_path[zork_source_path[src]]];
        if[path == 0] {
            return 0;
        };

        expr d = gget_G_data[];
        buf_cstr[d, "data @zorkpath."];
        buf_cstr[d, gget_G_dpfx[]];
        buf_int[d, src];
        buf_cstr[d, " = { "];
        buf_sigil_bytes[d, path, cstr_len[cstr_at[path]]];
        buf_cstr[d, "b 0 }\n"];

        path_ensure_cap[G_npath +% 1];
        expr nm = buf_new[64];
        buf_cstr[nm, "zorkpath."];
        buf_cstr[nm, gget_G_dpfx[]];
        buf_int[nm, src];
        expr psym                                                    = buf_cstr_copy[nm];
        set deref[bitcast[G_path_ids +% G_npath *% 8, rawptr], i64]  = src;
        set deref[bitcast[G_path_syms +% G_npath *% 8, rawptr], i64] = psym;
        set G_npath += 1;
        return psym;
    };
}

// an explicit panic with a user message, at the current trap position. The
// caller emits the halt; arm32/GBA keeps the compact text-free call.
export func panic_msg_at[msg: i64, len: i64, code: i64] {
    if[ctx_target_is[TGT_ARM32] == 1] {
        ln[];
        e["call void @__sigma_panic(ptr(u8) "];
        ev[msg];
        e[", i64 "];
        ev[len];
        e[", i64 "];
        ei[code];
        e[")\n"];
        return;
    };
    mut path: i64 = 0;
    mut ph: i64   = 0;
    mut pos: i64  = 0;
    if[G_trap_pos != 0] {
        set path = trap_path[G_trap_src];
        if[path != 0] {
            set ph  = iaddr[path];
            set pos = G_trap_pos;
        };
    };
    ln[];
    e["call void @__sigma_panic_msg_at(ptr(u8) "];
    ev[msg];
    e[", i64 "];
    ev[len];
    e[", i64 "];
    ei[code];
    e[", ptr(u8) "];
    if[ph == 0] {
        e["0"];
    } else {
        ev[ph];
    };
    e[", i64 "];
    ei[pos];
    e[")\n"];
}

// the old no-argument hook for an R-code: the arm32/GBA runtime has no text
// console, so it keeps the compact hooks and colour-per-code behavior
export func trap_hook[code: i64] return[cstr] {
    if[code == 1] { return "__panic_bounds"; };
    if[code == 2] { return "__panic_null"; };
    if[code == 3] { return "__panic_union"; };
    if[code == 8] { return "__panic_align"; };
    if[code == 10] { return "__sigma_panic_overflow"; };
    if[code == 11] { return "__sigma_panic_contract"; };
    if[code == 13] { return "__panic_range"; };
    return "__sigma_panic_explicit";
}

// jnz bad -> a block that calls the runtime trap with its location and values
export func check_trap_vals[bad: i64, code: i64, v1: i64, v2: i64] {
    if[opt_on[OPT_CONTRACT_OFF] == 1 && code == 11] {
        // -Z contract-off: no contract checks (book 17.4)
        return;
    };
    if[ctx_target_is[TGT_ARM32] == 1] {
        expr lp = label[];
        expr lk = label[];
        jnz[bad, lp, lk];
        place_label[lp];
        call_void0[trap_hook[code]];
        ln[];
        e["halt\n"];
        set G_term = 1;
        place_label[lk];
        return;
    };
    mut path: i64 = 0;
    mut ph: i64   = 0;
    mut pos: i64  = 0;
    if[G_trap_pos != 0] {
        set path = trap_path[G_trap_src];
        if[path != 0] {
            set ph  = iaddr[path];
            set pos = G_trap_pos;
        };
    };
    expr lp = label[];
    expr lk = label[];
    jnz[bad, lp, lk];
    place_label[lp];
    ln[];
    e["call void @__sigma_panic_at(i64 "];
    ei[code];
    e[", i64 "];
    ev[v1];
    e[", i64 "];
    ev[v2];
    e[", ptr(u8) "];
    if[ph == 0] {
        e["0"];
    } else {
        ev[ph];
    };
    e[", i64 "];
    ei[pos];
    e[")\n"];
    ln[];
    e["halt\n"];
    set G_term = 1;
    place_label[lk];
}

// jnz bad -> a block that calls panic_fn and halts
export func check_trap[bad: i64, panic_fn_text: cstr] {
    expr panic_fn = cstr_addr[panic_fn_text];
    mut code: i64 = 0;
    if[cstr_eq[panic_fn, "__panic_bounds"] == 1] {
        set code = 1;
    } elif[cstr_eq[panic_fn, "__panic_null"] == 1] {
        set code = 2;
    } elif[cstr_eq[panic_fn, "__panic_union"] == 1] {
        set code = 3;
    } elif[cstr_eq[panic_fn, "__panic_align"] == 1] {
        set code = 8;
    } elif[cstr_eq[panic_fn, "__sigma_panic_overflow"] == 1] {
        set code = 10;
    } elif[cstr_eq[panic_fn, "__sigma_panic_contract"] == 1] {
        set code = 11;
    } elif[cstr_eq[panic_fn, "__sigma_panic_explicit"] == 1] {
        set code = 12;
    } elif[cstr_eq[panic_fn, "__panic_range"] == 1] {
        set code = 13;
    };
    expr z = imm[ty_i64[], 0];
    check_trap_vals[bad, code, z, z];
}

// a return-trace frame at node n (book 23.5.1): start a new trace (a
// `return Err[...]`) or add to it (a `?` that propagates)
export func trace_frame[n: i64, start: i64] {
    if[opt_on[OPT_NO_TRACES] == 1 || ctx_target_is[TGT_ARM32] == 1 || n == 0 || node_pos[n] == 0] {
        return;
    };
    expr path = trap_path[node_src[n]];
    if[path == 0] {
        return;
    };
    expr ph = iaddr[path];
    ln[];
    if[start == 1] {
        e["call void @__sigma_trace_start(ptr(u8) "];
    } else {
        e["call void @__sigma_trace_push(ptr(u8) "];
    };
    ev[ph];
    e[", i64 "];
    ei[node_pos[n]];
    e[")\n"];
}

// a contract check (book 23.10): R011 when ok is false, the message
// naming the contract by its source line ("Contract violated: pre[n > 0]")
export func check_contract[ok: i64, clause: i64] {
    expr bad      = i2["xor", ty_bool[], ok, imm[ty_bool[], 1]];
    mut text: i64 = 0;
    if[clause != 0 && node_pos[clause] != 0] {
        set text = zork_source_line[node_src[clause], node_pos[clause] >> 24];
    };
    if[text == 0 || opt_on[OPT_CONTRACT_OFF] == 1 || ctx_target_is[TGT_ARM32] == 1] {
        check_trap[bad, "__sigma_panic_contract"];
        return;
    };
    expr m = buf_new[96];
    buf_cstr[m, "Contract violated: "];
    buf_cstr[m, cstr_at[text]];
    // trim a trailing `{` or `;` and spaces off the source line
    mut n: i64 = buf_len[m];
    limit[n > 0 && (byte_at[
        buf_data[m],
        n -% 1,
    ] == ' ' as i64 || byte_at[
        buf_data[m],
        n -% 1,
    ] == '{' as i64 || byte_at[
        buf_data[m],
        n -% 1,
    ] == ';' as i64 || byte_at[buf_data[m], n -% 1] == '\r' as i64)][n -%= 1] {};
    expr d = gget_G_data[];
    buf_cstr[d, "data @zorkmsg."];
    buf_cstr[d, gget_G_dpfx[]];
    buf_int[d, G_nmsg];
    buf_cstr[d, " = { "];
    buf_sigil_bytes[d, buf_data[m], n];
    buf_cstr[d, "b 0 }\n"];
    expr nm = buf_new[64];
    buf_cstr[nm, "zorkmsg."];
    buf_cstr[nm, gget_G_dpfx[]];
    buf_int[nm, G_nmsg];
    set G_nmsg += 1;
    expr lp = label[];
    expr lk = label[];
    jnz[bad, lp, lk];
    place_label[lp];
    panic_msg_at[iaddr[buf_cstr_copy[nm]], imm[ty_i64[], n], 11];
    ln[];
    e["halt\n"];
    set G_term = 1;
    place_label[lk];
}

// an integer handle as i64 (main's exit code, io.out)
export func widen_i64[h: i64, t: i64] return[i64] {
    @unsafe {
        expr k = deref[_ra[t], i64];
        if[k == TY_INT && deref[_ra[t +% TA], i64] < 64] {
            if[deref[_ra[t +% TB], i64] == 1] {
                return iconv["sext", t, h, ty_i64[]];
            };
            return iconv["zext", t, h, ty_i64[]];
        };
        if[k == TY_INT && deref[_ra[t +% TA], i64] > 64] {
            return iconv["trunc", t, h, ty_i64[]];
        };
        if[k == TY_BOOL || k == TY_CHAR] {
            return iconv["zext", t, h, ty_i64[]];
        };
        return h;
    };
}

// "<name>." for string-literal symbols
export func cat_dot[nm: i64] return[cstr] {
    expr b = buf_new[32];
    buf_cstr[b, cstr_at[nm]];
    buf_byte[b, 46];
    return cstr_at[buf_cstr_copy[b]];
}

// shared state: reads of G_fb from other modules
export func gget_G_fb[] return[i64] {
    return G_fb;
}

export func gset_G_fb[v: i64] {
    set G_fb = v;
}

export func gset_G_lbl[v: i64] {
    set G_lbl = v;
}

// shared state: reads of G_term from other modules
export func gget_G_term[] return[i64] {
    return G_term;
}

export func gset_G_term[v: i64] {
    set G_term = v;
}
