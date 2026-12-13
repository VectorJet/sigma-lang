/*
 * sigld/ld/reloc — relocations: reading REL/RELA entries, the symbol value
 * each one refers to, and applying them on amd64, arm64, rv64 and arm32.
 *
 * A section's bytes are copied into the output first; apply[] then patches
 * them in place. For REL (arm32) the addend is the value already in place,
 * so a section is always copied fresh before it is relocated (incremental
 * relinks too). P is the address of the place, S the symbol's address, A
 * the addend, G the symbol's .got slot.
 */

use[util];
use[db];
use[merge];

// ── reading relocation entries ──────────────────────────────────────────

func rel_count[rs: i64] return[i64] {
    expr rp      = db::sec[rs];
    expr f       = db::file[rp.file];
    mut ent: i64 = 8;
    if[f.is64 == 1] {
        set ent = 16;
    };
    if[rp.kind == 4] {
        set ent = ent + ent / 2;
    };
    return rp.sz / ent;
}

// the address of entry i; the entry's fields via rel_*
func rel_entry[rs: i64, i: i64] return[i64] {
    expr rp      = db::sec[rs];
    expr f       = db::file[rp.file];
    mut ent: i64 = 8;
    if[f.is64 == 1] {
        set ent = 16;
    };
    if[rp.kind == 4] {
        set ent = ent + ent / 2;
    };
    return rp.data + i * ent;
}

func rel_off[e: i64, is64: i64] return[i64] {
    return util::ldw[e, is64];
}

func rel_type[e: i64, is64: i64] return[i64] {
    if[is64 == 1] {
        return util::ld32[e + 8];
    };
    return util::ld32[e + 4] & 255;
}

func rel_sym[e: i64, is64: i64] return[i64] {
    if[is64 == 1] {
        return util::ld32[e + 12];
    };
    return util::ld32[e + 4] >> 8;
}

func rel_addend[e: i64, is64: i64] return[i64] {
    if[is64 == 1] {
        return util::ld64[e + 16];
    };
    return util::lds32[e + 8];
}

// ── symbol values ───────────────────────────────────────────────────────

// the section a file's symbol j lives in (section id), -1 if none
func sym_section[fi: i64, j: i64] return[i64] {
    expr f  = db::file[fi];
    expr yp = db::symp[f.sym0 + j];
    if[yp.gid >= 0] {
        expr gp = db::glob[yp.gid];
        if[gp.synth == 1] {
            return 0 - 1;
        };
        return gp.sec;
    };
    expr sh = yp.shndx;
    if[sh == 0 || sh >= 65280 || sh >= f.nsec] {
        return 0 - 1;
    };
    return f.sec0 + sh;
}

// S: the address of a file's symbol j
func sym_value[fi: i64, j: i64] return[i64] {
    expr f  = db::file[fi];
    expr yp = db::symp[f.sym0 + j];
    if[yp.gid >= 0] {
        expr gp = db::glob[yp.gid];
        if[gp.plt >= 0] {
            return db::plt_addr[gp.plt]; // an IFUNC: its stub
        };
        return db::glob_addr[yp.gid];
    };
    expr sh = yp.shndx;
    if[sh == 65521] {
        return yp.value;
    };
    if[sh == 0 || sh >= f.nsec] {
        return 0;
    };
    return db::sec_addr[f.sec0 + sh] + yp.value;
}

func sym_name[fi: i64, j: i64] return[str] {
    expr f  = db::file[fi];
    expr yp = db::symp[f.sym0 + j];
    if[yp.stype == 3 && util::slen[yp.name] == 0 && yp.shndx < f.nsec] {
        return db::sec[f.sec0 + yp.shndx].name;
    };
    return yp.name;
}

// the .got slot of kind for symbol j of file fi, -1 if none
func got_slot[fi: i64, j: i64, kind: i64] return[i64] {
    expr f  = db::file[fi];
    expr yp = db::symp[f.sym0 + j];
    if[yp.gid < 0] {
        return db::got_find_local[kind, (fi << 32) | j];
    };
    expr gp = db::glob[yp.gid];
    if[kind == db::GOT_TPOFF] {
        return gp.gottp;
    };
    if[kind == db::GOT_DTPMOD] {
        return gp.gotgd;
    };
    return gp.got;
}

func slot_addr[k: i64] return[i64] {
    if[k < 0] {
        return 0;
    };
    return db::sec_addr[db::got_sec] + k * db::ptr_size[];
}

// G: the address of the .got slot holding symbol j's address
func got_addr[fi: i64, j: i64] return[i64] {
    return slot_addr[got_slot[fi, j, db::GOT_ADDR]];
}

// the address of the .got slot holding symbol j's TLS offset
func gottp_addr[fi: i64, j: i64] return[i64] {
    return slot_addr[got_slot[fi, j, db::GOT_TPOFF]];
}

// the address of symbol j's general-dynamic .got pair
func gotgd_addr[fi: i64, j: i64] return[i64] {
    return slot_addr[got_slot[fi, j, db::GOT_DTPMOD]];
}

// a relocation that stores a whole absolute address (a static PIE turns it
// into a RELATIVE dynamic relocation)
func is_abs_word[t: i64] return[bool] {
    if[db::mach == db::M_AMD64] {
        return t == 1;
    };
    if[db::mach == db::M_ARM64] {
        return t == 257;
    };
    if[db::mach == db::M_RV64] {
        return t == 2;
    };
    return false;
}

// which .got slot this relocation type needs: GOT_ADDR, GOT_TPOFF or -1
func got_need[t: i64] return[i64] {
    if[db::mach == db::M_AMD64] {
        if[t == 9 || t == 41 || t == 42 || t == 3] {
            return db::GOT_ADDR;
        };
        if[t == 22] {
            return db::GOT_TPOFF;
        };
        if[t == 19] {
            return db::GOT_DTPMOD;
        };
    } elif[db::mach == db::M_ARM64] {
        if[t == 311 || t == 312] {
            return db::GOT_ADDR;
        };
        if[t == 541 || t == 542] {
            return db::GOT_TPOFF;
        };
        if[t == 513 || t == 514] {
            return db::GOT_DTPMOD;
        };
    } elif[db::mach == db::M_RV64] {
        if[t == 20] {
            return db::GOT_ADDR;
        };
        if[t == 21] {
            return db::GOT_TPOFF;
        };
        if[t == 22] {
            return db::GOT_DTPMOD;
        };
    } elif[db::mach == db::M_ARM32] {
        if[t == 26 || t == 96] {
            return db::GOT_ADDR;
        };
    };
    return 0 - 1;
}

// _GLOBAL_OFFSET_TABLE_, the base GOT-relative relocations use
func got_base[] return[i64] {
    expr g = db::glob_find["_GLOBAL_OFFSET_TABLE_"];
    if[g >= 0 && db::glob[g].defined == 1] {
        return db::glob_addr[g];
    };
    return db::sec_addr[db::got_sec];
}

// ── applying ────────────────────────────────────────────────────────────

func overflow[t: i64, v: i64, j: i64, cf: i64, cs: i64] {
    util::error4[
        "K006",
        util::cat3["relocation out of range: ", util::cat[db::machine_name[db::mach], " type "], util::num_str[t]],
        util::cat3[
            "value ",
            util::hex_str[v],
            util::cat3[" for symbol ", sym_name[cf, j], util::cat3[" in ", db::sec[cs].name, util::cat[" of ", db::file[cf].path]]],
        ],
        util::cat3["the ", db::sec[cs].name, util::cat[" section of ", db::file[cf].path]],
        sym_name[cf, j],
    ];
}

func check_signed[v: i64, bits: i64, t: i64, j: i64, cf: i64, cs: i64] {
    expr lim = 1 << (bits - 1);
    if[v < 0 - lim || v >= lim] {
        overflow[t, v, j, cf, cs];
    };
}

func check_unsigned[v: i64, bits: i64, t: i64, j: i64, cf: i64, cs: i64] {
    if[bits < 64 && (v < 0 || v >= (1 << bits))] {
        overflow[t, v, j, cf, cs];
    };
}

// either signed or unsigned fits (ABS32 and friends)
func check_any[v: i64, bits: i64, t: i64, j: i64, cf: i64, cs: i64] {
    expr lim = 1 << (bits - 1);
    if[v < 0 - lim || v >= (1 << bits)] {
        overflow[t, v, j, cf, cs];
    };
}

func unknown[t: i64, cf: i64, cs: i64] {
    util::error2[
        "K005",
        util::cat3["unsupported relocation type ", util::num_str[t], util::cat[" for ", db::machine_name[db::mach]]],
        util::cat3["in ", db::sec[cs].name, util::cat[" of ", db::file[cf].path]],
    ];
}

/*
 * amd64, an executable without shared libraries: the general-dynamic
 * sequence (data16 lea x@tlsgd(%rip), %rdi; data16 data16 rex64 call
 * __tls_get_addr) becomes local exec, 16 bytes for 16 bytes:
 *   movq %fs:0, %rax; leaq x@tpoff(%rax), %rax
 * loc is the lea's displacement.
 */
func relax_tlsgd[loc: i64, sv: i64, j: i64, cf: i64, cs: i64] {
    expr p = loc - 4;
    if[util::ld32[p] != 1032669286 || util::ld32[p + 8] != 3897058918] {
        util::error2[
            "K005",
            "TLSGD outside the general-dynamic code sequence",
            util::cat3["in ", db::sec[cs].name, util::cat[" of ", db::file[cf].path]],
        ];
        return;
    };
    expr tp = db::tp_off[sv];
    check_signed[tp, 32, 19, j, cf, cs];
    util::st32[p, 76236900]; // 64 48 8b 04: movq %fs:...
    util::st32[p + 4, 37];   // 25 00 00 00
    util::st8[p + 8, 0];     // 00: ...0x0, %rax
    util::st8[p + 9, 72];    // 48 8d 80: leaq imm32(%rax), %rax
    util::st8[p + 10, 141];
    util::st8[p + 11, 128];
    util::st32[p + 12, tp];
}

// symbol j of file fi is data a shared library defines (not copied)
func import_data[fi: i64, j: i64] return[bool] {
    expr g = deref[db::symp[db::file[fi].sym0 + j]].gid;
    if[g < 0] {
        return false;
    };
    expr gp = db::glob[g];
    return gp.dso > 0 && gp.copy == 3;
}

// relocate input section s, whose bytes are at out and which lives at addr
func apply[s: i64, out: i64, addr0: i64] {
    expr sp = db::sec[s];
    expr rs = sp.rel;
    if[rs < 0] {
        return;
    };
    expr fi           = sp.file;
    expr f            = db::file[fi];
    expr is64         = f.is64;
    expr isrela       = db::sec[rs].kind == 4;
    expr n            = rel_count[rs];
    mut skip_off: i64 = 0 - 1; // the call a relaxed TLSGD sequence dropped
    over[i = 0 until n] {
        expr e   = rel_entry[rs, i];
        expr off = rel_off[e, is64];
        expr t   = rel_type[e, is64];
        expr j   = rel_sym[e, is64];
        if[off >= sp.sz || off == skip_off] {
            continue;
        };
        if[db::mach == db::M_AMD64 && t == 19 && db::dynamic == 0] {
            relax_tlsgd[out + off, sym_value[fi, j], j, fi, s];
            set skip_off = off + 8;
            continue;
        };
        expr loc   = out + off;
        expr pa    = addr0 + off;
        mut a: i64 = 0;
        if[isrela] {
            set a = rel_addend[e, is64];
        };
        mut sv  = sym_value[fi, j];
        expr ts = sym_section[fi, j];
        if[ts >= 0 && db::sec[ts].msec > 0] {
            // into merged strings: the string's place in the merged table
            set sv = merge::addr_of[ts, db::symp[f.sym0 + j].value +% a];
            set a  = 0;
        };
        if[db::shared == 1 && (sp.flags & 2) != 0 && is_abs_word[t] && import_data[fi, j]] {
            // an address of a shared library's data: the dynamic linker
            // resolves the symbol
            expr gp = db::glob[db::symp[f.sym0 + j].gid];
            db::pie_reloc[pa, (gp.dynidx << 32) | t, a];
            set sv = 0;
            set a  = 0;
        } elif[db::pie == 1 && sv != 0 && (sp.flags & 2) != 0 && is_abs_word[t]] {
            db::pie_reloc[pa, db::relative_type[], sv +% a];
        };
        if[db::mach == db::M_AMD64] {
            amd64[t, loc, pa, sv, a, j, fi, s];
        } elif[db::mach == db::M_ARM64] {
            arm64[t, loc, pa, sv, a, j, fi, s];
        } elif[db::mach == db::M_RV64] {
            rv64[t, loc, pa, sv, a, j, s, out, addr0, i, fi, s];
        } else {
            arm32[t, loc, pa, sv, j, fi, s];
        };
    };
}

// ── amd64 ───────────────────────────────────────────────────────────────

func amd64[t: i64, loc: i64, pa: i64, s: i64, a: i64, j: i64, cf: i64, cs: i64] {
    if[t == 0] {
        return;
    };
    if[t == 1] { // R_X86_64_64
        util::st64[loc, s +% a];
    } elif[t == 2 || t == 4] { // PC32, PLT32
        expr v = s +% a -% pa;
        check_signed[v, 32, t, j, cf, cs];
        util::st32[loc, v];
    } elif[(t == 41 || t == 42) && s != 0 && relax_gotpcrelx[loc, s +% a -% pa, pa]] {
        // GOTPCRELX to a symbol defined here: the instruction no longer
        // loads the address from the .got (a static PIE calls through these
        // before it has relocated itself)
    } elif[t == 9 || t == 41 || t == 42] { // GOTPCREL(X), REX_GOTPCRELX
        expr v = got_addr[cf, j] +% a -% pa;
        check_signed[v, 32, t, j, cf, cs];
        util::st32[loc, v];
    } elif[t == 10] { // 32
        expr v = s +% a;
        check_unsigned[v, 32, t, j, cf, cs];
        util::st32[loc, v];
    } elif[t == 11] { // 32S
        expr v = s +% a;
        check_signed[v, 32, t, j, cf, cs];
        util::st32[loc, v];
    } elif[t == 12] { // 16
        expr v = s +% a;
        check_any[v, 16, t, j, cf, cs];
        util::st16[loc, v];
    } elif[t == 13] { // PC16
        expr v = s +% a -% pa;
        check_signed[v, 16, t, j, cf, cs];
        util::st16[loc, v];
    } elif[t == 14] { // 8
        expr v = s +% a;
        check_any[v, 8, t, j, cf, cs];
        util::st8[loc, v];
    } elif[t == 15] { // PC8
        expr v = s +% a -% pa;
        check_signed[v, 8, t, j, cf, cs];
        util::st8[loc, v];
    } elif[t == 24] { // PC64
        util::st64[loc, s +% a -% pa];
    } elif[t == 23] { // TPOFF32 (local exec)
        expr v = db::tp_off[s +% a];
        check_signed[v, 32, t, j, cf, cs];
        util::st32[loc, v];
    } elif[t == 18] { // TPOFF64
        util::st64[loc, db::tp_off[s +% a]];
    } elif[t == 22] { // GOTTPOFF (initial exec)
        expr v = gottp_addr[cf, j] +% a -% pa;
        check_signed[v, 32, t, j, cf, cs];
        util::st32[loc, v];
    } elif[t == 19] { // TLSGD (general dynamic)
        expr v = gotgd_addr[cf, j] +% a -% pa;
        check_signed[v, 32, t, j, cf, cs];
        util::st32[loc, v];
    } elif[t == 25] { // GOTOFF64
        util::st64[loc, s +% a -% got_base[]];
    } elif[t == 26] { // GOTPC32
        expr v = got_base[] +% a -% pa;
        check_signed[v, 32, t, j, cf, cs];
        util::st32[loc, v];
    } else {
        unknown[t, cf, cs];
    };
}

// rewrite a relaxable GOTPCRELX instruction (the disp32 at loc) to use the
// symbol directly: call *m -> addr32 call, jmp *m -> jmp; nop,
// mov m, %r -> lea m, %r. False if it is another instruction.
func relax_gotpcrelx[loc: i64, v: i64, pa: i64] return[bool] {
    if[v < 0 - 2147483648 || v >= 2147483648] {
        return false;
    };
    expr opc   = util::ld8[loc - 2];
    expr modrm = util::ld8[loc - 1];
    if[opc == 255 && modrm == 21] { // ff 15: call *disp(%rip)
        util::st8[loc - 2, 103]; // 67: addr32
        util::st8[loc - 1, 232]; // e8: call rel32
        util::st32[loc, v];
        return true;
    };
    if[opc == 255 && modrm == 37] { // ff 25: jmp *disp(%rip)
        util::st8[loc - 2, 233]; // e9: jmp rel32
        util::st32[loc - 1, v + 1];
        util::st8[loc + 3, 144]; // nop
        return true;
    };
    if[opc == 139 && (modrm & 199) == 5] { // 8b /r rip-relative: mov
        util::st8[loc - 2, 141]; // 8d: lea
        util::st32[loc, v];
        return true;
    };
    return false;
}

// ── arm64 ───────────────────────────────────────────────────────────────

func page_of[x: i64] return[i64] {
    return x & (0 - 4096);
}

func set_adr[loc: i64, imm: i64] {
    expr insn = util::ld32[loc];
    expr lo   = imm & 3;
    expr hi   = (imm >> 2) & 524287;
    util::st32[loc, (insn & 2667577375) | (lo << 29) | (hi << 5)]; // keep osp, Rd: 0x9f00001f
}

func set_imm12[loc: i64, imm: i64] {
    expr insn = util::ld32[loc];
    util::st32[loc, (insn & 4290774015) | ((imm & 4095) << 10)]; // ~(0xfff << 10)
}

func arm64[t: i64, loc: i64, pa: i64, s: i64, a: i64, j: i64, cf: i64, cs: i64] {
    if[t == 0 || t == 256] {
        return;
    };
    expr sa = s +% a;
    if[t == 257] { // ABS64
        util::st64[loc, sa];
    } elif[t == 258] { // ABS32
        check_any[sa, 32, t, j, cf, cs];
        util::st32[loc, sa];
    } elif[t == 259] { // ABS16
        check_any[sa, 16, t, j, cf, cs];
        util::st16[loc, sa];
    } elif[t == 260] { // PREL64
        util::st64[loc, sa -% pa];
    } elif[t == 261] { // PREL32
        expr v = sa -% pa;
        check_any[v, 32, t, j, cf, cs];
        util::st32[loc, v];
    } elif[t == 262] { // PREL16
        expr v = sa -% pa;
        check_any[v, 16, t, j, cf, cs];
        util::st16[loc, v];
    } elif[t == 275 || t == 276] { // ADR_PREL_PG_HI21(_NC)
        expr v = page_of[sa] -% page_of[pa];
        if[t == 275] {
            check_signed[v, 33, t, j, cf, cs];
        };
        set_adr[loc, v >> 12];
    } elif[t == 274] { // ADR_PREL_LO21
        expr v = sa -% pa;
        check_signed[v, 21, t, j, cf, cs];
        set_adr[loc, v];
    } elif[t == 277 || t == 278] { // ADD_ABS_LO12_NC, LDST8
        set_imm12[loc, sa];
    } elif[t == 284] { // LDST16
        set_imm12[loc, (sa & 4095) >> 1];
    } elif[t == 285] { // LDST32
        set_imm12[loc, (sa & 4095) >> 2];
    } elif[t == 286] { // LDST64
        set_imm12[loc, (sa & 4095) >> 3];
    } elif[t == 299] { // LDST128
        set_imm12[loc, (sa & 4095) >> 4];
    } elif[t == 282 || t == 283] { // JUMP26, CALL26
        expr v = sa -% pa;
        check_signed[v, 28, t, j, cf, cs];
        expr insn = util::ld32[loc];
        util::st32[loc, (insn & 4227858432) | ((v >> 2) & 67108863)];
    } elif[t == 280 || t == 273] { // CONDBR19, LD_PREL_LO19
        expr v = sa -% pa;
        check_signed[v, 21, t, j, cf, cs];
        expr insn = util::ld32[loc];
        util::st32[loc, (insn & 4278190111) | (((v >> 2) & 524287) << 5)];
    } elif[t == 279] { // TSTBR14
        expr v = sa -% pa;
        check_signed[v, 16, t, j, cf, cs];
        expr insn = util::ld32[loc];
        util::st32[loc, (insn & 4294443039) | (((v >> 2) & 16383) << 5)];
    } elif[t >= 263 && t <= 270] { // MOVW_UABS_G0..G3(_NC)
        expr sh   = ((t - 263) / 2) * 16;
        expr insn = util::ld32[loc];
        util::st32[loc, (insn & 4292870175) | (((sa >> sh) & 65535) << 5)];
    } elif[t >= 544 && t <= 548] { // TLSLE_MOVW_TPREL_G2..G0_NC
        expr tp     = db::tp_off[sa];
        mut sh: i64 = 0;
        if[t == 544] {
            set sh = 32;
        } elif[t == 545 || t == 546] {
            set sh = 16;
        };
        expr insn = util::ld32[loc];
        util::st32[loc, (insn & 4292870175) | (((tp >> sh) & 65535) << 5)];
    } elif[t == 549] { // TLSLE_ADD_TPREL_HI12
        expr tp = db::tp_off[sa];
        check_unsigned[tp, 24, t, j, cf, cs];
        set_imm12[loc, (tp >> 12) & 4095];
    } elif[t == 550 || t == 551] { // TLSLE_ADD_TPREL_LO12(_NC)
        set_imm12[loc, db::tp_off[sa] & 4095];
    } elif[t >= 552 && t <= 559] { // TLSLE_LDST{8,16,32,64}_TPREL_LO12(_NC)
        expr sc = (t - 552) / 2;
        set_imm12[loc, (db::tp_off[sa] & 4095) >> sc];
    } elif[t == 541] { // TLSIE_ADR_GOTTPREL_PAGE21
        expr v = page_of[gottp_addr[cf, j] +% a] -% page_of[pa];
        check_signed[v, 33, t, j, cf, cs];
        set_adr[loc, v >> 12];
    } elif[t == 542] { // TLSIE_LD64_GOTTPREL_LO12_NC
        set_imm12[loc, ((gottp_addr[cf, j] +% a) & 4095) >> 3];
    } elif[t == 513] { // TLSGD_ADR_PAGE21
        expr v = page_of[gotgd_addr[cf, j] +% a] -% page_of[pa];
        check_signed[v, 33, t, j, cf, cs];
        set_adr[loc, v >> 12];
    } elif[t == 514] { // TLSGD_ADD_LO12_NC
        set_imm12[loc, (gotgd_addr[cf, j] +% a) & 4095];
    } elif[t == 562] { // TLSDESC_ADR_PAGE21 -> movz x0, #tp>>16, lsl 16
        util::st32[loc, 3533701120 | (((db::tp_off[sa] >> 16) & 65535) << 5)];
    } elif[t == 563] { // TLSDESC_LD64_LO12 -> movk x0, #tp & 0xffff
        util::st32[loc, 4068474880 | ((db::tp_off[sa] & 65535) << 5)];
    } elif[t == 564 || t == 569 || t == 567 || t == 568] { // TLSDESC_ADD_LO12, CALL, LDR, ADD -> nop
        util::st32[loc, 3573751839];
    } elif[t == 311] { // ADR_GOT_PAGE
        expr v = page_of[got_addr[cf, j] +% a] -% page_of[pa];
        check_signed[v, 33, t, j, cf, cs];
        set_adr[loc, v >> 12];
    } elif[t == 312] { // LD64_GOT_LO12_NC
        set_imm12[loc, ((got_addr[cf, j] +% a) & 4095) >> 3];
    } else {
        unknown[t, cf, cs];
    };
}

// ── rv64 ────────────────────────────────────────────────────────────────

func rv_hi[v: i64] return[i64] {
    return ((v + 2048) >> 12) & 1048575;
}

func rv_lo[v: i64] return[i64] {
    return util::sext[v & 4095, 12];
}

func set_u[loc: i64, v: i64] {
    expr insn = util::ld32[loc];
    util::st32[loc, (insn & 4095) | (rv_hi[v] << 12)];
}

func set_i[loc: i64, lo: i64] {
    expr insn = util::ld32[loc];
    util::st32[loc, (insn & 1048575) | ((lo & 4095) << 20)];
}

func set_s[loc: i64, lo: i64] {
    expr insn = util::ld32[loc];
    util::st32[loc, (insn & 33554431 & 4294963327) | (((lo >> 5) & 127) << 25) | ((lo & 31) << 7)];
}

// the value the matching PCREL_HI20 (or GOT_HI20) computed: the LO12 relocation's
// symbol is the label on the auipc
func rv_hi_value[s: i64, hi_off: i64, addr0: i64] return[i64] {
    expr sp = db::sec[s];
    expr rs = sp.rel;
    expr fi = sp.file;
    expr n  = rel_count[rs];
    over[i = 0 until n] {
        expr e = rel_entry[rs, i];
        if[rel_off[e, 1] == hi_off] {
            expr t = rel_type[e, 1];
            expr j = rel_sym[e, 1];
            if[t == 23] {
                return sym_value[fi, j] +% rel_addend[e, 1] -% (addr0 + hi_off);
            };
            if[t == 20] {
                return got_addr[fi, j] +% rel_addend[e, 1] -% (addr0 + hi_off);
            };
            if[t == 21] {
                return gottp_addr[fi, j] +% rel_addend[e, 1] -% (addr0 + hi_off);
            };
            if[t == 22] {
                return gotgd_addr[fi, j] +% rel_addend[e, 1] -% (addr0 + hi_off);
            };
        };
    };
    util::error2[
        "K007",
        "PCREL_LO12 without a matching PCREL_HI20",
        util::cat3["in ", sp.name, util::cat[" of ", db::file[fi].path]],
    ];
    return 0;
}

func uleb_len[loc: i64] return[i64] {
    mut n: i64 = 1;
    limit[(util::ld8[loc + n - 1] & 128) != 0 && n < 10][n += 1] {};
    return n;
}

func uleb_read[loc: i64] return[i64] {
    mut v: i64  = 0;
    mut sh: i64 = 0;
    expr n      = uleb_len[loc];
    over[i = 0 until n] {
        set v = v | ((util::ld8[loc + i] & 127) << sh);
        set sh += 7;
    };
    return v;
}

// rewrite in the same number of bytes
func uleb_write[loc: i64, v: i64] {
    expr n = uleb_len[loc];
    over[i = 0 until n] {
        mut b = (v >> (7 * i)) & 127;
        if[i < n - 1] {
            set b = b | 128;
        };
        util::st8[loc + i, b];
    };
}

func rv64[
    t: i64,
    loc: i64,
    pa: i64,
    s: i64,
    a: i64,
    j: i64,
    sec: i64,
    out: i64,
    addr0: i64,
    ri: i64,
    cf: i64,
    cs: i64,
] {
    if[t == 0 || t == 51] { // NONE, RELAX
        return;
    };
    expr sa = s +% a;
    if[t == 1] { // 32
        check_any[sa, 32, t, j, cf, cs];
        util::st32[loc, sa];
    } elif[t == 2] { // 64
        util::st64[loc, sa];
    } elif[t == 16] { // BRANCH
        expr v = sa -% pa;
        check_signed[v, 13, t, j, cf, cs];
        expr insn = util::ld32[loc];
        util::st32[
            loc,
            (insn & 33550463) | (((v >> 12) & 1) << 31) | (((v >> 5) & 63) << 25)
                | (((v >> 1) & 15) << 8) | (((v >> 11) & 1) << 7),
        ];
    } elif[t == 17] { // JAL
        expr v = sa -% pa;
        check_signed[v, 21, t, j, cf, cs];
        expr insn = util::ld32[loc];
        util::st32[
            loc,
            (insn & 4095) | (((v >> 20) & 1) << 31) | (((v >> 1) & 1023) << 21)
                | (((v >> 11) & 1) << 20) | (((v >> 12) & 255) << 12),
        ];
    } elif[t == 18 || t == 19] { // CALL, CALL_PLT: auipc + jalr
        expr v = sa -% pa;
        check_signed[v, 32, t, j, cf, cs];
        set_u[loc, v];
        set_i[loc + 4, rv_lo[v]];
    } elif[t == 23] { // PCREL_HI20
        expr v = sa -% pa;
        check_signed[v, 32, t, j, cf, cs];
        set_u[loc, v];
    } elif[t == 20] { // GOT_HI20
        expr v = got_addr[cf, j] +% a -% pa;
        set_u[loc, v];
    } elif[t == 21] { // TLS_GOT_HI20 (initial exec)
        expr v = gottp_addr[cf, j] +% a -% pa;
        set_u[loc, v];
    } elif[t == 22] { // TLS_GD_HI20 (general dynamic)
        expr v = gotgd_addr[cf, j] +% a -% pa;
        set_u[loc, v];
    } elif[t == 29] { // TPREL_HI20 (local exec)
        set_u[loc, db::tp_off[sa]];
    } elif[t == 30] { // TPREL_LO12_I
        set_i[loc, rv_lo[db::tp_off[sa]]];
    } elif[t == 31] { // TPREL_LO12_S
        set_s[loc, rv_lo[db::tp_off[sa]]];
    } elif[t == 32] {            // TPREL_ADD: a marker
    } elif[t == 24 || t == 25] { // PCREL_LO12_I / _S
        expr lab = s - addr0; // the auipc's offset in this section
        expr v   = rv_hi_value[sec, lab, addr0];
        if[t == 24] {
            set_i[loc, rv_lo[v]];
        } else {
            set_s[loc, rv_lo[v]];
        };
    } elif[t == 26] { // HI20
        check_signed[sa, 32, t, j, cf, cs];
        set_u[loc, sa];
    } elif[t == 27] { // LO12_I
        set_i[loc, rv_lo[sa]];
    } elif[t == 28] { // LO12_S
        set_s[loc, rv_lo[sa]];
    } elif[t == 33] { // ADD8
        util::st8[loc, util::ld8[loc] +% sa];
    } elif[t == 34] {
        util::st16[loc, util::ld16[loc] +% sa];
    } elif[t == 35] {
        util::st32[loc, util::ld32[loc] +% sa];
    } elif[t == 36] {
        util::st64[loc, util::ld64[loc] +% sa];
    } elif[t == 37] { // SUB8
        util::st8[loc, util::ld8[loc] -% sa];
    } elif[t == 38] {
        util::st16[loc, util::ld16[loc] -% sa];
    } elif[t == 39] {
        util::st32[loc, util::ld32[loc] -% sa];
    } elif[t == 40] {
        util::st64[loc, util::ld64[loc] -% sa];
    } elif[t == 44] { // RVC_BRANCH
        expr v = sa -% pa;
        check_signed[v, 9, t, j, cf, cs];
        expr insn = util::ld16[loc];
        util::st16[
            loc,
            (insn & 58243) | (((v >> 8) & 1) << 12) | (((v >> 3) & 3) << 10)
                | (((v >> 6) & 3) << 5) | (((v >> 1) & 3) << 3) | (((v >> 5) & 1) << 2),
        ];
    } elif[t == 45] { // RVC_JUMP
        expr v = sa -% pa;
        check_signed[v, 12, t, j, cf, cs];
        expr insn = util::ld16[loc];
        util::st16[
            loc,
            (insn & 57347) | (((v >> 11) & 1) << 12) | (((v >> 4) & 1) << 11)
                | (((v >> 8) & 3) << 9) | (((v >> 10) & 1) << 8) | (((v >> 6) & 1) << 7)
                | (((v >> 7) & 1) << 6) | (((v >> 1) & 7) << 3) | (((v >> 5) & 1) << 2),
        ];
    } elif[t == 43] { // ALIGN: the assembler's NOP padding,
        // meant to be trimmed by relaxation; left in place it is still
        // correct code, only less tightly aligned
    } elif[t == 52] { // SUB6
        expr b = util::ld8[loc];
        util::st8[loc, (b & 192) | ((b -% sa) & 63)];
    } elif[t == 53] { // SET6
        expr b = util::ld8[loc];
        util::st8[loc, (b & 192) | (sa & 63)];
    } elif[t == 54] {
        util::st8[loc, sa];
    } elif[t == 55] {
        util::st16[loc, sa];
    } elif[t == 56] {
        util::st32[loc, sa];
    } elif[t == 57] { // 32_PCREL
        expr v = sa -% pa;
        check_signed[v, 32, t, j, cf, cs];
        util::st32[loc, v];
    } elif[t == 60] { // SET_ULEB128
        uleb_write[loc, sa];
    } elif[t == 61] { // SUB_ULEB128
        uleb_write[loc, uleb_read[loc] -% sa];
    } else {
        unknown[t, cf, cs];
    };
}

// ── arm32 (REL: the addend is in place) ─────────────────────────────────

func arm32[t: i64, loc: i64, pa: i64, s: i64, j: i64, cf: i64, cs: i64] {
    if[t == 0 || t == 40] { // NONE, V4BX
        return;
    };
    if[t == 2 || t == 38] { // ABS32, TARGET1
        util::st32[loc, s +% util::ld32[loc]];
    } elif[t == 3 || t == 41] { // REL32, TARGET2
        util::st32[loc, s +% util::ld32[loc] -% pa];
    } elif[t == 1 || t == 28 || t == 29] { // PC24, CALL, JUMP24
        if[(s & 1) != 0] {
            util::error2[
                "K009",
                util::cat["ARM-to-Thumb branch needs an interworking veneer: ", sym_name[cf, j]],
                "ARMv4T has no BLX; build the callee as ARM code",
            ];
            return;
        };
        expr insn = util::ld32[loc];
        expr a    = util::sext[insn & 16777215, 24] << 2;
        mut v     = s +% a -% pa;
        if[v < 0 - 33554432 || v >= 33554432] {
            // too far: through the caller section's veneer for this target
            expr ts  = sym_section[cf, j];
            mut toff = s +% a +% 8;
            if[ts >= 0] {
                set toff = toff -% db::sec_addr[ts];
            };
            expr vi = db::veneer_find[db::sec[cs].osec, ts, toff];
            if[vi >= 0] {
                set v = db::veneer_addr[vi] -% 8 -% pa;
            };
        };
        check_signed[v, 26, t, j, cf, cs];
        util::st32[loc, (insn & 4278190080) | ((v >> 2) & 16777215)];
    } elif[t == 42] { // PREL31
        expr w = util::ld32[loc];
        expr a = util::sext[w & 2147483647, 31];
        expr v = s +% a -% pa;
        util::st32[loc, (w & 2147483648) | (v & 2147483647)];
    } elif[t == 43 || t == 44] { // MOVW_ABS_NC, MOVT_ABS
        expr insn = util::ld32[loc];
        expr a    = util::sext[((insn >> 4) & 61440) | (insn & 4095), 16];
        mut v     = s +% a;
        if[t == 44] {
            set v = v >> 16;
        };
        util::st32[loc, (insn & 4293980160) | (((v >> 12) & 15) << 16) | (v & 4095)];
    } elif[t == 5] { // ABS16
        util::st16[loc, s +% util::ld16[loc]];
    } elif[t == 8] { // ABS8
        util::st8[loc, s +% util::ld8[loc]];
    } elif[t == 26 || t == 96] { // GOT_BREL, GOT_PREL
        expr g = got_addr[cf, j];
        if[t == 96] {
            util::st32[loc, g +% util::ld32[loc] -% pa];
        } else {
            util::st32[loc, g -% db::sec_addr[db::got_sec] +% util::ld32[loc]];
        };
    } else {
        unknown[t, cf, cs];
    };
}
