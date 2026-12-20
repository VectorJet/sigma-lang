/*
 * sigld/ld/layout — where everything goes: input sections binned into
 * output sections, garbage collection (--gc-sections), the .got, placement
 * inside output sections (with slots in incremental mode), addresses and
 * segments for the default layout, and the symbols the linker defines.
 *
 * Default layout (no -T): one read-only segment holding the ELF headers and
 * constants, one executable segment, one read-write segment (data, .got,
 * then bss). Each starts on a new page; file offsets are congruent to
 * addresses modulo the page size.
 *
 * Incremental mode gives each input file a slot in each output section it
 * contributes to, with slack (a quarter, plus 64 bytes). A relink reuses the
 * slots: a changed file is rewritten inside its own slots, and only the files
 * that reference symbols whose addresses moved are relocated again.
 */

use[util];
use[db];
use[reloc];
use[dynamic];

const CLS_R: i64        = 0;
const CLS_RX: i64       = 1;
const CLS_RW: i64       = 2;
const CLS_BSS: i64      = 3;
const CLS_NONALLOC: i64 = 4;

// ── output section names and classes ────────────────────────────────────

func pfx_name[n: str, p: str, out: str] return[bool] {
    if[util::seq[n, p]] {
        return true;
    };
    expr k = util::slen[p];
    return util::slen[n] > k && util::starts[n, p] && n[k] == 46; // p + "."
}

// the output section an input section named n goes to
func out_name[n: str] return[str] {
    if[pfx_name[n, ".text", ".text"]] {
        return ".text";
    };
    if[pfx_name[n, ".rodata", ".rodata"] || pfx_name[n, ".srodata", ".rodata"]] {
        return ".rodata";
    };
    if[pfx_name[n, ".data.rel.ro", ".data"] || pfx_name[n, ".data", ".data"] || pfx_name[n, ".sdata", ".data"]] {
        return ".data";
    };
    if[pfx_name[n, ".bss", ".bss"] || pfx_name[n, ".sbss", ".bss"]] {
        return ".bss";
    };
    if[pfx_name[n, ".tdata", ".tdata"]] {
        return ".tdata";
    };
    if[pfx_name[n, ".tbss", ".tbss"]] {
        return ".tbss";
    };
    if[pfx_name[n, ".init_array", ".init_array"]] {
        return ".init_array";
    };
    if[pfx_name[n, ".fini_array", ".fini_array"]] {
        return ".fini_array";
    };
    if[pfx_name[n, ".ARM.exidx", ".ARM.exidx"]] {
        return ".ARM.exidx";
    };
    if[pfx_name[n, ".ARM.extab", ".ARM.extab"]] {
        return ".ARM.extab";
    };
    return n;
}

func class_of[flags: i64, kind: i64] return[i64] {
    if[(flags & 2) == 0] {
        return CLS_NONALLOC;
    };
    if[(flags & 4) != 0] {
        return CLS_RX;
    };
    if[(flags & 1) != 0] {
        if[kind == 8 && (flags & 1024) == 0] {
            return CLS_BSS;
        };
        return CLS_RW;
    };
    return CLS_R;
}

// a standard section (GC follows references into it); anything else is kept
func is_standard[n: str] return[bool] {
    return util::starts[n, ".text"] || util::starts[n, ".rodata"] || util::starts[n, ".data"]
        || util::starts[n, ".bss"] || util::starts[n, ".sdata"] || util::starts[n, ".sbss"]
        || util::starts[n, ".srodata"] || util::starts[n, ".ARM.ex"] || util::starts[n, ".eh_frame"]
        || util::starts[n, ".got"];
}

func find_osec[n: str] return[i64] {
    over[i = 0 until db::nosecs[]] {
        if[util::seq[db::osec[i].name, n]] {
            return i;
        };
    };
    return 0 - 1;
}

func osec_new[n: str, kind: i64, flags: i64] return[i64] {
    expr o          = util::tab_add[addr[db::osecs]];
    expr osp        = db::osec[o];
    set osp.name    = util::sview[util::str_addr[n], util::slen[n]];
    set osp.kind    = kind;
    set osp.flags   = flags;
    set osp.align   = 1;
    set osp.cls     = class_of[flags, kind];
    set osp.region  = 0 - 1;
    set osp.lregion = 0 - 1;
    set osp.seg     = 0 - 1;
    return o;
}

// ── garbage collection ──────────────────────────────────────────────────

mut wl = util::Tab[at = 0, n = 0, cap = 0, esz = 8];

func mark[s: i64] {
    if[s < 0] {
        return;
    };
    expr sp = db::sec[s];
    if[sp.live != 1 || sp.keep == 2] {
        return;
    };
    set sp.keep = 2; // reached
    expr i      = util::tab_add[addr[wl]];
    util::st64[wl.at + i * 8, s];
}

// "__start_X" / "__stop_X" -> "X"
func start_stop_target[n: str] return[str] {
    if[util::starts[n, "__start_"]] {
        return util::sview[util::str_addr[n] + (8), util::slen[n] - 8];
    };
    return util::sview[util::str_addr[n] + (7), util::slen[n] - 7];
}

func gc_sections[] {
    // roots: the entry, kept (non-standard) sections, __start_/__stop_ targets
    mut en = db::entry_name;
    if[util::slen[en] == 0] {
        set en = "_start";
    };
    expr g0 = db::glob_find[en];
    if[g0 >= 0] {
        mark[db::glob[g0].sec];
    };
    over[s = 0 until db::nsecs[]] {
        expr sp = db::sec[s];
        if[sp.live == 1 && ((sp.flags & 2) == 0 || !is_standard[sp.name] || sp.keep == 1)] {
            mark[s];
        };
    };
    over[g = 0 until db::nglobs[]] {
        expr gp = db::glob[g];
        if[gp.defined == 0 && (util::starts[gp.name, "__start_"] || util::starts[gp.name, "__stop_"])] {
            expr x = start_stop_target[gp.name];
            over[s = 0 until db::nsecs[]] {
                if[util::seq[db::sec[s].name, x]] {
                    mark[s];
                };
            };
        };
    };
    limit[wl.n > 0] {
        set wl.n -= 1;
        expr s  = util::ld64[wl.at + wl.n * 8];
        expr rs = db::sec[s].rel;
        if[rs >= 0] {
            expr fi   = db::sec[s].file;
            expr is64 = db::file[fi].is64;
            expr n    = reloc::rel_count[rs];
            over[i = 0 until n] {
                expr e = reloc::rel_entry[rs, i];
                mark[reloc::sym_section[fi, reloc::rel_sym[e, is64]]];
            };
        };
    };
    // unwind tables follow the code they describe
    over[s = 0 until db::nsecs[]] {
        expr sp = db::sec[s];
        if[sp.live == 1 && sp.keep != 2 && (sp.flags & 128) != 0] { // SHF_LINK_ORDER
            expr fp = db::file[sp.file];
            if[db::sec[fp.sec0 + sp.link].keep == 2] {
                set sp.keep = 2;
            };
        };
    };
    mut dropped: i64 = 0;
    over[s = 0 until db::nsecs[]] {
        expr sp = db::sec[s];
        if[sp.live == 1 && sp.keep != 2] {
            set sp.live = 0;
            set dropped += sp.sz;
        };
    };
    if[db::verbose == 1] {
        util::report["note", "K900", util::cat3["--gc-sections removed ", util::num_str[dropped], " bytes"], ""];
    };
}

// ── the .got ────────────────────────────────────────────────────────────

/*
 * give every symbol reached through a GOT relocation a slot (its address,
 * or its TLS offset), and every IFUNC an .iplt stub with an IRELATIVE slot.
 * Only dirty files are scanned on an incremental relink: the others' slots
 * are kept.
 */
func scan_got[only_dirty: bool] {
    over[s = 0 until db::nsecs[]] {
        expr sp = db::sec[s];
        if[sp.live != 1 || sp.rel < 0 || (sp.flags & 2) == 0] {
            continue;
        };
        expr fi = sp.file;
        expr fp = db::file[fi];
        if[only_dirty && fp.dirty == 0] {
            continue;
        };
        expr is64 = fp.is64;
        expr rs   = sp.rel;
        expr n    = reloc::rel_count[rs];
        over[i = 0 until n] {
            expr e = reloc::rel_entry[rs, i];
            expr j = reloc::rel_sym[e, is64];
            expr g = db::symp[fp.sym0 + j].gid;
            if[g >= 0 && db::glob[g].dso > 0] {
                dynamic::import_ref[fi, g, reloc::rel_type[e, is64]];
                continue;
            };
            if[g >= 0 && db::glob[g].stype == 10 && db::glob[g].plt < 0 && db::glob[g].defined == 1] {
                db::plt_push[g];
                db::got_push[db::GOT_IREL, g, 0 - 1];
            };
            if[db::pie == 1 && reloc::is_abs_word[reloc::rel_type[e, is64]]] {
                set db::npie_relocs += 1;
            };
            expr kind = reloc::got_need[reloc::rel_type[e, is64]];
            if[kind < 0] {
                continue;
            };
            if[g < 0] {
                expr loc = (fi << 32) | j;
                if[db::got_find_local[kind, loc] < 0] {
                    db::got_push[kind, 0 - 1, loc];
                    if[kind == db::GOT_DTPMOD] {
                        db::got_push[db::GOT_DTPOFF, 0 - 1, loc];
                    };
                };
            } elif[reloc::got_slot[fi, j, kind] < 0] {
                db::got_push[kind, g, 0 - 1];
                if[kind == db::GOT_DTPMOD] {
                    db::got_push[db::GOT_DTPOFF, g, 0 - 1];
                };
            };
        };
    };
    size_got[];
}

func size_got[] {
    expr sp   = db::sec[db::got_sec];
    set sp.sz = db::ngots[] * db::ptr_size[];
    if[db::ngots[] > 0] {
        set sp.live = 1;
    };
    expr np = db::nplts[];
    if[db::pie == 1] {
        // .rela.dyn: absolute words, .got addresses and IFUNC slots
        set db::sec[db::dynrel_sec].sz   = (db::npie_relocs + db::ngots[]) * 24;
        set db::sec[db::dynrel_sec].live = 1;
        // 9 entries, then the empty .dynsym (one null symbol) and .dynstr
        set db::sec[db::dynamic_sec].sz   = 9 * 16 + 24 + 8;
        set db::sec[db::dynamic_sec].live = 1;
    };
    if[np > 0 && db::pie == 1] {
        set db::sec[db::iplt_sec].sz   = np * 16;
        set db::sec[db::iplt_sec].live = 1;
    } elif[np > 0] {
        set db::sec[db::iplt_sec].sz   = np * 16;
        set db::sec[db::iplt_sec].live = 1;
        mut ent: i64                   = 24;
        if[db::is64 == 0] {
            set ent = 12;
        };
        mut nirel: i64 = 0;
        over[k = 0 until db::ngots[]] {
            if[db::got_kind[k] == db::GOT_IREL] {
                set nirel += 1;
            };
        };
        set db::sec[db::irel_sec].sz   = nirel * ent;
        set db::sec[db::irel_sec].live = 1;
    };
}

// ── binning ─────────────────────────────────────────────────────────────

// put every live section without an output section into one, by name;
// false (reuse only) when one has no place in the kept layout
func bin_sections[reuse: bool] return[bool] {
    expr first_new = db::nosecs[];
    over[s = 0 until db::nsecs[]] {
        expr sp = db::sec[s];
        if[sp.live != 1 || sp.osec != 0 - 1] {
            continue;
        };
        expr n = out_name[sp.name];
        mut o  = find_osec[n];
        if[o < 0] {
            if[reuse && (sp.flags & 2) != 0] {
                if[db::verbose == 1] {
                    util::report["note", "K901", util::cat["incremental: new output section ", n], ""];
                };
                return false;
            };
            set o = osec_new[n, sp.kind, sp.flags & 1031];
        } else {
            expr osp = db::osec[o];
            if[class_of[sp.flags, sp.kind] != osp.cls] {
                if[reuse] {
                    return false;
                };
                set osp.flags = osp.flags | (sp.flags & 1031);
                if[sp.kind != 8] {
                    set osp.kind = sp.kind;
                };
                set osp.cls = class_of[osp.flags, osp.kind];
            };
        };
        set sp.osec = o;
        if[sp.align > db::osec[o].align] {
            set db::osec[o].align = sp.align;
        };
    };
    if[!reuse && db::scripted == 0] {
        sort_osecs[first_new];
    };
    return true;
}

func rank_of[o: i64] return[i64] {
    expr osp = db::osec[o];
    mut r    = osp.cls * 16;
    expr n   = osp.name;
    if[util::seq[n, ".text"] || util::seq[n, ".rodata"] || util::seq[n, ".tdata"] || util::seq[n, ".bss"]] {
        set r += 0;
    } elif[util::seq[n, ".tbss"] || util::seq[n, ".init"] || util::seq[n, ".rela.iplt"]] {
        set r += 1;
    } elif[util::seq[n, ".preinit_array"] || util::seq[n, ".fini"]] {
        set r += 2;
    } elif[util::seq[n, ".init_array"] || util::seq[n, ".iplt"]] {
        set r += 3;
    } elif[util::seq[n, ".fini_array"]] {
        set r += 4;
    } elif[util::seq[n, ".data"]] {
        set r += 5;
    } elif[util::seq[n, ".got"] || util::seq[n, ".dynamic"]] {
        set r += 6;
    } else {
        set r += 7;
    };
    if[osp.fixed == 1] {
        set r += 1000;
    };
    return r;
}

// order the output sections: by class, the main section of a class first,
// otherwise in order of appearance (a stable insertion sort; few sections)
func sort_osecs[first: i64] {
    expr n = db::nosecs[];
    if[n - first < 2] {
        return;
    };
    mut perm = util::Tab[at = 0, n = 0, cap = 0, esz = 8];
    over[i = first until n] {
        expr k = util::tab_add[addr[perm]];
        util::st64[perm.at + k * 8, i];
    };
    over[i = 1 until perm.n] {
        expr v  = util::ld64[perm.at + i * 8];
        expr rv = rank_of[v];
        mut j   = i - 1;
        limit[j >= 0 && rank_of[util::ld64[perm.at + j * 8]] > rv][j -= 1] {
            util::st64[perm.at + (j + 1) * 8, util::ld64[perm.at + j * 8]];
        };
        util::st64[perm.at + (j + 1) * 8, v];
    };
    // copy the records into their new places; remap the input sections
    expr esz  = db::osecs.esz;
    expr tmp  = util::mem_new[(n - first) * esz];
    mut newof = util::mem_new[n * 8];
    over[i = 0 until n] {
        util::st64[newof + i * 8, i];
    };
    over[k = 0 until perm.n] {
        expr old = util::ld64[perm.at + k * 8];
        util::copy[tmp + k * esz, util::tab_addr[addr[db::osecs], old], esz];
        util::st64[newof + old * 8, first + k];
    };
    util::copy[util::tab_addr[addr[db::osecs], first], tmp, (n - first) * esz];
    over[s = 0 until db::nsecs[]] {
        expr sp = db::sec[s];
        if[sp.osec >= first] {
            set sp.osec = util::ld64[newof + sp.osec * 8];
        };
    };
    if[db::got_osec >= first] {
        set db::got_osec = util::ld64[newof + db::got_osec * 8];
    };
}

// the files in link order (db::File.order, then index): an insertion sort,
// near linear since only archive members are out of place
func link_order[] return[i64] {
    expr n    = db::nfiles[];
    expr perm = util::mem_new[n * 8 + 8];
    over[i = 0 until n] {
        expr key = db::file[i].order;
        mut j    = i;
        limit[j > 0 && db::file[util::ld64[perm + (j - 1) * 8]].order > key][j -= 1] {
            util::st64[perm + j * 8, util::ld64[perm + (j - 1) * 8]];
        };
        util::st64[perm + j * 8, i];
    };
    return perm;
}

// the priority of a constructor array: 101 of ".init_array.00101"; a plain
// ".init_array" runs after every numbered one (GNU ld's
// SORT_BY_INIT_PRIORITY)
func init_priority[n: str] return[i64] {
    expr end = util::slen[n];
    mut at   = end;
    limit[at > 0 && n[at - 1] >= 48 as u8 && n[at - 1] <= 57 as u8][at -= 1] {};
    if[at == end || at == 0 || n[at - 1] != 46 as u8] {
        return 65536;
    };
    mut v: i64 = 0;
    over[i = at until end] {
        set v = v * 10 + (n[i] as i64 - 48);
        if[v > 65536] {
            return 65536;
        };
    };
    return v;
}

// a stable insertion sort (few inputs) by priority
func sort_by_priority[o: i64] {
    expr osp = db::osec[o];
    over[k = 1 until osp.nins] {
        expr s  = db::ins_at[osp.ins + k];
        expr pr = init_priority[deref[db::sec[s]].name];
        mut j   = k;
        limit[j > 0 && init_priority[deref[db::sec[db::ins_at[osp.ins + j - 1]]].name] > pr][j -= 1] {
            util::st64[db::ins.at + (osp.ins + j) * 8, db::ins_at[osp.ins + j - 1]];
        };
        util::st64[db::ins.at + (osp.ins + j) * 8, s];
    };
}

// the input lists: db::ins grouped by output section, each in link order
// (file by file, as on the command line, then section)
func group_inputs[] {
    set db::ins.n = 0;
    expr no       = db::nosecs[];
    over[o = 0 until no] {
        set db::osec[o].nins = 0;
    };
    over[s = 0 until db::nsecs[]] {
        expr sp = db::sec[s];
        if[sp.live == 1 && sp.osec >= 0] {
            set db::osec[sp.osec].nins += 1;
        };
    };
    mut at: i64 = 0;
    over[o = 0 until no] {
        expr osp    = db::osec[o];
        set osp.ins = at;
        set at += osp.nins;
        set osp.nins = 0;
    };
    limit[db::ins.n < at] {
        db::ins_push[0];
    };
    expr perm = link_order[];
    over[k = 0 until db::nfiles[]] {
        expr f  = db::file[util::ld64[perm + k * 8]];
        mut end = f.sec0 + f.nsec;
        if[f.internal == 1] {
            set end = db::nsecs[]; // the linker's own sections come last, made as needed
        };
        over[s = f.sec0 until end] {
            expr sp = db::sec[s];
            if[sp.live == 1 && sp.osec >= 0] {
                expr osp = db::osec[sp.osec];
                util::st64[db::ins.at + (osp.ins + osp.nins) * 8, s];
                set osp.nins += 1;
            };
        };
    };
    over[o = 0 until no] {
        expr nm = db::osec[o].name;
        if[util::seq[nm, ".init_array"] || util::seq[nm, ".fini_array"]] {
            sort_by_priority[o];
        };
    };
}

// ── placement inside output sections ────────────────────────────────────

func slack[used: i64] return[i64] {
    return util::align_up[used + used / 4 + 64, 16];
}

func place_plain[o: i64] {
    expr osp     = db::osec[o];
    mut cur: i64 = 0;
    over[k = 0 until osp.nins] {
        expr sp    = db::sec[db::ins_at[osp.ins + k]];
        expr at    = util::align_up[cur, sp.align];
        set sp.off = at;
        set cur    = at + sp.sz;
    };
    set osp.sz = cur;
}

// fresh slots: one per file, with slack
func place_slots[o: i64] {
    expr osp     = db::osec[o];
    mut cur: i64 = 0;
    mut k: i64   = 0;
    limit[k < osp.nins] {
        expr fi     = deref[db::sec[db::ins_at[osp.ins + k]]].file;
        mut e       = k;
        mut al: i64 = 16;
        limit[e < osp.nins && deref[db::sec[db::ins_at[osp.ins + e]]].file == fi][e += 1] {
            expr a = deref[db::sec[db::ins_at[osp.ins + e]]].align;
            if[a > al] {
                set al = a;
            };
        };
        expr start = util::align_up[cur, al];
        mut c      = start;
        over[q = k until e] {
            expr sp    = db::sec[db::ins_at[osp.ins + q]];
            expr at    = util::align_up[c, sp.align];
            set sp.off = at;
            set c      = at + sp.sz;
        };
        expr sl       = db::add_slot[];
        expr slp      = db::slot[sl];
        set slp.file  = fi;
        set slp.osec  = o;
        set slp.off   = start;
        set slp.cap   = slack[c - start];
        set slp.align = al;
        set cur       = start + slp.cap;
        if[al > osp.align] {
            set osp.align = al;
        };
        set k = e;
    };
    set osp.sz = cur;
}

func find_slot[fi: i64, o: i64] return[i64] {
    over[i = 0 until db::nslots[]] {
        expr slp = db::slot[i];
        if[slp.file == fi && slp.osec == o] {
            return i;
        };
    };
    return 0 - 1;
}

// kept slots: false when a file no longer fits its slot
func place_reuse[o: i64] return[bool] {
    expr osp   = db::osec[o];
    mut k: i64 = 0;
    limit[k < osp.nins] {
        expr fi = deref[db::sec[db::ins_at[osp.ins + k]]].file;
        expr sl = find_slot[fi, o];
        if[sl < 0] {
            if[db::verbose == 1] {
                util::report[
                    "note",
                    "K901",
                    util::cat3[
                        "incremental: ",
                        db::file[fi].path,
                        util::cat[" has no slot in ", osp.name],
                    ],
                    "",
                ];
            };
            return false;
        };
        expr slp = db::slot[sl];
        mut c    = slp.off;
        mut e    = k;
        limit[e < osp.nins && deref[db::sec[db::ins_at[osp.ins + e]]].file == fi][e += 1] {
            expr sp = db::sec[db::ins_at[osp.ins + e]];
            if[sp.align > slp.align] {
                return false;
            };
            expr at    = util::align_up[c, sp.align];
            set sp.off = at;
            set c      = at + sp.sz;
        };
        if[c - slp.off > slp.cap] {
            if[db::verbose == 1] {
                util::report[
                    "note",
                    "K901",
                    util::cat3[
                        "incremental: ",
                        db::file[fi].path,
                        util::cat[" outgrew its slot in ", osp.name],
                    ],
                    "",
                ];
            };
            return false;
        };
        set k = e;
    };
    return true;
}

// only the big four get slots: elsewhere padding would break code that falls
// through (.init), arrays (.init_array) and tables (.eh_frame, .got)
func slotted[o: i64] return[bool] {
    expr n = db::osec[o].name;
    return util::seq[n, ".text"] || util::seq[n, ".rodata"] || util::seq[n, ".data"] || util::seq[n, ".bss"];
}

// a relink keeps an unslotted section only if no changed input is in it and
// its size is unchanged
func reuse_plain[o: i64] return[bool] {
    expr osp = db::osec[o];
    expr old = osp.sz;
    over[k = 0 until osp.nins] {
        expr fp = db::file[deref[db::sec[db::ins_at[osp.ins + k]]].file];
        if[fp.dirty == 1 && fp.internal == 0] {
            return false;
        };
    };
    place_plain[o];
    return osp.sz == old;
}

// sizes of every output section; slots for allocated ones in incremental mode
func place_all[reuse: bool] return[bool] {
    over[o = 0 until db::nosecs[]] {
        expr osp = db::osec[o];
        if[osp.cls == CLS_NONALLOC || db::incremental == 0] {
            place_plain[o];
        } elif[!slotted[o]] {
            if[reuse] {
                if[!reuse_plain[o]] {
                    if[db::verbose == 1] {
                        util::report["note", "K901", util::cat["incremental: changed ", osp.name], ""];
                    };
                    return false;
                };
            } else {
                place_plain[o];
            };
        } elif[reuse] {
            if[!place_reuse[o]] {
                return false;
            };
        } else {
            place_slots[o];
        };
    };
    return true;
}

// ── addresses (default layout) ──────────────────────────────────────────

func ehdr_size[] return[i64] {
    if[db::is64 == 1] {
        return 64;
    };
    return 52;
}

func phent_size[] return[i64] {
    if[db::is64 == 1] {
        return 56;
    };
    return 32;
}

func set_defaults[] {
    set db::page       = 4096;
    set db::image_base = 4194304;
    if[db::mach == db::M_ARM64] {
        set db::page = 65536;
    };
    if[db::mach == db::M_RV64 || db::mach == db::M_ARM32] {
        set db::image_base = 65536;
    };
    if[db::pie == 1] {
        set db::image_base = 0; // ET_DYN: the kernel picks the base
    };
    set db::hdr_size = ehdr_size[] + db::nphdr_max * phent_size[];
}

func new_seg[flags: i64, foff: i64, vaddr: i64] return[i64] {
    expr g       = db::add_seg[];
    expr gp      = db::seg[g];
    set gp.kind  = 1; // PT_LOAD
    set gp.flags = flags;
    set gp.foff  = foff;
    set gp.vaddr = vaddr;
    set gp.paddr = vaddr;
    set gp.align = db::page;
    return g;
}

func seg_flags[cls: i64] return[i64] {
    if[cls == CLS_RX] {
        return 5;
    };
    if[cls == CLS_RW || cls == CLS_BSS] {
        return 6;
    };
    return 4;
}

func assign_addresses[] {
    set db::segs.n        = 0;
    mut foff              = db::hdr_size;
    mut va                = db::image_base + db::hdr_size;
    mut cur_cls: i64      = 0 - 1;
    mut g: i64            = new_seg[4, 0, db::image_base];
    set db::seg[g].filesz = db::hdr_size;
    set db::seg[g].memsz  = db::hdr_size;
    set cur_cls           = CLS_R;
    over[o = 0 until db::nosecs[]] {
        expr osp = db::osec[o];
        if[osp.cls == CLS_NONALLOC || osp.fixed == 1] {
            continue;
        };
        expr c    = osp.cls;
        expr same = c == cur_cls || (cur_cls == CLS_RW && c == CLS_BSS);
        if[!same] {
            set va      = util::align_up[va, db::page] + (foff % db::page);
            set g       = new_seg[seg_flags[c], foff, va];
            set cur_cls = c;
        };
        expr al = osp.align;
        if[(osp.flags & 1024) != 0 && osp.kind == 8] {
            // .tbss: a template size, no room in the image (nothing moves)
            set osp.va   = util::align_up[va, al];
            set osp.lma  = osp.va;
            set osp.foff = foff;
            set osp.seg  = g;
            continue;
        };
        expr pad = util::align_up[va, al] - va;
        set va += pad;
        if[osp.kind != 8] {
            set foff += pad;
        };
        set osp.va   = va;
        set osp.lma  = va;
        set osp.foff = foff;
        set osp.seg  = g;
        set va += osp.sz;
        if[osp.kind != 8] {
            set foff += osp.sz;
        };
        expr gp      = db::seg[g];
        set gp.memsz = va - gp.vaddr;
        if[osp.kind != 8] {
            set gp.filesz = foff - gp.foff;
        };
    };
    // sections given an address: a segment each
    over[o = 0 until db::nosecs[]] {
        expr osp = db::osec[o];
        if[osp.fixed == 0 || osp.cls == CLS_NONALLOC] {
            continue;
        };
        expr fa               = osp.fixaddr;
        set foff              = util::align_up[foff, db::page] + (fa % db::page);
        expr fg               = new_seg[seg_flags[osp.cls], foff, fa];
        set osp.va            = fa;
        set osp.lma           = fa;
        set osp.foff          = foff;
        set osp.seg           = fg;
        set db::seg[fg].memsz = osp.sz;
        if[osp.kind != 8] {
            set db::seg[fg].filesz = osp.sz;
            set foff += osp.sz;
        };
    };
    set db::alloc_end = foff;
}

// the TLS template (PT_TLS): the .tdata and .tbss output sections
func tls_bounds[] {
    set db::tls_start  = 0;
    set db::tls_filesz = 0;
    set db::tls_memsz  = 0;
    set db::tls_align  = 1;
    mut lo: i64        = 0 - 1;
    mut fend: i64      = 0;
    mut mend: i64      = 0;
    over[o = 0 until db::nosecs[]] {
        expr osp = db::osec[o];
        if[(osp.flags & 1024) == 0 || osp.cls == CLS_NONALLOC] {
            continue;
        };
        if[lo < 0 || osp.va < lo] {
            set lo = osp.va;
        };
        if[osp.kind != 8 && osec_end[o] > fend] {
            set fend = osec_end[o];
        };
        if[osec_end[o] > mend] {
            set mend = osec_end[o];
        };
        if[osp.align > db::tls_align] {
            set db::tls_align = osp.align;
        };
    };
    if[lo < 0] {
        return;
    };
    set db::tls_start = lo;
    if[fend > lo] {
        set db::tls_filesz = fend - lo;
    };
    set db::tls_memsz = mend - lo;
}

// ── symbols the linker defines ──────────────────────────────────────────

func osec_end[o: i64] return[i64] {
    return db::osec[o].va + db::osec[o].sz;
}

// the bounds of the allocated image by class: first start / last end
func class_end[c: i64] return[i64] {
    mut e: i64 = 0;
    over[o = 0 until db::nosecs[]] {
        expr osp = db::osec[o];
        if[osp.cls == c && osp.fixed == 0 && osec_end[o] > e] {
            set e = osec_end[o];
        };
    };
    return e;
}

func class_start[c: i64] return[i64] {
    mut s: i64 = 0 - 1;
    over[o = 0 until db::nosecs[]] {
        expr osp = db::osec[o];
        if[osp.cls == c && osp.fixed == 0 && (s < 0 || osp.va < s)] {
            set s = osp.va;
        };
    };
    return s;
}

func image_end[] return[i64] {
    mut e: i64 = 0;
    over[o = 0 until db::nosecs[]] {
        expr osp = db::osec[o];
        if[osp.cls != CLS_NONALLOC && osec_end[o] > e] {
            set e = osec_end[o];
        };
    };
    return e;
}

func synth[g: i64, v: i64] {
    expr gp        = db::glob[g];
    set gp.synth   = 1;
    set gp.defined = 1;
    set gp.va      = v;
}

func define_symbols[] {
    mut edata = class_end[CLS_RW];
    if[edata == 0] {
        set edata = class_end[CLS_RX];
    };
    mut bss = class_start[CLS_BSS];
    if[bss < 0] {
        set bss = edata;
    };
    expr iend = image_end[];
    mut data0 = class_start[CLS_RW];
    if[data0 < 0] {
        set data0 = bss;
    };
    over[g = 0 until db::nglobs[]] {
        expr gp = db::glob[g];
        if[gp.defined == 1 || gp.common == 1] {
            continue;
        };
        expr n = gp.name;
        if[util::seq[n, "__executable_start"] || util::seq[n, "__ehdr_start"]] {
            synth[g, db::image_base];
        } elif[util::seq[n, "_etext"] || util::seq[n, "etext"] || util::seq[n, "__etext"]] {
            synth[g, class_end[CLS_RX]];
        } elif[util::seq[n, "_edata"] || util::seq[n, "edata"]] {
            synth[g, edata];
        } elif[util::seq[n, "__bss_start"]] {
            synth[g, bss];
        } elif[util::seq[n, "_end"] || util::seq[n, "end"] || util::seq[n, "__end"]] {
            synth[g, iend];
        } elif[util::seq[n, "__data_start"] || util::seq[n, "data_start"]] {
            synth[g, data0];
        } elif[util::seq[n, "_DYNAMIC"] && db::pie == 1] {
            synth[g, db::sec_addr[db::dynamic_sec]];
        } elif[util::seq[n, "_GLOBAL_OFFSET_TABLE_"]] {
            if[db::sec[db::got_sec].osec >= 0] {
                synth[g, db::sec_addr[db::got_sec]];
            } else {
                synth[g, data0];
            };
        } elif[util::seq[n, "__global_pointer$"]] {
            synth[g, data0 + 2048];
        } elif[util::seq[n, "__rela_iplt_start"] || util::seq[n, "__rel_iplt_start"]] {
            synth[g, db::sec_addr[db::irel_sec]];
        } elif[util::seq[n, "__rela_iplt_end"] || util::seq[n, "__rel_iplt_end"]] {
            synth[g, db::sec_addr[db::irel_sec] + db::sec[db::irel_sec].sz];
        } elif[util::starts[n, "__start_"] || util::starts[n, "__stop_"]] {
            expr stop = util::starts[n, "__stop_"];
            expr o    = find_osec[start_stop_target[n]];
            if[o >= 0] {
                if[stop] {
                    synth[g, osec_end[o]];
                } else {
                    synth[g, db::osec[o].va];
                };
            };
        } elif[util::starts[n, "__init_array_"] || util::starts[n, "__fini_array_"] || util::starts[n, "__preinit_array_"]] {
            expr isend = util::starts[util::sview[util::str_addr[n] + (util::slen[n] - 3), 3], "end"];
            mut which  = ".init_array";
            if[util::starts[n, "__fini"]] {
                set which = ".fini_array";
            } elif[util::starts[n, "__preinit"]] {
                set which = ".preinit_array";
            };
            expr o = find_osec[which];
            if[o < 0] {
                synth[g, data0];
            } elif[isend] {
                synth[g, osec_end[o]];
            } else {
                synth[g, db::osec[o].va];
            };
        };
    };
}

// undefined references: strong ones are errors, weak ones are zero
func check_undefined[] {
    over[g = 0 until db::nglobs[]] {
        expr gp = db::glob[g];
        if[gp.defined == 1] {
            continue;
        };
        if[gp.strong_ref == 1 && db::mach == db::M_AMD64 && db::dynamic == 0
            && util::seq[gp.name, "__tls_get_addr"]] {
            // static amd64 glibc has none: every general-dynamic call is
            // relaxed to local exec (reloc.relax_tlsgd)
            synth[g, 0];
            continue;
        };
        if[gp.strong_ref == 1] {
            mut note: str  = "";
            mut where: str = "";
            if[gp.reffile >= 0] {
                set note  = util::cat["referenced from ", db::file[gp.reffile].path];
                set where = util::cat["the input ", db::file[gp.reffile].path];
            };
            util::error4["K002", util::cat["undefined symbol: ", gp.name], note, where, gp.name];
        } else {
            synth[g, 0];
        };
    };
}

func resolve_entry[] {
    if[db::shared == 1 && db::entry_given == 0] {
        set db::entry_addr = 0; // a shared library has no entry
        return;
    };
    if[db::entry_given == 1 && util::parse_num[db::entry_name] >= 0] {
        set db::entry_addr = util::parse_num[db::entry_name];
        return;
    };
    mut n = db::entry_name;
    if[util::slen[n] == 0] {
        set n = "_start";
    };
    expr g = db::glob_find[n];
    if[g >= 0 && db::glob[g].defined == 1] {
        set db::entry_addr = db::glob_addr[g];
        return;
    };
    expr t     = find_osec[".text"];
    mut a: i64 = 0;
    if[t >= 0] {
        set a = db::osec[t].va;
    };
    util::warn["K016", util::cat3["cannot find entry symbol ", n, util::cat["; defaulting to ", util::hex_str[a]]]];
    set db::entry_addr = a;
}

// the trap instruction that fills unused code bytes
func trap_word[] return[i64] {
    if[db::mach == db::M_AMD64] {
        return 3435973836; // int3 x4
    };
    if[db::mach == db::M_ARM64] {
        return 3558866944; // brk #0
    };
    if[db::mach == db::M_ARM32] {
        return 3891265776; // udf
    };
    return 0; // rv64: 0 is an illegal instruction
}
