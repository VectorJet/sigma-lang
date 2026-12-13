/*
 * sigld/ld/write — the output file: ELF header and program headers, the
 * allocated sections (copied from the mapped inputs and relocated in place),
 * the .got, then the tail: sections that are not loaded (DWARF), .symtab,
 * .strtab, .shstrtab and the section header table.
 *
 * The output is sized exactly before anything is written and mapped shared,
 * so every byte is written once, straight into the page cache. A full link
 * writes a temporary file and renames it over the output; an incremental
 * relink maps the existing output and rewrites only the dirty files' slots,
 * the .got, the headers and the tail.
 */

use[std::platform::linux::consts];
use[std::platform::virtual_memory::mapping];
use[std::fs::file];
use[std::fs::stat];
use[std::fs::link];
use[std::platform::syscall::calls];
use[util];
use[db];
use[reloc];
use[layout];
use[veneer];
use[dynamic];
use[ehhdr];
use[std::platform::concurrency::interface];
use[std::platform::atomic::ops];

mut symtab        = util::Buf[at = 0, n = 0, cap = 0];
mut strtab        = util::Buf[at = 0, n = 0, cap = 0];
mut shstr         = util::Buf[at = 0, n = 0, cap = 0];
mut osec_name_off = util::Tab[at = 0, n = 0, cap = 0, esz = 8];

// ── the tail: symbol table, names, section headers ──────────────────────

func put_sym[name_off: i64, value: i64, sz: i64, info: i64, shndx: i64] {
    expr b = addr[symtab];
    if[db::is64 == 1] {
        util::buf_u32[b, name_off];
        util::buf_u8[b, info];
        util::buf_u8[b, 0];
        util::buf_u16[b, shndx];
        util::buf_u64[b, value];
        util::buf_u64[b, sz];
    } else {
        util::buf_u32[b, name_off];
        util::buf_u32[b, value];
        util::buf_u32[b, sz];
        util::buf_u8[b, info];
        util::buf_u8[b, 0];
        util::buf_u16[b, shndx];
    };
}

func shndx_of_sec[s: i64] return[i64] {
    if[s < 0] {
        return 65521;
    };
    expr o = db::sec[s].osec;
    if[o < 0 || db::sec[s].live != 1] {
        return 0;
    };
    return db::osec[o].shndx;
}

func build_symtab[] {
    set symtab.n = 0;
    set strtab.n = 0;
    util::buf_u8[addr[strtab], 0];
    put_sym[0, 0, 0, 0, 0];
    mut nlocal: i64 = 1;
    over[fi = 0 until db::nfiles[]] {
        expr f = db::file[fi];
        if[f.internal == 1] {
            continue;
        };
        over[j = 1 until f.nsym] {
            expr yp = db::symp[f.sym0 + j];
            if[yp.gid >= 0 || yp.stype > 2 || util::slen[yp.name] == 0] {
                continue;
            };
            if[util::starts[yp.name, ".L"]] {
                continue;
            };
            expr sh = yp.shndx;
            if[sh == 0 || sh >= f.nsec] {
                continue;
            };
            expr s  = f.sec0 + sh;
            expr sp = db::sec[s];
            if[sp.live != 1 || sp.osec < 0 || (sp.flags & 2) == 0] {
                continue;
            };
            expr no = util::buf_cstr[addr[strtab], yp.name];
            put_sym[no, db::sec_addr[s] + yp.value, yp.sz, yp.stype, shndx_of_sec[s]];
            set nlocal += 1;
        };
    };
    set db::symtab_locals = nlocal;
    over[g = 0 until db::nglobs[]] {
        expr gp = db::glob[g];
        if[gp.defined == 0 || (gp.dso > 0 && gp.copy == 0)] {
            continue;
        };
        mut bind: i64 = 1;
        if[gp.weak == 1] {
            set bind = 2;
        };
        mut shndx: i64 = 65521;
        if[gp.synth == 0 && gp.sec >= 0] {
            set shndx = shndx_of_sec[gp.sec];
        };
        expr no = util::buf_cstr[addr[strtab], gp.name];
        put_sym[no, db::glob_addr[g], gp.gsz, (bind << 4) | (gp.stype & 15), shndx];
    };
}

// section header indexes and the tail's file offsets
func layout_tail[] {
    set shstr.n = 0;
    util::buf_u8[addr[shstr], 0];
    set osec_name_off.n = 0;
    mut idx: i64        = 1;
    over[o = 0 until db::nosecs[]] {
        expr osp      = db::osec[o];
        set osp.shndx = idx;
        set idx += 1;
        expr k = util::tab_add[addr[osec_name_off]];
        util::st64[osec_name_off.at + k * 8, util::buf_cstr[addr[shstr], osp.name]];
    };
    build_symtab[];
    expr n_symtab = util::buf_cstr[addr[shstr], ".symtab"];
    expr n_strtab = util::buf_cstr[addr[shstr], ".strtab"];
    expr n_shstr  = util::buf_cstr[addr[shstr], ".shstrtab"];
    mut off       = db::alloc_end;
    over[o = 0 until db::nosecs[]] {
        expr osp = db::osec[o];
        if[osp.cls != layout::CLS_NONALLOC] {
            continue;
        };
        set off      = util::align_up[off, osp.align];
        set osp.foff = off;
        set osp.va   = 0;
        set off += osp.sz;
    };
    set off            = util::align_up[off, 8];
    set db::symtab_off = off;
    set db::symtab_sz  = symtab.n;
    set off += symtab.n;
    set db::strtab_off = off;
    set db::strtab_sz  = strtab.n;
    set off += strtab.n;
    set db::shstr_off = off;
    set db::shstr_sz  = shstr.n;
    set off += shstr.n;
    set off          = util::align_up[off, 8];
    set db::shoff    = off;
    set db::shnum    = idx + 3;
    set db::shstrndx = idx + 2;
    mut shent: i64   = 40;
    if[db::is64 == 1] {
        set shent = 64;
    };
    set db::file_size = off + db::shnum * shent;
    // remember the three names for the headers
    set g_n_symtab = n_symtab;
    set g_n_strtab = n_strtab;
    set g_n_shstr  = n_shstr;
}

mut g_n_symtab: i64 = 0;
mut g_n_strtab: i64 = 0;
mut g_n_shstr: i64  = 0;

// the section-header index of the output section holding input section s
func shndx_of[s: i64] return[i64] {
    expr o = db::sec[s].osec;
    if[o < 0] {
        return 0;
    };
    return db::osec[o].shndx;
}

func put_shdr[
    m: i64,
    i: i64,
    name: i64,
    kind: i64,
    flags: i64,
    addr0: i64,
    off: i64,
    sz: i64,
    link0: i64,
    info: i64,
    align: i64,
    entsize: i64,
] {
    if[db::is64 == 1] {
        expr h = m + db::shoff + i * 64;
        util::st32[h, name];
        util::st32[h + 4, kind];
        util::st64[h + 8, flags];
        util::st64[h + 16, addr0];
        util::st64[h + 24, off];
        util::st64[h + 32, sz];
        util::st32[h + 40, link0];
        util::st32[h + 44, info];
        util::st64[h + 48, align];
        util::st64[h + 56, entsize];
    } else {
        expr h = m + db::shoff + i * 40;
        util::st32[h, name];
        util::st32[h + 4, kind];
        util::st32[h + 8, flags];
        util::st32[h + 12, addr0];
        util::st32[h + 16, off];
        util::st32[h + 20, sz];
        util::st32[h + 24, link0];
        util::st32[h + 28, info];
        util::st32[h + 32, align];
        util::st32[h + 36, entsize];
    };
}

func write_tail[m: i64] {
    // sections that are not loaded: copied and relocated (DWARF refers to
    // code addresses and to offsets in other debug sections)
    over[o = 0 until db::nosecs[]] {
        expr osp = db::osec[o];
        if[osp.cls != layout::CLS_NONALLOC] {
            continue;
        };
        util::fill[m + osp.foff, 0, osp.sz];
        over[k = 0 until osp.nins] {
            expr s = db::ins_at[osp.ins + k];
            write_sec[m, s];
        };
    };
    util::copy[m + db::symtab_off, symtab.at, symtab.n];
    util::copy[m + db::strtab_off, strtab.at, strtab.n];
    util::copy[m + db::shstr_off, shstr.at, shstr.n];
    util::fill[m + db::shoff, 0, 64];
    over[o = 0 until db::nosecs[]] {
        expr osp = db::osec[o];
        mut kind = osp.kind;
        if[osp.noload == 1] {
            set kind = 8;
        };
        mut ent: i64 = 0;
        if[kind == 4] {
            set ent = 24;
        } elif[kind == 6] {
            set ent = 16;
        } elif[kind == 11] {
            set ent = 24;
        } elif[kind == 5] {
            set ent = 4;
        };
        // dynamic tables name each other: .dynsym and .dynamic use
        // .dynstr, .hash and .rela.dyn use .dynsym
        mut link: i64 = 0;
        mut info: i64 = 0;
        if[db::dynamic == 1] {
            if[kind == 11 || kind == 6] {
                set link = shndx_of[db::dynstr_sec];
                if[kind == 11] {
                    set info = 1; // only the null symbol is local
                };
            } elif[kind == 5 || (kind == 4 && db::sec[db::dynrel_sec].osec == o)] {
                set link = shndx_of[db::dynsym_sec];
            };
        };
        put_shdr[
            m,
            osp.shndx,
            util::ld64[osec_name_off.at + o * 8],
            kind,
            osp.flags,
            osp.va,
            osp.foff,
            osp.sz,
            link,
            info,
            osp.align,
            ent,
        ];
    };
    expr i       = db::shnum - 3;
    mut ent: i64 = 16;
    if[db::is64 == 1] {
        set ent = 24;
    };
    put_shdr[m, i, g_n_symtab, 2, 0, 0, db::symtab_off, db::symtab_sz, i + 1, db::symtab_locals, 8, ent];
    put_shdr[m, i + 1, g_n_strtab, 3, 0, 0, db::strtab_off, db::strtab_sz, 0, 0, 1, 0];
    put_shdr[m, i + 2, g_n_shstr, 3, 0, 0, db::shstr_off, db::shstr_sz, 0, 0, 1, 0];
}

// ── headers ─────────────────────────────────────────────────────────────

func write_headers[m: i64] {
    util::fill[m, 0, db::hdr_size];
    util::st32[m, 1179403647];
    util::st8[m + 4, 1 + db::is64];
    util::st8[m + 5, 1];
    util::st8[m + 6, 1];
    util::st16[m + 16, 2 + db::pie]; // ET_EXEC, or ET_DYN for a static PIE
    util::st16[m + 18, db::emachine];
    util::st32[m + 20, 1];
    /*
     * the program headers: PT_PHDR, PT_INTERP, loads, then PT_GNU_STACK,
     * PT_DYNAMIC, PT_TLS, PT_ARM_EXIDX. PT_PHDR (a PIE or a dynamic
     * executable) is how start-up code finds its load bias: AT_PHDR minus
     * its p_vaddr; it is written last, once the count is known
     */
    mut nph: i64   = 0;
    expr want_phdr = (db::pie == 1 || db::dynamic == 1) && db::shared == 0;
    if[want_phdr] {
        set nph = 1;
    };
    if[db::dynamic == 1 && db::shared == 0] {
        expr is   = db::sec[db::interp_sec];
        expr iosp = db::osec[is.osec];
        put_phdr[
            m,
            nph,
            3,
            4,
            iosp.foff + is.off,
            db::sec_addr[db::interp_sec],
            db::sec_addr[db::interp_sec],
            is.sz,
            is.sz,
            1,
        ];
        set nph += 1;
    };
    over[g = 0 until db::nsegs[]] {
        expr gp = db::seg[g];
        put_phdr[
            m,
            nph,
            gp.kind,
            gp.flags,
            gp.foff,
            gp.vaddr,
            gp.paddr,
            gp.filesz,
            gp.memsz,
            gp.align,
        ];
        set nph += 1;
    };
    put_phdr[m, nph, 1685382481, 6, 0, 0, 0, 0, 0, 16];
    set nph += 1;
    if[db::pie == 1 || db::dynamic == 1] {
        expr ds   = db::sec[db::dynamic_sec];
        expr dosp = db::osec[ds.osec];
        put_phdr[
            m,
            nph,
            2,
            6,
            dosp.foff + ds.off,
            db::sec_addr[db::dynamic_sec],
            db::sec_addr[db::dynamic_sec],
            ds.sz,
            ds.sz,
            8,
        ]; // PT_DYNAMIC
        set nph += 1;
    };
    if[db::tls_memsz > 0] {
        // PT_TLS: the template the C library copies for each thread
        mut tf: i64 = 0;
        over[o = 0 until db::nosecs[]] {
            expr osp = db::osec[o];
            if[(osp.flags & 1024) != 0 && osp.va == db::tls_start && tf == 0] {
                set tf = osp.foff;
            };
        };
        put_phdr[m, nph, 7, 4, tf, db::tls_start, db::tls_start, db::tls_filesz, db::tls_memsz, db::tls_align];
        set nph += 1;
    };
    if[db::ehhdr_sec >= 0 && db::sec[db::ehhdr_sec].live == 1 && db::sec[db::ehhdr_sec].osec >= 0] {
        // PT_GNU_EH_FRAME: how the unwinder finds .eh_frame_hdr (ld/ehhdr)
        expr es   = db::sec[db::ehhdr_sec];
        expr eosp = db::osec[es.osec];
        expr eva  = db::sec_addr[db::ehhdr_sec];
        put_phdr[m, nph, ehhdr::PT_GNU_EH_FRAME, 4, eosp.foff + es.off, eva, eva, es.sz, es.sz, 4];
        set nph += 1;
    };
    if[db::mach == db::M_ARM32] {
        expr x = layout::find_osec[".ARM.exidx"];
        if[x >= 0 && db::osec[x].sz > 0] {
            expr xp = db::osec[x];
            put_phdr[m, nph, 1879048193, 4, xp.foff, xp.va, xp.lma, xp.sz, xp.sz, 4];
            set nph += 1;
        };
    };
    if[want_phdr && db::nsegs[] > 0] {
        // the headers sit right after the ELF header, in the first load,
        // which maps file offset 0 (the headers) at its vaddr
        expr g0    = db::seg[0];
        expr phoff = layout::ehdr_size[];
        expr phva  = g0.vaddr - g0.foff + phoff;
        expr phsz  = nph * layout::phent_size[];
        put_phdr[m, 0, 6, 4, phoff, phva, phva, phsz, phsz, 8];
    };
    if[db::is64 == 1] {
        util::st64[m + 24, db::entry_addr];
        util::st64[m + 32, 64];
        util::st64[m + 40, db::shoff];
        util::st32[m + 48, db::eflags];
        util::st16[m + 52, 64];
        util::st16[m + 54, 56];
        util::st16[m + 56, nph];
        util::st16[m + 58, 64];
        util::st16[m + 60, db::shnum];
        util::st16[m + 62, db::shstrndx];
    } else {
        util::st32[m + 24, db::entry_addr];
        util::st32[m + 28, 52];
        util::st32[m + 32, db::shoff];
        util::st32[m + 36, db::eflags];
        util::st16[m + 40, 52];
        util::st16[m + 42, 32];
        util::st16[m + 44, nph];
        util::st16[m + 46, 40];
        util::st16[m + 48, db::shnum];
        util::st16[m + 50, db::shstrndx];
    };
}

func put_phdr[m: i64, i: i64, kind: i64, flags: i64, off: i64, va: i64, pa: i64, filesz: i64, memsz: i64, align: i64] {
    if[i >= db::nphdr_max] {
        util::die["K020", "too many program headers"];
    };
    if[db::is64 == 1] {
        expr h = m + 64 + i * 56;
        util::st32[h, kind];
        util::st32[h + 4, flags];
        util::st64[h + 8, off];
        util::st64[h + 16, va];
        util::st64[h + 24, pa];
        util::st64[h + 32, filesz];
        util::st64[h + 40, memsz];
        util::st64[h + 48, align];
    } else {
        expr h = m + 52 + i * 32;
        util::st32[h, kind];
        util::st32[h + 4, off];
        util::st32[h + 8, va];
        util::st32[h + 12, pa];
        util::st32[h + 16, filesz];
        util::st32[h + 20, memsz];
        util::st32[h + 24, flags];
        util::st32[h + 28, align];
    };
}

// ── contents ────────────────────────────────────────────────────────────

// copy one input section into place and relocate it
func write_sec[m: i64, s: i64] {
    expr sp  = db::sec[s];
    expr osp = db::osec[sp.osec];
    if[sp.kind == 8 || osp.kind == 8 || osp.noload == 1] {
        return;
    };
    expr dst = m + osp.foff + sp.off;
    if[sp.data != 0] {
        util::copy[dst, sp.data, sp.sz];
    };
    reloc::apply[s, dst, osp.va + sp.off];
}

func is_code[o: i64] return[bool] {
    return db::osec[o].cls == layout::CLS_RX;
}

// all of a file's allocated sections; in incremental mode its whole slots
// are cleared first (trap instructions in code)
func write_file[m: i64, fi: i64] {
    if[db::incremental == 1] {
        over[i = 0 until db::nslots[]] {
            expr slp = db::slot[i];
            if[slp.file != fi] {
                continue;
            };
            expr osp = db::osec[slp.osec];
            if[osp.kind == 8 || osp.noload == 1] {
                continue;
            };
            expr at = m + osp.foff + slp.off;
            if[is_code[slp.osec]] {
                util::fill32[at, layout::trap_word[], slp.cap];
            } else {
                util::fill[at, 0, slp.cap];
            };
        };
    };
    expr f = db::file[fi];
    over[i = 1 until f.nsec] {
        expr s  = f.sec0 + i;
        expr sp = db::sec[s];
        if[sp.live == 1 && sp.osec >= 0 && (sp.flags & 2) != 0] {
            write_sec[m, s];
        };
    };
}

// the address (or TLS offset) a .got entry stands for
// the address slot k refers to (a symbol's, or a local symbol's)
func got_target[k: i64] return[i64] {
    expr g = db::got_at[k];
    if[g >= 0] {
        return db::glob_addr[g];
    };
    expr loc = db::got_loc[k];
    return reloc::sym_value[loc >> 32, loc & 4294967295];
}

func got_value[k: i64] return[i64] {
    expr g    = db::got_at[k];
    expr kind = db::got_kind[k];
    if[kind == db::GOT_IREL] {
        return db::glob_addr[g]; // the resolver; IRELATIVE replaces it
    };
    mut a: i64 = 0;
    if[g >= 0] {
        if[kind == db::GOT_ADDR && db::glob[g].plt >= 0] {
            set a = db::plt_addr[db::glob[g].plt];
        } else {
            set a = db::glob_addr[g];
        };
    } else {
        expr loc = db::got_loc[k];
        set a    = reloc::sym_value[loc >> 32, loc & 4294967295];
    };
    if[kind == db::GOT_TPOFF] {
        if[g >= 0 && db::glob[g].dso > 0] {
            return 0; // a dynamic relocation fills it
        };
        return db::tp_off[a];
    };
    if[kind == db::GOT_DTPMOD] {
        // an executable is module 1; a shared library's id, and an
        // imported variable's module, come from dynamic relocations
        if[db::shared == 1 || (g >= 0 && db::glob[g].dso > 0)] {
            return 0;
        };
        return 1;
    };
    if[kind == db::GOT_DTPOFF] {
        if[g >= 0 && db::glob[g].dso > 0] {
            return 0;
        };
        return db::dtp_off[a];
    };
    return a;
}

/*
 * ── writing files on several threads ───────────────────────────────────
 * Every file's sections land in disjoint parts of the output and relocating
 * reads only tables that no longer change, so files are written in parallel:
 * workers take the next file from an atomic counter. A static PIE appends to
 * one list of dynamic relocations, so it is written on one thread.
 */

mut g_out: i64   = 0; // the output map, for the workers
mut g_next: i64  = 0; // address of the shared file counter
const STACK: i64 = 1048576;

func worker[] {
    limit {
        expr k = ops::fetch_add64_relaxed[g_next, 1];
        if[k >= db::nfiles[]] {
            break;
        };
        if[db::file[k].dirty == 1] {
            write_file[g_out, k];
        };
    };
}

func write_files[m: i64] {
    mut nt = db::threads;
    if[db::pie == 1 || db::nfiles[] < 16] {
        set nt = 1;
    };
    set g_out  = m;
    set g_next = util::mem_new[4096];
    util::st64[g_next, 0];
    if[nt <= 1] {
        worker[];
        return;
    };
    // the other threads run the same loop on their own stacks; the kernel
    // clears each block's first word when that thread exits
    expr blocks = util::mem_new[nt * 8];
    expr c      = closure[][] { worker[]; };
    @unsafe {
        expr e = interface::entry_of[c];
        over[i = 1 until nt] {
            expr low = util::mem_new[STACK];
            util::st64[blocks + i * 8, low];
            expr tid = interface::thread_start[low, STACK, e];
            if[tid < 0] {
                util::st64[blocks + i * 8, 0];
            };
        };
        worker[];
        over[i = 1 until nt] {
            expr low = util::ld64[blocks + i * 8];
            if[low != 0] {
                interface::thread_wait_exit[low];
            };
        };
    };
}

func write_got[m: i64] {
    if[db::ngots[] == 0 || db::sec[db::got_sec].osec < 0] {
        return;
    };
    expr sp = db::sec[db::got_sec];
    expr at = m + db::osec[sp.osec].foff + sp.off;
    expr w  = db::ptr_size[];
    over[k = 0 until db::ngots[]] {
        expr v = got_value[k];
        util::stw[at + k * w, v, db::is64];
        if[db::pie == 1] {
            expr slot = reloc::slot_addr[k];
            expr g    = db::got_at[k];
            expr kind = db::got_kind[k];
            // a shared library's own slots; imports get symbolic
            // relocations from dynamic::push_relocs
            expr imported = g >= 0 && db::glob[g].dso > 0;
            if[kind == db::GOT_IREL] {
                db::pie_reloc[slot, db::irelative_type[], v];
            } elif[kind == db::GOT_ADDR && v != 0 && !imported] {
                db::pie_reloc[slot, db::relative_type[], v];
            } elif[kind == db::GOT_DTPMOD && db::shared == 1 && !imported] {
                db::pie_reloc[slot, db::dtpmod_type[], 0]; // this module's id
            } elif[kind == db::GOT_TPOFF && db::shared == 1 && !imported] {
                // initial exec into the library's own TLS (static TLS)
                db::pie_reloc[slot, db::tpoff_type[], db::dtp_off[got_target[k]]];
            };
        };
    };
    write_iplt[m];
}

// a static PIE's .rela.dyn and .dynamic, which glibc's
// _dl_relocate_static_pie reads through _DYNAMIC at startup
func write_dynamic[m: i64] {
    if[db::pie == 0] {
        return;
    };
    if[db::shared == 1] {
        dynamic::push_relocs[];
    };
    expr rs  = db::sec[db::dynrel_sec];
    expr ds  = db::sec[db::dynamic_sec];
    expr rat = m + db::osec[rs.osec].foff + rs.off;
    expr n   = db::dynrels.n;
    if[n * 24 > rs.sz] {
        util::die["K022", "internal: more dynamic relocations than reserved"];
    };
    // RELATIVE first, IRELATIVE last: resolvers may read relocated data
    util::fill[rat, 0, rs.sz];
    mut w: i64 = 0;
    over[pass = 0 until 2] {
        over[i = 0 until n] {
            expr e    = db::dynrels.at + i * 24;
            expr irel = util::ld64[e + 8] == db::irelative_type[];
            if[(pass == 0 && !irel) || (pass == 1 && irel)] {
                util::copy[rat + w * 24, e, 24];
                set w += 1;
            };
        };
    };
    if[db::shared == 1] {
        return; // dynamic::write writes a shared library's .dynamic
    };
    expr dat = m + db::osec[ds.osec].foff + ds.off;
    expr da  = db::sec_addr[db::dynamic_sec];
    util::fill[dat, 0, ds.sz];
    dyn[dat, 0, 7, db::sec_addr[db::dynrel_sec]]; // DT_RELA
    dyn[dat, 1, 8, n * 24];                       // DT_RELASZ
    dyn[dat, 2, 9, 24];                           // DT_RELAENT
    dyn[dat, 3, 1879048187, 134217728];           // DT_FLAGS_1: DF_1_PIE
    dyn[dat, 4, 6, da + 144];                     // DT_SYMTAB: a null symbol
    dyn[dat, 5, 11, 24];                          // DT_SYMENT
    dyn[dat, 6, 5, da + 168];                     // DT_STRTAB: ""
    dyn[dat, 7, 10, 1];                           // DT_STRSZ
    dyn[dat, 8, 0, 0];                            // DT_NULL
}

func dyn[at: i64, i: i64, tag: i64, v: i64] {
    util::st64[at + i * 16, tag];
    util::st64[at + i * 16 + 8, v];
}

// IFUNC stubs (jump through the IRELATIVE .got slot) and .rela.iplt, which
// static glibc's start code applies (__rela_iplt_start .. __rela_iplt_end)
func write_iplt[m: i64] {
    expr np = db::nplts[];
    if[np == 0] {
        return;
    };
    expr ps        = db::sec[db::iplt_sec];
    expr rs        = db::sec[db::irel_sec];
    expr pat       = m + db::osec[ps.osec].foff + ps.off;
    expr rat       = m + db::osec[rs.osec].foff + rs.off;
    mut nirel: i64 = 0;
    over[i = 0 until np] {
        expr g = db::plt_at[i];
        // its slot: IRELATIVE for an IFUNC, GLOB_DAT for a library function
        mut k: i64 = 0;
        expr isdso = db::glob[g].dso > 0;
        if[isdso] {
            set k = db::glob[g].got;
        } else {
            limit[k < db::ngots[] && !(db::got_kind[k] == db::GOT_IREL && db::got_at[k] == g)][k += 1] {};
        };
        expr slot = reloc::slot_addr[k];
        expr p    = db::plt_addr[i];
        expr at   = pat + i * 16;
        if[db::mach == db::M_ARM64] {
            expr pg = ((slot & (0 - 4096)) - (p & (0 - 4096))) >> 12;
            util::st32[at, 2415919120 | ((pg & 3) << 29) | (((pg >> 2) & 524287) << 5)]; // adrp x16
            util::st32[at + 4, 4181721617 | (((slot & 4095) >> 3) << 10)];               // ldr x17, [x16, #lo]
            util::st32[at + 8, 3592356384];                                              // br x17
            util::st32[at + 12, 3573751839];                                             // nop
        } elif[db::mach == db::M_AMD64] {
            util::fill[at, 204, 16];
            util::st8[at, 255];
            util::st8[at + 1, 37]; // jmp *slot(%rip)
            util::st32[at + 2, slot - (p + 6)];
        } elif[db::mach == db::M_RV64] {
            expr v  = slot - p;
            expr hi = ((v + 2048) >> 12) & 1048575;
            expr lo = (v - (((v + 2048) >> 12) << 12)) & 4095;
            util::st32[at, 3607 | (hi << 12)];       // auipc t3
            util::st32[at + 4, 933379 | (lo << 20)]; // ld t3, lo(t3)
            util::st32[at + 8, 918375];              // jalr t1, t3
            util::st32[at + 12, 19];                 // nop
        };
        if[db::is64 == 1 && db::pie == 0 && !isdso] {
            expr r = rat + nirel * 24;
            set nirel += 1;
            util::st64[r, slot];
            mut ty: i64 = 1032; // R_AARCH64_IRELATIVE
            if[db::mach == db::M_AMD64] {
                set ty = 37;
            } elif[db::mach == db::M_RV64] {
                set ty = 58;
            };
            util::st64[r + 8, ty];
            util::st64[r + 16, db::glob_addr[g]];
        };
    };
}

// ── the output file ─────────────────────────────────────────────────────

func open_rw[path: str, create: bool] return[i64] {
    mut o = file::open_options[];
    o.read[true];
    o.write[true];
    if[create] {
        o.create[true];
        o.truncate[true];
        o.permissions[493];
    };
    match file::open_with[path, o] {
        Ok[fd] => { return fd; },
        Err[e] => { return 0 - 1; },
    };
    return 0 - 1;
}

func map_out[fd: i64, n: i64] return[i64] {
    match file::set_len[fd, n] {
        Ok[x] => {},
        Err[e] => { util::die["K021", util::cat["cannot size the output file ", db::out_path]]; },
    };
    expr m = mapping::map_file[fd, 0, n, consts::PROT_READ | consts::PROT_WRITE, true];
    if[m < 0 && m > 0 - 4096] {
        util::die["K021", util::cat["cannot map the output file ", db::out_path]];
    };
    return m;
}

// a full link: everything, into a new file renamed over the output; the temp
// name carries the pid, so two links of one output never share a temp file
func write_full[] {
    expr tmp = util::cat3[db::out_path, ".sigld-tmp.", util::num_str[calls::sys_getpid[]]];
    expr fd  = open_rw[tmp, true];
    if[fd < 0] {
        util::die["K021", util::cat["cannot create the output file ", db::out_path]];
    };
    set util::g_cleanup = tmp;
    expr m              = map_out[fd, db::file_size];
    write_headers[m];
    write_files[m];
    ehhdr::write[m];
    write_got[m];
    write_dynamic[m];
    dynamic::write[m];
    veneer::write[m];
    write_tail[m];
    if[util::slen[db::flat_path] > 0] {
        write_flat[m];
    };
    mapping::unmap[m, db::file_size];
    stat::set_fd_permissions[fd, 493];
    file::close[fd];
    if[util::g_errors > 0] {
        util::quit[1];
    };
    match link::rename[tmp, db::out_path] {
        Ok[x] => {},
        Err[e] => { util::die["K021", util::cat["cannot rename the output into place: ", db::out_path]]; },
    };
    set util::g_cleanup = "";
}

// an incremental relink: the dirty files only; false if the output cannot
// be opened for writing in place (it is running, or gone)
func write_incremental[] return[bool] {
    expr fd = open_rw[db::out_path, false];
    if[fd < 0] {
        return false;
    };
    expr m = map_out[fd, db::file_size];
    write_headers[m];
    write_files[m];
    ehhdr::write[m];
    write_got[m];
    write_dynamic[m];
    dynamic::write[m];
    veneer::write[m];
    write_tail[m];
    if[util::slen[db::flat_path] > 0] {
        write_flat[m];
    };
    mapping::unmap[m, db::file_size];
    file::close[fd];
    if[util::g_errors > 0] {
        util::quit[1];
    };
    return true;
}

// the loaded bytes as one flat image, from the lowest load address (a ROM)
func write_flat[m: i64] {
    mut lo: i64 = 0 - 1;
    mut hi: i64 = 0;
    over[g = 0 until db::nsegs[]] {
        expr gp = db::seg[g];
        if[gp.filesz == 0] {
            continue;
        };
        if[lo < 0 || gp.paddr < lo] {
            set lo = gp.paddr;
        };
        if[gp.paddr + gp.filesz > hi] {
            set hi = gp.paddr + gp.filesz;
        };
    };
    if[lo < 0] {
        set lo = 0;
        set hi = 0;
    };
    expr fd = open_rw[db::flat_path, true];
    if[fd < 0] {
        util::die["K021", util::cat["cannot create ", db::flat_path]];
    };
    expr n = hi - lo;
    if[n > 0] {
        expr f = map_out[fd, n];
        util::fill[f, 0, n];
        over[g = 0 until db::nsegs[]] {
            expr gp = db::seg[g];
            if[gp.filesz > 0] {
                util::copy[f + gp.paddr - lo, m + gp.foff, gp.filesz];
            };
        };
        mapping::unmap[f, n];
    };
    file::close[fd];
}
