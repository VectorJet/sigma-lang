/*
 * sigld/ld/merge — merging string sections (SHF_MERGE | SHF_STRINGS) that
 * are not loaded: .debug_str, .debug_line_str and friends. Every input's
 * strings go into one table without duplicates, held by the output section's
 * first input; relocations into any of the inputs are moved to the string's
 * place in that table (reloc.apply via addr_of).
 *
 * Only sections that are not loaded are merged: they are rebuilt on every
 * link, so incremental relinks are unaffected.
 */

use[util];
use[db];

// string maps: (input offset, merged offset) per string, by input section
mut maps  = util::Tab[at = 0, n = 0, cap = 0, esz = 16];
mut blobs = util::Buf[at = 0, n = 0, cap = 0];
// the sections run[] changed, with their own contents: (section, data, size)
mut saved = util::Tab[at = 0, n = 0, cap = 0, esz = 24];

// put the merged sections back as they were read (before a second layout)
func undo[] {
    over[i = 0 until saved.n] {
        expr a      = saved.at + i * 24;
        expr sp     = db::sec[util::ld64[a]];
        set sp.data = util::ld64[a + 8];
        set sp.sz   = util::ld64[a + 16];
        set sp.msec = 0;
    };
    set saved.n = 0;
}

// the hash table of one output section's strings: 16-byte slots (hash,
// merged offset + 1)
mut ht: i64    = 0;
mut htcap: i64 = 0;
mut htn: i64   = 0;

func mergeable[s: i64] return[bool] {
    expr sp = db::sec[s];
    return (sp.flags & 2) == 0 && (sp.flags & 48) == 48 && sp.entsize == 1 && sp.data != 0;
}

// the offset of the string at a (n bytes and its NUL) in the table being built
func intern[a: i64, n: i64, tab: i64] return[i64] {
    if[(htn + 1) * 2 > htcap] {
        expr old  = ht;
        expr ocap = htcap;
        mut nc    = htcap * 2;
        if[nc < 1024] {
            set nc = 1024;
        };
        set ht    = util::mem_new[nc * 16];
        set htcap = nc;
        over[i = 0 until ocap] {
            expr v = util::ld64[old + i * 16 + 8];
            if[v != 0] {
                mut k = util::ld64[old + i * 16] & (htcap - 1);
                limit[util::ld64[ht + k * 16 + 8] != 0][k = (k + 1) & (htcap - 1)] {};
                util::st64[ht + k * 16, util::ld64[old + i * 16]];
                util::st64[ht + k * 16 + 8, v];
            };
        };
    };
    expr h = util::hash_bytes[a, n];
    mut k  = h & (htcap - 1);
    limit {
        expr v = util::ld64[ht + k * 16 + 8];
        if[v == 0] {
            break;
        };
        if[util::ld64[ht + k * 16] == h] {
            expr at = blobs.at + tab + v - 1;
            if[util::ld8[at + n] == 0 && bytes_eq[at, a, n]] {
                return v - 1;
            };
        };
        set k = (k + 1) & (htcap - 1);
    };
    expr off = blobs.n - tab;
    util::buf_mem[addr[blobs], a, n];
    util::buf_u8[addr[blobs], 0];
    util::st64[ht + k * 16, h];
    util::st64[ht + k * 16 + 8, off + 1];
    set htn += 1;
    return off;
}

func bytes_eq[a: i64, b: i64, n: i64] return[bool] {
    over[i = 0 until n] {
        if[util::ld8[a + i] != util::ld8[b + i]] {
            return false;
        };
    };
    return true;
}

// merge every mergeable output section (after binning, before placement)
func run[] {
    undo[];
    set maps.n  = 0;
    set blobs.n = 0;
    // the table of every output section is built in one buffer; their
    // starts are recorded first and the data pointers set at the end, since
    // the buffer may move while it grows
    mut starts = util::Tab[at = 0, n = 0, cap = 0, esz = 16];
    over[o = 0 until db::nosecs[]] {
        expr osp = db::osec[o];
        if[osp.nins < 2] {
            continue;
        };
        mut all = true;
        over[k = 0 until osp.nins] {
            if[!mergeable[db::ins_at[osp.ins + k]]] {
                set all = false;
            };
        };
        if[!all] {
            continue;
        };
        expr tab = blobs.n;
        set htn  = 0;
        if[ht != 0] {
            util::fill[ht, 0, htcap * 16];
        };
        expr first = db::ins_at[osp.ins];
        over[k = 0 until osp.nins] {
            expr s  = db::ins_at[osp.ins + k];
            expr sp = db::sec[s];
            expr sv = util::tab_add[addr[saved]];
            util::st64[saved.at + sv * 24, s];
            util::st64[saved.at + sv * 24 + 8, sp.data];
            util::st64[saved.at + sv * 24 + 16, sp.sz];
            set sp.msec = first + 1;
            set sp.m0   = maps.n;
            mut i: i64  = 0;
            expr d      = sp.data;
            expr n      = sp.sz;
            limit[i < n] {
                mut e = i;
                limit[e < n && util::ld8[d + e] != 0][e += 1] {};
                expr mo = intern[d + i, e - i, tab];
                expr q  = util::tab_add[addr[maps]];
                util::st64[maps.at + q * 16, i];
                util::st64[maps.at + q * 16 + 8, mo];
                set i = e + 1;
            };
            set sp.mn = maps.n - sp.m0;
            if[k > 0] {
                set sp.sz   = 0;
                set sp.data = 0;
            };
        };
        expr q = util::tab_add[addr[starts]];
        util::st64[starts.at + q * 16, first];
        util::st64[starts.at + q * 16 + 8, tab];
        set db::sec[first].sz = blobs.n - tab;
    };
    over[q = 0 until starts.n] {
        expr first              = util::ld64[starts.at + q * 16];
        set db::sec[first].data = blobs.at + util::ld64[starts.at + q * 16 + 8];
    };
}

// where offset v of merged input section s ended up
func addr_of[s: i64, v: i64] return[i64] {
    expr sp  = db::sec[s];
    mut lo   = sp.m0;
    mut hi   = lo + sp.mn - 1;
    mut best = lo;
    limit[lo <= hi] {
        expr mid = (lo + hi) / 2;
        if[util::ld64[maps.at + mid * 16] <= v] {
            set best = mid;
            set lo   = mid + 1;
        } else {
            set hi = mid - 1;
        };
    };
    expr in0  = util::ld64[maps.at + best * 16];
    expr out0 = util::ld64[maps.at + best * 16 + 8];
    return db::sec_addr[sp.msec - 1] + out0 + (v - in0);
}
