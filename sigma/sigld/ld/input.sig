/*
 * sigld/ld/input — reading the inputs: ELF relocatable objects (ELF32 and
 * ELF64, little-endian) and ar archives, and symbol resolution. Inputs are
 * mapped, never copied; sections and symbols are normalized into db's tables.
 *
 * Resolution rules: a strong definition beats a weak one, which beats a
 * COMMON, which beats nothing; two strong definitions are K001. Archive
 * members are loaded while some strong reference is undefined and a member
 * defines it (all archives act as one group). Duplicate COMDAT groups keep
 * the first.
 */

use[std::platform::linux::consts];
use[std::platform::virtual_memory::mapping];
use[std::fs::file];
use[std::fs::stat];
use[std::collections::stringmap];
use[std::comp::zlib];
use[util];
use[db];

const SHT_PROGBITS: i64      = 1;
const SHT_SYMTAB: i64        = 2;
const SHT_STRTAB: i64        = 3;
const SHT_RELA: i64          = 4;
const SHT_NOTE: i64          = 7;
const SHT_NOBITS: i64        = 8;
const SHT_REL: i64           = 9;
const SHT_INIT_ARRAY: i64    = 14;
const SHT_FINI_ARRAY: i64    = 15;
const SHT_PREINIT_ARRAY: i64 = 16;
const SHT_GROUP: i64         = 17;
const SHT_ARM_EXIDX: i64     = 1879048193; // 0x70000001 (also x86-64 .eh_frame)

const SHF_WRITE: i64 = 1;
const SHF_ALLOC: i64 = 2;
const SHF_EXEC: i64  = 4;
const SHF_TLS: i64   = 1024;

const SHN_UNDEF: i64  = 0;
const SHN_ABS: i64    = 65521;
const SHN_COMMON: i64 = 65522;
const SHN_XINDEX: i64 = 65535;

const STB_LOCAL: i64  = 0;
const STB_GLOBAL: i64 = 1;
const STB_WEAK: i64   = 2;

const STT_SECTION: i64 = 3;
const STT_FILE: i64    = 4;
const STT_TLS: i64     = 6;

mut lazy           = stringmap::stringmap[slots = 0, cap = 0, len = 0];
mut groups         = stringmap::stringmap[slots = 0, cap = 0, len = 0];
mut g_inputs: i64  = 0;
mut g_members: i64 = 0; // archive members loaded so far (their link order within the archive)

// link order keys: inputs in command-line order, an archive's members at
// the archive's place (as GNU ld lays them out: crtend.o after -lc's
// members, so its .eh_frame terminator ends the section)
const ORDER_SHIFT: i64    = 24;
const ORDER_INTERNAL: i64 = 4611686018427387904; // the linker's own file: last
mut g_want_shared: i64    = 0;                   // -dynamic: link shared libraries named by scripts
mut g_mtime_s: i64        = 0;                   // of the file map_path mapped last
mut g_mtime_ns: i64       = 0;

// ── mapping files ───────────────────────────────────────────────────────

// map a whole file read-only; its address, and its length through *len
func map_path[path: str, len: noescape ptr[i64]] return[i64] {
    match file::open[path, consts::O_RDONLY] {
        Err[e] => {
            util::die2["K010", util::cat["cannot open input file ", path], "check the path and the -L directories"];
        },
        Ok[fd] => {
            mut n: i64 = 0;
            match stat::fd_metadata[fd] {
                Ok[m] => {
                    set n          = m.len;
                    set g_mtime_s  = m.modified_secs;
                    set g_mtime_ns = m.modified_nanos;
                },
                Err[e] => { util::die["K010", util::cat["cannot read input file ", path]]; },
            };
            set deref[len] = n;
            if[n == 0] {
                file::close[fd];
                return 0;
            };
            expr p = mapping::map_file[fd, 0, n, consts::PROT_READ, false];
            file::close[fd];
            if[p < 0 && p > 0 - 4096] {
                util::die["K010", util::cat["cannot map input file ", path]];
            };
            return p;
        },
    };
    return 0;
}

func is_elf[p: i64, n: i64] return[bool] {
    return n >= 52 && util::ld32[p] == 1179403647; // "\x7fELF"
}

func is_archive[p: i64, n: i64] return[bool] {
    return n >= 8 && util::ld64[p] == 738142165265366049; // "!<arch>\n"
}

// one command-line input (object or archive)
func add_input[path: str] {
    mut n: i64 = 0;
    expr p     = map_path[path, addr[n]];
    set g_inputs += 1;
    if[is_archive[p, n]] {
        add_archive[path, p, n];
        return;
    };
    if[n >= 4 && n < 52 && util::ld32[p] == 1179403647] {
        util::die["K012", util::cat["truncated object (shorter than an ELF header): ", path]];
    };
    if[!is_elf[p, n]] {
        if[add_text_script[path, p, n]] {
            return;
        };
        util::die2[
            "K011",
            util::cat[
                "not an ELF object or archive: ",
                path,
            ],
            "sigld links relocatable ELF objects (.o) and ar archives (.a)",
        ];
    };
    if[util::ld16[p + 16] == 3] {
        add_shared[path, p, n];
        return;
    };
    expr fi                   = add_object[path, p, n];
    set db::file[fi].mtime_s  = g_mtime_s;
    set db::file[fi].mtime_ns = g_mtime_ns;
}

// a GNU ld text input such as glibc's libm.a: GROUP ( a.a b.a AS_NEEDED ( c ) )
// or INPUT ( ... ); the files it names are inputs too. False if p is not one.
func add_text_script[path: str, p: i64, n: i64] return[bool] {
    mut i: i64 = 0;
    mut found  = false;
    limit[i < n] {
        expr c = util::ld8[p + i];
        if[c == 47 && i + 1 < n && util::ld8[p + i + 1] == 42] {
            set i += 2;
            limit[i + 1 < n && !(util::ld8[p + i] == 42 && util::ld8[p + i + 1] == 47)][i += 1] {};
            set i += 2;
            continue;
        };
        if[c == 32 || c == 9 || c == 10 || c == 13 || c == 40 || c == 41] {
            set i += 1;
            continue;
        };
        if[c == 0 || c > 126] {
            return false;
        };
        mut e = i;
        limit[e < n && util::ld8[p + e] > 32 && util::ld8[p + e] != 40 && util::ld8[p + e] != 41][e += 1] {};
        expr w = util::sview[p + i, e - i];
        if[util::seq[w, "GROUP"] || util::seq[w, "INPUT"] || util::seq[w, "AS_NEEDED"]] {
            set found = true;
        } elif[util::seq[w, "OUTPUT_FORMAT"] || util::seq[w, "SEARCH_DIR"]] {
            // skip its ( ... )
            limit[e < n && util::ld8[p + e] != 41][e += 1] {};
        } elif[!found] {
            return false;
        } elif[(util::ends[w, ".so"] || util::contains[w, ".so."]) && g_want_shared == 0] {
            // shared libraries: not linked statically
        } else {
            expr f = util::keep[w];
            if[util::starts[f, "/"] && !stat::exists[f]] {
                // a path inside a cross toolchain's sysroot: beside the script
                add_input[util::cat3[util::dir_of[path], "/", util::basename_of[f]]];
            } elif[util::starts[f, "/"]] {
                add_input[f];
            } else {
                add_input[util::cat3[util::dir_of[path], "/", f]];
            };
        };
        set i = e;
    };
    return found;
}

// ── shared libraries ────────────────────────────────────────────────────

// a shared library: its dynamic symbols define globals that no object
// defines; its soname becomes a DT_NEEDED entry if anything is used
func add_shared[path: str, p: i64, n: i64] {
    if[util::ld8[p + 4] != 2] {
        util::die["K011", util::cat["32-bit shared libraries are not supported: ", path]];
    };
    expr em = util::ld16[p + 18];
    if[db::mach == db::M_NONE] {
        set db::mach     = machine_of[em];
        set db::emachine = em;
        set db::is64     = 1;
    };
    set db::dynamic = 1;
    expr di         = util::tab_add[addr[db::dsos]];
    set db::dso[di].soname = util::sview[
        util::str_addr[util::basename_of[path]],
        util::slen[util::basename_of[path]],
    ];
    expr shoff      = util::ld64[p + 40];
    expr shnum      = util::ld16[p + 60];
    mut dsym: i64   = 0;
    mut dsz: i64    = 0;
    mut dstr: i64   = 0;
    mut dstrsz: i64 = 0;
    mut dyn: i64    = 0;
    mut dynsz: i64  = 0;
    mut versym: i64 = 0;
    over[i = 0 until shnum] {
        expr sh = p + shoff + i * 64;
        expr k  = util::ld32[sh + 4];
        if[k == 11] { // SHT_DYNSYM
            set dsym   = p + util::ld64[sh + 24];
            set dsz    = util::ld64[sh + 32];
            expr ssh   = p + shoff + util::ld32[sh + 40] * 64;
            set dstr   = p + util::ld64[ssh + 24];
            set dstrsz = util::ld64[ssh + 32];
        } elif[k == 6] { // SHT_DYNAMIC
            set dyn   = p + util::ld64[sh + 24];
            set dynsz = util::ld64[sh + 32];
        } elif[k == 1879048191] { // SHT_GNU_versym
            set versym = p + util::ld64[sh + 24];
        };
    };
    // DT_SONAME
    mut q: i64 = 0;
    limit[q + 16 <= dynsz][q += 16] {
        if[util::ld64[dyn + q] == 14 && dstr != 0] {
            expr nm                = util::cstr_at[dstr + util::ld64[dyn + q + 8], dstr + dstrsz];
            set db::dso[di].soname = nm;
        };
    };
    expr ns = dsz / 24;
    over[j = 1 until ns] {
        expr s     = dsym + j * 24;
        expr info  = util::ld8[s + 4];
        expr bind  = info >> 4;
        expr shndx = util::ld16[s + 6];
        if[(bind == STB_GLOBAL || bind == STB_WEAK) && shndx == SHN_UNDEF && util::ld32[s] != 0] {
            // the library imports it: an executable that defines it exports it
            // (libsig.so's runtime calls resolve to the program's runtime)
            set db::glob[db::glob_get[util::cstr_at[dstr + util::ld32[s], dstr + dstrsz]]].dynref = 1;
            continue;
        };
        if[(bind != STB_GLOBAL && bind != STB_WEAK) || shndx == SHN_UNDEF] {
            continue;
        };
        if[versym != 0 && (util::ld16[versym + j * 2] & 32768) != 0] {
            continue; // a hidden (non-default) version
        };
        expr nm = util::cstr_at[dstr + util::ld32[s], dstr + dstrsz];
        expr g  = db::glob_get[nm];
        expr gp = db::glob[g];
        if[gp.defined == 1 || gp.common == 1] {
            continue;
        };
        set gp.defined = 1;
        set gp.dso     = di + 1;
        set gp.sec     = 0 - 1;
        set gp.value   = 0;
        set gp.stype   = info & 15;
        set gp.gsz     = util::ld64[s + 16];
        set gp.dsoval  = util::ld64[s + 8];
        set gp.weak    = 1; // an object's definition wins
    };
}

// ── archives ────────────────────────────────────────────────────────────

func dec_at[a: i64, n: i64] return[i64] {
    mut v: i64 = 0;
    over[i = 0 until n] {
        expr c = util::ld8[a + i];
        if[c >= 48 && c <= 57] {
            set v = v * 10 + (c - 48);
        };
    };
    return v;
}

func add_archive[path: str, p: i64, n: i64] {
    mut off: i64       = 8;
    mut longnames: i64 = 0;
    mut longend: i64   = 0;
    limit[off + 60 <= n] {
        expr h    = p + off;
        expr sz   = dec_at[h + 48, 10];
        expr data = h + 60;
        if[off + 60 + sz > n] {
            util::die["K012", util::cat["truncated archive member in ", path]];
        };
        expr c0       = util::ld8[h];
        expr c1       = util::ld8[h + 1];
        mut name: str = "";
        if[c0 == 47 && c1 == 47] {
            set longnames = data;
            set longend   = data + sz;
        } elif[c0 == 47 && c1 >= 48 && c1 <= 57] {
            expr lo = longnames + dec_at[h + 1, 15];
            mut e   = lo;
            limit[e < longend && util::ld8[e] != 47 && util::ld8[e] != 10][e += 1] {};
            set name = util::sview[lo, e - lo];
        } elif[c0 != 47] {
            mut e: i64 = 0;
            limit[e < 16 && util::ld8[h + e] != 47 && util::ld8[h + e] != 32][e += 1] {};
            set name = util::sview[h, e];
        };
        if[util::slen[name] > 0 && is_elf[data, sz]] {
            expr m          = db::add_member[];
            expr mp         = db::member[m];
            set mp.archive  = util::sview[util::str_addr[path], util::slen[path]];
            set mp.name     = name;
            set mp.at       = data;
            set mp.len      = sz;
            set mp.mtime_s  = g_mtime_s;
            set mp.mtime_ns = g_mtime_ns;
            set mp.order    = g_inputs << ORDER_SHIFT;
            index_member[m];
        };
        set off = off + 60 + sz + (sz & 1);
    };
}

func member_bad[mp: ptr[db::Member], what: str] {
    util::die[
        "K012",
        util::cat3[
            "malformed archive member ",
            mp.name,
            util::cat3[" in ", mp.archive, util::cat[": ", what]],
        ],
    ];
}

// note what a member defines, so an undefined reference can load it
func index_member[m: i64] {
    expr mp   = db::member[m];
    expr p    = mp.at;
    expr mlen = mp.len;
    if[mlen < 64] {
        member_bad[mp, "shorter than an ELF header"];
    };
    expr e64       = util::ld8[p + 4] == 2;
    mut shoff: i64 = 0;
    mut shnum: i64 = 0;
    mut shent: i64 = 40;
    if[e64] {
        set shoff = util::ld64[p + 40];
        set shnum = util::ld16[p + 60];
        set shent = 64;
    } else {
        set shoff = util::ld32[p + 32];
        set shnum = util::ld16[p + 48];
    };
    if[!in_file[shoff, shnum * shent, mlen]] {
        member_bad[mp, "section table beyond the end of the member"];
    };
    over[i = 0 until shnum] {
        expr sh = p + shoff + i * shent;
        if[util::ld32[sh + 4] == SHT_SYMTAB] {
            mut off: i64  = 0;
            mut sz: i64   = 0;
            mut link: i64 = 0;
            mut ent: i64  = 16;
            if[e64] {
                set off  = util::ld64[sh + 24];
                set sz   = util::ld64[sh + 32];
                set link = util::ld32[sh + 40];
                set ent  = 24;
            } else {
                set off  = util::ld32[sh + 16];
                set sz   = util::ld32[sh + 20];
                set link = util::ld32[sh + 24];
            };
            if[link <= 0 || link >= shnum || !in_file[off, sz, mlen]] {
                member_bad[mp, "bad symbol table"];
            };
            expr strsh      = p + shoff + link * shent;
            mut stroff: i64 = 0;
            mut strsz: i64  = 0;
            if[e64] {
                set stroff = util::ld64[strsh + 24];
                set strsz  = util::ld64[strsh + 32];
            } else {
                set stroff = util::ld32[strsh + 16];
                set strsz  = util::ld32[strsh + 20];
            };
            if[!in_file[stroff, strsz, mlen]] {
                member_bad[mp, "string table beyond the end of the member"];
            };
            expr nsym = sz / ent;
            over[j = 1 until nsym] {
                expr s         = p + off + j * ent;
                mut info: i64  = 0;
                mut shndx: i64 = 0;
                if[e64] {
                    set info  = util::ld8[s + 4];
                    set shndx = util::ld16[s + 6];
                } else {
                    set info  = util::ld8[s + 12];
                    set shndx = util::ld16[s + 14];
                };
                expr bind = info >> 4;
                if[(bind == STB_GLOBAL || bind == STB_WEAK) && shndx != SHN_UNDEF] {
                    expr nm = util::cstr_at[p + stroff + util::ld32[s], p + stroff + strsz];
                    if[lazy.get_or[nm, 0 - 1] < 0] {
                        lazy.put[nm, m];
                    };
                };
            };
        };
    };
}

// load archive members until no strong undefined reference has one
func load_members[] {
    mut changed = true;
    limit[changed] {
        set changed = false;
        mut g: i64  = 0;
        limit[g < db::nglobs[]][g += 1] {
            expr gp = db::glob[g];
            if[gp.defined == 0 && gp.common == 0 && gp.strong_ref == 1] {
                expr m = lazy.get_or[gp.name, 0 - 1];
                if[m >= 0 && db::member[m].loaded == 0] {
                    expr mp       = db::member[m];
                    set mp.loaded = 1;
                    expr fi = add_object[
                        util::cat3[
                            mp.archive,
                            util::cat["(", mp.name],
                            ")",
                        ],
                        mp.at,
                        mp.len,
                    ];
                    set db::file[fi].mtime_s  = mp.mtime_s;
                    set db::file[fi].mtime_ns = mp.mtime_ns;
                    set g_members += 1;
                    set db::file[fi].order = mp.order + g_members;
                    set changed            = true;
                };
            };
        };
    };
}

// ── objects ─────────────────────────────────────────────────────────────

func machine_of[em: i64] return[i64] {
    if[em == 62] {
        return db::M_AMD64;
    };
    if[em == 183] {
        return db::M_ARM64;
    };
    if[em == 243] {
        return db::M_RV64;
    };
    if[em == 40] {
        return db::M_ARM32;
    };
    return db::M_NONE;
}

func add_object[path: str, p: i64, n: i64] return[i64] {
    expr fi     = db::add_file[];
    expr f      = db::file[fi];
    set f.path  = util::sview[util::str_addr[path], util::slen[path]];
    set f.order = g_inputs << ORDER_SHIFT;
    set f.map   = p;
    set f.len   = n;
    set f.is64  = 0;
    if[n < 52] {
        bad_object[f, "shorter than an ELF header"];
    };
    if[util::ld8[p + 4] == 2] {
        set f.is64 = 1;
        if[n < 64] {
            bad_object[f, "shorter than an ELF header"];
        };
    };
    if[util::ld8[p + 5] != 1] {
        util::die["K011", util::cat["big-endian objects are not supported: ", path]];
    };
    if[util::ld16[p + 16] != 1] {
        util::die2[
            "K011",
            util::cat[
                "not a relocatable object: ",
                path,
            ],
            "sigld links .o files; shared libraries are not supported yet",
        ];
    };
    expr em = util::ld16[p + 18];
    expr m  = machine_of[em];
    if[m == db::M_NONE] {
        util::die["K011", util::cat3["unsupported machine ", util::num_str[em], util::cat[" in ", path]]];
    };
    set f.mach = m;
    if[db::mach == db::M_NONE] {
        set db::mach     = m;
        set db::emachine = em;
        set db::is64     = f.is64;
        if[f.is64 == 1] {
            set db::eflags = util::ld32[p + 48];
        } else {
            set db::eflags = util::ld32[p + 36];
        };
    } elif[db::mach != m] {
        util::die2[
            "K013",
            util::cat3["machine mismatch: ", path, util::cat[" is ", db::machine_name[m]]],
            util::cat["the first input is ", db::machine_name[db::mach]],
        ];
    };
    if[f.is64 == 1] {
        set f.eflags = util::ld32[p + 48];
        parse_sections[fi, util::ld64[p + 40], util::ld16[p + 60], util::ld16[p + 62], 64];
    } else {
        set f.eflags = util::ld32[p + 36];
        parse_sections[fi, util::ld32[p + 32], util::ld16[p + 48], util::ld16[p + 50], 40];
    };
    return fi;
}

// does [off, off + sz) lie inside a file of len bytes? Written so no sum
// can wrap: a crafted header with a huge size must not pass (binutils
// has had many CVEs from exactly this check done as off + sz > len)
func in_file[off: i64, sz: i64, len: i64] return[bool] {
    return off >= 0 && sz >= 0 && off <= len && sz <= len - off;
}

// SHF_COMPRESSED sections (gcc -gz, Alpine's musl crt objects) carry an
// Elf_Chdr; relocations and the output both want the inflated bytes
func inflate_section[f: ptr[db::File], sp: ptr[db::Sec]] {
    mut hdr: i64 = 12;
    mut ty: i64  = util::ld32[sp.data];
    mut raw: i64 = util::ld32[sp.data + 4];
    if[f.is64 == 1] {
        set hdr = 24;
        set raw = util::ld64[sp.data + 8];
    };
    if[sp.sz < hdr] {
        bad_object[f, util::cat["truncated compression header in ", sp.name]];
    };
    if[ty != 1] {
        bad_object[f, util::cat["unsupported compression (not zlib) in ", sp.name]];
    };
    expr dst = util::mem_new[raw + 1];
    @unsafe {
        expr src = view[bitcast[sp.data + hdr, ptr[u8]], sp.sz - hdr];
        mut out  = view[bitcast[dst, ptr[u8]], raw];
        match zlib::decompress[src, out] {
            Ok[n] => {
                if[n != raw] {
                    bad_object[f, util::cat["compressed size mismatch in ", sp.name]];
                };
            },
            Err[_] => { bad_object[f, util::cat["corrupt compressed data in ", sp.name]]; },
        };
    };
    set sp.data  = dst;
    set sp.sz    = raw;
    set sp.flags = sp.flags & ~consts::SHF_COMPRESSED;
}

func bad_object[f: ptr[db::File], what: str] {
    util::die["K012", util::cat3["malformed object ", f.path, util::cat[": ", what]]];
}

func parse_sections[fi: i64, shoff: i64, shnum0: i64, shstrndx: i64, shent: i64] {
    expr f    = db::file[fi];
    expr p    = f.map;
    expr is64 = f.is64;
    mut shnum = shnum0;
    expr flen = f.len;
    // e_shentsize must be the size this reader steps by
    if[util::ld16[p + 46 + 12 * is64] != shent && shnum0 != 0] {
        bad_object[f, "unexpected section header size"];
    };
    if[shnum == 0 && shoff != 0] {
        if[!in_file[shoff, shent, flen]] {
            bad_object[f, "section table beyond the end of the file"];
        };
        set shnum = util::ldw[p + shoff + 20 + 12 * is64, is64];
    };
    if[shnum < 0 || shnum > 16777216 || !in_file[shoff, shnum * shent, flen]] {
        util::die["K012", util::cat["section table beyond the end of ", f.path]];
    };
    if[shnum > 0 && (shstrndx < 0 || shstrndx >= shnum)] {
        bad_object[f, "section name table index out of range"];
    };
    expr strsh       = p + shoff + shstrndx * shent;
    mut shstr: i64   = 0;
    mut shstrsz: i64 = 0;
    if[is64 == 1] {
        set shstr   = p + util::ld64[strsh + 24];
        set shstrsz = util::ld64[strsh + 32];
    } else {
        set shstr   = p + util::ld32[strsh + 16];
        set shstrsz = util::ld32[strsh + 20];
    };
    if[shnum > 0 && !in_file[shstr - p, shstrsz, flen]] {
        bad_object[f, "section name table beyond the end of the file"];
    };
    set f.sec0      = db::nsecs[];
    set f.nsec      = shnum;
    mut symsec: i64 = 0 - 1;
    over[i = 0 until shnum] {
        expr sh      = p + shoff + i * shent;
        expr s       = db::add_sec[];
        expr sp      = db::sec[s];
        set sp.file  = fi;
        set sp.idx   = i;
        set sp.rel   = 0 - 1;
        set sp.osec  = 0 - 1;
        set sp.name  = util::cstr_at[shstr + util::ld32[sh], shstr + shstrsz];
        set sp.kind  = util::ld32[sh + 4];
        mut off: i64 = 0;
        if[is64 == 1] {
            set sp.flags   = util::ld64[sh + 8];
            set off        = util::ld64[sh + 24];
            set sp.sz      = util::ld64[sh + 32];
            set sp.link    = util::ld32[sh + 40];
            set sp.info    = util::ld32[sh + 44];
            set sp.align   = util::ld64[sh + 48];
            set sp.entsize = util::ld64[sh + 56];
        } else {
            set sp.flags   = util::ld32[sh + 8];
            set off        = util::ld32[sh + 16];
            set sp.sz      = util::ld32[sh + 20];
            set sp.link    = util::ld32[sh + 24];
            set sp.info    = util::ld32[sh + 28];
            set sp.align   = util::ld32[sh + 32];
            set sp.entsize = util::ld32[sh + 36];
        };
        if[sp.align < 1] {
            set sp.align = 1;
        };
        if[sp.kind != SHT_NOBITS && i != 0] {
            if[!in_file[off, sp.sz, flen]] {
                util::die[
                    "K012",
                    util::cat3["section ", sp.name, util::cat[" lies beyond the end of ", f.path]],
                ];
            };
            set sp.data = p + off;
            if[(sp.flags & consts::SHF_COMPRESSED) != 0] {
                inflate_section[f, sp];
            };
        };
        if[sp.kind == SHT_SYMTAB] {
            set symsec = i;
        };
        // a reference to another section must name one that exists
        if[(sp.kind == SHT_SYMTAB || sp.kind == SHT_RELA || sp.kind == SHT_REL)
            && (sp.link <= 0 || sp.link >= shnum)] {
            bad_object[f, util::cat["bad sh_link in section ", sp.name]];
        };
    };
    // relocation sections attach to their targets; groups are deduplicated
    over[i = 1 until shnum] {
        expr sp = db::sec[f.sec0 + i];
        expr k  = sp.kind;
        if[k == SHT_RELA || k == SHT_REL] {
            if[sp.info > 0 && sp.info < shnum] {
                set db::sec[f.sec0 + sp.info].rel = f.sec0 + i;
            };
            set f.rela = 0;
            if[k == SHT_RELA] {
                set f.rela = 1;
            };
        };
    };
    if[symsec >= 0] {
        parse_symbols[fi, symsec];
    };
    check_relocs[fi, symsec];
    over[i = 1 until shnum] {
        expr sp = db::sec[f.sec0 + i];
        if[sp.kind == SHT_GROUP] {
            parse_group[fi, i];
        };
    };
    over[i = 1 until shnum] {
        classify[f.sec0 + i];
    };
    resolve_file[fi];
}

// the bytes a relocation of type ty patches, at least. Most patch 4 or
// more; the ones listed patch less and may sit in a section's last bytes
// (glibc's rv64 objects end sections with compressed jumps and RELAX)
func reloc_width[mach: i64, ty: i64] return[i64] {
    if[ty == 0] {
        return 0; // R_*_NONE on every target
    };
    if[mach == db::M_RV64] {
        if[ty == 43 || ty == 51] {
            return 0; // ALIGN, RELAX: markers
        };
        if[ty == 33 || ty == 37 || ty == 52 || ty == 53 || ty == 54 || ty == 60 || ty == 61] {
            return 1; // ADD8 SUB8 SUB6 SET6 SET8, SET/SUB_ULEB128 (1 byte or more)
        };
        if[ty == 34 || ty == 38 || ty == 44 || ty == 45 || ty == 46 || ty == 55] {
            return 2; // ADD16 SUB16 RVC_BRANCH RVC_JUMP RVC_LUI SET16
        };
    };
    if[mach == db::M_AMD64] {
        if[ty == 14 || ty == 15] {
            return 1; // 8, PC8
        };
        if[ty == 12 || ty == 13] {
            return 2; // 16, PC16
        };
    };
    if[mach == db::M_ARM64 && (ty == 259 || ty == 262)] {
        return 2; // ABS16, PREL16
    };
    if[mach == db::M_ARM32] {
        if[ty == 8] {
            return 1; // ABS8
        };
        if[ty == 5 || ty == 11 || ty == 102 || ty == 103] {
            return 2; // ABS16, Thumb PC8 / JUMP11 / JUMP8
        };
    };
    return 4;
}

// every relocation names a symbol the file has and a place inside the
// section it patches: the passes after this trust both
func check_relocs[fi: i64, symsec: i64] {
    expr f = db::file[fi];
    over[i = 1 until f.nsec] {
        expr sp = db::sec[f.sec0 + i];
        expr k  = sp.kind;
        if[k != SHT_RELA && k != SHT_REL] {
            continue;
        };
        if[sp.info <= 0 || sp.info >= f.nsec || sp.link != symsec] {
            bad_object[f, util::cat["relocation section with a bad target: ", sp.name]];
        };
        expr tp      = db::sec[f.sec0 + sp.info];
        mut ent: i64 = 8;
        if[f.is64 == 1] {
            set ent = 16;
        };
        if[k == SHT_RELA] {
            set ent = ent + ent / 2;
        };
        if[sp.sz > 0 && sp.data == 0] {
            bad_object[f, util::cat["relocation section without data: ", sp.name]];
        };
        expr n = sp.sz / ent;
        over[j = 0 until n] {
            expr e       = sp.data + j * ent;
            mut off: i64 = 0;
            mut sym: i64 = 0;
            mut ty: i64  = 0;
            if[f.is64 == 1] {
                set off = util::ld64[e];
                set ty  = util::ld32[e + 8];
                set sym = util::ld32[e + 12];
            } else {
                set off = util::ld32[e];
                set ty  = util::ld32[e + 4] & 255;
                set sym = util::ld32[e + 4] >> 8;
            };
            if[sym >= f.nsym && sym != 0] {
                bad_object[f, util::cat["relocation names a symbol that does not exist in ", sp.name]];
            };
            // the patched field lies inside its section
            if[!in_file[off, reloc_width[f.mach, ty], tp.sz] && tp.kind != SHT_NOBITS] {
                bad_object[f, util::cat["relocation outside its section in ", sp.name]];
            };
        };
    };
}

func parse_group[fi: i64, i: i64] {
    expr f      = db::file[fi];
    expr sp     = db::sec[f.sec0 + i];
    expr d      = sp.data;
    expr nwords = sp.sz / 4;
    if[nwords < 1 || (util::ld32[d] & 1) == 0] {
        return; // not a COMDAT group
    };
    expr sg = sp.info;
    if[sg >= f.nsym] {
        return;
    };
    expr nm = db::symp[f.sym0 + sg].name;
    if[groups.get_or[nm, 0 - 1] >= 0] {
        over[k = 1 until nwords] {
            expr m = util::ld32[d + k * 4];
            if[m > 0 && m < f.nsec] {
                set db::sec[f.sec0 + m].dead = 1;
            };
        };
    } else {
        groups.put[nm, fi];
    };
}

// should this section reach the output?
func classify[s: i64] {
    expr sp     = db::sec[s];
    expr k      = sp.kind;
    expr fl     = sp.flags;
    set sp.live = 0;
    if[sp.dead == 1] {
        return;
    };
    if[(fl & SHF_ALLOC) != 0] {
        if[k == SHT_PROGBITS || k == SHT_NOBITS || k == SHT_INIT_ARRAY || k == SHT_FINI_ARRAY
            || k == SHT_PREINIT_ARRAY || k == SHT_ARM_EXIDX] {
            set sp.live = 1;
        };
        return;
    };
    if[k == SHT_PROGBITS && util::starts[sp.name, ".debug"]] {
        set sp.live = 1;
    };
}

func parse_symbols[fi: i64, symsec: i64] {
    expr f     = db::file[fi];
    expr sp    = db::sec[f.sec0 + symsec];
    expr strsp = db::sec[f.sec0 + sp.link];
    if[strsp.kind != SHT_STRTAB || strsp.data == 0 || sp.data == 0] {
        bad_object[f, "symbol table without its string table"];
    };
    expr strs    = strsp.data;
    expr strend  = strs + strsp.sz;
    set f.strtab = strs;
    set f.strend = strend;
    expr is64    = f.is64;
    mut ent: i64 = 16;
    if[is64 == 1] {
        set ent = 24;
    };
    expr n     = sp.sz / ent;
    set f.sym0 = db::syms.n;
    set f.nsym = n;
    over[j = 0 until n] {
        expr s        = sp.data + j * ent;
        expr y        = db::add_sym[];
        expr yp       = db::symp[y];
        set yp.name   = util::cstr_at[strs + util::ld32[s], strend];
        mut info: i64 = 0;
        if[is64 == 1] {
            set info     = util::ld8[s + 4];
            set yp.shndx = util::ld16[s + 6];
            set yp.value = util::ld64[s + 8];
            set yp.sz    = util::ld64[s + 16];
        } else {
            set yp.value = util::ld32[s + 4];
            set yp.sz    = util::ld32[s + 8];
            set info     = util::ld8[s + 12];
            set yp.shndx = util::ld16[s + 14];
        };
        set yp.bind  = info >> 4;
        set yp.stype = info & 15;
        set yp.gid   = 0 - 1;
        if[yp.shndx == SHN_XINDEX] {
            util::die["K012", util::cat["extended section indices are not supported: ", f.path]];
        };
        // the index names a section of this file, or is ABS or COMMON (the
        // other reserved ones, processor-specific, are not supported)
        if[yp.shndx >= f.nsec && yp.shndx != SHN_ABS && yp.shndx != SHN_COMMON] {
            bad_object[f, util::cat["symbol in a section that does not exist: ", yp.name]];
        };
    };
}

// enter a file's global symbols into the global table
func resolve_file[fi: i64] {
    expr f = db::file[fi];
    over[j = 1 until f.nsym] {
        expr yp   = db::symp[f.sym0 + j];
        expr bind = yp.bind;
        if[bind != STB_GLOBAL && bind != STB_WEAK] {
            continue;
        };
        expr g     = db::glob_get[yp.name];
        set yp.gid = g;
        expr gp    = db::glob[g];
        expr shndx = yp.shndx;
        if[shndx == SHN_UNDEF] {
            if[bind == STB_GLOBAL] {
                set gp.strong_ref = 1;
            };
            if[gp.reffile < 0] {
                set gp.reffile = fi;
            };
            continue;
        };
        if[shndx == SHN_COMMON] {
            if[gp.defined == 0] {
                set gp.common = 1;
                if[yp.sz > gp.csize] {
                    set gp.csize = yp.sz;
                };
                if[yp.value > gp.calign] {
                    set gp.calign = yp.value;
                };
                set gp.deffile = fi;
            };
            continue;
        };
        if[shndx < SHN_ABS && db::sec[f.sec0 + shndx].dead == 1] {
            continue; // in a duplicate COMDAT group: the first copy defines it
        };
        expr weak  = bind == STB_WEAK;
        mut takeit = false;
        if[gp.defined == 0 || gp.dso > 0] {
            set gp.dso = 0;
            set takeit = true;
        } elif[gp.weak == 1 && !weak] {
            set takeit = true;
        } elif[gp.weak == 0 && !weak] {
            util::error4[
                "K001",
                util::cat["duplicate symbol: ", gp.name],
                util::cat3[
                    "defined in ",
                    db::file[gp.deffile].path,
                    util::cat[" and in ", f.path],
                ],
                util::cat["the input ", f.path],
                gp.name,
            ];
        };
        if[takeit] {
            set gp.defined = 1;
            set gp.common  = 0;
            set gp.weak    = 0;
            if[weak] {
                set gp.weak = 1;
            };
            set gp.deffile = fi;
            set gp.stype   = yp.stype;
            set gp.gsz     = yp.sz;
            if[shndx == SHN_ABS] {
                set gp.sec = 0 - 1;
            } else {
                set gp.sec = f.sec0 + shndx;
            };
            set gp.value = yp.value;
        };
    };
}

// ── the linker's own file: COMMON symbols and the .got ──────────────────

func make_internal[] {
    expr fi               = db::add_file[];
    expr f                = db::file[fi];
    set f.path            = "<sigld>";
    set f.internal        = 1;
    set f.order           = ORDER_INTERNAL;
    set f.is64            = db::is64;
    set f.rela            = db::rela;
    set f.mach            = db::mach;
    set f.sec0            = db::nsecs[];
    set f.sym0            = db::syms.n;
    set f.dirty           = 1;
    set db::internal_file = fi;
    // index 0: the null section, as in an ELF file
    expr s0              = db::add_sec[];
    set db::sec[s0].file = fi;
    set db::sec[s0].osec = 0 - 1;
    set db::sec[s0].rel  = 0 - 1;
    mut n: i64           = 1;
    over[g = 0 until db::nglobs[]] {
        expr gp = db::glob[g];
        if[gp.common == 1 && gp.defined == 0] {
            expr s       = db::add_sec[];
            expr sp      = db::sec[s];
            set sp.name  = ".bss";
            set sp.kind  = SHT_NOBITS;
            set sp.flags = SHF_ALLOC | SHF_WRITE;
            set sp.sz    = gp.csize;
            set sp.align = gp.calign;
            if[sp.align < 1] {
                set sp.align = 1;
            };
            set sp.file    = fi;
            set sp.idx     = n;
            set sp.rel     = 0 - 1;
            set sp.osec    = 0 - 1;
            set sp.live    = 1;
            set gp.sec     = s;
            set gp.value   = 0;
            set gp.defined = 1;
            set gp.stype   = 1;
            set gp.gsz     = gp.csize;
            set n += 1;
        };
    };
    // the .got: sized once relocations have been scanned (layout.scan_got)
    expr s          = db::add_sec[];
    expr sp         = db::sec[s];
    set sp.name     = ".got";
    set sp.kind     = SHT_PROGBITS;
    set sp.flags    = SHF_ALLOC | SHF_WRITE;
    set sp.align    = db::ptr_size[];
    set sp.file     = fi;
    set sp.idx      = n;
    set sp.rel      = 0 - 1;
    set sp.osec     = 0 - 1;
    set sp.live     = 0;
    set db::got_sec = s;
    set n += 1;
    // IFUNC stubs and their IRELATIVE relocations (static glibc's memcpy & co.)
    set db::iplt_sec = internal_sec[fi, n, ".iplt", 1, 6, 16];
    set n += 1;
    set db::irel_sec = internal_sec[fi, n, ".rela.iplt", 4, 2, 8];
    set n += 1;
    set db::dynrel_sec = internal_sec[fi, n, ".rela.dyn", 4, 2, 8];
    set n += 1;
    set db::dynamic_sec = internal_sec[fi, n, ".dynamic", 6, 3, 8];
    set n += 1;
    set db::interp_sec = internal_sec[fi, n, ".interp", 1, 2, 1];
    set n += 1;
    set db::dynsym_sec = internal_sec[fi, n, ".dynsym", 11, 2, 8];
    set n += 1;
    set db::dynstr_sec = internal_sec[fi, n, ".dynstr", 3, 2, 1];
    set n += 1;
    set db::hash_sec = internal_sec[fi, n, ".hash", 5, 2, 8];
    set n += 1;
    set db::ehhdr_sec = internal_sec[fi, n, ".eh_frame_hdr", 1, 2, 4];
    set n += 1;
    set f.nsec = n;
}

func internal_sec[fi: i64, idx: i64, name: str, kind: i64, flags: i64, align: i64] return[i64] {
    expr s       = db::add_sec[];
    expr sp      = db::sec[s];
    set sp.name  = util::sview[util::str_addr[name], util::slen[name]];
    set sp.kind  = kind;
    set sp.flags = flags;
    set sp.align = align;
    set sp.file  = fi;
    set sp.idx   = idx;
    set sp.rel   = 0 - 1;
    set sp.osec  = 0 - 1;
    set sp.live  = 0;
    return s;
}

func hash_inputs[] {
    over[i = 0 until db::nfiles[]] {
        expr f = db::file[i];
        if[f.internal == 0 && f.hash == 0] {
            set f.hash = util::hash_bytes[f.map, f.len];
        };
    };
}

// ── -shared: undefined references are imports ───────────────────────────

// a name the linker defines itself (layout.sig's synth), never an import
func is_linker_defined[n: str] return[bool] {
    if[util::starts[n, "__start_"] || util::starts[n, "__stop_"] || util::starts[n, "__rela_iplt_"]
        || util::starts[n, "__rel_iplt_"] || util::starts[n, "__preinit_array_"]
        || util::starts[n, "__init_array_"] || util::starts[n, "__fini_array_"]] {
        return true;
    };
    return util::seq[n, "_GLOBAL_OFFSET_TABLE_"] || util::seq[n, "_DYNAMIC"] || util::seq[n, "__ehdr_start"]
        || util::seq[n, "__executable_start"] || util::seq[n, "__bss_start"] || util::seq[n, "__data_start"]
        || util::seq[n, "data_start"] || util::seq[n, "_edata"] || util::seq[n, "edata"] || util::seq[n, "_end"]
        || util::seq[n, "__end"] || util::seq[n, "end"] || util::seq[n, "_etext"] || util::seq[n, "__etext"]
        || util::seq[n, "etext"] || util::seq[n, "__global_pointer$"];
}

/*
 * a shared library may leave symbols for the program (or another library)
 * to define, as ld does by default: each strong undefined reference becomes
 * an import of a nameless library (no DT_NEEDED), bound at load time through
 * the .got like any library symbol (libsig.so imports the runtime's __sigma_*)
 */
func import_undefined[] {
    mut di: i64 = 0 - 1;
    over[g = 0 until db::nglobs[]] {
        expr gp = db::glob[g];
        if[gp.defined == 1 || gp.common == 1 || gp.strong_ref == 0 || util::slen[gp.name] == 0
            || is_linker_defined[gp.name]] {
            continue;
        };
        if[di < 0] {
            set di                 = util::tab_add[addr[db::dsos]];
            set db::dso[di].soname = "";
        };
        set gp.defined = 1;
        set gp.dso     = di + 1;
        set gp.sec     = 0 - 1;
        set gp.value   = 0;
        set gp.dsoval  = 0;
        set gp.weak    = 1;
    };
}
