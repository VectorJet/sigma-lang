/*
 * std/build/executor — the build executor (B2a of docs/internals/tooling-out-of-compiler.md);
 * std/build/driver.sig is the program around it, and sig carries run[].
 *
 * `sigc --build` writes the selected plan as a dump (sigma/compiler/features/build/
 * handoff.sig) and runs this program with it:
 *
 *   RUNNER --sigc SIGC --dump FILE --jobs N --cjobs J --force 0|1 --bname NAME
 *
 * J is the -j the user gave sigc (0 when none), which the compile flags carry.
 *
 * This program owns the schedule: the levels, the target and step queues, the cache
 * checks, the children, the progress block and the step state. sigc answers what only
 * it knows, one process per question (`SIGC build-query OP ...`): a target's cache
 * key, a boot image, a finished target's result, a Zork report, the memory room, a
 * path's display form, and the closing summary. Compiles and links are children
 * `sigc ...`, as before.
 *
 * Exit status: 0 when the build succeeded, 1 when a target or step failed.
 */

use[std::script];
use[std::process::cmd];
use[std::process::args];
use[std::io];
use[std::crypto::hash];
use[std::crypto::encoding];
use[std::core::strings];
use[std::collections::text];
use[vector from std::collections::vector];
use[vector_new from std::collections::vector];
use[std::alloc::heap];
use[std::fs::stat];
use[std::time::clock];
use[std::process::progress];
use[std::build::summary];

// ---- text ------------------------------------------------------------------------------

func cat[parts: noescape slice[str]] return[str] {
    match text::join[parts, ""] {
        Ok[s] => { return s as str; },
        Err[e] => { return ""; },
    };
    return "";
}

func itoa[v: i64] return[str] {
    mut b: array[u8, 24];
    expr n = strings::write_i64[b[0 until 24], v];
    return cat[[b[0 until n] as str]];
}

// the parts of a line split at each tab
func fields[line: str] return[vector[str]] {
    mut out        = vector_new[str][heap::default_allocator[]];
    mut start: i64 = 0;
    mut i: i64     = 0;
    limit[i <= (line.len as i64)] {
        if[i == (line.len as i64) || line[i as u64] == 9] {
            out.push[line[start as u64 until i as u64] as str];
            set start = i + 1;
        };
        set i += 1;
    };
    return out;
}

// the items of a list field: its count, then each item after a unit separator (0x1f)
func items[field: str] return[vector[str]] {
    mut out        = vector_new[str][heap::default_allocator[]];
    mut start: i64 = 0;
    mut i: i64     = 0;
    limit[i <= (field.len as i64)] {
        if[i == (field.len as i64) || field[i as u64] == 31] {
            out.push[field[start as u64 until i as u64] as str];
            set start = i + 1;
        };
        set i += 1;
    };
    // out[0] is the count; the items follow it
    return out;
}

// the items of a list field without its count
func payload[field: str] return[vector[str]] {
    expr all   = items[field];
    mut out    = vector_new[str][heap::default_allocator[]];
    mut i: i64 = 1;
    limit[i < (all.count[] as i64)][i += 1] {
        out.push[all.get[i]];
    };
    return out;
}

// the lines of a text, without their newlines
func split_lines[text_in: str] return[vector[str]] {
    mut out        = vector_new[str][heap::default_allocator[]];
    mut start: i64 = 0;
    mut i: i64     = 0;
    limit[i < (text_in.len as i64)] {
        if[text_in[i as u64] == 10] {
            out.push[text_in[start as u64 until i as u64] as str];
            set start = i + 1;
        };
        set i += 1;
    };
    return out;
}

// the number at the start of s (0 when there is none)
func num[s: str] return[i64] {
    mut v: i64 = 0;
    mut i: i64 = 0;
    limit[i < (s.len as i64)] {
        if[s[i as u64] < 48 || s[i as u64] > 57] {
            break;
        };
        set v = v * 10 + ((s[i as u64] as i64) - 48);
        set i += 1;
    };
    return v;
}

// s without a trailing newline
func chomp[s: str] return[str] {
    if[s.len > 0 && s[(s.len as i64 - 1) as u64] == 10] {
        return s[0 until (s.len as i64 - 1) as u64] as str;
    };
    return s;
}

// ---- files -------------------------------------------------------------------------------

// a file's contents, or "" when it cannot be read
func slurp[path: str] return[str] {
    match script::read[path] {
        Ok[s] => { return s; },
        Err[e] => { return ""; },
    };
    return "";
}

// run a command with its output shared with the terminal (mkdir, rm, mv)
func run_quiet[argv: vector[str]] {
    mut c      = cmd::new_with[progress::child_env[]];
    mut i: i64 = 0;
    limit[i < (argv.count[])][i += 1] {
        c.arg[argv.get[i]];
    };
    c.status[];
}

// the directory part of path, created (mkdir -p)
func make_parents[path: str] {
    mut i: i64 = path.len as i64;
    limit[i > 0 && path[(i - 1) as u64] != 47] {
        set i -= 1;
    };
    if[i > 1] {
        expr d = path[0 until (i - 1) as u64] as str;
        if[!script::exists[d]] {
            mut c = cmd::new_with[progress::child_env[]];
            c.arg["mkdir"];
            c.arg["-p"];
            c.arg[d];
            c.status[];
        };
    };
}

// write text to a file, creating its directory first
func put[path: str, text_out: str] {
    make_parents[path];
    script::write[path, text_out];
}

// remove a file, when there is one (the executor's drv_unlink)
func unlink[path: str] {
    if[script::exists[path]] {
        mut c = cmd::new_with[progress::child_env[]];
        c.arg["rm"];
        c.arg["-f"];
        c.arg[path];
        c.status[];
    };
}

// 1 for true, 0 for false
func b2i[b: bool] return[i64] {
    if[b] {
        return 1;
    };
    return 0;
}

// ---- hashing ------------------------------------------------------------------------------

// SHA-256 of data, as lowercase hex (sigc's sha256_hex)
func sha_hex[data: str] return[str] {
    mut d: array[u8, 32];
    hash::digest[hash::Algorithm.Sha256, data as slice[u8], d[..]];
    mut h: array[u8, 64];
    match encoding::hex_encode[d[..], h[..]] {
        Ok[n] => {},
        Err[e] => {},
    };
    return cat[[h[..] as str]];
}

// the hashes this run has computed, by path; a file whose identity (device, inode,
// size, mtime) is unchanged keeps its hash (the executor memoizes the same way)
mut G_memo_file: str = "";
mut G_memo_path      = vector_new[str][heap::default_allocator[]];
mut G_memo_id        = vector_new[str][heap::default_allocator[]];
mut G_memo_hash      = vector_new[str][heap::default_allocator[]];

// wall-clock seconds since the epoch (file times are wall-clock)
func wall_secs[] return[i64] {
    return clock::now[];
}

// the memo file: one "path TAB id TAB hash" line per remembered file, kept across runs
func memo_load[] {
    expr lines = split_lines[slurp[G_memo_file]];
    mut i: i64 = 0;
    limit[i < (lines.count[] as i64)][i += 1] {
        expr f = fields[lines.get[i]];
        if[f.count[] == 3] {
            G_memo_path.push[f.get[0]];
            G_memo_id.push[f.get[1]];
            G_memo_hash.push[f.get[2]];
        };
    };
}

func memo_save[] {
    mut out: str = "";
    mut i: i64   = 0;
    limit[i < (G_memo_path.count[] as i64)][i += 1] {
        set out = cat[[out, G_memo_path.get[i], "\t", G_memo_id.get[i], "\t", G_memo_hash.get[i], "\n"]];
    };
    put[G_memo_file, out];
}

// a file's content hash, or "missing" (as sigc's hash_file_into writes it)
func file_hash[path: str] return[str] {
    match stat::metadata[path] {
        Ok[m] => {
            expr id = cat[[
                itoa[m.dev],
                ".",
                itoa[m.ino],
                ".",
                itoa[m.len],
                ".",
                itoa[m.modified_secs],
                ".",
                itoa[m.modified_nanos],
            ]];
            mut i: i64 = 0;
            limit[i < (G_memo_path.count[] as i64)][i += 1] {
                if[G_memo_path.get[i] == path && G_memo_id.get[i] == id] {
                    return G_memo_hash.get[i];
                };
            };
            expr h = sha_hex[slurp[path]];
            // a file changed in the last two seconds may change again unseen (as the executor's memo)
            if[wall_secs[] - m.modified_secs > 2] {
                G_memo_path.push[cat[[path]]];
                G_memo_id.push[id];
                G_memo_hash.push[h];
            };
            return h;
        },
        Err[e] => { return "missing"; },
    };
    return "missing";
}

// ---- the sigc queries ----------------------------------------------------------------------

mut G_sigc: str   = "";
mut G_bname: str  = "";
mut G_counts: str = "";
mut G_failed: str = "";

// sigc build-query VERB A1 A2 A3 A4, its output shared with the terminal:
// its exit status
func ask[verb: str, a1: str, a2: str, a3: str, a4: str] return[i64] {
    mut c = cmd::new_with[progress::child_env[]];
    c.arg[G_sigc];
    c.arg["build-query"];
    c.arg[verb];
    c.arg[a1];
    c.arg[a2];
    c.arg[a3];
    c.arg[a4];
    match c.status[] {
        Ok[code] => { return code; },
        Err[e] => { return 2; },
    };
    return 2;
}

// the same question with its output captured (trailing newline removed)
func answer[verb: str, a1: str] return[str] {
    mut c = cmd::new_with[progress::child_env[]];
    c.arg[G_sigc];
    c.arg["build-query"];
    c.arg[verb];
    c.arg[a1];
    match c.output[] {
        Ok[s] => { return chomp[s]; },
        Err[e] => { return ""; },
    };
    return "";
}

// a Zork error shown now, its totals recorded (the executor's zork_report)
func report[code: str, msg: str] {
    ask["report", code, msg, G_counts, ""];
}

// ---- the dump's records ---------------------------------------------------------------------

// target t: its fields (see handoff.sig's T records); step s: its parsed record
mut G_tf    = vector_new[vector[str]][heap::default_allocator[]];
mut G_sf    = vector_new[vector[str]][heap::default_allocator[]];
mut G_sargv = vector_new[vector[str]][heap::default_allocator[]];
mut G_sins  = vector_new[vector[str]][heap::default_allocator[]];
mut G_souts = vector_new[vector[str]][heap::default_allocator[]];
mut G_swait = vector_new[vector[i64]][heap::default_allocator[]];
mut G_stool = vector_new[vector[str]][heap::default_allocator[]];
mut G_skind = vector_new[vector[str]][heap::default_allocator[]];

// target state: 0 waiting, 1 running, 2 done, 3 failed; its pid; steps started
mut G_tstate = vector_new[i64][heap::default_allocator[]];
mut G_tpid   = vector_new[i64][heap::default_allocator[]];
mut G_tran   = vector_new[i64][heap::default_allocator[]];
mut G_tfresh = vector_new[i64][heap::default_allocator[]]; // 1: it was up to date
// step state (the same codes), its pid and its key
mut G_sstate = vector_new[i64][heap::default_allocator[]];
mut G_spid   = vector_new[i64][heap::default_allocator[]];
mut G_skey   = vector_new[str][heap::default_allocator[]];

// the children in flight: target and step indexes, swap-removed as they end
mut G_running  = vector_new[i64][heap::default_allocator[]];
mut G_srunning = vector_new[i64][heap::default_allocator[]];

// the memory admissions: when each started, in ms (16 slots, as the executor's)
mut G_adm       = vector_new[i64][heap::default_allocator[]];
mut G_nadm: i64 = 0;

mut G_jobs: i64  = 1;
mut G_cjobs: i64 = 0;
mut G_force: i64 = 0;
mut G_say: i64   = 0; // -v: a closing paragraph (std::build::summary)

// when each target's first child started (ms, 0: none), and the slowest target
mut G_tstart       = vector_new[i64][heap::default_allocator[]];
mut G_slow: str    = "";
mut G_slow_ms: i64 = 0;

func tf[ti: i64, k: i64] return[str] {
    return G_tf.get[ti].get[k];
}

func sf[si: i64, k: i64] return[str] {
    return G_sf.get[si].get[k];
}

// the index of the target named name, or -1
func target_of[name: str] return[i64] {
    mut i: i64 = 0;
    limit[i < (G_tf.count[] as i64)] {
        if[tf[i, 1] == name] {
            return i;
        };
        set i += 1;
    };
    return -1;
}

// ---- progress: events for the footer sigc draws (std::process::progress) ------------------

mut G_pg_total: i64 = 0;
mut G_pg_done: i64  = 0;
mut G_pg_t0: i64    = 0;

// m:ss since the build started
func pg_clock[] return[str] {
    expr s       = (script::millis[] - G_pg_t0) / 1000;
    mut out: str = cat[[itoa[s / 60], ":"]];
    if[s % 60 < 10] {
        set out = cat[[out, "0"]];
    };
    return cat[[out, itoa[s % 60]]];
}

func pg_init[total: i64] {
    set G_pg_total = total;
    set G_pg_done  = 0;
    set G_pg_t0    = script::millis[];
    progress::begin["sigc build", "targets", total];
}

// a unit started (what, "" for none) or finished (finished 1)
func pg_note[what: str, finished: i64] {
    if[what != ""] {
        progress::phase[cat[["building ", what]]];
    };
    if[finished == 1] {
        set G_pg_done += 1;
        progress::count[G_pg_done, G_pg_total];
    };
}

// a line about a unit: printed when nobody draws the footer
func pg_say[what: str, line: str, finished: i64] {
    if[!progress::on[]] {
        io::print[line];
    };
    pg_note[what, finished];
}

// the build is over: the footer becomes one receipt line
func pg_end[fail: i64] {
    progress::end[fail == 0, cat[[
        "built {bar} ",
        itoa[G_pg_done],
        "/",
        itoa[G_pg_total],
        " targets (",
        pg_clock[],
        ")",
    ]]];
}

func clock_start[ti: i64] {
    if[G_tstart.get[ti] == 0] {
        G_tstart.put[ti, script::millis[]];
    };
}

func clock_stop[ti: i64] {
    expr ms = script::millis[] - G_tstart.get[ti];
    if[ms > G_slow_ms] {
        set G_slow_ms = ms;
        set G_slow    = tf[ti, 1];
    };
}

// did a step of target ti fail?
func step_failed[ti: i64] return[bool] {
    mut j: i64 = 0;
    limit[j < (G_tsteps.get[ti].count[] as i64)][j += 1] {
        if[G_sstate.get[G_tsteps.get[ti].get[j]] == 3] {
            return true;
        };
    };
    return false;
}

// -v: what the build did, under the receipt
func pg_summary[] {
    mut built      = vector_new[str][heap::default_allocator[]];
    mut failed     = vector_new[str][heap::default_allocator[]];
    mut fresh: i64 = 0;
    mut left: i64  = 0;
    mut i: i64     = 0;
    limit[i < (G_tf.count[] as i64)][i += 1] {
        if[tf[i, 3] != "1"] {
            continue;
        };
        expr st = G_tstate.get[i];
        if[st == 3 || step_failed[i]] {
            failed.push[tf[i, 1]];
        } elif[G_tfresh.get[i] == 1] {
            set fresh += 1;
        } elif[st == 2] {
            built.push[tf[i, 1]];
        } else {
            set left += 1;
        };
    };
    summary::show[summary::targets[built, fresh, failed, left, G_slow, G_slow_ms]];
}

// ---- children ------------------------------------------------------------------------------

// a child's exit status, -2 while it runs (-1 when it cannot be waited for)
func child_status[pid: i64] return[i64] {
    match cmd::try_wait[pid] {
        Ok[st] => { return st; },
        Err[e] => { return 0 - 1; },
    };
    return 0 - 1;
}

// the children's stdout and stderr go to the log file (the executor's drv_spawn)
func spawn_logged[argv: vector[str], log: str] return[i64] {
    mut c      = cmd::new_with[progress::child_env[]];
    mut i: i64 = 0;
    limit[i < (argv.count[])][i += 1] {
        c.arg[argv.get[i]];
    };
    c.stdout[log];
    c.stderr_to_stdout[];
    match c.spawn[] {
        Ok[pid] => { return pid; },
        Err[e] => { return 0 - 1; },
    };
    return 0 - 1;
}

// the memory room the executor's admission sees, in MB (sigc's drv_mem_room_mb)
func mem_room[] return[i64] {
    return num[answer["room", ""]];
}

// may another child start, with running already in flight (the executor's
// drv_mem_admit: each start holds its share for a second)
func mem_admit[running: i64] return[bool] {
    if[running == 0] {
        return true;
    };
    mut need: i64 = 28;
    expr e        = script::env["SIGMA_JOB_MB"];
    if[e != ""] {
        set need = num[e];
    };
    expr now      = script::millis[];
    mut held: i64 = 0;
    mut i: i64    = 0;
    limit[i < (G_adm.count[] as i64)] {
        if[now - G_adm.get[i] < 1000] {
            set held += need;
        };
        set i += 1;
    };
    if[mem_room[] - held >= need] {
        G_adm.put[G_nadm % 16, now];
        set G_nadm += 1;
        return true;
    };
    return false;
}

// ---- the executor's reap: wait for a child, then finish it ----------------------------------

// a target's compile has ended with status st (the executor's bt_done)
func target_done[ti: i64, st: i64] return[i64] {
    expr r = ask["done", tf[ti, 1], itoa[st], G_failed, G_counts];
    if[r != 0] {
        G_tstate.put[ti, 3];
    } else {
        G_tstate.put[ti, 2];
    };
    return r;
}

// a step has ended with status st (the executor's st_done)
func step_done[si: i64, st: i64] return[i64] {
    expr tname = sf[si, 2];
    expr short = sf[si, 4];
    io::print[slurp[sf[si, 5]]];
    if[st != 0] {
        report["D048", cat[["Build step of '", tname, "' failed (exit ", itoa[st], "): ", short]]];
        G_sstate.put[si, 3];
        return 1;
    };
    mut k: i64 = 0;
    limit[k < (G_souts.get[si].count[])][k += 1] {
        expr o = G_souts.get[si].get[k];
        if[!script::exists[o]] {
            expr rel = answer["rel", o];
            report["D050", cat[["Build step of '", tname, "' did not write its output ", rel, ": ", short]]];
            G_sstate.put[si, 3];
            return 1;
        };
    };
    put[sf[si, 6], G_skey.get[si]];
    G_sstate.put[si, 2];
    return 0;
}

// wait for a child to end, redrawing the block meanwhile; the block is cleared before the
// result is used, so the caller's output lands above it (the executor's pg_wait). Returns
// the failure flag of finishing that child.
func reap[] return[i64] {
    mut fail: i64  = 0;
    mut done: bool = false;
    limit[!done] {
        mut i: i64 = 0;
        limit[i < (G_running.count[] as i64) && !done] {
            expr ti = G_running.get[i];
            expr st = child_status[G_tpid.get[ti]];
            if[st != 0 - 2] {
                G_running.swap_remove[i];
                set done = true;
                progress::stop[tf[ti, 1]];
                clock_stop[ti];
                set fail = target_done[ti, st];
                pg_note["", 1];
            } else {
                set i += 1;
            };
        };
        set i = 0;
        limit[i < (G_srunning.count[] as i64) && !done] {
            expr si = G_srunning.get[i];
            expr st = child_status[G_spid.get[si]];
            if[st != 0 - 2] {
                G_srunning.swap_remove[i];
                set done = true;
                progress::stop[sf[si, 2]];
                clock_stop[target_of[sf[si, 2]]];
                set fail = step_done[si, st];
                pg_note["", 1];
            } else {
                set i += 1;
            };
        };
        if[!done] {
            script::sleep_ms[50];
        };
    };
    return fail;
}

func running_count[] return[i64] {
    return (G_running.count[] as i64) + (G_srunning.count[] as i64);
}

// the flags of one plan field, as the compiler takes them (the flag table of the
// build: the plan's target fields become sigc's options)
func field_flags[av: vector[str], key: str, val: str, extra: str] {
    if[key == "runtime" && val == "none"] {
        av.push["--runtime"];
        av.push["none"];
    } elif[key == "freestanding" && val == "1"] {
        av.push["--freestanding"];
    } elif[key == "entry"] {
        av.push["--entry"];
        av.push[val];
    } elif[key == "link"] {
        av.push["--link"];
    } elif[key == "lib"] {
        av.push["-l"];
        av.push[val];
    } elif[key == "libc"] {
        av.push["--libc"];
    } elif[key == "script"] {
        av.push["--script"];
        av.push[val];
    } elif[key == "section"] {
        av.push["--section"];
        av.push[cat[[val, "=", extra]]];
    } elif[key == "incdir"] {
        av.push["-L"];
        av.push[val];
    } elif[key == "test"] {
        av.push["--test"];
    } elif[key == "harness"] {
        av.push["--harness"];
        av.push[val];
    } elif[key == "filecfg"] {
        av.push["--file-cfg"];
        av.push[cat[[val, "\t", extra]]];
    };
}

// the directory part of a path, up to and including its last '/' ("" for none),
// as sigc's path_dir gives it
func dir_of[p: str] return[str] {
    mut n: i64 = p.len as i64;
    limit[n > 0 && p[(n - 1) as u64] != 47][n -= 1] {};
    return p[0 until n as u64] as str;
}

// the value of a plan field ("" when the target has none)
func field_of[fs: vector[str], key: str] return[str] {
    mut i: i64 = 0;
    limit[i < (fs.count[] as i64)][i += 3] {
        if[fs.get[i] == key] {
            return fs.get[i + 1];
        };
    };
    return "";
}

// does the path end in ".manifest" (a library package's, sigc build --lib)
func ends_with_manifest[p: str] return[bool] {
    expr n = p.len as i64;
    return n >= 9 && p[(n - 9) as u64 until n as u64] == ".manifest";
}

// does the path end in ".lib"
func ends_with_lib[p: str] return[bool] {
    expr n = p.len as i64;
    return n >= 4 && p[(n - 4) as u64 until n as u64] == ".lib";
}

// the library arguments of a dependency, and of its dependencies: its manifest, then the
// source and include directories of its fields; each library once, depth first (sigc's
// bt_lib_argv)
func lib_visit[di: i64, seen: vector[i64], out: vector[str]] {
    if[slurp[tf[di, 9]] != "lib"] {
        return;
    };
    mut k: i64 = 0;
    limit[k < (seen.count[] as i64)][k += 1] {
        if[seen.get[k] == di] {
            return;
        };
    };
    seen.push[di];
    expr o      = tf[di, 6];
    mut mp: str = o;
    if[!ends_with_lib[o] && !ends_with_manifest[o]] {
        set mp = cat[[o, ".lib"]];
    };
    out.push["--lib"];
    out.push[mp];
    expr fs    = payload[tf[di, 15]];
    mut m: i64 = 0;
    limit[m < (fs.count[] as i64)][m += 3] {
        if[fs.get[m] == "src"] {
            out.push["-L"];
            out.push[dir_of[fs.get[m + 1]]];
        } elif[fs.get[m] == "incdir"] {
            out.push["-L"];
            out.push[fs.get[m + 1]];
        };
    };
    expr ds = payload[tf[di, 16]];
    set m   = 0;
    limit[m < (ds.count[] as i64)][m += 1] {
        lib_visit[target_of[ds.get[m]], seen, out];
    };
}

// the library arguments of compile target ti: its dependencies' manifests and directories
func lib_args[ti: i64] return[vector[str]] {
    mut out    = vector_new[str][heap::default_allocator[]];
    mut seen   = vector_new[i64][heap::default_allocator[]];
    expr ds    = payload[tf[ti, 16]];
    mut m: i64 = 0;
    limit[m < (ds.count[] as i64)][m += 1] {
        lib_visit[target_of[ds.get[m]], seen, out];
    };
    return out;
}

/*
 * the argv of a compile target, as sigc's build flags (the executor's bt_argv, now
 * the driver's): the sources, the target, the output, the mode's level and debug info,
 * the job bound, the record files, the provenance, the plan's field flags, and the
 * library arguments of the dependencies (asked of sigc once they are built)
 */
func compile_argv[ti: i64] return[vector[str]] {
    mut av = vector_new[str][heap::default_allocator[]];
    av.push[G_sigc];
    expr fields = payload[tf[ti, 15]];
    // a library package (plan's Target.package): sigc build --lib
    expr pkg   = field_of[fields, "package"];
    mut i: i64 = 0;
    if[pkg != ""] {
        av.push["build"];
        av.push["--lib"];
    };
    limit[i < (fields.count[] as i64)][i += 3] {
        if[fields.get[i] == "src"] {
            av.push[fields.get[i + 1]];
        };
    };
    expr arch = tf[ti, 12];
    expr md   = tf[ti, 14];
    av.push["-t"];
    av.push[arch];
    av.push["-o"];
    if[pkg != ""] {
        av.push[pkg];
        av.push["--name"];
        av.push[field_of[fields, "package_name"]];
        if[field_of[fields, "package_dynamic"] == "1"] {
            av.push["--dynamic"];
        };
        set i = 0;
        limit[i < (fields.count[] as i64)][i += 3] {
            if[fields.get[i] == "pkg_only"] {
                av.push["--only"];
                av.push[fields.get[i + 1]];
            } elif[fields.get[i] == "pkg_exclude"] {
                av.push["--exclude"];
                av.push[fields.get[i + 1]];
            };
        };
    } else {
        av.push[tf[ti, 6]];
    };
    // the mode's level and debug info: SIGMA.toml's [profile.MODE], else the
    // mode's own (sigc knows both; an error in the file is reported by the compile)
    expr opts = answer["profile", md];
    expr dbg  = strings::ends_with[opts, " -g"];
    mut fl    = opts;
    if[dbg] {
        set fl = opts[0 until opts.len - 3] as str;
    };
    if[fl != ""] {
        av.push[fl];
    };
    if[dbg] {
        av.push["-g"];
    };
    if[pkg == ""] {
        // the compile reports a bad value in the profile's table
        av.push["--profile"];
        av.push[md];
    };
    av.push["--build-target"];
    if[G_cjobs > 0] {
        // the target's own modules compile with the same bound (book 28.3.1)
        av.push["-j"];
        av.push[itoa[G_cjobs]];
    };
    av.push["--deps"];
    av.push[tf[ti, 11]];
    av.push["--kind-file"];
    av.push[tf[ti, 9]];
    mut pv: str = cat[["sigc build ", tf[ti, 1], "; target ", tf[ti, 13], "; mode ", md, " (", fl]];
    if[dbg] {
        set pv = cat[[pv, " -g"]];
    };
    expr tools = answer["tools", ""];
    set pv     = cat[[pv, "); tools ", tools[0 until 12] as str]];
    av.push["--provenance"];
    av.push[pv];
    set i = 0;
    limit[i < (fields.count[] as i64)][i += 3] {
        field_flags[av, fields.get[i], fields.get[i + 1], fields.get[i + 2]];
    };
    expr libs = lib_args[ti];
    set i     = 0;
    limit[i < (libs.count[] as i64)][i += 1] {
        av.push[libs.get[i]];
    };
    return av;
}

// ---- targets (the executor's bt_start_target) ------------------------------------------------

func start_target[ti: i64] return[i64] {
    expr name = tf[ti, 1];
    expr kp   = tf[ti, 8];
    expr kind = tf[ti, 9];
    // the key and whether the outputs are all there, in one question (`check`)
    expr chk      = fields[answer["check", name]];
    expr k        = chk.get[0];
    expr have_old = script::exists[kp];
    mut up: bool  = G_force == 0 && k != "" && have_old && script::exists[kind];
    if[up] {
        set up = slurp[kp] == k;
    };
    if[up] {
        set up = chk.get[1] == "1";
    };
    if[up] {
        G_tfresh.put[ti, 1];
        pg_say[name, cat[["  ", name, ": up to date\n"]], 1];
        return 0;
    };
    unlink[kp];
    if[tf[ti, 5] == "1"] {
        if[ask["image", name, "", G_counts, ""] != 0] {
            report["D048", cat[["Build target '", name, "' failed"]]];
            G_tstate.put[ti, 3];
            return 1;
        };
        expr ik = answer["key", name];
        if[ik != ""] {
            put[kp, ik];
        };
        G_tstate.put[ti, 2];
        pg_note[name, 1];
        return 0;
    };
    mut fail: i64 = 0;
    limit[running_count[] >= G_jobs || !mem_admit[running_count[]]] {
        set fail = fail | reap[];
    };
    make_parents[tf[ti, 6]];
    expr argv = compile_argv[ti];
    expr pid  = spawn_logged[argv, tf[ti, 7]];
    if[pid < 0] {
        G_tstate.put[ti, 3];
        return 1;
    };
    G_tpid.put[ti, pid];
    G_tstate.put[ti, 1];
    G_running.push[ti];
    clock_start[ti];
    progress::start[name];
    pg_note[name, 0];
    return fail;
}

// ---- steps ------------------------------------------------------------------------------------

// the lists of a step record: argv, inputs, outputs, waits, tools (see handoff.sig's S line)
func parse_step[f: vector[str]] {
    // fields 8 to 12: argv, inputs, outputs, waits, then tools (name, kind) pairs
    mut argv   = payload[f.get[8]];
    mut ins    = payload[f.get[9]];
    mut outs   = payload[f.get[10]];
    mut waits  = vector_new[i64][heap::default_allocator[]];
    mut w: i64 = 1;
    limit[w < (items[f.get[11]].count[] as i64)][w += 1] {
        waits.push[num[items[f.get[11]].get[w]]];
    };
    mut tools  = vector_new[str][heap::default_allocator[]];
    mut kinds  = vector_new[str][heap::default_allocator[]];
    mut t: i64 = 1;
    limit[t < (items[f.get[12]].count[] as i64)][t += 2] {
        tools.push[items[f.get[12]].get[t]];
        kinds.push[items[f.get[12]].get[t + 1]];
    };
    G_sf.push[f];
    G_sargv.push[argv];
    G_sins.push[ins];
    G_souts.push[outs];
    G_swait.push[waits];
    G_stool.push[tools];
    G_skind.push[kinds];
}

// the steps of target ti, in order
mut G_tsteps = vector_new[vector[i64]][heap::default_allocator[]];

// 1 when every step the step si waits for is done
func steps_ready[si: i64] return[bool] {
    mut i: i64 = 0;
    limit[i < (G_swait.get[si].count[] as i64)][i += 1] {
        if[G_sstate.get[G_swait.get[si].get[i]] != 2] {
            return false;
        };
    };
    return true;
}

// start a step whose inputs are ready -> 1 when it failed (the executor's st_start).
// A step whose key is unchanged and whose outputs exist is done at once.
func start_step[si: i64] return[i64] {
    expr tname = sf[si, 2];
    expr short = sf[si, 4];
    mut i: i64 = 0;
    limit[i < (G_stool.get[si].count[] as i64)][i += 1] {
        if[slurp[G_skind.get[si].get[i]] != "exe"] {
            report[
                "D048",
                cat[[
                    "Build step of '",
                    tname,
                    "' cannot run '",
                    G_stool.get[si].get[i],
                    "': it is not a linked program",
                ]],
            ];
            G_sstate.put[si, 3];
            return 1;
        };
    };
    expr exe = sf[si, 7];
    if[exe == "-" || !script::exists[exe]] {
        report["D048", cat[["Build step of '", tname, "' cannot find the program '", G_sargv.get[si].get[0], "'"]]];
        G_sstate.put[si, 3];
        return 1;
    };
    mut b: str = cat[["step\n"]];
    set i      = 0;
    limit[i < (G_sargv.get[si].count[] as i64)][i += 1] {
        set b = cat[[b, "arg ", G_sargv.get[si].get[i], "\n"]];
    };
    set b          = cat[[b, "program ", file_hash[exe], "\n"]];
    mut have: bool = true;
    set i          = 0;
    limit[i < (G_sins.get[si].count[] as i64)][i += 1] {
        expr ip = G_sins.get[si].get[i];
        if[!script::exists[ip]] {
            report["D039", cat[["Build step of '", tname, "' is missing its input ", answer["rel", ip]]]];
            G_sstate.put[si, 3];
            return 1;
        };
        set b = cat[[b, "input ", ip, " ", file_hash[ip], "\n"]];
    };
    set i = 0;
    limit[i < (G_souts.get[si].count[] as i64)][i += 1] {
        expr outp = G_souts.get[si].get[i];
        set b     = cat[[b, "output ", outp, "\n"]];
        if[!script::exists[outp]] {
            set have = false;
        };
    };
    expr k = sha_hex[b];
    G_skey.put[si, k];
    expr kp       = sf[si, 6];
    expr have_old = script::exists[kp];
    expr old      = slurp[kp];
    if[G_force == 0 && have && have_old && old == k] {
        G_sstate.put[si, 2];
        pg_note["", 1];
        return 0;
    };
    if[script::env["SIGMA_BUILD_ADOPT"] == "1" && G_force == 0 && have && !have_old] {
        put[kp, k];
        G_sstate.put[si, 2];
        pg_note["", 1];
        return 0;
    };
    make_parents[kp];
    unlink[kp];
    set i = 0;
    limit[i < (G_souts.get[si].count[] as i64)][i += 1] {
        make_parents[G_souts.get[si].get[i]];
    };
    pg_say[cat[[tname, ": ", short]], cat[["  ", tname, ": ", short, "\n"]], 0];
    progress::start[sf[si, 2]];
    expr pid = spawn_logged[G_sargv.get[si], sf[si, 5]];
    if[pid < 0] {
        report["D048", cat[["Build step of '", tname, "' could not start"]]];
        G_sstate.put[si, 3];
        return 1;
    };
    G_spid.put[si, pid];
    G_sstate.put[si, 1];
    expr ti = target_of[tname];
    G_tran.put[ti, G_tran.get[ti] + 1];
    G_srunning.push[si];
    clock_start[ti];
    return 0;
}

// run the steps of the command targets cts, up to jobs at a time, then give each its key
// -> 1 on any failure (the executor's steps_run)
func steps_run[cts: vector[i64]] return[i64] {
    mut fail: i64 = 0;
    limit {
        mut progress: i64 = 0;
        mut c: i64        = 0;
        limit[c < (cts.count[] as i64) && fail == 0][c += 1] {
            expr ti    = cts.get[c];
            mut j: i64 = 0;
            limit[j < (G_tsteps.get[ti].count[] as i64) && fail == 0 && running_count[] < G_jobs && mem_admit[running_count[]]][j += 1] {
                expr si = G_tsteps.get[ti].get[j];
                if[G_sstate.get[si] == 0 && steps_ready[si]] {
                    set progress = 1;
                    set fail     = fail | start_step[si];
                };
            };
        };
        if[running_count[] == 0] {
            if[progress != 0 && fail == 0] {
                continue;
            };
            break;
        };
        if[progress == 0 || running_count[] >= G_jobs || fail != 0] {
            set fail = fail | reap[];
        };
    };
    // a command target is done when all its steps are: its key combines theirs
    mut c: i64 = 0;
    limit[c < (cts.count[] as i64)][c += 1] {
        expr ti      = cts.get[c];
        mut ok: bool = true;
        mut kb: str  = "";
        mut j: i64   = 0;
        limit[j < (G_tsteps.get[ti].count[] as i64)][j += 1] {
            expr si = G_tsteps.get[ti].get[j];
            if[G_sstate.get[si] != 2] {
                set ok = false;
            } else {
                set kb = cat[[kb, G_skey.get[si], "\n"]];
            };
        };
        if[ok] {
            put[tf[ti, 8], sha_hex[kb]];
            put[tf[ti, 9], "command"];
            G_tstate.put[ti, 2];
            if[G_tran.get[ti] == 0] {
                G_tfresh.put[ti, 1];
                pg_say[tf[ti, 1], cat[["  ", tf[ti, 1], ": up to date\n"]], 0];
            };
        } else {
            set fail = 1;
        };
    };
    return fail;
}

// ---- the build ---------------------------------------------------------------------------------

// the executor on std::process::args (above)
func run[] return[i64] {
    mut i: i64    = 1;
    mut dump: str = "";
    limit[i + 1 < (args::count[] as i64)] {
        expr a = args::get[i];
        if[a == "--sigc"] {
            set G_sigc = cat[[args::get[i + 1]]];
        } elif[a == "--dump"] {
            set dump = cat[[args::get[i + 1]]];
        } elif[a == "--jobs"] {
            set G_jobs = num[args::get[i + 1]];
        } elif[a == "--cjobs"] {
            set G_cjobs = num[args::get[i + 1]];
        } elif[a == "--force"] {
            set G_force = num[args::get[i + 1]];
        } elif[a == "--summary"] {
            set G_say = num[args::get[i + 1]];
        } elif[a == "--bname"] {
            set G_bname = cat[[args::get[i + 1]]];
        };
        set i += 2;
    };
    cmd::set_echo[false];
    set G_counts = ".sigma-cache/build/counts";
    set G_failed = ".sigma-cache/build/failed";
    put[G_counts, ""];
    put[G_failed, ""];
    set G_memo_file = ".sigma-cache/build/hashes";
    memo_load[];

    // the dump: targets and steps, in the plan's order
    mut lines = split_lines[slurp[dump]];
    set i     = 1;
    limit[i < (lines.count[] as i64)][i += 1] {
        expr f = fields[lines.get[i]];
        if[f.count[] == 0] {
            continue;
        };
        if[f.get[0] == "T"] {
            G_tf.push[f];
            G_tstate.push[0];
            G_tpid.push[0];
            G_tran.push[0];
            G_tfresh.push[0];
            G_tstart.push[0];
            G_tsteps.push[vector_new[i64][heap::default_allocator[]]];
        } elif[f.get[0] == "S"] {
            parse_step[f];
            G_sstate.push[0];
            G_spid.push[0];
            G_skey.push[""];
            expr ti = target_of[f.get[2]];
            // get returns a copy: push onto it, then store it back
            mut steps = G_tsteps.get[ti];
            steps.push[G_sf.count[] as i64 - 1];
            G_tsteps.put[ti, steps];
        };
    };
    mut a: i64 = 0;
    limit[a < 16][a += 1] {
        G_adm.push[0];
    };

    // the units of work for the progress bar: a step each, or the target
    mut units: i64 = 0;
    set i          = 0;
    limit[i < (G_tf.count[] as i64)][i += 1] {
        if[tf[i, 3] == "1"] {
            expr ns = num[tf[i, 4]];
            if[ns > 0] {
                set units += ns;
            } else {
                set units += 1;
            };
        };
    };
    io::print[cat[["[build] ", G_bname, "\n"]]];
    pg_init[units];

    mut maxl: i64 = 0;
    set i         = 0;
    limit[i < (G_tf.count[] as i64)][i += 1] {
        if[num[tf[i, 2]] > maxl] {
            set maxl = num[tf[i, 2]];
        };
    };
    mut fail: i64 = 0;
    mut lv: i64   = 1;
    limit[lv <= maxl && fail == 0][lv += 1] {
        mut cts = vector_new[i64][heap::default_allocator[]];
        set i   = 0;
        limit[i < (G_tf.count[] as i64)][i += 1] {
            if[num[tf[i, 2]] == lv && tf[i, 3] == "1"] {
                if[num[tf[i, 4]] == 0] {
                    set fail = fail | start_target[i];
                } else {
                    cts.push[i];
                };
            };
        };
        if[cts.count[] > 0 && fail == 0] {
            set fail = fail | steps_run[cts];
        };
        limit[running_count[] > 0] {
            set fail = fail | reap[];
        };
    };
    pg_end[fail];
    if[G_say == 1] {
        pg_summary[];
    };
    memo_save[];
    ask["summary", G_counts, "", "", ""];
    return fail;
}
