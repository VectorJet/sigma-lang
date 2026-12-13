/*
 * compiler/cli/cache.sig — `sigc cache`, the build cache's manager
 * (docs/internals/atomic-build-cache.md).
 *
 *   sigc cache stats  [--all] [dir]             sizes by part of each cache
 *   sigc cache gc     [--all] [--dry-run] [dir] the GC now, whatever the interval
 *   sigc cache clean  [--all] [--dry-run] [dir] remove caches no build holds
 *   sigc cache verify [--all] [dir]             commit markers against members
 *
 * A cache is a .sigma-cache directory: dir's own, or with --all every one
 * below dir. The GC's settings come from the environment, then the
 * [build.cache] of the SIGMA.toml beside the cache. clean skips a cache
 * whose lock a running build holds.
 */

use[DT_DIR, SYS_FLOCK, SYS_OPEN, SYS_RMDIR, SYS_UNLINK from defs];
use[pr_begin, pr_count, pr_end, pr_mode, pr_phase, pr_step, pr_total from sigma::compiler::driver::progress];
use[
    buf_byte,
    buf_cstr,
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
    err_cstr,
    fe_alloc,
    fe_cstr_of,
    fe_syscall,
    mem_eq,
    out_buf,
    path_exists,
    read_file,
    from rt
];
use[path_abs from sigma::compiler::driver::toml];
use[
    cat2,
    cat3,
    dir_entries,
    dirent_kind,
    dirent_name,
    line_end,
    rmtree,
    vec_at,
    vec_len,
    vec_new,
    vec_push,
    wall_clock_secs,
    from util
];
use[unit_cache_gc_run, unit_cache_scan, unit_std_root from sigma::compiler::driver::unit];
use[cli_argv_at from sigma::compiler::cli::args];

use[cli_usage from sigma::compiler::cli::help];

// every .sigma-cache directory below dir (not inside one, not in .git)
func cc_find[dir: i64, out: i64] {
    expr entries = dir_entries[dir];
    if[entries == 0] {
        return;
    };
    expr subs  = vec_new[];
    mut i: i64 = 0;
    limit[i < vec_len[entries]][i +%= 1] {
        expr e    = vec_at[entries, i];
        expr name = cstr_addr[dirent_name[e]];
        if[dirent_kind[e] != DT_DIR || cstr_eq[name, ".git"] == 1] {
            continue;
        };
        expr path = cat3[cstr_at[dir], "/", cstr_at[name]];
        if[cstr_eq[name, ".sigma-cache"] == 1] {
            vec_push[out, path];
        } else {
            vec_push[subs, path];
        };
    };
    set i = 0;
    limit[i < vec_len[subs]][i +%= 1] {
        cc_find[vec_at[subs, i], out];
    };
}

// "1.2 GB", "340 MB", "12 KB", "512 B"
func cc_size[b: i64, v: i64] {
    mut un: i64 = 1073741824;
    mut nm: i64 = cstr_addr[" GB"];
    if[v < 1073741824] {
        set un = 1048576;
        set nm = cstr_addr[" MB"];
    };
    if[v < 1048576] {
        set un = 1024;
        set nm = cstr_addr[" KB"];
    };
    if[v < 1024] {
        buf_int[b, v];
        buf_cstr[b, " B"];
        return;
    };
    buf_int[b, v / un];
    expr tenth = (v % un) *% 10 / un;
    if[v / un < 100] {
        buf_byte[b, 46];
        buf_int[b, tenth];
    };
    buf_cstr[b, cstr_at[nm]];
}

// pad b with spaces to column w (from its start)
func cc_pad[b: i64, w: i64] {
    limit[buf_len[b] < w] {
        buf_byte[b, 32];
    };
}

func cc_line[label_text: cstr, v: i64] {
    expr b = buf_new[128];
    buf_cstr[b, "  "];
    buf_cstr[b, label_text];
    cc_pad[b, 22];
    expr sz = buf_new[32];
    cc_size[sz, v];
    mut k: i64 = buf_len[sz];
    limit[k < 10][k +%= 1] {
        buf_byte[b, 32];
    };
    buf_cstr[b, cstr_at[buf_data[sz]]];
    buf_byte[b, 10];
    out_buf[1, b];
}

// "    3.3 MB  /path": a size column, then the cache
func cc_row[root: i64, v: i64] {
    expr b  = buf_new[160];
    expr sz = buf_new[32];
    cc_size[sz, v];
    mut k: i64 = buf_len[sz];
    limit[k < 10][k +%= 1] {
        buf_byte[b, 32];
    };
    buf_cstr[b, cstr_at[buf_data[sz]]];
    buf_cstr[b, "  "];
    buf_cstr[b, cstr_at[root]];
    buf_byte[b, 10];
    out_buf[1, b];
}

// the caches a command acts on
func cc_roots[dir: i64, all: i64] return[i64] {
    expr v = vec_new[];
    if[all == 1] {
        cc_find[dir, v];
    } else {
        expr r = cat2[cstr_at[dir], "/.sigma-cache"];
        if[dir_exists[cstr_addr[r]] == 1] {
            vec_push[v, r];
        };
    };
    return v;
}

// 1 when q starts with the C string lit
func cc_pre[q: i64, lit_text: cstr] return[i64] {
    expr lit   = cstr_addr[lit_text];
    mut i: i64 = 0;
    limit[byte_at[lit, i] != 0][i +%= 1] {
        if[byte_at[q, i] != byte_at[lit, i]] {
            return 0;
        };
    };
    return 1;
}

// the part of a cache a path below root is in: mod std build step other
func cc_part[root: i64, p: i64] return[i64] {
    expr q = p +% cstr_len[cstr_at[root]] +% 1;
    if[cc_pre[q, "mod/"] == 1] {
        return 0;
    };
    if[cc_pre[q, "std/"] == 1] {
        return 1;
    };
    if[cc_pre[q, "build/"] == 1] {
        return 2;
    };
    if[cc_pre[q, "step/"] == 1] {
        return 3;
    };
    return 4;
}

func cc_ends[p: i64, ext_text: cstr] return[i64] {
    expr n = cstr_len[cstr_at[p]];
    expr e = cstr_len[ext_text];
    return (n >= e && mem_eq[p +% n -% e, e, ext_text, e] == 1) as i64;
}

func cc_stats[roots: i64, all: i64] return[i64] {
    @unsafe {
        mut grand: i64  = 0;
        mut groups: i64 = 0;
        mut i: i64      = 0;
        limit[i < vec_len[roots]][i +%= 1] {
            expr root = vec_at[roots, i];
            expr ps   = vec_new[];
            expr ss   = vec_new[];
            expr ts   = vec_new[];
            unit_cache_scan[root, ps, ss, ts];
            expr parts = fe_alloc[40];
            mut k: i64 = 0;
            limit[k < 5][k +%= 1] {
                set deref[bitcast[parts +% k *% 8, rawptr], i64] = 0;
            };
            mut tot: i64 = 0;
            mut j: i64   = 0;
            limit[j < vec_len[ps]][j +%= 1] {
                expr pt                               = cc_part[root, vec_at[ps, j]];
                expr slot                             = parts +% pt *% 8;
                set deref[bitcast[slot, rawptr], i64] = deref[bitcast[slot, rawptr], i64] +% vec_at[ss, j];
                set tot += vec_at[ss, j];
                if[cc_ends[vec_at[ps, j], ".ok"] == 1] {
                    set groups += 1;
                };
            };
            set grand += tot;
            if[all == 1] {
                cc_row[root, tot];
            } else {
                expr hb = buf_new[128];
                buf_cstr[hb, cstr_at[root]];
                buf_byte[hb, 10];
                out_buf[1, hb];
                cc_line["module cache", deref[bitcast[parts, rawptr], i64]];
                cc_line["standard library", deref[bitcast[parts +% 8, rawptr], i64]];
                cc_line["build cache", deref[bitcast[parts +% 16, rawptr], i64]];
                cc_line["step cache", deref[bitcast[parts +% 24, rawptr], i64]];
                cc_line["other", deref[bitcast[parts +% 32, rawptr], i64]];
            };
        };
        expr b = buf_new[128];
        buf_cstr[b, "  ──────────────────────────────\n"];
        out_buf[1, b];
        cc_line["total", grand];
        expr gb = buf_new[96];
        buf_cstr[gb, "  "];
        buf_int[gb, vec_len[roots]];
        buf_cstr[gb, " cache(s), "];
        buf_int[gb, groups];
        buf_cstr[gb, " committed module group(s)\n"];
        out_buf[1, gb];
        return 0;
    };
}

// the directory a cache root sits in (its project's, for [build.cache])
func cc_parent[root: i64] return[i64] {
    mut e: i64 = cstr_len[cstr_at[root]];
    limit[e > 0 && byte_at[root, e -% 1] != '/' as i64][e -%= 1] {};
    if[e <= 1] {
        return cstr_addr["/"];
    };
    return fe_cstr_of[root, e];
}

func cc_gc[roots: i64, dry: i64] return[i64] {
    mut freed: i64 = 0;
    mut wstd: i64  = 1;
    mut i: i64     = 0;
    pr_begin["sigc cache gc", "caches", vec_len[roots], 0];
    limit[i < vec_len[roots]][i +%= 1] {
        expr root = vec_at[roots, i];
        pr_phase[cstr_at[root]];
        expr md    = cstr_addr[cat2[cstr_at[root], "/mod"]];
        mut f: i64 = 0;
        if[dir_exists[md] == 1] {
            set f    = unit_cache_gc_run[md, cc_parent[root], wstd, 1, dry];
            set wstd = 0;
        };
        set freed += f;
        cc_row[root, f];
        pr_step[];
    };
    if[wstd == 1] {
        // no project cache here: the shared std cache alone
        expr r = unit_std_root[];
        if[r != 0] {
            pr_phase[cstr_at[r]];
            expr f = unit_cache_gc_run[fe_cstr_of[r, cstr_len[cstr_at[r]] -% 1], 0, 0, 1, dry];
            set freed += f;
            cc_row[r, f];
        };
    };
    cc_done[dry, freed, "", 1];
    return 0;
}

// 1 when no build holds the lock of dir (dir/lock), which stays held in fd
func cc_lock_free[dir: i64] return[i64] {
    if[dir_exists[dir] == 0] {
        return 1;
    };
    expr fd: cstr = cstr_at[fe_syscall[SYS_OPEN, cat2[cstr_at[dir], "/lock"], 66, 420, 0, 0]];
    if[cstr_addr[fd] < 0] {
        return 1;
    };
    // held until exit: no build starts on the cache while it is removed
    return (fe_syscall[SYS_FLOCK, fd, 6, 0, 0, 0] == 0) as i64;
}

// the closing "freed N" line: the progress receipt when a footer runs
// (live or plain), else on stdout as it is
func cc_done[dry: i64, freed: i64, extra: cstr, ok: i64] {
    expr b = buf_new[96];
    if[dry == 1] {
        buf_cstr[b, "would free "];
    } else {
        buf_cstr[b, "freed "];
    };
    cc_size[b, freed];
    if[pr_mode[] != 0] {
        buf_cstr[b, extra];
        mut mark: i64 = 1;
        if[ok == 0] {
            set mark = 2;
        };
        pr_end[mark, buf_data[b], buf_len[b]];
        return;
    };
    buf_byte[b, 10];
    out_buf[1, b];
}

func cc_clean[roots: i64, dry: i64] return[i64] {
    mut freed: i64 = 0;
    mut busy: i64  = 0;
    mut files: i64 = 0;
    pr_begin["sigc cache clean", "files", 0, 0];
    // scan every free cache first, so the bar knows the whole total
    expr free  = vec_new[];
    expr fps   = vec_new[];
    mut i: i64 = 0;
    limit[i < vec_len[roots]][i +%= 1] {
        expr root: cstr = cstr_at[vec_at[roots, i]];
        if[cc_lock_free[cstr_addr[cat2[root, "/mod"]]] == 0 || cc_lock_free[cstr_addr[cat2[root, "/std/mod"]]] == 0] {
            expr b = buf_new[128];
            buf_cstr[b, root];
            buf_cstr[b, ": a build is using it, skipped\n"];
            out_buf[2, b];
            set busy = 1;
        } else {
            pr_phase[cat2["scanning ", root]];
            expr ps = vec_new[];
            expr ss = vec_new[];
            expr ts = vec_new[];
            unit_cache_scan[cstr_addr[root], ps, ss, ts];
            mut t: i64 = 0;
            mut j: i64 = 0;
            limit[j < vec_len[ss]][j +%= 1] {
                set t += vec_at[ss, j];
            };
            vec_push[free, cstr_at[vec_at[roots, i]]];
            vec_push[free, cstr_at[t]];
            vec_push[fps, cstr_at[ps]];
            set files += vec_len[ps];
            pr_total[files];
        };
    };
    mut done: i64 = 0;
    set i         = 0;
    limit[i < vec_len[fps]][i +%= 1] {
        expr root: cstr = cstr_at[vec_at[free, i *% 2]];
        expr t          = vec_at[free, i *% 2 +% 1];
        if[dry == 0] {
            pr_phase[cat2["removing ", root]];
            // file by file, so the bar moves; rmtree then takes the directories
            expr ps    = vec_at[fps, i];
            mut j: i64 = 0;
            limit[j < vec_len[ps]][j +%= 1] {
                fe_syscall[SYS_UNLINK, cstr_at[vec_at[ps, j]], 0, 0, 0, 0];
                set done +%= 1;
                if[done % 64 == 0] {
                    pr_count[done, files];
                };
            };
            pr_phase[cat2["removing directories of ", root]];
            rmtree[cstr_addr[root]];
            fe_syscall[SYS_RMDIR, root, 0, 0, 0, 0]; // rmdir: rmtree empties it
        } else {
            set done +%= vec_len[vec_at[fps, i]];
        };
        pr_count[done, files];
        set freed += t;
        cc_row[cstr_addr[root], t];
    };
    expr extra = buf_new[48];
    buf_cstr[extra, " ("];
    buf_int[extra, files];
    buf_cstr[extra, " files)"];
    cc_done[dry, freed, cstr_at[buf_data[extra]], (busy == 0) as i64];
    return busy;
}

const MAX_BROKEN_SHOWN: i64 = 20;   // broken members listed one by one; the rest are counted
const UNCOMMITTED_AGE: i64  = 3600; // seconds: younger artifacts may belong to a running build

// what cc_verify found in the cache trees
store verify_counts {
    mut broken:      i64; // members an .ok lists that are missing
    mut uncommitted: i64; // objects with no .ok, older than UNCOMMITTED_AGE
    mut shown:       i64; // broken members reported by name
}

func as_counts[h: i64] return[ptr[verify_counts]] {
    @unsafe {
        return bitcast[h, ptr[verify_counts]];
    };
}

// member m of a group is missing
func cc_report_broken[m: i64, counts: ptr[verify_counts]] {
    set counts.broken += 1;
    if[counts.shown >= MAX_BROKEN_SHOWN] {
        return;
    };
    set counts.shown += 1;
    expr b = buf_new[128];
    buf_cstr[b, "broken: "];
    buf_cstr[b, cstr_at[m]];
    buf_cstr[b, " is listed but missing\n"];
    out_buf[1, b];
}

// an .ok file lists its group's members, one ".suffix" per line beside obase
func cc_verify_group[ok_path: i64, counts: ptr[verify_counts]] {
    expr obase: cstr = cstr_at[fe_cstr_of[ok_path, cstr_len[cstr_at[ok_path]] -% 3]];
    expr ok          = read_file[ok_path];
    if[ok == 0] {
        return;
    };
    expr d      = buf_data[ok];
    expr n      = buf_len[ok];
    mut at: i64 = 0;
    limit[at < n] {
        mut eol: i64 = line_end[d, n, at];
        if[eol > at && byte_at[d, at] == '.' as i64] {
            expr member = cstr_addr[cat2[obase, cstr_at[fe_cstr_of[d +% at, eol -% at]]]];
            if[path_exists[member] == 0] {
                cc_report_broken[member, counts];
            };
        };
        set at = eol +% 1;
    };
}

// an object with no .ok that is old enough is garbage of a build that died
func cc_is_uncommitted[obj: i64, age: i64] return[bool] {
    if[age <= UNCOMMITTED_AGE] {
        return false;
    };
    expr ok_path = cstr_addr[cat2[cstr_at[fe_cstr_of[obj, cstr_len[cstr_at[obj]] -% 2]], ".ok"]];
    return path_exists[ok_path] == 0;
}

// one cache tree: each .ok's listed members exist (else broken); artifacts
// with no .ok older than an hour are uncommitted (garbage the GC removes)
func cc_verify_tree[dir: i64, now: i64, counts: ptr[verify_counts]] {
    expr paths = vec_new[];
    expr sizes = vec_new[];
    expr times = vec_new[];
    unit_cache_scan[dir, paths, sizes, times];
    mut i: i64 = 0;
    limit[i < vec_len[paths]][i +%= 1] {
        expr p = vec_at[paths, i];
        if[cc_ends[p, ".ok"] == 1] {
            cc_verify_group[p, counts];
        } elif[cc_ends[p, ".o"] == 1 && cc_is_uncommitted[p, now -% vec_at[times, i]]] {
            set counts.uncommitted += 1;
        };
    };
}

func cc_verify[roots: i64] return[i64] {
    expr counts = as_counts[fe_alloc[sizeof[verify_counts] as i64]];
    expr now    = wall_clock_secs[];
    mut i: i64  = 0;
    limit[i < vec_len[roots]][i +%= 1] {
        cc_verify_tree[vec_at[roots, i], now, counts];
    };
    expr b = buf_new[128];
    buf_int[b, counts.broken];
    buf_cstr[b, " broken group member(s), "];
    buf_int[b, counts.uncommitted];
    buf_cstr[b, " uncommitted object(s) (the GC removes them)\n"];
    out_buf[1, b];
    return (counts.broken > 0) as i64;
}

export func cache_cli[argc: i64, argv: i64] return[i64] {
    if[argc < 3] {
        return cli_usage["cache", 2];
    };
    expr verb    = cstr_addr[cli_argv_at[argv, 2]];
    mut all: i64 = 0;
    mut dry: i64 = 0;
    mut dir: i64 = cstr_addr["."];
    mut i: i64   = 3;
    limit[i < argc][i +%= 1] {
        expr a = cstr_addr[cli_argv_at[argv, i]];
        if[cstr_eq[a, "--all"] == 1] {
            set all = 1;
        } elif[cstr_eq[a, "--dry-run"] == 1 || cstr_eq[a, "-n"] == 1] {
            set dry = 1;
        } elif[byte_of[a] == '-' as i64] {
            err_cstr["sigc cache: unknown option "];
            err_cstr[cstr_at[a]];
            err_cstr["\n"];
            return cli_usage["cache", 2];
        } else {
            set dir = a;
        };
    };
    set dir    = cstr_addr[path_abs[cstr_at[dir]]];
    expr roots = cc_roots[dir, all];
    if[cstr_eq[verb, "stats"] == 1] {
        return cc_stats[roots, all];
    };
    if[cstr_eq[verb, "gc"] == 1] {
        return cc_gc[roots, dry];
    };
    if[cstr_eq[verb, "clean"] == 1] {
        return cc_clean[roots, dry];
    };
    if[cstr_eq[verb, "verify"] == 1] {
        return cc_verify[roots];
    };
    err_cstr["sigc cache: unknown command "];
    err_cstr[cstr_at[verb]];
    err_cstr["\n"];
    return cli_usage["cache", 2];
}
