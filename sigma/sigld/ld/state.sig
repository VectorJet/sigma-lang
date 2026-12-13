/*
 * sigld/ld/state — incremental linking's memory: what the last link of this
 * output looked like, saved beside it as `.NAME.sigld`.
 *
 * Saved: the link's settings (a hash), the output file's identity (size,
 * mtime, inode), each input's content hash by position, the allocated
 * output sections with their addresses and file offsets, every slot, the
 * segments, every defined global's address and the .got's order.
 *
 * A relink with the same settings and the same number of inputs keeps all
 * of that. Inputs are matched by position, not by path: the module cache
 * names objects by content, so a rebuilt module arrives under a new path.
 * An input whose bytes changed is dirty; so is every input that refers to a
 * global whose address changed. Anything that does not fit falls back to a
 * full link, which is always correct.
 */

use[std::platform::linux::consts];
use[std::platform::virtual_memory::mapping];
use[std::fs::file];
use[std::fs::stat];
use[std::fs::path];
use[std::fs::link];
use[std::platform::syscall::calls];
use[util];
use[db];
use[layout];

const MAGIC: i64 = 3698419411566938453; // bump when the format changes

mut config_hash: i64 = 0;

// the state file for an output: dir/.name.sigld
func state_path[] return[str] {
    expr d = path::dirname[db::out_path];
    expr b = path::basename[db::out_path];
    if[util::slen[d] == 0 || util::seq[d, "."]] {
        return util::cat3[".", b, ".sigld"];
    };
    return util::cat3[d, "/.", util::cat[b, ".sigld"]];
}

// ── saving ──────────────────────────────────────────────────────────────

mut sb = util::Buf[at = 0, n = 0, cap = 0];

func put[v: i64] {
    util::buf_u64[addr[sb], v];
}

func put_str[s: str] {
    put[util::slen[s]];
    util::buf_str[addr[sb], s];
    util::buf_pad[addr[sb], 8];
}

mut o_len: i64 = 0;
mut o_s: i64   = 0;
mut o_ns: i64  = 0;
mut o_ino: i64 = 0;

// the output file's size, mtime and inode into o_*; false if it is missing
func out_identity[] return[bool] {
    match stat::metadata[db::out_path] {
        Ok[m] => {
            set o_len = m.len;
            set o_s   = m.modified_secs;
            set o_ns  = m.modified_nanos;
            set o_ino = m.ino;
            return true;
        },
        Err[e] => { return false; },
    };
    return false;
}

func save[] {
    set sb.n = 0;
    put[MAGIC];
    put[config_hash];
    if[!out_identity[]] {
        return;
    };
    put[o_len];
    put[o_s];
    put[o_ns];
    put[o_ino];
    put[db::nfiles[]];
    over[i = 0 until db::nfiles[]] {
        expr f = db::file[i];
        put_str[f.path];
        put[f.len];
        put[f.mtime_s];
        put[f.mtime_ns];
        put[f.hash];
    };
    mut nalloc: i64 = 0;
    over[o = 0 until db::nosecs[]] {
        if[db::osec[o].cls != layout::CLS_NONALLOC] {
            set nalloc = o + 1;
        };
    };
    put[nalloc];
    over[o = 0 until nalloc] {
        expr osp = db::osec[o];
        put_str[osp.name];
        put[osp.kind];
        put[osp.flags];
        put[osp.align];
        put[osp.va];
        put[osp.lma];
        put[osp.sz];
        put[osp.foff];
        put[osp.cls];
        put[osp.fixed];
        put[osp.fixaddr];
        put[osp.seg];
    };
    put[db::nslots[]];
    over[i = 0 until db::nslots[]] {
        expr slp = db::slot[i];
        put[slp.file];
        put[slp.osec];
        put[slp.off];
        put[slp.cap];
        put[slp.align];
    };
    put[db::nsegs[]];
    over[i = 0 until db::nsegs[]] {
        expr gp = db::seg[i];
        put[gp.kind];
        put[gp.flags];
        put[gp.foff];
        put[gp.vaddr];
        put[gp.paddr];
        put[gp.filesz];
        put[gp.memsz];
        put[gp.align];
    };
    put[db::alloc_end];
    mut ndef: i64 = 0;
    over[g = 0 until db::nglobs[]] {
        if[db::glob[g].defined == 1] {
            set ndef += 1;
        };
    };
    put[ndef];
    // how many inputs other than its definer refer to each global (for
    // the toolchain context: is it referenced anywhere else?)
    expr refs = util::mem_new[db::nglobs[] * 8 + 8];
    over[fi = 0 until db::nfiles[]] {
        expr f = db::file[fi];
        over[j = 1 until f.nsym] {
            expr yp = db::symp[f.sym0 + j];
            expr g  = yp.gid;
            if[g >= 0 && yp.shndx == 0 && db::glob[g].deffile != fi] {
                util::st64[refs + g * 8, util::ld64[refs + g * 8] + 1];
            };
        };
    };
    over[g = 0 until db::nglobs[]] {
        expr gp = db::glob[g];
        if[gp.defined == 1] {
            put_str[gp.name];
            put[db::glob_addr[g]];
            put[util::ld64[refs + g * 8]];
        };
    };
    put[db::nplts[]];
    over[k = 0 until db::nplts[]] {
        put_str[db::glob[db::plt_at[k]].name];
    };
    put[db::ngots[]];
    over[k = 0 until db::ngots[]] {
        put[db::got_kind[k]];
        put[db::got_loc[k]];
        if[db::got_at[k] >= 0] {
            put_str[db::glob[db::got_at[k]].name];
        } else {
            put_str[""];
        };
    };
    expr sp = state_path[];
    // per-pid temp: concurrent links of one output must not interleave into it
    expr tmp = util::cat3[sp, ".tmp.", util::num_str[calls::sys_getpid[]]];
    match file::create[tmp] {
        Ok[fd] => {
            mut off: i64 = 0;
            limit[off < sb.n] {
                match file::write[fd, util::sview[sb.at + off, sb.n - off]] {
                    Ok[k] => { set off += k; },
                    Err[e] => { set off = sb.n + 1; },
                };
            };
            file::close[fd];
            if[off == sb.n] {
                link::rename[tmp, sp];
            } else {
                util::unlink_path[tmp];
            };
        },
        Err[e] => {},
    };
}

func forget[] {
    util::unlink_path[state_path[]];
}

// ── loading ─────────────────────────────────────────────────────────────

mut rp: i64    = 0;
mut rend: i64  = 0;
mut rbad: bool = false;

func get[] return[i64] {
    if[rp + 8 > rend] {
        set rbad = true;
        return 0;
    };
    expr v = util::ld64[rp];
    set rp += 8;
    return v;
}

func get_str[] return[str] {
    expr n = get[];
    if[n < 0 || rp + n > rend] {
        set rbad = true;
        return "";
    };
    expr s = util::sview[rp, n];
    set rp += util::align_up[n, 8];
    return s;
}

func why[msg: str] return[bool] {
    if[db::verbose == 1] {
        util::report["note", "K901", util::cat["incremental: full link: ", msg], ""];
    };
    return false;
}

// try to keep the previous layout; false means "do a full link". On true,
// db holds the old output sections, slots and segments, the inputs that
// must be rewritten are dirty, and the .got keeps its order.
func restore[] return[bool] {
    expr sp    = state_path[];
    mut n: i64 = 0;
    mut p: i64 = 0;
    match file::open[sp, consts::O_RDONLY] {
        Err[e] => { return why["no saved state"]; },
        Ok[fd] => {
            match stat::fd_metadata[fd] {
                Ok[m] => { set n = m.len; },
                Err[e] => {},
            };
            if[n > 0] {
                set p = mapping::map_file[fd, 0, n, consts::PROT_READ, false];
            };
            file::close[fd];
        },
    };
    if[n < 64 || (p < 0 && p > 0 - 4096)] {
        return why["unreadable state"];
    };
    set rp   = p;
    set rend = p + n;
    set rbad = false;
    if[get[] != MAGIC || get[] != config_hash] {
        return why["settings changed"];
    };
    expr olen    = get[];
    expr osec_s  = get[];
    expr osec_ns = get[];
    expr oino    = get[];
    if[!out_identity[]] {
        return why["no previous output"];
    };
    if[o_len != olen || o_s != osec_s || o_ns != osec_ns || o_ino != oino] {
        return why["the output changed since the last link"];
    };
    expr nf = get[];
    if[nf != db::nfiles[]] {
        return why["the inputs changed"];
    };
    mut ndirty: i64 = 0;
    over[i = 0 until nf] {
        expr f   = db::file[i];
        expr pth = get_str[];
        expr len = get[];
        expr ms  = get[];
        expr mns = get[];
        expr h   = get[];
        // the same file, untouched: its hash is the saved one; otherwise
        // hash its bytes (a rebuilt module arrives under a new cache path)
        if[f.internal == 0] {
            if[util::seq[pth, f.path] && len == f.len && ms == f.mtime_s && mns == f.mtime_ns] {
                set f.hash = h;
            } else {
                set f.hash = util::hash_bytes[f.map, f.len];
            };
        };
        if[f.internal == 1 || h != f.hash] {
            set f.dirty = 1;
            set ndirty += 1;
        };
    };
    db::reset_layout[];
    expr no = get[];
    over[o = 0 until no] {
        expr nm         = get_str[];
        expr k          = layout::osec_new[nm, 0, 0];
        expr osp        = db::osec[k];
        set osp.kind    = get[];
        set osp.flags   = get[];
        set osp.align   = get[];
        set osp.va      = get[];
        set osp.lma     = get[];
        expr sz         = get[];
        set osp.sz      = sz;
        set osp.foff    = get[];
        set osp.cls     = get[];
        set osp.fixed   = get[];
        set osp.fixaddr = get[];
        set osp.seg     = get[];
    };
    expr ns = get[];
    over[i = 0 until ns] {
        expr k        = db::add_slot[];
        expr slp      = db::slot[k];
        set slp.file  = get[];
        set slp.osec  = get[];
        set slp.off   = get[];
        set slp.cap   = get[];
        set slp.align = get[];
    };
    expr ng = get[];
    over[i = 0 until ng] {
        expr k        = db::add_seg[];
        expr gp       = db::seg[k];
        set gp.kind   = get[];
        set gp.flags  = get[];
        set gp.foff   = get[];
        set gp.vaddr  = get[];
        set gp.paddr  = get[];
        set gp.filesz = get[];
        set gp.memsz  = get[];
        set gp.align  = get[];
    };
    set db::alloc_end = get[];
    // the old addresses, compared once the new ones are known
    set old_at = rp;
    expr nd    = get[];
    over[i = 0 until nd] {
        get_str[];
        get[];
        get[];
    };
    expr nplt = get[];
    over[k = 0 until nplt] {
        expr g = db::glob_find[get_str[]];
        if[g < 0] {
            return why["an IFUNC disappeared"];
        };
        db::plt_push[g];
    };
    expr ngot = get[];
    over[k = 0 until ngot] {
        expr kind  = get[];
        expr loc   = get[];
        expr nm    = get_str[];
        mut g: i64 = 0 - 1;
        if[util::slen[nm] > 0] {
            set g = db::glob_find[nm];
            if[g < 0] {
                return why["a .got symbol disappeared"];
            };
        };
        db::got_push[kind, g, loc];
    };
    if[rbad] {
        return why["truncated state"];
    };
    if[db::verbose == 1] {
        util::report[
            "note",
            "K902",
            util::cat3[
                "incremental: ",
                util::num_str[ndirty],
                util::cat[" changed inputs of ", util::num_str[nf]],
            ],
            "",
        ];
    };
    return true;
}

mut old_at: i64 = 0;

// after layout: inputs that refer to a global whose address moved are dirty
func mark_moved[] {
    expr ng    = db::nglobs[];
    expr moved = util::mem_new[ng + 8];
    util::fill[moved, 1, ng]; // new globals count as moved
    set rp  = old_at;
    expr nd = get[];
    over[i = 0 until nd] {
        expr nm = get_str[];
        expr a  = get[];
        get[];
        expr g = db::glob_find[nm];
        if[g >= 0 && db::glob_addr[g] == a && db::glob[g].defined == 1] {
            util::st8[moved + g, 0];
        };
    };
    mut nmoved: i64 = 0;
    over[g = 0 until ng] {
        if[util::ld8[moved + g] == 1 && db::glob[g].defined == 1] {
            set nmoved += 1;
        };
    };
    mut extra: i64 = 0;
    over[fi = 0 until db::nfiles[]] {
        expr f = db::file[fi];
        if[f.dirty == 1] {
            continue;
        };
        over[j = 1 until f.nsym] {
            expr gid = db::symp[f.sym0 + j].gid;
            if[gid >= 0 && util::ld8[moved + gid] == 1] {
                set f.dirty = 1;
                set extra += 1;
                break;
            };
        };
    };
    if[db::verbose == 1] {
        util::report[
            "note",
            "K902",
            util::cat3[
                "incremental: ",
                util::num_str[nmoved],
                util::cat3[" globals moved; ", util::num_str[extra], " more inputs relocated"],
            ],
            "",
        ];
    };
}

/*
 * ── the toolchain context: questions answered from the last link ────────
 *
 *   sigld --ctx-query image_bytes -o OUT         bytes the loaded image spans
 *   sigld --ctx-query symbol_offset SYM -o OUT   SYM's address - the image start
 *   sigld --ctx-query referenced SYM -o OUT      inputs other than its own that use SYM
 *
 * The compiler asks before it generates code (infrastructure/context/ask,
 * Q_LINK_*). The answer describes the previous link of OUT, so it is a
 * prediction: whatever the compiler does with it, the next link checks every
 * relocation, and the driver compiles again without link context if it fails.
 * Nothing is kept between questions: each one reads the state file again.
 * No answer (no state, unknown symbol) prints nothing and exits 1.
 */

func skip_header[] return[bool] {
    if[get[] != MAGIC] {
        return false;
    };
    get[]; // settings
    over[i = 0 until 4] {
        get[]; // output identity
    };
    expr nf = get[];
    over[i = 0 until nf] {
        get_str[];
        over[k = 0 until 4] {
            get[];
        };
    };
    return !rbad;
}

func query[name: str, arg: str] return[i64] {
    expr sp    = state_path[];
    mut n: i64 = 0;
    mut p: i64 = 0;
    match file::open[sp, consts::O_RDONLY] {
        Err[e] => { return 0 - 1; },
        Ok[fd] => {
            match stat::fd_metadata[fd] {
                Ok[m] => { set n = m.len; },
                Err[e] => {},
            };
            if[n > 0] {
                set p = mapping::map_file[fd, 0, n, consts::PROT_READ, false];
            };
            file::close[fd];
        },
    };
    if[n < 64 || (p < 0 && p > 0 - 4096)] {
        return 0 - 1;
    };
    set rp   = p;
    set rend = p + n;
    set rbad = false;
    if[!skip_header[]] {
        return 0 - 1;
    };
    // the allocated output sections: the image's bounds
    mut lo: i64 = 0 - 1;
    mut hi: i64 = 0;
    expr no     = get[];
    over[o = 0 until no] {
        get_str[];
        get[];
        expr flags = get[];
        get[];
        expr va = get[];
        get[];
        expr sz = get[];
        get[];
        get[];
        get[];
        get[];
        get[];
        if[sz > 0 && (flags & 1024) == 0] {
            if[lo < 0 || va < lo] {
                set lo = va;
            };
            if[va + sz > hi] {
                set hi = va + sz;
            };
        };
    };
    if[lo < 0] {
        return 0 - 1;
    };
    if[util::seq[name, "image_bytes"]] {
        return hi - lo;
    };
    expr ns = get[];
    over[i = 0 until ns * 5] {
        get[];
    };
    expr ng = get[];
    over[i = 0 until ng * 8] {
        get[];
    };
    get[]; // alloc_end
    expr nd = get[];
    over[i = 0 until nd] {
        expr nm   = get_str[];
        expr a    = get[];
        expr refs = get[];
        if[util::seq[nm, arg]] {
            if[util::seq[name, "symbol_offset"]] {
                return a - lo;
            };
            if[util::seq[name, "referenced"]] {
                return refs;
            };
        };
    };
    return 0 - 1;
}
