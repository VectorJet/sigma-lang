/*
 * features/asm/lower — @asm and @sigil bodies and inline blocks.
 *
 * Picks the body for the target architecture, renames parameters to their
 * registers or temporaries and copies the text through to the sigIL or assembly.
 */

use[F_RAWBODY, NODE_SIZE, SK_CONST, TGT_AMD64, TGT_ARM32, TY_VOID from defs];
use[N_RAWBLOCK from syntax];
use[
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
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_len,
    fe_alloc,
    fe_grow,
    fe_perm_begin,
    fe_perm_end,
    mem_eq,
    range_is,
    str_of,
    from rt
];
use[
    node_a,
    node_b,
    node_c,
    node_d,
    node_e,
    node_flags,
    node_kind,
    node_next,
    node_set_a,
    node_set_b,
    node_src,
    node_symbol,
    from node
];
use[as_sym, as_ty, sym_h, sym_some, ty_h from records];
use[is_ident_char from sigma::compiler::infrastructure::lexer::scanner];
use[global_find_mod from sigma::compiler::infrastructure::types::scope];
use[msg_name, sem_err from sigma::compiler::infrastructure::sema::report];
use[ctx_arch_matches, ctx_target_is from sigma::compiler::infrastructure::context::ctx];
use[member_find from sigma::compiler::core::hooks];
use[gget_G_data from sigma::compiler::core::hooks];
use[e, ei, gget_G_fb, gget_G_term, gset_G_term, nl from sigma::compiler::infrastructure::sigil::emit];
use[decode_string from sigma::compiler::core::hooks];
use[func_sym, gget_G_curfn, gget_G_gret, param_sig from sigma::compiler::core::hooks];
use[line_end from util];

mut G_asm: i64     = 0;
mut G_rawval: i64  = 0;
mut G_nrawblk: i64 = 0;
mut G_nrawtab: i64 = 0;
mut G_rawcap: i64  = 0;
mut G_rawtab: i64  = 0;                // per temp: [name, len, type, type len, has value, value]
mut G_rawpfx: i64  = cstr_addr["%u_"]; // the prefix of a raw block's temps (%u_ / %u3_)
mut G_target: i64  = 0;                // target name from the driver (--target), C string or 0
mut G_dpfx: i64    = 0;                // string-literal data prefix: a module compiled alone names its own
mut G_nstr: i64    = 0;

/*
 * a = @sigil { ... } body (book 25.3, 30.11): the sigIL text, with
 *   %x = arg name        -> %u_x = copy T <the parameter>
 *   %x = const T NAME    -> %u_x = copy T <the constant's value>
 * and every %temp renamed %u_temp so it cannot meet a generated name.
 * The per-architecture form @sigil <arch> { } is used only on its target.
 */
export func gen_raw_body[fn: i64] {
    expr st   = node_a[node_e[fn]];
    expr raw_ = node_a[st];
    expr arch = node_d[raw_];
    if[(arch != 0 && (G_target == 0 || range_is[node_a[arch], node_b[arch], cstr_at[G_target]] == 0)) && (arch_alias_match[arch] == 0)] {
        e["    halt\n"];
        return;
    };
    raw_reset["%u_"];
    gset_G_term[0];
    expr p     = node_b[raw_];
    expr n     = node_c[raw_];
    mut i: i64 = 0;
    limit[i < n] {
        // one line at a time
        mut j: i64 = line_end[p, n, i];
        gen_raw_line[fn, p +% i, j -% i];
        set i = j +% 1;
    };
    if[gget_G_term[] == 0 && as_ty[gget_G_gret[]].kind == TY_VOID] {
        // a void body may end without its ret
        e["    ret void\n"];
    };
}

// x86_64 / aarch64 / riscv64 against the driver's amd64 / arm64 / rv64
// (only when a target was named: with none, raw_arch_here decides)
export func arch_alias_match[arch: i64] return[i64] {
    if[G_target == 0] {
        return 0;
    };
    return ctx_arch_matches[node_a[arch], node_b[arch]];
}

export func raw_is_space[c: i64] return[i64] {
    if[c == 32 || c == 9 || c == 13] {
        return 1;
    };
    return 0;
}

// the word at q (identifier characters), its length
export func raw_word_len[q: i64, lim: i64] return[i64] {
    mut k: i64 = 0;
    limit[q +% k < lim && is_ident_char[byte_at[q, k]] == 1][k +%= 1] {};
    return k;
}

export func raw_reset[pfx_text: cstr] {
    expr pfx = cstr_addr[pfx_text];
    if[G_rawtab == 0] {
        fe_perm_begin[];
        set G_rawtab = fe_alloc[512 *% 48];
        fe_perm_end[];
        set G_rawcap = 512;
    };
    set G_nrawtab = 0;
    set G_rawpfx  = pfx;
}

export func raw_find[d: i64, dl: i64] return[i64] {
    @unsafe {
        mut i: i64 = G_nrawtab -% 1;
        limit[i >= 0][i -%= 1] {
            if[mem_eq[deref[bitcast[G_rawtab +% i *% 48, rawptr], i64], deref[bitcast[G_rawtab +% i *% 48 +% 8, rawptr], i64], cstr_at[d], dl] == 1] {
                return i;
            };
        };
        return 0 -% 1;
    };
}

// remember a temp's type (and constant value, when hv is 1)
export func raw_note[d: i64, dl: i64, tp_text: cstr, tl: i64, hv: i64, v: i64] {
    expr tp = cstr_addr[tp_text];
    @unsafe {
        mut i: i64 = raw_find[d, dl];
        if[i < 0] {
            if[G_nrawtab >= G_rawcap] {
                set G_rawtab = fe_grow[G_rawtab, G_rawcap *% 48];
                set G_rawcap = G_rawcap *% 2;
            };
            set i = G_nrawtab;
            set G_nrawtab += 1;
        };
        expr r                                   = G_rawtab +% i *% 48;
        set deref[bitcast[r, rawptr], i64]       = d;
        set deref[bitcast[r +% 8, rawptr], i64]  = dl;
        set deref[bitcast[r +% 16, rawptr], i64] = tp;
        set deref[bitcast[r +% 24, rawptr], i64] = tl;
        set deref[bitcast[r +% 32, rawptr], i64] = hv;
        set deref[bitcast[r +% 40, rawptr], i64] = v;
    };
}

// the length of a sigIL type at q: a word and a balanced (...) group
export func raw_type_len[q: i64, lim: i64] return[i64] {
    mut k: i64 = raw_word_len[q, lim];
    if[q +% k < lim && byte_at[q, k] == '(' as i64] {
        mut depth: i64 = 0;
        limit[q +% k < lim][k +%= 1] {
            if[byte_at[q, k] == '(' as i64] {
                set depth += 1;
            };
            if[byte_at[q, k] == ')' as i64] {
                set depth -= 1;
                if[depth == 0] {
                    set k += 1;
                    break;
                };
            };
        };
    };
    return k;
}

export func raw_skip_space[q: i64, lim: i64] return[i64] {
    mut r: i64 = q;
    limit[r < lim && raw_is_space[byte_of[r]] == 1][r +%= 1] {};
    return r;
}

// copy [q, lim) with every %temp given the block's prefix
export func raw_copy_renamed[q: i64, lim: i64] {
    mut k: i64 = q;
    limit[k < lim] {
        expr ch = byte_of[k];
        if[ch == 37 && k +% 1 < lim && is_ident_char[byte_at[k, 1]] == 1] {
            e[cstr_at[G_rawpfx]];
        } else {
            buf_byte[gget_G_fb[], ch];
        };
        set k += 1;
    };
}

// a decimal integer [q, q + n), optionally negative -> G_rawval
export func raw_int[q: i64, n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    mut i: i64   = 0;
    mut neg: i64 = 0;
    if[byte_of[q] == '-' as i64] {
        set neg = 1;
        set i   = 1;
    };
    if[i >= n] {
        return 0;
    };
    mut v: i64 = 0;
    limit[i < n][i +%= 1] {
        expr c = byte_at[q, i];
        if[c < 48 || c > 57] {
            return 0;
        };
        set v = v *% 10 +% c -% 48;
    };
    if[neg == 1] {
        set v = 0 -% v;
    };
    set G_rawval = v;
    return 1;
}

// a string constant in a raw block: its bytes in .data, the symbol's id
export func raw_string[q: i64, n: i64] return[i64] {
    expr sn = fe_alloc[NODE_SIZE];
    node_set_a[sn, cstr_at[q]];
    node_set_b[sn, cstr_at[n]];
    set G_nstr += 1;
    expr id    = G_nstr;
    expr bytes = buf_new[64];
    decode_string[sn, bytes];
    buf_cstr[gget_G_data[], "data @s."];
    buf_cstr[gget_G_data[], cstr_at[G_dpfx]];
    buf_int[gget_G_data[], id];
    buf_cstr[gget_G_data[], " = { "];
    buf_sigil_bytes[gget_G_data[], buf_data[bytes], buf_len[bytes]];
    buf_cstr[gget_G_data[], "b 0 }\n"];
    return id;
}

/*
 * one line of a raw @sigil block (book 25.3, 30.11, 31.2):
 *   %x = arg name          the parameter's value
 *   %x = const T NAME / N / "text"   a constant (a string becomes data)
 *   %x = %y                a copy, typed as y
 *   syscall %n, args...    %n must hold a const: the numbered form
 * anything else is sigIL, copied with %temps renamed
 */
// is s a sigIL instruction that ends a block?
func is_terminator_op[s: str] return[i64] {
    return match s {
        "ret" => 1,
        "halt" => 1,
        "jmp" => 1,
        "jnz" => 1,
        _ => 0,
    };
}

export func gen_raw_line[fn: i64, p: i64, n: i64] {
    @unsafe {
        mut end: i64 = 0;
        limit[end < n][end +%= 1] {
            if[byte_at[p, end] == '/' as i64 && end +% 1 < n && byte_of[p +% end +% 1] == '/' as i64] {
                break;
            };
        };
        mut le: i64 = p +% end;
        limit[le > p && raw_is_space[byte_of[le -% 1]] == 1][le -%= 1] {};
        expr q = raw_skip_space[p, le];
        if[q >= le] {
            return;
        };
        mut d0: i64 = 0;
        mut dl: i64 = 0;
        mut r: i64  = q;
        if[byte_of[q] == '%' as i64] {
            set d0  = q +% 1;
            set dl  = raw_word_len[d0, le];
            expr r1 = raw_skip_space[d0 +% dl, le];
            if[r1 < le && byte_of[r1] == '=' as i64] {
                set r = raw_skip_space[r1 +% 1, le];
            } else {
                set d0 = 0;
            };
        };
        expr wl = raw_word_len[r, le];
        gset_G_term[0];
        if[d0 != 0 && byte_of[r] == '%' as i64] {
            // %x = %y
            expr yl = raw_word_len[r +% 1, le];
            expr yi = raw_find[r +% 1, yl];
            e["    "];
            e[cstr_at[G_rawpfx]];
            buf_mem[gget_G_fb[], d0, dl];
            e[" = copy "];
            if[yi >= 0] {
                expr yr = G_rawtab +% yi *% 48;
                buf_mem[gget_G_fb[], deref[bitcast[yr +% 16, rawptr], i64], deref[bitcast[yr +% 24, rawptr], i64]];
                raw_note[
                    d0,
                    dl,
                    cstr_at[deref[bitcast[yr +% 16, rawptr], i64]],
                    deref[bitcast[yr +% 24, rawptr], i64],
                    deref[bitcast[yr +% 32, rawptr], i64],
                    deref[bitcast[yr +% 40, rawptr], i64],
                ];
            } else {
                e["i64"];
                raw_note[d0, dl, "i64", 3, 0, 0];
            };
            e[" "];
            e[cstr_at[G_rawpfx]];
            buf_mem[gget_G_fb[], r +% 1, yl];
            nl[];
            return;
        };
        if[d0 != 0 && range_is[r, wl, "arg"] == 1] {
            expr a  = raw_skip_space[r +% wl, le];
            expr al = raw_word_len[a, le];
            expr ps = raw_param[fn, a, al];
            if[ps == 0] {
                sem_err["C020", fn, msg_name["@sigil arg names no parameter: '", a, al, "'"]];
                return;
            };
            expr pts = param_sig[ty_h[as_sym[ps].ty]];
            e["    "];
            e[cstr_at[G_rawpfx]];
            buf_mem[gget_G_fb[], d0, dl];
            e[" = copy "];
            e[pts];
            e[" %p"];
            ei[as_sym[ps].id];
            nl[];
            raw_note[d0, dl, pts, cstr_len[pts], 0, 0];
            return;
        };
        if[d0 != 0 && range_is[r, wl, "const"] == 1] {
            expr a  = raw_skip_space[r +% wl, le];
            expr tl = raw_type_len[a, le];
            expr c  = raw_skip_space[a +% tl, le];
            e["    "];
            e[cstr_at[G_rawpfx]];
            buf_mem[gget_G_fb[], d0, dl];
            e[" = copy "];
            buf_mem[gget_G_fb[], a, tl];
            e[" "];
            if[c < le && byte_of[c] == '"' as i64] {
                expr rsid = raw_string[c, le -% c];
                e["@s."];
                e[cstr_at[G_dpfx]];
                ei[rsid];
                raw_note[d0, dl, cstr_at[a], tl, 0, 0];
            } else {
                expr cl = raw_word_len[c, le];
                expr cs = raw_const[fn, c, cl];
                if[cs != 0 && as_sym[cs].known == 1] {
                    ei[as_sym[cs].value];
                    raw_note[d0, dl, cstr_at[a], tl, 1, as_sym[cs].value];
                } elif[raw_int[c, le -% c] == 1] {
                    ei[G_rawval];
                    raw_note[d0, dl, cstr_at[a], tl, 1, G_rawval];
                } else {
                    buf_mem[gget_G_fb[], c, le -% c];
                    raw_note[d0, dl, cstr_at[a], tl, 0, 0];
                };
            };
            nl[];
            return;
        };
        expr is_sys = range_is[r, wl, "syscall"];
        if[is_sys == 1] {
            expr a = raw_skip_space[r +% wl, le];
            if[a < le && byte_of[a] == '%' as i64] {
                // syscall %rax, ...: the number held by a const
                expr nn = raw_word_len[a +% 1, le];
                expr ni = raw_find[a +% 1, nn];
                if[ni >= 0 && deref[bitcast[G_rawtab +% ni *% 48 +% 32, rawptr], i64] == 1] {
                    e["    "];
                    if[d0 != 0] {
                        e[cstr_at[G_rawpfx]];
                        buf_mem[gget_G_fb[], d0, dl];
                        e[" = "];
                        raw_note[d0, dl, "i64", 3, 0, 0];
                    };
                    e["syscall i64 "];
                    ei[deref[bitcast[G_rawtab +% ni *% 48 +% 40, rawptr], i64]];
                    raw_copy_renamed[a +% 1 +% nn, le];
                    nl[];
                    return;
                };
            };
            if[d0 != 0] {
                raw_note[d0, dl, "i64", 3, 0, 0];
            };
        } elif[d0 != 0] {
            // %x = op T ...: x has type T
            expr a      = raw_skip_space[r +% wl, le];
            mut tl: i64 = raw_type_len[a, le];
            if[tl > 0 && byte_at[a, tl -% 1] == ',' as i64] {
                set tl -= 1;
            };
            raw_note[d0, dl, cstr_at[a], tl, 0, 0];
        };
        e["    "];
        raw_copy_renamed[q, le];
        nl[];
        if[d0 == 0 && is_terminator_op[str_of[r, wl]] == 1] {
            gset_G_term[1];
        };
    };
}

// a @sigil block among a function's statements (book 31.2): emitted in
// place; another target's per-architecture block is skipped, so one body
// can carry a block per target
export func gen_raw_inline[blk: i64] {
    expr arch = node_d[blk];
    if[arch != 0 && arch_alias_match[arch] == 0 && (G_target == 0 || range_is[node_a[arch], node_b[arch], cstr_at[G_target]] == 0)] {
        return;
    };
    set G_nrawblk += 1;
    expr pb = buf_new[16];
    buf_cstr[pb, "%u"];
    buf_int[pb, G_nrawblk];
    buf_byte[pb, 95];
    raw_reset[cstr_at[buf_cstr_copy[pb]]];
    expr p     = node_b[blk];
    expr n     = node_c[blk];
    mut i: i64 = 0;
    limit[i < n] {
        mut j: i64 = line_end[p, n, i];
        gen_raw_line[gget_G_curfn[], p +% i, j -% i];
        set i = j +% 1;
    };
}

export func asm_out[s_text: cstr] {
    buf_cstr[G_asm, "# sigma-asm: "];
    buf_cstr[G_asm, s_text];
    buf_byte[G_asm, 10];
}

// fn's raw @asm block when it is meant for this target, or 0
export func asm_body_here[fn: i64] return[i64] {
    if[(node_flags[fn] & F_RAWBODY) == 0 || node_e[fn] == 0] {
        return 0;
    };
    expr blk = node_a[node_a[node_e[fn]]];
    if[blk == 0 || node_kind[blk] != N_RAWBLOCK || range_is[node_a[node_a[blk]], node_b[node_a[blk]], "@asm"] == 0] {
        return 0;
    };
    expr arch = node_d[blk];
    if[arch != 0 && arch_alias_match[arch] == 0 && (G_target == 0 || range_is[node_a[arch], node_b[arch], cstr_at[G_target]] == 0)] {
        return 0;
    };
    return blk;
}

export func gen_asm_body[fn: i64, owner: i64, blk: i64] {
    if[G_asm == 0] {
        fe_perm_begin[];
        set G_asm = buf_new[1024];
        fe_perm_end[];
    };
    expr fsym: cstr = cstr_at[func_sym[fn, owner]];
    mut x86: i64    = 0;
    if[ctx_target_is[TGT_AMD64] == 1] {
        set x86 = 1;
    };
    asm_out[".text"];
    expr hb = buf_new[64];
    buf_cstr[hb, ".globl "];
    buf_cstr[hb, fsym];
    asm_out[cstr_at[buf_cstr_copy[hb]]];
    expr tb = buf_new[64];
    buf_cstr[tb, ".type "];
    buf_cstr[tb, fsym];
    buf_cstr[tb, ", %function"];
    asm_out[cstr_at[buf_cstr_copy[tb]]];
    if[x86 == 1] {
        asm_out[".intel_syntax noprefix"];
    };
    expr lb = buf_new[64];
    buf_cstr[lb, fsym];
    buf_byte[lb, 58];
    asm_out[cstr_at[buf_cstr_copy[lb]]];
    expr p     = node_b[blk];
    expr n     = node_c[blk];
    mut i: i64 = 0;
    limit[i < n] {
        mut j: i64 = line_end[p, n, i];
        // the line without its // comment
        mut end: i64 = i;
        limit[end < j && (byte_at[
            p,
            end,
        ] != '/' as i64 || end +% 1 >= j || byte_of[p +% end +% 1] != '/' as i64)][end +%= 1] {};
        mut le: i64 = end;
        limit[le > i && raw_is_space[byte_at[p, le -% 1]] == 1][le -%= 1] {};
        mut st: i64 = i;
        limit[st < le && raw_is_space[byte_at[p, st]] == 1][st +%= 1] {};
        if[st < le] {
            expr ob = buf_new[le -% st +% 8];
            buf_cstr[ob, "    "];
            buf_mem[ob, p +% st, le -% st];
            asm_out[cstr_at[buf_cstr_copy[ob]]];
        };
        set i = j +% 1;
    };
    // the body falls into the return, as an op body does
    if[ctx_target_is[TGT_ARM32] == 1] {
        asm_out["    bx lr"];
    } else {
        asm_out["    ret"];
    };
    if[x86 == 1] {
        asm_out[".att_syntax prefix"];
    };
}

// the parameter symbol named (a, n) of fn
export func raw_param[fn: i64, a: i64, n: i64] return[i64] {
    mut x: i64 = node_c[fn];
    limit[x != 0] {
        if[mem_eq[node_a[x], node_b[x], cstr_at[a], n] == 1] {
            return node_e[x];
        };
        set x = node_next[x];
    };
    return 0;
}

// a constant visible to the body: the op's store's, or a global one
export func raw_const[fn: i64, a: i64, n: i64] return[i64] {
    expr fs = node_symbol[fn];
    if[sym_some[fs] && fs.owner != 0] {
        expr m = member_find[fs.owner, a, n];
        if[m != 0 && as_sym[m].kind == SK_CONST] {
            return m;
        };
    };
    expr g = global_find_mod[node_src[fn], a, n];
    if[sym_some[g] && g.kind == SK_CONST] {
        return sym_h[g];
    };
    return 0;
}

// is an @asm / @sigil architecture name this target's?
export func raw_arch_here[arch: i64] return[i64] {
    return ctx_arch_matches[node_a[arch], node_b[arch]];
}

// shared state: reads of G_asm from other modules
export func gget_G_asm[] return[i64] {
    return G_asm;
}

// shared state: reads of G_target from other modules
export func gget_G_target[] return[i64] {
    return G_target;
}

export func gset_G_target[v: i64] {
    set G_target = v;
}

// shared state: reads of G_dpfx from other modules
export func gget_G_dpfx[] return[cstr] {
    return cstr_at[G_dpfx];
}

export func gset_G_dpfx[v_text: cstr] {
    expr v     = cstr_addr[v_text];
    set G_dpfx = v;
}

// shared state: reads of G_nstr from other modules
export func gget_G_nstr[] return[i64] {
    return G_nstr;
}

export func gset_G_nstr[v: i64] {
    set G_nstr = v;
}
