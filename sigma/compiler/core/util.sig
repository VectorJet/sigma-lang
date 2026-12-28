// core/util — collections, text and file helpers shared by the whole compiler:
// vectors, string concatenation, reading and writing files, SHA-256.

use[
    AT_REMOVEDIR,
    DT_DIR,
    DT_UNKNOWN,
    O_DIRECTORY,
    O_NOFOLLOW,
    SYS_CLOCK_GETTIME,
    SYS_CLOSE,
    SYS_GETDENTS64,
    SYS_GETPID,
    SYS_LSTAT,
    SYS_MKDIR,
    SYS_OPEN,
    SYS_OPENAT,
    SYS_RENAME,
    SYS_STAT,
    SYS_UNLINKAT,
    from defs
];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_data,
    buf_int,
    buf_len,
    buf_new,
    byte_at,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_eq,
    cstr_len,
    dir_exists,
    fe_alloc,
    fe_alloc_like,
    fe_copy,
    fe_cstr_of,
    fe_fa_store,
    fe_grow,
    fe_keep_begin,
    fe_keep_end,
    fe_perm_begin,
    fe_perm_end,
    fe_syscall,
    mem_eq,
    read_file,
    write_file,
    from rt
];
use[path_dir, proj_cwd from sigma::compiler::core::hooks];

mut G_shak: i64 = 0;

const M32: i64 = 4294967295;

// a growable array of i64 (handles, C strings, numbers)
store vec_header {
    mut items: i64; // the entries: cap slots of 8 bytes
    mut len:   i64;
    mut cap:   i64;
}

// the hot vector operations read the header in place: sigil does not inline calls
func as_vec[v: i64] return[ptr[vec_header]] {
    @unsafe {
        return bitcast[v, ptr[vec_header]];
    };
}

export func vec_new[] return[i64] {
    expr v              = fe_alloc[sizeof[vec_header] as i64];
    set as_vec[v].items = fe_alloc[64];
    set as_vec[v].cap   = 8;
    return v;
}

export func vec_push[v: i64, x_text: cstr] {
    expr x = cstr_addr[x_text];
    @unsafe {
        expr h = bitcast[v, ptr[vec_header]];
        if[h.len == h.cap] {
            set h.items = fe_grow[h.items, h.len *% 8];
            set h.cap   = h.len *% 2;
        };
        fe_fa_store[v, x];
        set deref[bitcast[h.items +% h.len *% 8, ptr[i64]]] = x;
        set h.len += 1;
    };
}

export func vec_len[v: i64] return[i64] {
    @unsafe {
        return bitcast[v, ptr[vec_header]].len;
    };
}

export func vec_at[v: i64, i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[bitcast[v, ptr[vec_header]].items +% i *% 8, ptr[i64]]];
    };
}

// the items as one array of addresses, an argv; good until the next push
export func vec_words[v: i64] return[i64] {
    @unsafe {
        return bitcast[v, ptr[vec_header]].items;
    };
}

export func vec_put[v: i64, i: i64, x: i64] {
    @unsafe {
        set deref[bitcast[bitcast[v, ptr[vec_header]].items +% i *% 8, ptr[i64]]] = x;
    };
}

// remove entry i, moving the last entry into its place
export func vec_swap_remove[v: i64, i: i64] {
    @unsafe {
        expr h = bitcast[v, ptr[vec_header]];
        set h.len -= 1;
        set deref[bitcast[h.items +% i *% 8, ptr[i64]]] = deref[bitcast[h.items +% h.len *% 8, ptr[i64]]];
    };
}

// a clock_gettime timespec
store timespec {
    mut secs:  i64;
    mut nanos: i64;
}

func clock_now[clock: i64] return[ptr[timespec]] {
    expr ts = fe_alloc[sizeof[timespec] as i64];
    fe_syscall[SYS_CLOCK_GETTIME, cstr_at[clock], ts, 0, 0, 0];
    @unsafe {
        return bitcast[ts, ptr[timespec]];
    };
}

// seconds since the epoch (CLOCK_REALTIME)
export func wall_clock_secs[] return[i64] {
    return clock_now[0].secs;
}

// one entry of a directory listing
store dir_entry {
    mut name: i64; // C string
    mut kind: i64; // DT_*: DT_UNKNOWN when the file system does not say
}

const DIRENT_BUF: i64 = 32768;

func as_dir_entry[h: i64] return[ptr[dir_entry]] {
    @unsafe {
        return bitcast[h, ptr[dir_entry]];
    };
}

// a linux_dirent64 at p: +16 record length (u16), +18 type, +19 name
func dirent_record_len[p: i64] return[i64] {
    return byte_at[p, 16] +% byte_at[p, 17] *% 256;
}

/*
 * the entries of directory dir, without "." and "..": a vec of dir_entry
 * handles (dirent_name, dirent_kind), or 0 when dir cannot be opened
 */
// remove everything under dir (dot files too), then leave dir itself; a
// subdirectory is opened with O_NOFOLLOW, so a link swapped in while this
// runs cannot lead the walk where the link points
export func rmtree[dir: i64] {
    expr fd = fe_syscall[SYS_OPEN, cstr_at[dir], O_DIRECTORY, 0, 0, 0];
    if[fd < 0] {
        return;
    };
    rmtree_fd[fd];
}

func rmtree_fd[fd: i64] {
    expr entries = dir_entries_fd[fd];
    mut i: i64   = 0;
    limit[i < vec_len[entries]][i +%= 1] {
        expr e    = vec_at[entries, i];
        expr name = cstr_addr[dirent_name[e]];
        if[dirent_kind[e] == DT_DIR] {
            expr sub = fe_syscall[SYS_OPENAT, cstr_at[fd], name, O_DIRECTORY | O_NOFOLLOW, 0, 0];
            if[sub >= 0] {
                rmtree_fd[sub];
            };
            fe_syscall[SYS_UNLINKAT, cstr_at[fd], name, AT_REMOVEDIR, 0, 0];
        } else {
            fe_syscall[SYS_UNLINKAT, cstr_at[fd], name, 0, 0, 0];
        };
    };
    fe_syscall[SYS_CLOSE, cstr_at[fd], 0, 0, 0, 0];
}

export func dir_entries[dir: i64] return[i64] {
    expr fd = fe_syscall[SYS_OPEN, cstr_at[dir], O_DIRECTORY, 0, 0, 0];
    if[fd < 0] {
        return 0;
    };
    expr out = dir_entries_fd[fd];
    fe_syscall[SYS_CLOSE, cstr_at[fd], 0, 0, 0, 0];
    return out;
}

// the entries of the directory open as fd (left open), as dir_entries
export func dir_entries_fd[fd: i64] return[i64] {
    expr out   = vec_new[];
    expr b     = fe_alloc[DIRENT_BUF];
    mut n: i64 = fe_syscall[SYS_GETDENTS64, cstr_at[fd], b, DIRENT_BUF, 0, 0];
    limit[n > 0] {
        mut off: i64 = 0;
        limit[off < n] {
            expr rec = b +% off;
            expr len = dirent_record_len[rec];
            if[len < 1] {
                break; // (the layout never lets this happen)
            };
            expr name = rec +% 19;
            if[!dirent_is_dot[name]] {
                expr e                   = fe_alloc[sizeof[dir_entry] as i64];
                set as_dir_entry[e].name = fe_cstr_of[name, cstr_len[cstr_at[name]]];
                set as_dir_entry[e].kind = byte_at[rec, 18];
                vec_push[out, cstr_at[e]];
            };
            set off += len;
        };
        set n = fe_syscall[SYS_GETDENTS64, cstr_at[fd], b, DIRENT_BUF, 0, 0];
    };
    return out;
}

// "." or ".."
func dirent_is_dot[name: i64] return[bool] {
    if[byte_of[name] != '.' as i64] {
        return false;
    };
    expr second = byte_at[name, 1];
    return second == 0 || (second == '.' as i64 && byte_at[name, 2] == 0);
}

export func dirent_name[e: i64] return[cstr] {
    return cstr_at[as_dir_entry[e].name];
}

export func dirent_kind[e: i64] return[i64] {
    return as_dir_entry[e].kind;
}

// a directory, or an entry whose kind the file system does not report
export func dirent_maybe_dir[e: i64] return[i64] {
    expr k = as_dir_entry[e].kind;
    return (k == DT_DIR || k == DT_UNKNOWN) as i64;
}

// entry e of directory listing lives at path: is it a directory? An
// entry of unknown kind is looked at
export func dirent_is_dir_at[e: i64, path: i64] return[i64] {
    expr k = as_dir_entry[e].kind;
    if[k == DT_UNKNOWN] {
        return dir_exists[path];
    };
    return (k == DT_DIR) as i64;
}

// the fields of an x86_64 struct stat that the compiler reads
store stat_record {
    mut dev:      i64;
    mut ino:      i64;
    mut nlink:    i64;
    mut mode_uid: i64; // st_mode, st_uid (u32 each)
    mut gid:      i64; // st_gid (u32), padding
    mut rdev:     i64;
    mut bytes:    i64; // st_size
    mut blksize:  i64;
    mut blocks:   i64;
    mut atime:    i64;
    mut atime_ns: i64;
    mut mtime:    i64;
    mut mtime_ns: i64;
    mut ctime:    i64;
    mut ctime_ns: i64;
    mut reserved: array[i64, 3];
}

func as_stat[h: i64] return[ptr[stat_record]] {
    @unsafe {
        return bitcast[h, ptr[stat_record]];
    };
}

// util is reached through foreign declarations, which cannot name its
// stores: other modules read a stat through these
export func stat_bytes[st: i64] return[cstr] {
    return cstr_at[as_stat[st].bytes];
}

export func stat_mtime[st: i64] return[cstr] {
    return cstr_at[as_stat[st].mtime];
}

// lstat of path: a stat_record handle, or 0 when it fails
export func lstat_of[path: i64] return[i64] {
    expr st = fe_alloc[sizeof[stat_record] as i64];
    if[fe_syscall[SYS_LSTAT, cstr_at[path], st, 0, 0, 0] != 0] {
        return 0;
    };
    return st;
}

// the end of the line that starts at `at` in p[0..n): its '\n', or n
export func line_end[p: i64, n: i64, at: i64] return[i64] {
    mut i: i64 = at;
    limit[i < n && byte_at[p, i] != '\n' as i64][i +%= 1] {};
    return i;
}

// a C string built from parts
export func cat2[a_text: cstr, b_text: cstr] return[cstr] {
    expr x = buf_new[64];
    buf_cstr[x, a_text];
    buf_cstr[x, b_text];
    return cstr_at[buf_cstr_copy[x]];
}

export func cat3[a_text: cstr, b_text: cstr, c_text: cstr] return[cstr] {
    return cat2[cat2[a_text, b_text], c_text];
}

export func int_text[v: i64] return[i64] {
    expr x = buf_new[24];
    buf_int[x, v];
    return buf_cstr_copy[x];
}

export func ends_with[s: i64, w_text: cstr] return[i64] {
    expr n = cstr_len[cstr_at[s]];
    expr m = cstr_len[w_text];
    if[n < m] {
        return 0;
    };
    return mem_eq[s +% n -% m, m, w_text, m];
}

export func write_text[p: i64, s_text: cstr] return[i64] {
    expr b = buf_new[64];
    buf_cstr[b, s_text];
    return write_file[cstr_at[p], b];
}

// a file's contents as a C string, without a trailing newline; 0 if missing
export func read_text[p: i64] return[i64] {
    expr b = read_file[p];
    if[b == 0] {
        return 0;
    };
    mut n: i64 = buf_len[b];
    limit[n > 0 && byte_at[buf_data[b], n -% 1] == '\n' as i64][n -%= 1] {};
    return fe_cstr_of[buf_data[b], n];
}

// mkdir -p for the directory part of path
export func mkdir_parents[path: i64] {
    expr n     = cstr_len[cstr_at[path]];
    mut i: i64 = 1;
    limit[i < n][i +%= 1] {
        if[byte_at[path, i] == '/' as i64] {
            fe_syscall[SYS_MKDIR, cstr_at[fe_cstr_of[path, i]], 493, 0, 0, 0];
        };
    };
}

// a path shown relative to the working directory when it is inside it
export func rel_path[p: i64] return[cstr] {
    expr c = cat2[proj_cwd[], "/"];
    expr n = cstr_len[c];
    if[cstr_len[cstr_at[p]] > n && mem_eq[p, n, c, n] == 1] {
        return cstr_at[p +% n];
    };
    return cstr_at[p];
}

// "size mtime" of a file, for the tools' identity
export func stat_id[p: i64] return[cstr] {
    @unsafe {
        expr st = fe_alloc[160];
        expr b  = buf_new[64];
        buf_cstr[b, cstr_at[p]];
        if[fe_syscall[SYS_STAT, cstr_at[p], st, 0, 0, 0] == 0] {
            buf_byte[b, 32];
            buf_int[b, deref[bitcast[st +% 48, rawptr], i64]];
            buf_byte[b, 32];
            buf_int[b, deref[bitcast[st +% 88, rawptr], i64]];
            buf_byte[b, 32];
            buf_int[b, deref[bitcast[st +% 96, rawptr], i64]];
        };
        buf_byte[b, 10];
        return cstr_at[buf_cstr_copy[b]];
    };
}

export func sha_load[dst: i64, text_text: cstr] {
    expr text = cstr_addr[text_text];
    @unsafe {
        mut i: i64    = 0;
        mut k: i64    = 0;
        mut v: i64    = 0;
        mut seen: i64 = 0;
        limit {
            expr c = byte_at[text, i];
            if[c >= 48 && c <= 57] {
                set v    = v *% 10 +% c -% 48;
                set seen = 1;
            } else {
                if[seen == 1] {
                    set deref[bitcast[dst +% k *% 8, rawptr], i64] = v;
                    set k += 1;
                };
                set v    = 0;
                set seen = 0;
                if[c == 0] {
                    return;
                };
            };
            set i += 1;
        };
    };
}

export func rotr[x: i64, n: i64] return[i64] {
    return ((x >> n) | (x << (32 -% n))) & M32;
}

/*
 * written for a backend that does not inline: rotations by a doubled word
 * ((x | x << 32) >> n), eight rounds per pass so the state never shuffles,
 * and whole blocks hashed in place (only the tail is copied)
 * one 64-byte block at q into the state hh; w is 64 words of scratch
 */
func sha_block[hh: i64, q: i64, w: i64] {
    @unsafe {
        expr k     = G_shak;
        mut i: i64 = 0;
        limit[i < 64][i +%= 4] {
            expr r = q +% i;
            set deref[
                bitcast[
                    w +% i *% 2,
                    rawptr,
                ],
                i64,
            ] = (byte_of[r] << 24) | (byte_at[r, 1] << 16) | (byte_at[r, 2] << 8) | byte_at[r, 3];
        };
        set i = 128;
        limit[i < 512][i +%= 8] {
            expr x  = deref[bitcast[w +% i -% 120, rawptr], i64];
            expr y  = deref[bitcast[w +% i -% 16, rawptr], i64];
            expr xx = x | (x << 32);
            expr yy = y | (y << 32);
            expr s0 = (((xx >> 7) ^^ (xx >> 18)) & M32) ^^ (x >> 3);
            expr s1 = (((yy >> 17) ^^ (yy >> 19)) & M32) ^^ (y >> 10);
            set deref[
                bitcast[
                    w +% i,
                    rawptr,
                ],
                i64,
            ] = (deref[
                bitcast[w +% i -% 128, rawptr],
                i64,
            ] +% s0 +% deref[bitcast[w +% i -% 56, rawptr], i64] +% s1) & M32;
        };
        mut va: i64 = deref[bitcast[hh +% 0, rawptr], i64];
        mut vb: i64 = deref[bitcast[hh +% 8, rawptr], i64];
        mut vc: i64 = deref[bitcast[hh +% 16, rawptr], i64];
        mut vd: i64 = deref[bitcast[hh +% 24, rawptr], i64];
        mut ve: i64 = deref[bitcast[hh +% 32, rawptr], i64];
        mut vf: i64 = deref[bitcast[hh +% 40, rawptr], i64];
        mut vg: i64 = deref[bitcast[hh +% 48, rawptr], i64];
        mut vh: i64 = deref[bitcast[hh +% 56, rawptr], i64];
        set i       = 0;
        limit[i < 512][i +%= 64] {
            expr e0 = ve | (ve << 32);
            expr a0 = va | (va << 32);
            expr t0 = vh +% (((e0 >> 6) ^^ (e0 >> 11) ^^ (e0 >> 25)) & M32) +% (vg ^^ (ve & (vf ^^ vg))) +% deref[
                bitcast[k +% i +% 0, rawptr],
                i64,
            ] +% deref[bitcast[w +% i +% 0, rawptr], i64];
            set vd  = (vd +% t0) & M32;
            set vh  = (t0 +% (((a0 >> 2) ^^ (a0 >> 13) ^^ (a0 >> 22)) & M32) +% ((va & vb) | (vc & (va | vb)))) & M32;
            expr e1 = vd | (vd << 32);
            expr a1 = vh | (vh << 32);
            expr t1 = vg +% (((e1 >> 6) ^^ (e1 >> 11) ^^ (e1 >> 25)) & M32) +% (vf ^^ (vd & (ve ^^ vf))) +% deref[
                bitcast[k +% i +% 8, rawptr],
                i64,
            ] +% deref[bitcast[w +% i +% 8, rawptr], i64];
            set vc  = (vc +% t1) & M32;
            set vg  = (t1 +% (((a1 >> 2) ^^ (a1 >> 13) ^^ (a1 >> 22)) & M32) +% ((vh & va) | (vb & (vh | va)))) & M32;
            expr e2 = vc | (vc << 32);
            expr a2 = vg | (vg << 32);
            expr t2 = vf +% (((e2 >> 6) ^^ (e2 >> 11) ^^ (e2 >> 25)) & M32) +% (ve ^^ (vc & (vd ^^ ve))) +% deref[
                bitcast[k +% i +% 16, rawptr],
                i64,
            ] +% deref[bitcast[w +% i +% 16, rawptr], i64];
            set vb  = (vb +% t2) & M32;
            set vf  = (t2 +% (((a2 >> 2) ^^ (a2 >> 13) ^^ (a2 >> 22)) & M32) +% ((vg & vh) | (va & (vg | vh)))) & M32;
            expr e3 = vb | (vb << 32);
            expr a3 = vf | (vf << 32);
            expr t3 = ve +% (((e3 >> 6) ^^ (e3 >> 11) ^^ (e3 >> 25)) & M32) +% (vd ^^ (vb & (vc ^^ vd))) +% deref[
                bitcast[k +% i +% 24, rawptr],
                i64,
            ] +% deref[bitcast[w +% i +% 24, rawptr], i64];
            set va  = (va +% t3) & M32;
            set ve  = (t3 +% (((a3 >> 2) ^^ (a3 >> 13) ^^ (a3 >> 22)) & M32) +% ((vf & vg) | (vh & (vf | vg)))) & M32;
            expr e4 = va | (va << 32);
            expr a4 = ve | (ve << 32);
            expr t4 = vd +% (((e4 >> 6) ^^ (e4 >> 11) ^^ (e4 >> 25)) & M32) +% (vc ^^ (va & (vb ^^ vc))) +% deref[
                bitcast[k +% i +% 32, rawptr],
                i64,
            ] +% deref[bitcast[w +% i +% 32, rawptr], i64];
            set vh  = (vh +% t4) & M32;
            set vd  = (t4 +% (((a4 >> 2) ^^ (a4 >> 13) ^^ (a4 >> 22)) & M32) +% ((ve & vf) | (vg & (ve | vf)))) & M32;
            expr e5 = vh | (vh << 32);
            expr a5 = vd | (vd << 32);
            expr t5 = vc +% (((e5 >> 6) ^^ (e5 >> 11) ^^ (e5 >> 25)) & M32) +% (vb ^^ (vh & (va ^^ vb))) +% deref[
                bitcast[k +% i +% 40, rawptr],
                i64,
            ] +% deref[bitcast[w +% i +% 40, rawptr], i64];
            set vg  = (vg +% t5) & M32;
            set vc  = (t5 +% (((a5 >> 2) ^^ (a5 >> 13) ^^ (a5 >> 22)) & M32) +% ((vd & ve) | (vf & (vd | ve)))) & M32;
            expr e6 = vg | (vg << 32);
            expr a6 = vc | (vc << 32);
            expr t6 = vb +% (((e6 >> 6) ^^ (e6 >> 11) ^^ (e6 >> 25)) & M32) +% (va ^^ (vg & (vh ^^ va))) +% deref[
                bitcast[k +% i +% 48, rawptr],
                i64,
            ] +% deref[bitcast[w +% i +% 48, rawptr], i64];
            set vf  = (vf +% t6) & M32;
            set vb  = (t6 +% (((a6 >> 2) ^^ (a6 >> 13) ^^ (a6 >> 22)) & M32) +% ((vc & vd) | (ve & (vc | vd)))) & M32;
            expr e7 = vf | (vf << 32);
            expr a7 = vb | (vb << 32);
            expr t7 = va +% (((e7 >> 6) ^^ (e7 >> 11) ^^ (e7 >> 25)) & M32) +% (vh ^^ (vf & (vg ^^ vh))) +% deref[
                bitcast[k +% i +% 56, rawptr],
                i64,
            ] +% deref[bitcast[w +% i +% 56, rawptr], i64];
            set ve = (ve +% t7) & M32;
            set va = (t7 +% (((a7 >> 2) ^^ (a7 >> 13) ^^ (a7 >> 22)) & M32) +% ((vb & vc) | (vd & (vb | vc)))) & M32;
        };
        set deref[bitcast[hh +% 0, rawptr], i64]  = (deref[bitcast[hh +% 0, rawptr], i64] +% va) & M32;
        set deref[bitcast[hh +% 8, rawptr], i64]  = (deref[bitcast[hh +% 8, rawptr], i64] +% vb) & M32;
        set deref[bitcast[hh +% 16, rawptr], i64] = (deref[bitcast[hh +% 16, rawptr], i64] +% vc) & M32;
        set deref[bitcast[hh +% 24, rawptr], i64] = (deref[bitcast[hh +% 24, rawptr], i64] +% vd) & M32;
        set deref[bitcast[hh +% 32, rawptr], i64] = (deref[bitcast[hh +% 32, rawptr], i64] +% ve) & M32;
        set deref[bitcast[hh +% 40, rawptr], i64] = (deref[bitcast[hh +% 40, rawptr], i64] +% vf) & M32;
        set deref[bitcast[hh +% 48, rawptr], i64] = (deref[bitcast[hh +% 48, rawptr], i64] +% vg) & M32;
        set deref[bitcast[hh +% 56, rawptr], i64] = (deref[bitcast[hh +% 56, rawptr], i64] +% vh) & M32;
    };
}

export func sha256_hex[p: i64, n: i64] return[i64] {
    @unsafe {
        if[G_shak == 0] {
            fe_perm_begin[];
            set G_shak = fe_alloc[64 *% 8];
            fe_perm_end[];
            sha_load[
                G_shak,
                "1116352408 1899447441 3049323471 3921009573 961987163 1508970993 2453635748 2870763221 3624381080 310598401 607225278 1426881987 1925078388 2162078206 2614888103 3248222580 3835390401 4022224774 264347078 604807628 770255983 1249150122 1555081692 1996064986 2554220882 2821834349 2952996808 3210313671 3336571891 3584528711 113926993 338241895 666307205 773529912 1294757372 1396182291 1695183700 1986661051 2177026350 2456956037 2730485921 2820302411 3259730800 3345764771 3516065817 3600352804 4094571909 275423344 430227734 506948616 659060556 883997877 958139571 1322822218 1537002063 1747873779 1955562222 2024104815 2227730452 2361852424 2428436474 2756734187 3204031479 3329325298",
            ];
        };
        expr hh = fe_alloc[8 *% 8];
        sha_load[
            hh,
            "1779033703 3144134277 1013904242 2773480762 1359893119 2600822924 528734635 1541459225",
        ];
        expr w       = fe_alloc[64 *% 8];
        mut off: i64 = 0;
        limit[off +% 64 <= n][off +%= 64] {
            sha_block[hh, p +% off, w];
        };
        // the last partial block, the 0x80 marker and the bit length
        expr r  = n -% off;
        expr tl = fe_alloc[128];
        fe_copy[tl, p +% off, r];
        set deref[bitcast[tl +% r, rawptr], u8] = (128) as u8;
        mut tn: i64                             = 64;
        if[r +% 9 > 64] {
            set tn = 128;
        };
        expr bits  = n *% 8;
        mut j: i64 = 0;
        limit[j < 8][j +%= 1] {
            set deref[bitcast[tl +% tn -% 1 -% j, rawptr], u8] = ((bits >> (j *% 8)) & 255) as u8;
        };
        sha_block[hh, tl, w];
        if[tn == 128] {
            sha_block[hh, tl +% 64, w];
        };
        expr out = buf_new[72];
        set j    = 0;
        limit[j < 8][j +%= 1] {
            expr x      = deref[bitcast[hh +% j *% 8, rawptr], i64];
            mut sh: i64 = 28;
            limit[sh >= 0][sh -%= 4] {
                expr dg = (x >> sh) & 15;
                if[dg < 10] {
                    buf_byte[out, 48 +% dg];
                } else {
                    buf_byte[out, 87 +% dg];
                };
            };
        };
        return buf_cstr_copy[out];
    };
}

export func sha_buf[b: i64] return[i64] {
    return sha256_hex[buf_data[b], buf_len[b]];
}

export func dir_or_dot[p: i64] return[cstr] {
    expr d: cstr = path_dir[p];
    if[byte_of[cstr_addr[d]] == 0] {
        return ".";
    };
    return d;
}

// a file's contents hashed into b ("missing" when it cannot be read)
export func hash_file_into[b: i64, p: i64] {
    expr h: cstr = cstr_at[file_sha[p]];
    if[h == null] {
        buf_cstr[b, "missing"];
    } else {
        buf_cstr[b, h];
    };
    buf_byte[b, 10];
}

/* ── file hash memo ───────────────────────────────────────────────────────
 * file_sha[p] is sha256 of a file's contents, remembered by path and stat
 * identity (dev ino size mtime ctime, to the nanosecond), the way Go's
 * build cache and git's index skip unchanged files. fhash_open[f] loads a
 * memo file and fhash_save[] writes it back (atomically, by rename) when
 * it learned anything. A file changed within the last 2 s is hashed but
 * not remembered: its mtime may not yet tell a later write apart.
 * Entries: 4 words — path, id, hex, used. */
mut G_fh_tab: i64   = 0;
mut G_fh_cap: i64   = 0;
mut G_fh_n: i64     = 0;
mut G_fh_file: i64  = 0;
mut G_fh_dirty: i64 = 0;
mut G_fh_now: i64   = 0;
mut G_fh_st: i64    = 0;

func fh_strhash[s: i64] return[i64] {
    mut h: i64 = 1469598103;
    mut q: i64 = s;
    @unsafe {
        // a byte at a time, read in place (a call per byte costs more than the hash)
        limit[][q +%= 1] {
            expr c = deref[bitcast[q, rawptr], u8] as i64;
            if[c == 0] {
                return h & 9223372036854775807;
            };
            set h = (h ^^ c) *% 1099511628211;
        };
    };
    return 0;
}

/* ── string map ───────────────────────────────────────────────────────────
 * smap_new[] -> m; smap_get[m, key] -> value or 0; smap_put[m, key, v].
 * Keys are C strings, kept by reference; values must be nonzero to be told
 * apart from "absent". Open addressing, power-of-two capacity. */
export func smap_new[] return[i64] {
    @unsafe {
        expr m                                  = fe_alloc[24];
        set deref[bitcast[m, rawptr], i64]      = fe_alloc[64 *% 16];
        set deref[bitcast[m +% 8, rawptr], i64] = 64;
        return m;
    };
}

func smap_slot[tab: i64, cap: i64, key: i64] return[i64] {
    @unsafe {
        mut i: i64 = fh_strhash[key] & (cap -% 1);
        limit {
            expr e = tab +% i *% 16;
            expr k = deref[bitcast[e, rawptr], i64];
            if[k == 0 || cstr_eq[k, cstr_at[key]] == 1] {
                return e;
            };
            set i = (i +% 1) & (cap -% 1);
        };
        return 0;
    };
}

export func smap_get[m: i64, key: i64] return[i64] {
    @unsafe {
        expr e = smap_slot[deref[bitcast[m, rawptr], i64], deref[bitcast[m +% 8, rawptr], i64], key];
        if[deref[bitcast[e, rawptr], i64] == 0] {
            return 0;
        };
        return deref[bitcast[e +% 8, rawptr], i64];
    };
}

export func smap_put[m: i64, key: i64, v: i64] {
    @unsafe {
        mut tab: i64 = deref[bitcast[m, rawptr], i64];
        mut cap: i64 = deref[bitcast[m +% 8, rawptr], i64];
        expr n       = deref[bitcast[m +% 16, rawptr], i64];
        if[(n +% 1) *% 2 > cap] {
            expr nt    = fe_alloc_like[m, cap *% 2 *% 16];
            mut i: i64 = 0;
            limit[i < cap][i +%= 1] {
                expr oe = tab +% i *% 16;
                expr ok = deref[bitcast[oe, rawptr], i64];
                if[ok != 0] {
                    fe_copy[smap_slot[nt, cap *% 2, ok], oe, 16];
                };
            };
            set tab                                 = nt;
            set cap                                 = cap *% 2;
            set deref[bitcast[m, rawptr], i64]      = tab;
            set deref[bitcast[m +% 8, rawptr], i64] = cap;
        };
        expr e = smap_slot[tab, cap, key];
        if[deref[bitcast[e, rawptr], i64] == 0] {
            set deref[bitcast[m +% 16, rawptr], i64] = n +% 1;
        };
        fe_fa_store[m, key];
        fe_fa_store[m, v];
        set deref[bitcast[e, rawptr], i64]      = key;
        set deref[bitcast[e +% 8, rawptr], i64] = v;
    };
}

func fh_slot[p: i64] return[i64] {
    @unsafe {
        mut i: i64 = fh_strhash[p] & (G_fh_cap -% 1);
        limit {
            expr e  = G_fh_tab +% i *% 32;
            expr ep = deref[bitcast[e, rawptr], i64];
            if[ep == 0 || cstr_eq[ep, cstr_at[p]] == 1] {
                return e;
            };
            set i = (i +% 1) & (G_fh_cap -% 1);
        };
        return 0;
    };
}

func fh_init[] {
    @unsafe {
        if[G_fh_tab == 0] {
            set G_fh_cap = 4096;
            set G_fh_tab = fe_alloc[G_fh_cap *% 32];
            set G_fh_st  = fe_alloc[160];
            expr ts      = fe_alloc[16];
            fe_syscall[SYS_CLOCK_GETTIME, cstr_at[0], ts, 0, 0, 0];
            set G_fh_now = deref[bitcast[ts, rawptr], i64];
        };
    };
}

func fh_put[p: i64, id: i64, h: i64, used: i64] {
    @unsafe {
        if[(G_fh_n +% 1) *% 2 > G_fh_cap] {
            expr ot      = G_fh_tab;
            expr oc      = G_fh_cap;
            set G_fh_cap = oc *% 2;
            set G_fh_tab = fe_alloc[G_fh_cap *% 32];
            mut i: i64   = 0;
            limit[i < oc][i +%= 1] {
                expr oe = ot +% i *% 32;
                expr oq = deref[bitcast[oe, rawptr], i64];
                if[oq != 0] {
                    fe_copy[fh_slot[oq], oe, 32];
                };
            };
        };
        expr e = fh_slot[p];
        if[deref[bitcast[e, rawptr], i64] == 0] {
            set G_fh_n += 1;
        };
        set deref[bitcast[e, rawptr], i64]       = p;
        set deref[bitcast[e +% 8, rawptr], i64]  = id;
        set deref[bitcast[e +% 16, rawptr], i64] = h;
        set deref[bitcast[e +% 24, rawptr], i64] = used;
    };
}

// the memo lives as long as the process (rt: regions)
export func file_sha[p: i64] return[i64] {
    expr k = fe_keep_begin[];
    expr r = file_sha_in[p];
    fe_keep_end[k];
    return r;
}

func file_sha_in[p: i64] return[i64] {
    @unsafe {
        fh_init[];
        expr st = G_fh_st;
        if[fe_syscall[SYS_STAT, cstr_at[p], st, 0, 0, 0] != 0] {
            return 0;
        };
        expr mt = deref[bitcast[st +% 88, rawptr], i64];
        expr ct = deref[bitcast[st +% 104, rawptr], i64];
        expr b  = buf_new[96];
        buf_int[b, deref[bitcast[st, rawptr], i64]];
        buf_byte[b, 32];
        buf_int[b, deref[bitcast[st +% 8, rawptr], i64]];
        buf_byte[b, 32];
        buf_int[b, deref[bitcast[st +% 48, rawptr], i64]];
        buf_byte[b, 32];
        buf_int[b, mt];
        buf_byte[b, 46];
        buf_int[b, deref[bitcast[st +% 96, rawptr], i64]];
        buf_byte[b, 32];
        buf_int[b, ct];
        buf_byte[b, 46];
        buf_int[b, deref[bitcast[st +% 112, rawptr], i64]];
        expr id: cstr = cstr_at[buf_cstr_copy[b]];
        expr e        = fh_slot[p];
        if[deref[bitcast[e, rawptr], i64] != 0 && cstr_eq[deref[bitcast[e +% 8, rawptr], i64], id] == 1] {
            set deref[bitcast[e +% 24, rawptr], i64] = 1;
            return deref[bitcast[e +% 16, rawptr], i64];
        };
        expr fb = read_file[p];
        if[fb == 0] {
            return 0;
        };
        expr h = sha_buf[fb];
        if[mt +% 2 <= G_fh_now && ct +% 2 <= G_fh_now] {
            fh_put[fe_cstr_of[p, cstr_len[cstr_at[p]]], cstr_addr[id], h, 1];
            set G_fh_dirty = 1;
        };
        return h;
    };
}

// "#seed\t<path>\t<id>\t<hex>\n" onto b when path's hash is remembered:
// a build hands it to the unit that will hash the same file (umap_load)
export func fhash_seed_line[b: i64, p: i64] {
    @unsafe {
        if[G_fh_tab == 0] {
            return;
        };
        expr e = fh_slot[p];
        if[deref[bitcast[e, rawptr], i64] == 0] {
            return;
        };
        buf_cstr[b, "#seed\t"];
        buf_cstr[b, cstr_at[p]];
        buf_byte[b, 9];
        buf_cstr[b, cstr_at[deref[bitcast[e +% 8, rawptr], i64]]];
        buf_byte[b, 9];
        buf_cstr[b, cstr_at[deref[bitcast[e +% 16, rawptr], i64]]];
        buf_byte[b, 10];
    };
}

/*
 * the identity of a file from its stat buffer: device, inode, mode, links,
 * owner, group, size and times, as text (the file hash key and the run cache key)
 */
export func stat_text[st: i64] return[i64] {
    @unsafe {
        expr b = buf_new[96];
        buf_int[b, deref[bitcast[st, rawptr], i64]];
        buf_byte[b, 32];
        buf_int[b, deref[bitcast[st +% 8, rawptr], i64]];
        buf_byte[b, 32];
        buf_int[b, deref[bitcast[st +% 48, rawptr], i64]];
        buf_byte[b, 32];
        buf_int[b, deref[bitcast[st +% 88, rawptr], i64]];
        buf_byte[b, 46];
        buf_int[b, deref[bitcast[st +% 96, rawptr], i64]];
        buf_byte[b, 32];
        buf_int[b, deref[bitcast[st +% 104, rawptr], i64]];
        buf_byte[b, 46];
        buf_int[b, deref[bitcast[st +% 112, rawptr], i64]];
        return buf_cstr_copy[b];
    };
}

/*
 * take a hash another process computed, if the file still has the stat
 * identity it was taken at (kept for this process only)
 */
// the memo lives as long as the process (rt: regions)
export func fhash_seed[p: i64, id: i64, h: i64] {
    expr k = fe_keep_begin[];
    fhash_seed_in[p, id, h];
    fe_keep_end[k];
}

func fhash_seed_in[p: i64, id: i64, h: i64] {
    fh_init[];
    expr st = G_fh_st;
    if[fe_syscall[SYS_STAT, cstr_at[p], st, 0, 0, 0] != 0] {
        return;
    };
    if[cstr_eq[stat_text[st], cstr_at[id]] == 1] {
        fh_put[p, id, h, 0];
    };
}

// line: <hex> <id>\t<path>\n
// the memo lives as long as the process (rt: regions)
export func fhash_open[f_text: cstr] {
    expr k = fe_keep_begin[];
    fhash_open_in[f_text];
    fe_keep_end[k];
}

func fhash_open_in[f_text: cstr] {
    expr f = cstr_addr[f_text];
    @unsafe {
        fh_init[];
        set G_fh_file = f;
        expr fb       = read_file[f];
        if[fb == 0] {
            return;
        };
        expr d     = buf_data[fb];
        expr n     = buf_len[fb];
        mut i: i64 = 0;
        limit[i +% 66 < n] {
            mut t: i64 = i +% 65;
            limit[t < n && byte_at[d, t] != '\t' as i64 && byte_at[d, t] != '\n' as i64][t +%= 1] {};
            mut j: i64 = line_end[d, n, t];
            if[t < j && byte_of[d +% i +% 64] == ' ' as i64] {
                expr p = fe_cstr_of[d +% t +% 1, j -% t -% 1];
                if[deref[bitcast[fh_slot[p], rawptr], i64] == 0] {
                    fh_put[p, fe_cstr_of[d +% i +% 65, t -% i -% 65], fe_cstr_of[d +% i, 64], 0];
                };
            };
            set i = j +% 1;
        };
    };
}

export func fhash_save[] {
    @unsafe {
        if[G_fh_file == 0 || G_fh_dirty == 0] {
            return;
        };
        // a memo past 64k files keeps only what this run used
        mut keepall: i64 = 1;
        if[G_fh_n > 65536] {
            set keepall = 0;
        };
        expr b     = buf_new[65536];
        mut i: i64 = 0;
        limit[i < G_fh_cap][i +%= 1] {
            expr e = G_fh_tab +% i *% 32;
            if[deref[bitcast[e, rawptr], i64] != 0 && (keepall == 1 || deref[bitcast[e +% 24, rawptr], i64] == 1)] {
                buf_cstr[b, cstr_at[deref[bitcast[e +% 16, rawptr], i64]]];
                buf_byte[b, 32];
                buf_cstr[b, cstr_at[deref[bitcast[e +% 8, rawptr], i64]]];
                buf_byte[b, 9];
                buf_cstr[b, cstr_at[deref[bitcast[e, rawptr], i64]]];
                buf_byte[b, 10];
            };
        };
        mkdir_parents[G_fh_file];
        expr tb = buf_new[64];
        buf_cstr[tb, cstr_at[G_fh_file]];
        buf_byte[tb, 46];
        buf_int[tb, fe_syscall[SYS_GETPID, cstr_at[0], 0, 0, 0, 0]];
        expr tmp: cstr = cstr_at[buf_cstr_copy[tb]];
        if[write_file[tmp, b] >= 0] {
            fe_syscall[SYS_RENAME, tmp, G_fh_file, 0, 0, 0];
        };
        set G_fh_dirty = 0;
    };
}

export func starts_with[s: i64, w_text: cstr] return[i64] {
    expr n = cstr_len[w_text];
    if[cstr_len[cstr_at[s]] < n] {
        return 0;
    };
    return mem_eq[s, n, w_text, n];
}
