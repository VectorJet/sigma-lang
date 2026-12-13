/*
 * sigld/ld/dynamic — dynamic executables: linking against shared libraries
 * (libc.so.6 and friends). The output is a non-PIE ET_EXEC with a program
 * interpreter, bound at load time (DF_BIND_NOW):
 *
 *   - a call to a library function goes through an .iplt stub that jumps
 *     through a .got slot, filled by an R_*_GLOB_DAT relocation;
 *   - a .got reference to a library symbol is a GLOB_DAT slot too;
 *   - a library data object referenced directly is copied into .bss
 *     (R_*_COPY) and exported, so the library uses the copy;
 *   - .dynsym holds the imports and the copies, .hash a SysV hash table,
 *     .dynamic the DT_NEEDED entries of the libraries actually used.
 */

use[util];
use[db];
use[reloc];

mut dynstr           = util::Buf[at = 0, n = 0, cap = 0];
mut needed           = util::Tab[at = 0, n = 0, cap = 0, esz = 8]; // dynstr offsets
mut nameoff          = util::Tab[at = 0, n = 0, cap = 0, esz = 8]; // per dynsym entry
mut nbucket: i64     = 1;
mut nrela: i64       = 0;
mut runpath_off: i64 = 0 - 1;
mut soname_off: i64  = 0 - 1;

// a reference from file fi to global g, a library symbol, through
// relocation type t (scan_got calls this before layout)
func import_ref[fi: i64, g: i64, t: i64] {
    expr gp                      = db::glob[g];
    set db::dso[gp.dso - 1].used = 1;
    if[gp.copy == 1] {
        return;
    };
    // a library's thread-local: .got slots the dynamic linker fills
    // (TPOFF for initial exec; DTPMOD and DTPOFF for general dynamic)
    expr kind = reloc::got_need[t];
    if[kind == db::GOT_TPOFF] {
        if[gp.gottp < 0] {
            db::got_push[db::GOT_TPOFF, g, 0 - 1];
        };
        return;
    };
    if[kind == db::GOT_DTPMOD] {
        if[gp.gotgd < 0] {
            db::got_push[db::GOT_DTPMOD, g, 0 - 1];
            db::got_push[db::GOT_DTPOFF, g, 0 - 1];
        };
        return;
    };
    if[reloc::got_need[t] == db::GOT_ADDR] {
        if[gp.got < 0] {
            db::got_push[db::GOT_ADDR, g, 0 - 1];
        };
        return;
    };
    expr st = gp.stype;
    if[st == 2 || st == 10 || st == 0] {
        // a function: an .iplt stub through a GLOB_DAT slot
        if[gp.plt < 0] {
            db::plt_push[g];
            if[gp.got < 0] {
                db::got_push[db::GOT_ADDR, g, 0 - 1];
            };
        };
        return;
    };
    if[db::shared == 1] {
        // a shared library cannot copy another's data: an absolute word
        // gets a symbolic relocation; anything else needs -fPIC code
        if[!reloc::is_abs_word[t]] {
            util::error2[
                "K017",
                util::cat3[
                    "relocation type ",
                    util::num_str[t],
                    util::cat[" against shared-library data ", gp.name],
                ],
                util::cat3["in ", db::file[fi].path, " (recompile with -fPIC)"],
            ];
            return;
        };
        set gp.copy = 3;
        set db::nsymrels += 1;
        return;
    };
    // data: a copy in .bss
    expr fi0     = db::internal_file;
    expr s       = db::add_sec[];
    expr sp      = db::sec[s];
    set sp.name  = ".bss";
    set sp.kind  = 8;
    set sp.flags = 3;
    set sp.sz    = gp.gsz;
    set sp.align = 16;
    set sp.file  = fi0;
    set sp.idx   = db::file[fi0].nsec;
    set sp.rel   = 0 - 1;
    set sp.osec  = 0 - 1;
    set sp.live  = 1;
    set db::file[fi0].nsec += 1;
    set gp.sec   = s;
    set gp.value = 0;
    set gp.copy  = 1;
    // the library's other names for the object (environ, __environ, _environ)
    // are exported at the copy too, so its own references reach the copy
    over[g2 = 0 until db::nglobs[]] {
        expr p2 = db::glob[g2];
        if[g2 != g && p2.dso == gp.dso && p2.copy == 0 && p2.dsoval == gp.dsoval
            && p2.stype == gp.stype] {
            set p2.sec   = s;
            set p2.value = 0;
            set p2.copy  = 2;
        };
    };
}

func elf_hash[s: str] return[i64] {
    mut h: i64 = 0;
    over[i = 0 until s.len] {
        set h  = ((h << 4) + (s[i] as i64)) & 4294967295;
        expr g = h & 4026531840;
        if[g != 0] {
            set h = h ^^ (g >> 24);
        };
        set h = h & (4294967295 ^^ g);
    };
    return h;
}

func internal_live[s: i64, sz: i64] {
    set db::sec[s].sz   = sz;
    set db::sec[s].live = 1;
}

// after scan_got: the dynamic tables' contents and sizes
func prepare[] {
    if[db::dynamic == 0] {
        return;
    };
    if[util::slen[db::interp] == 0 && db::shared == 0] {
        set db::interp = db::default_interp[];
    };
    set dynstr.n = 0;
    util::buf_u8[addr[dynstr], 0];
    set runpath_off = 0 - 1;
    set needed.n    = 0;
    over[i = 0 until db::dsos.n] {
        expr dp = db::dso[i];
        if[dp.used == 1 && util::slen[dp.soname] > 0] {
            expr k = util::tab_add[addr[needed]];
            util::st64[needed.at + k * 8, util::buf_cstr[addr[dynstr], dp.soname]];
        };
    };
    if[util::slen[db::runpath] > 0] {
        set runpath_off = util::buf_cstr[addr[dynstr], db::runpath];
    };
    set soname_off = 0 - 1;
    if[util::slen[db::soname] > 0] {
        set soname_off = util::buf_cstr[addr[dynstr], db::soname];
    };
    set db::dynsyms.n = 0;
    set nameoff.n     = 0;
    set nrela         = 0;
    over[g = 0 until db::nglobs[]] {
        expr gp = db::glob[g];
        if[db::shared == 1 && exported[g]] {
            // a shared library exports every global it defines
            expr k = util::tab_add[addr[db::dynsyms]];
            util::st64[db::dynsyms.at + k * 8, g];
            set gp.dynidx = k + 1;
            expr q        = util::tab_add[addr[nameoff]];
            util::st64[nameoff.at + q * 8, util::buf_cstr[addr[dynstr], gp.name]];
            continue;
        };
        if[db::shared == 0 && gp.dynref == 1 && exported[g]] {
            // a library input imports it from the program: export it
            expr k = util::tab_add[addr[db::dynsyms]];
            util::st64[db::dynsyms.at + k * 8, g];
            set gp.dynidx = k + 1;
            expr q        = util::tab_add[addr[nameoff]];
            util::st64[nameoff.at + q * 8, util::buf_cstr[addr[dynstr], gp.name]];
            continue;
        };
        if[gp.dso == 0 || (gp.got < 0 && gp.plt < 0 && gp.copy == 0
            && gp.gottp < 0 && gp.gotgd < 0)] {
            continue;
        };
        expr k = util::tab_add[addr[db::dynsyms]];
        util::st64[db::dynsyms.at + k * 8, g];
        set gp.dynidx = k + 1;
        expr q        = util::tab_add[addr[nameoff]];
        util::st64[nameoff.at + q * 8, util::buf_cstr[addr[dynstr], gp.name]];
        if[gp.copy == 1] {
            set nrela += 1;
        };
        if[gp.got >= 0] {
            set nrela += 1;
        };
        if[gp.gottp >= 0] {
            set nrela += 1;
        };
        if[gp.gotgd >= 0] {
            set nrela += 2;
        };
    };
    expr nsym   = db::dynsyms.n + 1;
    set nbucket = nsym / 2 + 1;
    if[db::shared == 0] {
        internal_live[db::interp_sec, util::slen[db::interp] + 1];
    };
    internal_live[db::dynsym_sec, nsym * 24];
    internal_live[db::dynstr_sec, dynstr.n];
    internal_live[db::hash_sec, (2 + nbucket + nsym) * 4];
    if[db::shared == 1] {
        // the library relocates itself as a static PIE does, plus the
        // imports' and symbolic relocations
        internal_live[db::dynrel_sec, (db::npie_relocs + db::ngots[] + nrela + db::nsymrels) * 24];
        internal_live[db::dynamic_sec, (needed.n + 18) * 16];
    } else {
        internal_live[db::dynrel_sec, nrela * 24];
        internal_live[db::dynamic_sec, (needed.n + 13) * 16];
    };
}

// -shared: a global this library defines and exports
func exported[g: i64] return[bool] {
    expr gp = db::glob[g];
    if[gp.dso != 0 || gp.defined != 1 || gp.synth == 1 || util::slen[gp.name] == 0] {
        return false;
    };
    return gp.sec >= 0;
}

// -shared: the imports' relocations, into the list write_dynamic writes
// (after the library's own RELATIVE ones)
func push_relocs[] {
    over[k = 0 until db::dynsyms.n] {
        expr g  = util::ld64[db::dynsyms.at + k * 8];
        expr gp = db::glob[g];
        expr si = (k + 1) << 32;
        if[gp.dso == 0] {
            continue;
        };
        if[gp.got >= 0] {
            db::pie_reloc[reloc::slot_addr[gp.got], si | db::glob_dat_type[], 0];
        };
        if[gp.gottp >= 0] {
            db::pie_reloc[reloc::slot_addr[gp.gottp], si | db::tpoff_type[], 0];
        };
        if[gp.gotgd >= 0] {
            db::pie_reloc[reloc::slot_addr[gp.gotgd], si | db::dtpmod_type[], 0];
            db::pie_reloc[reloc::slot_addr[gp.gotgd + 1], si | db::dtpoff_type[], 0];
        };
    };
}

func at_of[m: i64, s: i64] return[i64] {
    expr sp = db::sec[s];
    return m + db::osec[sp.osec].foff + sp.off;
}

func dyn[at: i64, i: i64, tag: i64, v: i64] {
    util::st64[at + i * 16, tag];
    util::st64[at + i * 16 + 8, v];
}

func write[m: i64] {
    if[db::dynamic == 0] {
        return;
    };
    if[db::shared == 0] {
        expr ia = at_of[m, db::interp_sec];
        util::copy[ia, util::str_addr[db::interp], util::slen[db::interp]];
        util::st8[ia + util::slen[db::interp], 0];
    };
    util::copy[at_of[m, db::dynstr_sec], dynstr.at, dynstr.n];
    // .dynsym: null, then imports (undefined) and copies (defined in .bss)
    expr sa = at_of[m, db::dynsym_sec];
    util::fill[sa, 0, 24];
    expr nsym = db::dynsyms.n + 1;
    over[k = 0 until db::dynsyms.n] {
        expr g  = util::ld64[db::dynsyms.at + k * 8];
        expr gp = db::glob[g];
        expr e  = sa + (k + 1) * 24;
        util::st32[e, util::ld64[nameoff.at + k * 8]];
        mut st = gp.stype;
        if[st == 0 && gp.dso != 0] {
            set st = 2; // an untyped import is called
        };
        util::st8[e + 4, (1 << 4) | st];
        util::st8[e + 5, 0];
        if[gp.dso == 0] {
            // an export: TLS symbols hold their offset in the TLS block
            if[gp.weak == 1] {
                util::st8[e + 4, (2 << 4) | st];
            };
            util::st16[e + 6, deref[db::osec[db::sec[gp.sec].osec]].shndx];
            if[st == 6] {
                util::st64[e + 8, db::glob_addr[g] - db::tls_start];
            } else {
                util::st64[e + 8, db::glob_addr[g]];
            };
            util::st64[e + 16, gp.gsz];
        } elif[gp.copy == 1 || gp.copy == 2] {
            util::st16[e + 6, deref[db::osec[db::sec[gp.sec].osec]].shndx];
            util::st64[e + 8, db::glob_addr[g]];
            util::st64[e + 16, gp.gsz];
        } else {
            util::st16[e + 6, 0];
            util::st64[e + 8, 0];
            util::st64[e + 16, 0];
        };
    };
    // .hash
    expr ha = at_of[m, db::hash_sec];
    util::fill[ha, 0, (2 + nbucket + nsym) * 4];
    util::st32[ha, nbucket];
    util::st32[ha + 4, nsym];
    over[k = 1 until nsym] {
        expr g = util::ld64[db::dynsyms.at + (k - 1) * 8];
        expr b = elf_hash[db::glob[g].name] % nbucket;
        // chain k in front of the bucket's list
        util::st32[ha + 8 + nbucket * 4 + k * 4, util::ld32[ha + 8 + b * 4]];
        util::st32[ha + 8 + b * 4, k];
    };
    if[db::shared == 1] {
        write_shared_dynamic[m];
        return;
    };
    // .rela.dyn: GLOB_DAT for .got slots, COPY for copies
    expr ra    = at_of[m, db::dynrel_sec];
    mut w: i64 = 0;
    over[k = 0 until db::dynsyms.n] {
        expr g  = util::ld64[db::dynsyms.at + k * 8];
        expr gp = db::glob[g];
        if[gp.copy == 1] {
            util::st64[ra + w * 24, db::glob_addr[g]];
            util::st64[ra + w * 24 + 8, ((k + 1) << 32) | db::copy_type[]];
            util::st64[ra + w * 24 + 16, 0];
            set w += 1;
        };
        if[gp.got >= 0] {
            util::st64[ra + w * 24, reloc::slot_addr[gp.got]];
            util::st64[ra + w * 24 + 8, ((k + 1) << 32) | db::glob_dat_type[]];
            util::st64[ra + w * 24 + 16, 0];
            set w += 1;
        };
        // a library's thread-local: its offset from the thread pointer
        // (initial exec), or its module and offset (general dynamic)
        if[gp.gottp >= 0] {
            util::st64[ra + w * 24, reloc::slot_addr[gp.gottp]];
            util::st64[ra + w * 24 + 8, ((k + 1) << 32) | db::tpoff_type[]];
            util::st64[ra + w * 24 + 16, 0];
            set w += 1;
        };
        if[gp.gotgd >= 0] {
            util::st64[ra + w * 24, reloc::slot_addr[gp.gotgd]];
            util::st64[ra + w * 24 + 8, ((k + 1) << 32) | db::dtpmod_type[]];
            util::st64[ra + w * 24 + 16, 0];
            util::st64[ra + w * 24 + 24, reloc::slot_addr[gp.gotgd + 1]];
            util::st64[ra + w * 24 + 32, ((k + 1) << 32) | db::dtpoff_type[]];
            util::st64[ra + w * 24 + 40, 0];
            set w += 2;
        };
    };
    // .dynamic
    expr da = at_of[m, db::dynamic_sec];
    util::fill[da, 0, (needed.n + 13) * 16];
    mut i: i64 = 0;
    over[k = 0 until needed.n] {
        dyn[da, i, 1, util::ld64[needed.at + k * 8]]; // DT_NEEDED
        set i += 1;
    };
    if[runpath_off >= 0] {
        dyn[da, i, 29, runpath_off]; // DT_RUNPATH
        set i += 1;
    };
    dyn[da, i, 4, db::sec_addr[db::hash_sec]];       // DT_HASH
    dyn[da, i + 1, 5, db::sec_addr[db::dynstr_sec]]; // DT_STRTAB
    dyn[da, i + 2, 6, db::sec_addr[db::dynsym_sec]]; // DT_SYMTAB
    dyn[da, i + 3, 10, dynstr.n];                    // DT_STRSZ
    dyn[da, i + 4, 11, 24];                          // DT_SYMENT
    dyn[da, i + 5, 7, db::sec_addr[db::dynrel_sec]]; // DT_RELA
    dyn[da, i + 6, 8, nrela * 24];                   // DT_RELASZ
    dyn[da, i + 7, 9, 24];                           // DT_RELAENT
    dyn[da, i + 8, 30, 8];                           // DT_FLAGS: DF_BIND_NOW
    dyn[da, i + 9, 1879048187, 1];                   // DT_FLAGS_1: DF_1_NOW
    dyn[da, i + 10, 21, 0];                          // DT_DEBUG
    dyn[da, i + 11, 0, 0];                           // DT_NULL
}

// the output section called name, -1 if none (layout.find_osec; layout
// uses this module, so it cannot be used from here)
func osec_named[name: str] return[i64] {
    over[o = 0 until db::nosecs[]] {
        if[util::seq[db::osec[o].name, name]] {
            return o;
        };
    };
    return 0 - 1;
}

// -shared: .dynamic (write.write_dynamic already wrote .rela.dyn)
func write_shared_dynamic[m: i64] {
    expr da = at_of[m, db::dynamic_sec];
    util::fill[da, 0, db::sec[db::dynamic_sec].sz];
    mut i: i64 = 0;
    over[k = 0 until needed.n] {
        dyn[da, i, 1, util::ld64[needed.at + k * 8]]; // DT_NEEDED
        set i += 1;
    };
    if[soname_off >= 0] {
        dyn[da, i, 14, soname_off]; // DT_SONAME
        set i += 1;
    };
    if[runpath_off >= 0] {
        dyn[da, i, 29, runpath_off]; // DT_RUNPATH
        set i += 1;
    };
    expr ia = osec_named[".init_array"];
    if[ia >= 0 && db::osec[ia].sz > 0] {
        dyn[da, i, 25, db::osec[ia].va];     // DT_INIT_ARRAY
        dyn[da, i + 1, 27, db::osec[ia].sz]; // DT_INIT_ARRAYSZ
        set i += 2;
    };
    expr fa = osec_named[".fini_array"];
    if[fa >= 0 && db::osec[fa].sz > 0] {
        dyn[da, i, 26, db::osec[fa].va];     // DT_FINI_ARRAY
        dyn[da, i + 1, 28, db::osec[fa].sz]; // DT_FINI_ARRAYSZ
        set i += 2;
    };
    dyn[da, i, 4, db::sec_addr[db::hash_sec]];       // DT_HASH
    dyn[da, i + 1, 5, db::sec_addr[db::dynstr_sec]]; // DT_STRTAB
    dyn[da, i + 2, 6, db::sec_addr[db::dynsym_sec]]; // DT_SYMTAB
    dyn[da, i + 3, 10, dynstr.n];                    // DT_STRSZ
    dyn[da, i + 4, 11, 24];                          // DT_SYMENT
    dyn[da, i + 5, 7, db::sec_addr[db::dynrel_sec]]; // DT_RELA
    dyn[da, i + 6, 8, db::dynrels.n * 24];           // DT_RELASZ
    dyn[da, i + 7, 9, 24];                           // DT_RELAENT
    dyn[da, i + 8, 30, 8];                           // DT_FLAGS: DF_BIND_NOW
    dyn[da, i + 9, 1879048187, 1];                   // DT_FLAGS_1: DF_1_NOW
    dyn[da, i + 10, 0, 0];                           // DT_NULL
}
