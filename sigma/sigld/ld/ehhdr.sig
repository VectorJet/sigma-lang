/*
 * sigld/ld/ehhdr — .eh_frame_hdr and its PT_GNU_EH_FRAME program header:
 * a table of (start address, FDE) pairs sorted by address, which the
 * unwinder finds through dl_iterate_phdr and searches in place.
 *
 * Without it a static C link needs crtbeginT.o, which registers .eh_frame
 * with libgcc at start-up (__register_frame_info), and libgcc sorts every
 * FDE then: about 120 thousand instructions per process for static glibc,
 * paid even by a program that never unwinds. With the header the driver
 * links crtbegin.o, which registers nothing, and the sorting happens once,
 * here.
 *
 * The size (12 bytes and 8 per FDE) is counted from the input .eh_frame
 * sections before layout; the table is written from the output, relocated.
 * FDEs whose start is outside the executable sections (their function was
 * garbage collected) are left out of the table; the unused tail is zero.
 */

use[util];
use[db];

public const PT_GNU_EH_FRAME: i64 = 1685382480; // 0x6474e550

func is_eh[s: i64] return[bool] {
    expr p = db::sec[s];
    return p.live == 1 && p.data != 0 && p.sz > 0 && util::seq[p.name, ".eh_frame"];
}

// the FDEs in one input section's bytes
func count_in[at: i64, sz: i64] return[i64] {
    mut n: i64 = 0;
    mut p: i64 = 0;
    limit[p + 8 <= sz] {
        mut len = util::ld32[at + p];
        mut idp = p + 4;
        if[len == 0] {
            return n; // terminator
        };
        if[len == 4294967295] {
            set len = util::ld64[at + p + 4];
            set idp = p + 12;
        };
        if[util::ld32[at + idp] != 0] {
            set n += 1;
        };
        set p = idp + len;
    };
    return n;
}

// size the header: called before the sections are binned, in both a full
// and an incremental layout
func size[] {
    expr hs = db::ehhdr_sec;
    if[hs < 0] {
        return;
    };
    mut n: i64 = 0;
    over[s = 0 until db::nsecs[]] {
        expr sp = db::sec[s];
        if[sp.file != db::internal_file && is_eh[s]] {
            set n += count_in[sp.data, sp.sz];
        };
    };
    expr hp = db::sec[hs];
    if[n == 0] {
        set hp.live = 0;
        set hp.sz   = 0;
        return;
    };
    set hp.live = 1;
    set hp.sz   = 12 + n * 8;
}

// ── reading the relocated output ─────────────────────────────────────────

func uleb_len[a: i64] return[i64] {
    mut k: i64 = 0;
    limit[(util::ld8[a + k] & 128) != 0] {
        set k += 1;
    };
    return k + 1;
}

func uleb[a: i64] return[i64] {
    mut v: i64     = 0;
    mut shift: i64 = 0;
    mut k: i64     = 0;
    limit {
        expr b = util::ld8[a + k];
        set v |= (b & 127) << shift;
        set shift += 7;
        set k += 1;
        if[(b & 128) == 0] {
            return v;
        };
    };
    return v;
}

// the size of a pointer in encoding enc (DW_EH_PE_*), or -1 when unknown
func enc_size[enc: i64] return[i64] {
    expr f = enc & 15;
    if[f == 0] {
        return db::ptr_size[];
    };
    if[f == 2 || f == 10] {
        return 2;
    };
    if[f == 3 || f == 11] {
        return 4;
    };
    if[f == 4 || f == 12] {
        return 8;
    };
    return 0 - 1;
}

// the FDE pointer encoding a CIE gives (its 'R' augmentation), or -1
func cie_fde_enc[c: i64] return[i64] {
    expr ver = util::ld8[c + 8];
    mut aug  = c + 9;
    mut p    = aug;
    limit[util::ld8[p] != 0] {
        set p += 1;
    };
    set p += 1;
    if[util::ld8[aug] == 101 && util::ld8[aug + 1] == 104] {
        return 0 - 1; // "eh": an old layout with an extra word
    };
    set p += uleb_len[p]; // code alignment
    set p += uleb_len[p]; // data alignment
    if[ver == 1] {
        set p += 1; // return register
    } else {
        set p += uleb_len[p];
    };
    if[util::ld8[aug] != 122] {
        return 0; // no 'z': absolute pointers
    };
    set p += uleb_len[p]; // augmentation data length
    set aug += 1;
    limit[util::ld8[aug] != 0][aug += 1] {
        expr ch = util::ld8[aug];
        if[ch == 82] {
            return util::ld8[p]; // 'R'
        } elif[ch == 80] {
            // 'P': the personality routine's encoding and pointer
            expr pe = util::ld8[p];
            expr ps = enc_size[pe];
            if[ps < 0] {
                return 0 - 1;
            };
            set p += 1 + ps;
        } elif[ch == 76] {
            set p += 1; // 'L': the LSDA encoding
        } elif[ch != 83 && ch != 66] {
            return 0 - 1; // 'S' and 'B' carry no data; anything else is unknown
        };
    };
    return 0;
}

// the address a pointer at a (output address va) encoded with enc stands
// for; ok is cleared when it cannot be read
func read_ptr[a: i64, va: i64, enc: i64, ok: noescape ptr[bool]] return[i64] {
    expr f     = enc & 15;
    mut v: i64 = 0;
    if[f == 0] {
        set v = util::ldw[a, db::is64];
    } elif[f == 3] {
        set v = util::ld32[a];
    } elif[f == 11] {
        set v = util::lds32[a];
    } elif[f == 4 || f == 12] {
        set v = util::ld64[a];
    } elif[f == 2] {
        set v = util::ld16[a];
    } elif[f == 10] {
        set v = util::sext[util::ld16[a], 16];
    } else {
        set deref[ok] = false;
        return 0;
    };
    expr app = enc & 112;
    if[app == 16] {
        set v = v +% va; // pcrel
    } elif[app != 0 || (enc & 128) != 0] {
        set deref[ok] = false; // datarel, funcrel, indirect
        return 0;
    };
    if[db::is64 == 0] {
        set v = v & 4294967295;
    };
    return v;
}

// is address v inside an executable output section?
func in_code[v: i64] return[bool] {
    over[o = 0 until db::nosecs[]] {
        expr osp = db::osec[o];
        if[(osp.flags & 4) != 0 && osp.kind != 8 && v >= osp.va && v < osp.va + osp.sz] {
            return true;
        };
    };
    return false;
}

// sort n (start, fde) pairs at t by start: a bottom-up merge sort
func sort_pairs[t: i64, n: i64] {
    if[n < 2] {
        return;
    };
    mut src    = t;
    mut dst    = util::mem_new[n * 16];
    mut w: i64 = 1;
    limit[w < n] {
        mut lo: i64 = 0;
        limit[lo < n] {
            mut mid = lo + w;
            if[mid > n] {
                set mid = n;
            };
            mut hi = lo + 2 * w;
            if[hi > n] {
                set hi = n;
            };
            mut i = lo;
            mut j = mid;
            mut k = lo;
            limit[k < hi][k += 1] {
                if[i < mid && (j >= hi || util::ld64[src + i * 16] <= util::ld64[src + j * 16])] {
                    util::copy[dst + k * 16, src + i * 16, 16];
                    set i += 1;
                } else {
                    util::copy[dst + k * 16, src + j * 16, 16];
                    set j += 1;
                };
            };
            set lo = hi;
        };
        expr tmp = src;
        set src  = dst;
        set dst  = tmp;
        set w *= 2;
    };
    if[src != t] {
        util::copy[t, src, n * 16];
    };
}

// write the header into the mapped output m, after every section is
// written and relocated
func write[m: i64] {
    expr hs = db::ehhdr_sec;
    if[hs < 0 || db::sec[hs].live != 1 || db::sec[hs].osec < 0] {
        return;
    };
    expr hp       = db::sec[hs];
    expr hat      = m + db::osec[hp.osec].foff + hp.off;
    expr hva      = db::sec_addr[hs];
    expr cap      = (hp.sz - 12) / 8;
    expr pairs    = util::mem_new[cap * 16 + 16];
    mut n: i64    = 0;
    mut ehva: i64 = 0 - 1;
    over[s = 0 until db::nsecs[]] {
        expr sp = db::sec[s];
        if[sp.file == db::internal_file || !is_eh[s] || sp.osec < 0] {
            continue;
        };
        expr osp = db::osec[sp.osec];
        expr at  = m + osp.foff + sp.off;
        expr va  = osp.va + sp.off;
        if[ehva < 0 || osp.va < ehva] {
            set ehva = osp.va;
        };
        mut p: i64 = 0;
        limit[p + 8 <= sp.sz] {
            mut len = util::ld32[at + p];
            mut idp = p + 4;
            if[len == 0] {
                break;
            };
            if[len == 4294967295] {
                set len = util::ld64[at + p + 4];
                set idp = p + 12;
            };
            expr id = util::ld32[at + idp];
            if[id != 0 && n < cap] {
                // the CIE pointer counts back from its own field
                expr cie = idp - id;
                mut enc  = 0 - 1;
                if[cie >= 0 && cie + 9 < sp.sz] {
                    set enc = cie_fde_enc[at + cie];
                };
                mut ok = true;
                mut pc = 0;
                if[enc >= 0] {
                    set pc = read_ptr[at + idp + 4, va + idp + 4, enc, addr[ok]];
                } else {
                    set ok = false;
                };
                if[ok && in_code[pc]] {
                    util::st64[pairs + n * 16, pc];
                    util::st64[pairs + n * 16 + 8, va + p];
                    set n += 1;
                };
            };
            set p = idp + len;
        };
    };
    sort_pairs[pairs, n];
    util::fill[hat, 0, hp.sz];
    util::st8[hat, 1];      // version
    util::st8[hat + 1, 27]; // eh_frame_ptr: DW_EH_PE_pcrel | sdata4
    util::st8[hat + 2, 3];  // fde_count: DW_EH_PE_udata4
    util::st8[hat + 3, 59]; // table: DW_EH_PE_datarel | sdata4
    util::st32[hat + 4, (ehva - (hva + 4)) & 4294967295];
    util::st32[hat + 8, n];
    over[i = 0 until n] {
        util::st32[hat + 12 + i * 8, (util::ld64[pairs + i * 16] - hva) & 4294967295];
        util::st32[hat + 16 + i * 8, (util::ld64[pairs + i * 16 + 8] - hva) & 4294967295];
    };
}
