/*
 * sigld/ld/db — the link's tables: input files, their sections and symbols,
 * the global symbols, archive members not yet loaded, output sections and
 * (incremental mode) the slots files own inside output sections. Records are
 * flat and indexed by i64 ids; every phase reads and updates them through
 * the pointer accessors here.
 */

use[util];

// ── machines ────────────────────────────────────────────────────────────

const M_NONE: i64  = 0;
const M_AMD64: i64 = 1;
const M_ARM64: i64 = 2;
const M_RV64: i64  = 3;
const M_ARM32: i64 = 4;

// ── records ─────────────────────────────────────────────────────────────

store File {
    mut path:     str; // "lib.a(member.o)" for archive members
    mut map:      i64; // the ELF image
    mut len:      i64;
    mut is64:     i64;
    mut rela:     i64;
    mut mach:     i64;
    mut eflags:   i64;
    mut sec0:     i64; // first section id; section i is sec0 + i
    mut nsec:     i64;
    mut sym0:     i64;
    mut nsym:     i64;
    mut strtab:   i64; // address and end of the symbol names
    mut strend:   i64;
    mut hash:     i64; // content hash (incremental mode)
    mut dirty:    i64; // its bytes must be (re)written
    mut internal: i64; // the linker's own file: COMMON, .got
    mut mtime_s:  i64; // the file's (or its archive's) modification time
    mut mtime_ns: i64;
    mut order:    i64; // link order: its command-line position (a member: its archive's)
}

store Sec {
    mut name:    str;
    mut data:    i64; // address of the contents, 0 for NOBITS
    mut sz:      i64;
    mut align:   i64;
    mut flags:   i64;
    mut kind:    i64; // sh_type
    mut link:    i64;
    mut info:    i64;
    mut entsize: i64;
    mut file:    i64;
    mut idx:     i64; // index inside its file
    mut rel:     i64; // section id of its relocations, -1 none
    mut osec:    i64; // output section, -1 none, -2 discarded
    mut off:     i64; // offset inside the output section
    mut live:    i64;
    mut keep:    i64; // a GC root
    mut dead:    i64; // a duplicate COMDAT group member
    mut msec:    i64; // merged strings: the section holding them (merge.sig), else 0
    mut m0:      i64; // its string map: first entry and count
    mut mn:      i64;
}

store Sym {
    mut name:  str;
    mut value: i64;
    mut sz:    i64;
    mut shndx: i64;
    mut bind:  i64;
    mut stype: i64;
    mut gid:   i64; // its global symbol, -1 for locals
}

store Glob {
    mut name:       str;
    mut hash:       i64;
    mut sec:        i64; // defining section id, -1 absolute or undefined
    mut value:      i64; // offset in sec, or the absolute value
    mut defined:    i64;
    mut weak:       i64; // defined weak
    mut common:     i64;
    mut csize:      i64;
    mut calign:     i64;
    mut strong_ref: i64; // some file references it non-weakly
    mut reffile:    i64; // first referencing file, for messages
    mut deffile:    i64;
    mut stype:      i64;
    mut gsz:        i64;
    mut synth:      i64; // defined by the linker or the script
    mut va:         i64;
    mut got:        i64; // .got slot holding its address, -1 none
    mut gottp:      i64; // .got slot holding its TLS offset, -1 none
    mut gotgd:      i64; // .got pair (module, offset) for general-dynamic TLS, -1 none
    mut plt:        i64; // .iplt stub (an IFUNC or a shared library's function), -1 none
    mut dso:        i64; // defined by shared library dso - 1 (0: not)
    mut copy:       i64; // a library's data object copied into .bss (R_*_COPY); 2: an alias of one
    mut dsoval:     i64; // its value in the library (aliases share it)
    mut dynidx:     i64; // its .dynsym index, 0 none
    mut dynref:     i64; // a shared library input leaves it undefined: an executable exports it
}

// a shared library given as input (dynamic linking)
store Dso {
    mut soname: str;
    mut used:   i64;
}

store Member {
    mut archive:  str;
    mut name:     str;
    mut at:       i64;
    mut len:      i64;
    mut loaded:   i64;
    mut mtime_s:  i64;
    mut mtime_ns: i64;
    mut order:    i64; // its archive's link order
}

store Osec {
    mut name:     str;
    mut kind:     i64;
    mut flags:    i64;
    mut align:    i64;
    mut va:       i64;
    mut lma:      i64;
    mut sz:       i64;
    mut foff:     i64;
    mut cls:      i64; // 0 R, 1 RX, 2 RW, 3 RW NOBITS, 4 not allocated
    mut fixed:    i64; // 1: address given (--section-start)
    mut fixaddr:  i64;
    mut shndx:    i64;
    mut ins:      i64; // first input in g_ins order, count
    mut nins:     i64;
    mut noload:   i64;
    mut region:   i64;
    mut lregion:  i64;
    mut entries:  i64; // script: first entry, count
    mut nentries: i64;
    mut seg:      i64;
}

store Slot {
    mut file:  i64;
    mut osec:  i64;
    mut off:   i64;
    mut cap:   i64;
    mut align: i64;
}

// an ARM long-branch veneer: `ldr pc, [pc, #-4]; .word target`, placed at
// the end of the caller's output section (veneer.sig)
store Veneer {
    mut osec:   i64;
    mut tsec:   i64; // the target: a section and an offset in it (-1: absolute)
    mut target: i64;
    mut sec:    i64;
    mut off:    i64;
}

store Seg {
    mut kind:   i64;
    mut flags:  i64;
    mut foff:   i64;
    mut vaddr:  i64;
    mut paddr:  i64;
    mut filesz: i64;
    mut memsz:  i64;
    mut align:  i64;
}

// ── tables ──────────────────────────────────────────────────────────────

mut files   = util::Tab[at = 0, n = 0, cap = 0, esz = sizeof(File) as i64];
mut secs    = util::Tab[at = 0, n = 0, cap = 0, esz = sizeof(Sec) as i64];
mut syms    = util::Tab[at = 0, n = 0, cap = 0, esz = sizeof(Sym) as i64];
mut globs   = util::Tab[at = 0, n = 0, cap = 0, esz = sizeof(Glob) as i64];
mut members = util::Tab[at = 0, n = 0, cap = 0, esz = sizeof(Member) as i64];
mut osecs   = util::Tab[at = 0, n = 0, cap = 0, esz = sizeof(Osec) as i64];
mut slots   = util::Tab[at = 0, n = 0, cap = 0, esz = sizeof(Slot) as i64];
mut segs    = util::Tab[at = 0, n = 0, cap = 0, esz = sizeof(Seg) as i64];
mut veneers = util::Tab[at = 0, n = 0, cap = 0, esz = sizeof(Veneer) as i64];
// input sections in output order (section ids), grouped by output section
mut ins = util::Tab[at = 0, n = 0, cap = 0, esz = 8];
// .got slots in order: kind (GOT_ADDR, GOT_TPOFF, GOT_IREL), global id or
// -1, and for a local symbol (file << 32) | symbol index
mut gots = util::Tab[at = 0, n = 0, cap = 0, esz = 24];
// IFUNCs reached through .iplt stubs, in order (global ids)
mut plts = util::Tab[at = 0, n = 0, cap = 0, esz = 8];

const GOT_ADDR: i64  = 0;
const GOT_TPOFF: i64 = 1;
const GOT_IREL: i64  = 2;
// general-dynamic TLS: a pair of slots, the module id then the offset in
// the module's TLS block (__tls_get_addr's argument)
const GOT_DTPMOD: i64 = 3;
const GOT_DTPOFF: i64 = 4;

func file[i: i64] return[ptr[File]] {
    @unsafe { return bitcast[files.at + i * files.esz, ptr[File]]; };
}

func sec[i: i64] return[ptr[Sec]] {
    @unsafe { return bitcast[secs.at + i * secs.esz, ptr[Sec]]; };
}

func symp[i: i64] return[ptr[Sym]] {
    @unsafe { return bitcast[syms.at + i * syms.esz, ptr[Sym]]; };
}

func glob[i: i64] return[ptr[Glob]] {
    @unsafe { return bitcast[globs.at + i * globs.esz, ptr[Glob]]; };
}

func member[i: i64] return[ptr[Member]] {
    @unsafe { return bitcast[members.at + i * members.esz, ptr[Member]]; };
}

func osec[i: i64] return[ptr[Osec]] {
    @unsafe { return bitcast[osecs.at + i * osecs.esz, ptr[Osec]]; };
}

func slot[i: i64] return[ptr[Slot]] {
    @unsafe { return bitcast[slots.at + i * slots.esz, ptr[Slot]]; };
}

func seg[i: i64] return[ptr[Seg]] {
    @unsafe { return bitcast[segs.at + i * segs.esz, ptr[Seg]]; };
}

func veneer[i: i64] return[ptr[Veneer]] {
    @unsafe { return bitcast[veneers.at + i * veneers.esz, ptr[Veneer]]; };
}

func veneer_find[o: i64, tsec: i64, target: i64] return[i64] {
    over[i = 0 until veneers.n] {
        expr vp = veneer[i];
        if[vp.osec == o && vp.tsec == tsec && vp.target == target] {
            return i;
        };
    };
    return 0 - 1;
}

// where veneer i jumps
func veneer_dest[i: i64] return[i64] {
    expr vp = veneer[i];
    if[vp.tsec < 0] {
        return vp.target;
    };
    return sec_addr[vp.tsec] + vp.target;
}

func veneer_addr[i: i64] return[i64] {
    expr vp = veneer[i];
    return sec_addr[vp.sec] + vp.off;
}

func nfiles[] return[i64] { return files.n; }
func nsecs[] return[i64] { return secs.n; }
func nglobs[] return[i64] { return globs.n; }
func nosecs[] return[i64] { return osecs.n; }
func nslots[] return[i64] { return slots.n; }
func nsegs[] return[i64] { return segs.n; }
func ngots[] return[i64] { return gots.n; }

func add_file[] return[i64] { return util::tab_add[addr[files]]; }
func add_sec[] return[i64] { return util::tab_add[addr[secs]]; }
func add_sym[] return[i64] { return util::tab_add[addr[syms]]; }
func add_member[] return[i64] { return util::tab_add[addr[members]]; }
func add_slot[] return[i64] { return util::tab_add[addr[slots]]; }
func add_seg[] return[i64] { return util::tab_add[addr[segs]]; }

func ins_at[i: i64] return[i64] {
    return util::ld64[ins.at + i * 8];
}

func ins_push[v: i64] {
    expr i = util::tab_add[addr[ins]];
    util::st64[ins.at + i * 8, v];
}

func got_kind[i: i64] return[i64] {
    return util::ld64[gots.at + i * 24];
}

func got_at[i: i64] return[i64] {
    return util::ld64[gots.at + i * 24 + 8];
}

func got_loc[i: i64] return[i64] {
    return util::ld64[gots.at + i * 24 + 16];
}

func got_push[kind: i64, g: i64, loc: i64] return[i64] {
    expr i = util::tab_add[addr[gots]];
    util::st64[gots.at + i * 24, kind];
    util::st64[gots.at + i * 24 + 8, g];
    util::st64[gots.at + i * 24 + 16, loc];
    if[g >= 0] {
        if[kind == GOT_TPOFF] {
            set glob[g].gottp = i;
        } elif[kind == GOT_DTPMOD] {
            set glob[g].gotgd = i;
        } elif[kind == GOT_ADDR] {
            set glob[g].got = i;
        };
    };
    return i;
}

// the slot of a local symbol's entry, -1 if none
func got_find_local[kind: i64, loc: i64] return[i64] {
    over[i = 0 until gots.n] {
        if[got_loc[i] == loc && got_kind[i] == kind && got_at[i] < 0] {
            return i;
        };
    };
    return 0 - 1;
}

func nplts[] return[i64] { return plts.n; }

func plt_at[i: i64] return[i64] {
    return util::ld64[plts.at + i * 8];
}

func plt_push[g: i64] return[i64] {
    expr i = util::tab_add[addr[plts]];
    util::st64[plts.at + i * 8, g];
    set glob[g].plt = i;
    return i;
}

func reset_layout[] {
    set osecs.n = 0;
    set slots.n = 0;
    set segs.n  = 0;
    set ins.n   = 0;
}

// ── the global symbol table: open addressing over (hash, id) ───────────

mut ht_at: i64  = 0; // 16-byte slots: hash, id + 1 (0 empty)
mut ht_cap: i64 = 0;

func ht_grow[] {
    expr old  = ht_at;
    expr ocap = ht_cap;
    mut nc    = ht_cap * 2;
    if[nc < 4096] {
        set nc = 4096;
    };
    set ht_at  = util::mem_new[nc * 16];
    set ht_cap = nc;
    over[i = 0 until ocap] {
        expr id1 = util::ld64[old + i * 16 + 8];
        if[id1 != 0] {
            ht_put[util::ld64[old + i * 16], id1];
        };
    };
}

func ht_put[h: i64, id1: i64] {
    mut i = h & (ht_cap - 1);
    limit[util::ld64[ht_at + i * 16 + 8] != 0][i = (i + 1) & (ht_cap - 1)] {};
    util::st64[ht_at + i * 16, h];
    util::st64[ht_at + i * 16 + 8, id1];
}

// the global named s, or -1
func glob_find[s: str] return[i64] {
    if[ht_cap == 0] {
        return 0 - 1;
    };
    expr h = util::hash_str[s];
    mut i  = h & (ht_cap - 1);
    limit {
        expr id1 = util::ld64[ht_at + i * 16 + 8];
        if[id1 == 0] {
            return 0 - 1;
        };
        if[util::ld64[ht_at + i * 16] == h && util::seq[glob[id1 - 1].name, s]] {
            return id1 - 1;
        };
        set i = (i + 1) & (ht_cap - 1);
    };
    return 0 - 1;
}

// the global named s, added (undefined) when new
func glob_get[s: str] return[i64] {
    expr f = glob_find[s];
    if[f >= 0] {
        return f;
    };
    if[(globs.n + 1) * 2 > ht_cap] {
        ht_grow[];
    };
    expr g        = util::tab_add[addr[globs]];
    expr p        = glob[g];
    set p.name    = util::sview[util::str_addr[s], util::slen[s]];
    set p.hash    = util::hash_str[s];
    set p.sec     = 0 - 1;
    set p.got     = 0 - 1;
    set p.gottp   = 0 - 1;
    set p.gotgd   = 0 - 1;
    set p.plt     = 0 - 1;
    set p.reffile = 0 - 1;
    set p.deffile = 0 - 1;
    ht_put[p.hash, g + 1];
    return g;
}

// ── link-wide settings ──────────────────────────────────────────────────

mut mach: i64        = 0;
mut is64: i64        = 1;
mut rela: i64        = 1;
mut eflags: i64      = 0;
mut emachine: i64    = 0;
mut out_path: str    = "a.out";
mut entry_name: str  = "";
mut entry_given: i64 = 0;
mut entry_addr: i64  = 0;
mut gc: i64          = 0;
mut incremental: i64 = 1;
mut verbose: i64     = 0;
mut threads: i64     = 4; // --threads N (1: none)
mut timing: i64      = 0;
mut scripted: i64    = 0;
mut flat_path: str   = "";
mut page: i64        = 4096;
mut image_base: i64  = 4194304;
mut got_osec: i64    = 0 - 1;
mut got_sec: i64     = 0 - 1;
mut dsos             = util::Tab[at = 0, n = 0, cap = 0, esz = sizeof(Dso) as i64];
mut dynamic: i64     = 0;  // shared libraries are linked: a dynamic executable
mut interp: str      = ""; // its program interpreter (--dynamic-linker)
mut runpath: str     = ""; // runtime shared-library search path (DT_RUNPATH)
mut interp_sec: i64  = 0 - 1;
mut dynsym_sec: i64  = 0 - 1;
mut dynstr_sec: i64  = 0 - 1;
mut hash_sec: i64    = 0 - 1;
mut ehhdr_sec: i64   = 0 - 1; // .eh_frame_hdr (ld/ehhdr)
// imports and copies in .dynsym order (global ids; index 0 is the null symbol)
mut dynsyms          = util::Tab[at = 0, n = 0, cap = 0, esz = 8];
mut pie: i64         = 0;     // -static-pie: ET_DYN that relocates itself
mut shared: i64      = 0;     // -shared: a shared library (pie and dynamic are set too)
mut soname: str      = "";    // its DT_SONAME (-soname)
mut nsymrels: i64    = 0;     // -shared: absolute words naming library data (symbolic relocations)
mut dynrel_sec: i64  = 0 - 1; // .rela.dyn (static PIE)
mut dynamic_sec: i64 = 0 - 1; // .dynamic (static PIE)
mut npie_relocs: i64 = 0;     // .rela.dyn entries reserved
// .rela.dyn entries as they are written: offset, type, addend
mut dynrels       = util::Tab[at = 0, n = 0, cap = 0, esz = 24];
mut iplt_sec: i64 = 0 - 1; // IFUNC stubs
mut irel_sec: i64 = 0 - 1; // their IRELATIVE relocations (.rela.iplt)
// the TLS template: start address, sizes, alignment (layout.tls_bounds)
mut tls_start: i64     = 0;
mut tls_filesz: i64    = 0;
mut tls_memsz: i64     = 0;
mut tls_align: i64     = 1;
mut internal_file: i64 = 0 - 1;
mut hdr_size: i64      = 0;
mut alloc_end: i64     = 0; // file offset where the allocated part ends
mut file_size: i64     = 0;
mut shoff: i64         = 0;
mut shnum: i64         = 0;
mut shstrndx: i64      = 0;
mut symtab_off: i64    = 0;
mut symtab_sz: i64     = 0;
mut symtab_locals: i64 = 0;
mut strtab_off: i64    = 0;
mut strtab_sz: i64     = 0;
mut shstr_off: i64     = 0;
mut shstr_sz: i64      = 0;
mut nphdr_max: i64     = 10;

// --section-start NAME=ADDR
mut secstart = util::Tab[at = 0, n = 0, cap = 0, esz = 24];

func ptr_size[] return[i64] {
    if[is64 == 1] {
        return 8;
    };
    return 4;
}

func machine_name[m: i64] return[str] {
    if[m == M_AMD64] {
        return "amd64";
    };
    if[m == M_ARM64] {
        return "arm64";
    };
    if[m == M_RV64] {
        return "rv64";
    };
    if[m == M_ARM32] {
        return "arm32";
    };
    return "unknown";
}

// the address of section s in the output (0 if it is not placed)
func sec_addr[s: i64] return[i64] {
    expr p = sec[s];
    if[p.osec < 0] {
        return 0;
    };
    return osec[p.osec].va + p.off;
}

// the thread-pointer offset of a TLS address (static TLS, local exec):
// arm64 leaves a 16-byte TCB before the block, rv64 points at the block,
// amd64 points just past it
func tp_off[a: i64] return[i64] {
    expr o = a - tls_start;
    if[mach == M_ARM64] {
        expr tcb: i64 = 16;
        if[tls_align > 16] {
            return o + tls_align;
        };
        return o + tcb;
    };
    if[mach == M_AMD64] {
        return o - util::align_up[tls_memsz, tls_align];
    };
    if[mach == M_ARM32] {
        return o + util::align_up[8, tls_align];
    };
    return o;
}

func dso[i: i64] return[ptr[Dso]] {
    @unsafe { return bitcast[dsos.at + i * dsos.esz, ptr[Dso]]; };
}

func glob_dat_type[] return[i64] {
    if[mach == M_AMD64] {
        return 6;
    };
    if[mach == M_RV64] {
        return 2; // R_RISCV_64 against the symbol
    };
    return 1025; // R_AARCH64_GLOB_DAT
}

func copy_type[] return[i64] {
    if[mach == M_AMD64] {
        return 5;
    };
    if[mach == M_RV64] {
        return 4;
    };
    return 1024;
}

// musl's libc.so is its own program interpreter, /lib/ld-musl-<arch>.so.1:
// DT_SONAME "libc.so" upstream, "libc.musl-<arch>.so.1" on Alpine (glibc's
// is libc.so.6)
func linked_musl[] return[bool] {
    over[i = 0 until dsos.n] {
        if[util::seq[dso[i].soname, "libc.so"] || util::starts[dso[i].soname, "libc.musl-"]] {
            return true;
        };
    };
    return false;
}

func default_interp[] return[str] {
    if[linked_musl[]] {
        if[mach == M_AMD64] {
            return "/lib/ld-musl-x86_64.so.1";
        };
        if[mach == M_RV64] {
            return "/lib/ld-musl-riscv64.so.1";
        };
        return "/lib/ld-musl-aarch64.so.1";
    };
    if[mach == M_AMD64] {
        return "/lib64/ld-linux-x86-64.so.2";
    };
    if[mach == M_RV64] {
        return "/lib/ld-linux-riscv64-lp64d.so.1";
    };
    return "/lib/ld-linux-aarch64.so.1";
}

// dynamic relocations for TLS: a module id, an offset in the module's
// block, an offset from the thread pointer (initial exec)
func dtpmod_type[] return[i64] {
    if[mach == M_AMD64] {
        return 16;
    };
    if[mach == M_RV64] {
        return 7;
    };
    return 1028; // R_AARCH64_TLS_DTPMOD
}

func dtpoff_type[] return[i64] {
    if[mach == M_AMD64] {
        return 17;
    };
    if[mach == M_RV64] {
        return 9;
    };
    return 1029; // R_AARCH64_TLS_DTPREL
}

func tpoff_type[] return[i64] {
    if[mach == M_AMD64] {
        return 18;
    };
    if[mach == M_RV64] {
        return 11;
    };
    return 1030; // R_AARCH64_TLS_TPREL
}

// a variable's offset in its module's TLS block, as __tls_get_addr takes
// it (RISC-V biases the dtv pointers by 0x800)
func dtp_off[a: i64] return[i64] {
    if[mach == M_RV64] {
        return a - tls_start - 2048;
    };
    return a - tls_start;
}

func relative_type[] return[i64] {
    if[mach == M_AMD64] {
        return 8;
    };
    if[mach == M_RV64] {
        return 3;
    };
    return 1027; // R_AARCH64_RELATIVE
}

func irelative_type[] return[i64] {
    if[mach == M_AMD64] {
        return 37;
    };
    if[mach == M_RV64] {
        return 58;
    };
    return 1032;
}

// a static PIE: one more dynamic relocation (the address a word at off
// must hold, plus the load base)
func pie_reloc[off: i64, ty: i64, addend: i64] {
    expr i = util::tab_add[addr[dynrels]];
    util::st64[dynrels.at + i * 24, off];
    util::st64[dynrels.at + i * 24 + 8, ty];
    util::st64[dynrels.at + i * 24 + 16, addend];
}

func plt_addr[i: i64] return[i64] {
    return sec_addr[iplt_sec] + i * 16;
}

// the address of a global
func glob_addr[g: i64] return[i64] {
    expr p = glob[g];
    if[p.synth == 1] {
        return p.va;
    };
    if[p.sec < 0] {
        return p.value;
    };
    return sec_addr[p.sec] + p.value;
}
