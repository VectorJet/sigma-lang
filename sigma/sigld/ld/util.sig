/*
 * sigld/ld/util — the linker's raw-memory layer: loads and stores at
 * addresses (mapped input files, the mapped output), growable record tables
 * and byte buffers in anonymous memory, string views, hashing, and the Zork
 * reports for the K (linker) codes.
 *
 * Every raw access in sigld goes through this module. The addresses come
 * from mmap and are bounds-checked by the callers against the mapping they
 * came from (input.sig checks headers and tables against the file size).
 */

use[std::io];
use[std::process::env];
use[std::platform::linux::consts];
use[std::platform::virtual_memory::mapping];
use[std::platform::syscall::calls];

// ── loads and stores ────────────────────────────────────────────────────

func ld8[a: i64] return[i64] {
    @unsafe { return deref[bitcast[a, ptr[u8]]] as i64; };
}

func ld16[a: i64] return[i64] {
    @unsafe { return deref[bitcast[a, ptr[u16]]] as i64; };
}

func ld32[a: i64] return[i64] {
    @unsafe { return deref[bitcast[a, ptr[u32]]] as i64; };
}

// a signed 32-bit load
func lds32[a: i64] return[i64] {
    @unsafe { return deref[bitcast[a, ptr[i32]]] as i64; };
}

func ld64[a: i64] return[i64] {
    @unsafe { return deref[bitcast[a, ptr[i64]]]; };
}

func st8[a: i64, v: i64] {
    @unsafe { set deref[bitcast[a, ptr[u8]]] = (v & 255) as u8; };
}

func st16[a: i64, v: i64] {
    @unsafe { set deref[bitcast[a, ptr[u16]]] = (v & 65535) as u16; };
}

func st32[a: i64, v: i64] {
    @unsafe { set deref[bitcast[a, ptr[u32]]] = (v & 4294967295) as u32; };
}

func st64[a: i64, v: i64] {
    @unsafe { set deref[bitcast[a, ptr[i64]]] = v; };
}

// a word: 8 bytes on ELF64, 4 on ELF32
func ldw[a: i64, is64: i64] return[i64] {
    if[is64 == 1] {
        return ld64[a];
    };
    return ld32[a];
}

func stw[a: i64, v: i64, is64: i64] {
    if[is64 == 1] {
        st64[a, v];
    } else {
        st32[a, v];
    };
}

func copy[dst: i64, src: i64, n: i64] {
    mut i: i64 = 0;
    limit[i + 8 <= n][i += 8] {
        st64[dst + i, ld64[src + i]];
    };
    limit[i < n][i += 1] {
        st8[dst + i, ld8[src + i]];
    };
}

func fill[dst: i64, v: i64, n: i64] {
    mut i: i64 = 0;
    expr b     = v & 255;
    expr w     = b *% 72340172838076673; // the byte in all eight lanes
    limit[i + 8 <= n][i += 8] {
        st64[dst + i, w];
    };
    limit[i < n][i += 1] {
        st8[dst + i, b];
    };
}

// fill with a 4-byte pattern (trap instructions); n and dst 4-aligned
func fill32[dst: i64, v: i64, n: i64] {
    mut i: i64 = 0;
    limit[i + 4 <= n][i += 4] {
        st32[dst + i, v];
    };
    limit[i < n][i += 1] {
        st8[dst + i, 0];
    };
}

func align_up[x: i64, a: i64] return[i64] {
    if[a <= 1] {
        return x;
    };
    return (x + a - 1) & (0 - a);
}

// v's low `bits` bits as a signed number
func sext[v: i64, bits: i64] return[i64] {
    expr m = v & ((1 << bits) - 1);
    if[((m >> (bits - 1)) & 1) == 1] {
        return m - (1 << bits);
    };
    return m;
}

// ── strings ─────────────────────────────────────────────────────────────

// the NUL-terminated string at a (bounded by lim, the end of its table)
func cstr_at[a: i64, lim: i64] return[str] {
    @unsafe {
        mut n: i64 = 0;
        limit[a + n < lim && ld8[a + n] != 0][n += 1] {};
        return view[bitcast[a, ptr[u8]], n] as str;
    };
}

func sview[a: i64, n: i64] return[str] {
    @unsafe {
        if[n == 0] {
            return "";
        };
        return view[bitcast[a, ptr[u8]], n] as str;
    };
}

func str_addr[s: str] return[i64] {
    @unsafe { return bitcast[s.data, i64]; };
}

func slen[s: str] return[i64] {
    return s.len as i64;
}

func seq[a: str, b: str] return[bool] {
    if[a.len != b.len] {
        return false;
    };
    over[i = 0 until a.len] {
        if[a[i] != b[i]] {
            return false;
        };
    };
    return true;
}

func starts[s: str, p: str] return[bool] {
    if[s.len < p.len] {
        return false;
    };
    over[i = 0 until p.len] {
        if[s[i] != p[i]] {
            return false;
        };
    };
    return true;
}

// glob match with * and ? (linker-script patterns)
func glob[pat: str, s: str] return[bool] {
    return glob_at[pat, 0, s, 0];
}

func glob_at[pat: str, pi0: i64, s: str, si0: i64] return[bool] {
    mut pi  = pi0;
    mut si  = si0;
    expr pn = slen[pat];
    expr sn = slen[s];
    limit[pi < pn] {
        expr c = pat[pi];
        if[c == 42] {
            limit[pi < pn && pat[pi] == 42][pi += 1] {};
            if[pi == pn] {
                return true;
            };
            mut k = si;
            limit[k <= sn][k += 1] {
                if[glob_at[pat, pi, s, k]] {
                    return true;
                };
            };
            return false;
        };
        if[si >= sn] {
            return false;
        };
        if[c != 63 && c != s[si]] {
            return false;
        };
        set pi += 1;
        set si += 1;
    };
    return si == sn;
}

// a decimal or 0x number; -1 when s is not one
func parse_num[s: str] return[i64] {
    expr n = slen[s];
    if[n == 0] {
        return 0 - 1;
    };
    mut v: i64 = 0;
    if[n > 2 && s[0] == 48 && (s[1] == 120 || s[1] == 88)] {
        over[i = 2 until s.len] {
            expr d = hexval[s[i] as i64];
            if[d < 0] {
                return 0 - 1;
            };
            set v = (v << 4) | d;
        };
        return v;
    };
    over[i = 0 until s.len] {
        expr c = s[i] as i64;
        if[c < 48 || c > 57] {
            return 0 - 1;
        };
        set v = v *% 10 +% (c - 48);
    };
    return v;
}

func hexval[c: i64] return[i64] {
    if[c >= 48 && c <= 57] {
        return c - 48;
    };
    if[c >= 97 && c <= 102] {
        return c - 87;
    };
    if[c >= 65 && c <= 70] {
        return c - 55;
    };
    return 0 - 1;
}

// ── hashing ─────────────────────────────────────────────────────────────

func mix[h: i64, w: i64] return[i64] {
    expr x = (h ^^ w) *% 1099511628211;
    return x ^^ ((x >> 29) & 34359738367);
}

func hash_bytes[a: i64, n: i64] return[i64] {
    mut h: i64 = 0 - 3750763034362895579;
    mut i: i64 = 0;
    limit[i + 8 <= n][i += 8] {
        set h = mix[h, ld64[a + i]];
    };
    limit[i < n][i += 1] {
        set h = mix[h, ld8[a + i]];
    };
    return mix[h, n];
}

func hash_str[s: str] return[i64] {
    return hash_bytes[str_addr[s], slen[s]];
}

// ── anonymous memory ────────────────────────────────────────────────────

func mem_new[n: i64] return[i64] {
    expr p = mapping::map_anon[align_up[n, 4096], consts::PROT_READ | consts::PROT_WRITE];
    if[p < 0 && p > 0 - 4096] {
        die["K099", "out of memory"];
    };
    return p;
}

func mem_grow[p: i64, old: i64, n: i64] return[i64] {
    if[p == 0] {
        return mem_new[n];
    };
    expr q = calls::sys_mremap[p, align_up[old, 4096], align_up[n, 4096], consts::MREMAP_MAYMOVE, 0];
    if[q < 0 && q > 0 - 4096] {
        die["K099", "out of memory"];
    };
    return q;
}

// a growable table of fixed-size records, zeroed when added
store Tab {
    mut at:  i64;
    mut n:   i64;
    mut cap: i64;
    mut esz: i64;
}

// add a zeroed record; its index
func tab_add[t: noescape ptr[Tab]] return[i64] {
    if[t.n == t.cap] {
        mut nc = t.cap * 2;
        if[nc < 64] {
            set nc = 64;
        };
        set t.at  = mem_grow[t.at, t.cap * t.esz, nc * t.esz];
        set t.cap = nc;
    };
    expr i = t.n;
    fill[t.at + i * t.esz, 0, t.esz];
    set t.n += 1;
    return i;
}

func tab_addr[t: noescape ptr[Tab], i: i64] return[i64] {
    return t.at + i * t.esz;
}

// ── byte buffers ────────────────────────────────────────────────────────

store Buf {
    mut at:  i64;
    mut n:   i64;
    mut cap: i64;
}

func buf_new[] return[Buf] {
    return Buf[at = 0, n = 0, cap = 0];
}

func buf_need[b: noescape ptr[Buf], k: i64] {
    if[b.n + k > b.cap] {
        mut nc = b.cap * 2;
        if[nc < 4096] {
            set nc = 4096;
        };
        limit[nc < b.n + k][nc = nc * 2] {};
        set b.at  = mem_grow[b.at, b.cap, nc];
        set b.cap = nc;
    };
}

func buf_u8[b: noescape ptr[Buf], v: i64] {
    buf_need[b, 1];
    st8[b.at + b.n, v];
    set b.n += 1;
}

func buf_u16[b: noescape ptr[Buf], v: i64] {
    buf_need[b, 2];
    st16[b.at + b.n, v];
    set b.n += 2;
}

func buf_u32[b: noescape ptr[Buf], v: i64] {
    buf_need[b, 4];
    st32[b.at + b.n, v];
    set b.n += 4;
}

func buf_u64[b: noescape ptr[Buf], v: i64] {
    buf_need[b, 8];
    st64[b.at + b.n, v];
    set b.n += 8;
}

func buf_mem[b: noescape ptr[Buf], a: i64, n: i64] {
    buf_need[b, n];
    copy[b.at + b.n, a, n];
    set b.n += n;
}

func buf_str[b: noescape ptr[Buf], s: str] {
    buf_mem[b, str_addr[s], slen[s]];
}

// s and a NUL; the offset it starts at
func buf_cstr[b: noescape ptr[Buf], s: str] return[i64] {
    expr at = b.n;
    buf_str[b, s];
    buf_u8[b, 0];
    return at;
}

func buf_num[b: noescape ptr[Buf], v0: i64] {
    mut v = v0;
    if[v < 0] {
        buf_u8[b, 45];
        set v = 0 - v;
    };
    mut d: array[u8, 24];
    mut k: i64 = 0;
    limit[k == 0 || v > 0][k += 1] {
        set d[k] = ((v % 10) + 48) as u8;
        set v    = v / 10;
    };
    limit[k > 0] {
        set k -= 1;
        buf_u8[b, d[k] as i64];
    };
}

func buf_hex[b: noescape ptr[Buf], v: i64] {
    buf_str[b, "0x"];
    mut started = false;
    mut sh: i64 = 60;
    limit[sh >= 0][sh -= 4] {
        expr d = (v >> sh) & 15;
        if[d != 0 || started || sh == 0] {
            set started = true;
            if[d < 10] {
                buf_u8[b, d + 48];
            } else {
                buf_u8[b, d + 87];
            };
        };
    };
}

func buf_pad[b: noescape ptr[Buf], a: i64] {
    limit[b.n % a != 0] {
        buf_u8[b, 0];
    };
}

// a string that outlives the buffers it was built in
mut g_strs = Buf[at = 0, n = 0, cap = 0];

func keep[s: str] return[str] {
    // strings are copied into chunks that never move
    expr n = slen[s];
    if[g_strs.n + n > g_strs.cap] {
        mut c: i64 = 1048576;
        if[n > c] {
            set c = align_up[n, 4096];
        };
        set g_strs.at  = mem_new[c];
        set g_strs.n   = 0;
        set g_strs.cap = c;
    };
    expr at = g_strs.at + g_strs.n;
    copy[at, str_addr[s], n];
    set g_strs.n += n;
    return sview[at, n];
}

mut g_tmp = Buf[at = 0, n = 0, cap = 0];

func cat[a: str, b: str] return[str] {
    set g_tmp.n = 0;
    buf_str[addr[g_tmp], a];
    buf_str[addr[g_tmp], b];
    return keep[sview[g_tmp.at, g_tmp.n]];
}

func cat3[a: str, b: str, c: str] return[str] {
    return cat[cat[a, b], c];
}

func num_str[v: i64] return[str] {
    set g_tmp.n = 0;
    buf_num[addr[g_tmp], v];
    return keep[sview[g_tmp.at, g_tmp.n]];
}

func hex_str[v: i64] return[str] {
    set g_tmp.n = 0;
    buf_hex[addr[g_tmp], v];
    return keep[sview[g_tmp.at, g_tmp.n]];
}

/*
 * ── diagnostics (Zork protocol, book ch. 23; K codes, appendix A.10) ────
 *
 * sigc names a report file in SIGMA_ZORK_REPORTS when it runs sigld: each
 * report is one record of that file, and sigc replays it through its own
 * Zork (sigma/zork/ingest.sig), so a link error is printed, grouped, counted
 * and summarized like any other. Without the variable the linker prints
 * Zork's text form itself, as the toolchain's C tools do.
 *
 *   Z2 phase code path line col msg where expected actual why fix note insert remove symbol
 *
 * The fields are tab-separated; tab, newline and backslash are escaped. The
 * linker has no source position: path is empty and line and col are 0.
 */

mut g_errors: i64     = 0;
mut g_max_errors: i64 = 20;
mut g_quiet_warn: i64 = 0;

mut g_repbuf     = Buf[at = 0, n = 0, cap = 0];
mut g_repfd: i64 = 0 - 2; // -2 not looked up yet, -1 no report file

func report_fd[] return[i64] {
    if[g_repfd != 0 - 2] {
        return g_repfd;
    };
    expr p = env::get["SIGMA_ZORK_REPORTS"];
    if[slen[p] == 0] {
        set g_repfd = 0 - 1;
        return g_repfd;
    };
    mut b = buf_new[];
    buf_cstr[addr[b], p];
    mut fd = calls::sys_openat[
        consts::AT_FDCWD,
        b.at,
        consts::O_WRONLY | consts::O_CREAT | consts::O_APPEND | consts::O_CLOEXEC,
        420,
    ];
    if[fd < 0] {
        set fd = 0 - 1;
    };
    set g_repfd = fd;
    return fd;
}

// one tab-separated record field: a tab, then s with tab, newline and
// backslash escaped
func rep_field[b: noescape ptr[Buf], s: str] {
    buf_u8[b, 9];
    mut i: i64 = 0;
    limit[i < slen[s]][i += 1] {
        expr c = s[i] as i64;
        if[c == 9] {
            buf_str[b, "\\t"];
        } elif[c == 10] {
            buf_str[b, "\\n"];
        } elif[c == 92] {
            buf_str[b, "\\\\"];
        } else {
            buf_u8[b, c];
        };
    };
}

// send the frame as one report record to sigc
func rep_send[code: str, msg: str, note: str, where: str, symbol: str] {
    expr fd        = report_fd[];
    set g_repbuf.n = 0;
    buf_str[addr[g_repbuf], "Z2"];
    rep_field[addr[g_repbuf], "8"]; // phase 8: Link
    rep_field[addr[g_repbuf], code];
    rep_field[addr[g_repbuf], ""];  // no source path
    rep_field[addr[g_repbuf], "0"]; // no line
    rep_field[addr[g_repbuf], "0"]; // no column
    rep_field[addr[g_repbuf], msg];
    rep_field[addr[g_repbuf], where];
    rep_field[addr[g_repbuf], ""]; // expected
    rep_field[addr[g_repbuf], ""]; // actual
    rep_field[addr[g_repbuf], ""]; // why: std/zork/explain.sig has the words
    rep_field[addr[g_repbuf], ""]; // fix
    rep_field[addr[g_repbuf], note];
    rep_field[addr[g_repbuf], ""]; // insert
    rep_field[addr[g_repbuf], ""]; // remove
    rep_field[addr[g_repbuf], symbol];
    buf_u8[addr[g_repbuf], 10];
    calls::sys_write[fd, g_repbuf.at, g_repbuf.n];
}

// send one report, with the frame fields where (the construct) and symbol
func report_line[kind: str, code: str, msg: str, note: str, where: str, symbol: str] {
    // a note (-v) is progress, not a diagnostic: it stays on stderr, so a
    // verbose link still shows its relink decisions under sigc
    if[report_fd[] >= 0 && !seq[kind, "note"]] {
        rep_send[code, msg, note, where, symbol];
        return;
    };
    if[seq[note, ""]] {
        io::eprint[["[Zork][Link] ", kind, "[", code, "]: ", msg, "\n"]];
    } else {
        io::eprint[["[Zork][Link] ", kind, "[", code, "]: ", msg, "\n   = note: ", note, "\n"]];
    };
}

func report[kind: str, code: str, msg: str, note: str] {
    report_line[kind, code, msg, note, "", ""];
}

// a report whose frame names the construct and the symbol
func report_frame[kind: str, code: str, msg: str, note: str, where: str, symbol: str] {
    report_line[kind, code, msg, note, where, symbol];
}

func error[code: str, msg: str] {
    error2[code, msg, ""];
}

func error2[code: str, msg: str, note: str] {
    report["error", code, msg, note];
    set g_errors += 1;
    if[g_max_errors > 0 && g_errors >= g_max_errors] {
        io::eprint[["[Zork][Link] stopped after ", g_errors, " errors\n"]];
        quit[1];
    };
}

// an error with the frame fields a link error adds: where (the construct it
// is in) and symbol (the name the report is about)
func error4[code: str, msg: str, note: str, where: str, symbol: str] {
    report_frame["error", code, msg, note, where, symbol];
    set g_errors += 1;
    if[g_max_errors > 0 && g_errors >= g_max_errors] {
        io::eprint[["[Zork][Link] stopped after ", g_errors, " errors\n"]];
        quit[1];
    };
}

func warn[code: str, msg: str] {
    if[g_quiet_warn == 0] {
        report["warning", code, msg, ""];
    };
}

func die[code: str, msg: str] {
    report["error", code, msg, ""];
    quit[1];
}

func die2[code: str, msg: str, note: str] {
    report["error", code, msg, note];
    quit[1];
}

// leave now (a failed link removes nothing it did not create)
mut g_cleanup: str = "";

func quit[status: i64] {
    if[slen[g_cleanup] > 0] {
        unlink_path[g_cleanup];
    };
    calls::sys_exit_group[status];
}

func unlink_path[p: str] {
    mut b = buf_new[];
    buf_cstr[addr[b], p];
    calls::sys_unlinkat[consts::AT_FDCWD, b.at, 0];
}

// ── time (--time) ───────────────────────────────────────────────────────

func now_ns[] return[i64] {
    mut ts: array[i64, 2];
    @unsafe {
        calls::sys_clock_gettime[1, bitcast[addr[ts[0]], i64]];
    };
    return ts[0] * 1000000000 + ts[1];
}

func ends[s: str, p: str] return[bool] {
    if[s.len < p.len] {
        return false;
    };
    expr k = slen[s] - slen[p];
    over[i = 0 until p.len] {
        if[s[k + (i as i64)] != p[i]] {
            return false;
        };
    };
    return true;
}

func contains[s: str, p: str] return[bool] {
    expr n     = slen[s];
    expr m     = slen[p];
    mut i: i64 = 0;
    limit[i + m <= n][i += 1] {
        if[seq[sview[str_addr[s] + i, m], p]] {
            return true;
        };
    };
    return false;
}

// the directory part of a path ("." when there is none)
func dir_of[p: str] return[str] {
    mut k = slen[p];
    limit[k > 0 && p[k - 1] != 47][k -= 1] {};
    if[k == 0] {
        return ".";
    };
    return sview[str_addr[p], k - 1];
}

func basename_of[p: str] return[str] {
    mut k = slen[p];
    limit[k > 0 && p[k - 1] != 47][k -= 1] {};
    return sview[str_addr[p] + k, slen[p] - k];
}
