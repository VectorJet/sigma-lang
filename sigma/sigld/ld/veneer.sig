/*
 * sigld/ld/veneer — ARM long-branch veneers. An ARMv4T BL reaches ±32 MiB;
 * the GBA's ROM (0x08000000) and IWRAM (0x03000000) are further apart, so a
 * call between them goes through a veneer at the end of the caller's output
 * section:
 *
 *     ldr pc, [pc, #-4]
 *     .word target
 *
 * BL's link register is already set when the veneer runs, so the callee
 * returns straight to the caller. Veneers change sizes, so layout runs
 * again until no new ones are needed.
 */

use[util];
use[db];
use[reloc];
use[script];

// add the veneers the current addresses need; how many were added
func scan[] return[i64] {
    if[db::mach != db::M_ARM32] {
        return 0;
    };
    mut added: i64 = 0;
    over[s = 0 until db::nsecs[]] {
        mut sp = db::sec[s];
        if[sp.live != 1 || sp.rel < 0 || sp.osec < 0 || (sp.flags & 2) == 0] {
            continue;
        };
        expr fi = sp.file;
        expr rs = sp.rel;
        expr n  = reloc::rel_count[rs];
        over[i = 0 until n] {
            expr e = reloc::rel_entry[rs, i];
            expr t = reloc::rel_type[e, 0];
            if[t != 1 && t != 28 && t != 29] {
                continue;
            };
            expr off = reloc::rel_off[e, 0];
            expr j   = reloc::rel_sym[e, 0];
            expr sv  = reloc::sym_value[fi, j];
            if[(sv & 1) != 0] {
                continue; // Thumb: reported when relocating
            };
            expr a  = util::sext[util::ld32[sp.data + off] & 16777215, 24] << 2;
            expr pa = db::sec_addr[s] + off;
            expr v  = sv +% a -% pa;
            if[v >= 0 - 33554432 && v < 33554432] {
                continue;
            };
            expr ts    = reloc::sym_section[fi, j];
            mut target = sv +% a +% 8;
            if[ts >= 0] {
                set target = target -% db::sec_addr[ts];
            };
            if[db::veneer_find[sp.osec, ts, target] >= 0] {
                continue;
            };
            expr k        = util::tab_add[addr[db::veneers]];
            expr vp       = db::veneer[k];
            set vp.osec   = sp.osec;
            set vp.tsec   = ts;
            set vp.target = target;
            set vp.sec    = 0 - 1;
            set vp.sec    = section_for[sp.osec, s];
            // section_for may add a section, and growing the table can move it
            // (mremap): every section pointer taken before is stale now
            set sp     = db::sec[s];
            expr vs    = db::sec[vp.sec];
            set vp.off = vs.sz;
            set vs.sz += 8;
            set added += 1;
            if[db::verbose == 1] {
                util::report[
                    "note",
                    "K903",
                    util::cat3[
                        "veneer ",
                        util::hex_str[target],
                        util::cat3[" osec ", util::num_str[vp.osec], util::cat[" sec ", util::num_str[vp.sec]]],
                    ],
                    "",
                ];
            };
        };
    };
    return added;
}

// the veneer section of an output section, made on first use (in the
// linker's own file, placed like the caller section `like`)
func section_for[o: i64, like: i64] return[i64] {
    over[i = 0 until db::veneers.n] {
        expr vp = db::veneer[i];
        if[vp.osec == o && vp.sec >= 0] {
            return vp.sec;
        };
    };
    expr fi      = db::internal_file;
    expr s       = db::add_sec[];
    expr sp      = db::sec[s];
    set sp.name  = ".text.sigld_veneer";
    set sp.kind  = 1;
    set sp.flags = 6;
    set sp.align = 4;
    set sp.file  = fi;
    set sp.idx   = db::file[fi].nsec;
    set sp.rel   = 0 - 1;
    set sp.osec  = o;
    set sp.live  = 1;
    set db::file[fi].nsec += 1;
    if[db::scripted == 1] {
        script::rank_last[s, o];
    };
    return s;
}

func write[m: i64] {
    over[i = 0 until db::veneers.n] {
        expr vp  = db::veneer[i];
        expr sp  = db::sec[vp.sec];
        expr osp = db::osec[sp.osec];
        expr at  = m + osp.foff + sp.off + vp.off;
        util::st32[at, 3844075524]; // ldr pc, [pc, #-4]
        util::st32[at + 4, db::veneer_dest[i]];
    };
}
