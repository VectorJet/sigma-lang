/*
 * std/process/progress — progress events for the footer sigc draws. A tool
 * (std's build, test, nit and fmt drivers, or a project's own) never draws
 * progress itself: `sigc test`, `sigc nit`, `sigc progress CMD`, ... run it
 * with the event pipe's fd in SIGMA_PROGRESS_FD, and the compiler's renderer
 * (sigma/compiler/driver/progress.sig) turns the events into the live
 * three-line footer, persisted lines and the final receipt — on a terminal,
 * in ASCII, or as plain lines in a log.
 *
 *   progress::begin["sigc test", "suites", 15];
 *   progress::start["fe-core"];
 *   progress::cases[412, 890];
 *   progress::stop["fe-core"];
 *   progress::ok["sigil 1:27"];          // persisted: ✓ sigil 1:27
 *   progress::fail["fe-core::parser::x (expected 5/9, got 0)"];
 *   progress::count[6, 15];
 *   progress::end[true, "test {bar} 15/15 suites · 890/890 passed (7:04)"];
 *
 * on[] says whether anyone listens. The first use claims the listener: the
 * programs this one starts are given "-" for SIGMA_PROGRESS_FD (child_env,
 * passed to cmd::new_with) so they stay quiet. The environment itself is never
 * changed. Without a listener every call does nothing, and a tool prints its
 * plain lines itself (on[] false).
 *
 * Each event is one line of tab-separated fields (see the renderer); text
 * fields must not hold tabs or newlines (they become spaces).
 */

use[std::core::strings];
use[std::collections::text];
use[std::process::env];
use[std::platform::syscall::calls];
use[std::fs::file];
use[std::fs::link];
use[std::time];

// -2: not looked yet; -1: nobody listens; else the pipe's fd
mut G_fd: i64 = 0 - 2;

private func setup[] {
    if[G_fd != 0 - 2] {
        return;
    };
    set G_fd = 0 - 1;
    expr v   = env::get["SIGMA_PROGRESS_FD"];
    if[v.len == 0] {
        return;
    };
    mut fd: i64 = 0;
    mut i: u64  = 0;
    limit[i < v.len][i += 1] {
        expr c = v[i] as i64;
        if[c < 48 || c > 57] {
            return; // "-": claimed by a tool above this one
        };
        set fd = fd * 10 + c - 48;
    };
    set G_fd = fd;
}

/*
 * The count directory (SIGMA_PROGRESS_DIR): a gate script that cannot hand
 * each of its parallel targets the pipe (tools/compiler-tools/gates.sh) gives
 * each one a directory instead. The first program in it that counts (claiming
 * the variable like the fd) keeps "DONE TOTAL" in DIR/<pid>, rewritten at
 * most every 100 ms; the script sums the files into its case count.
 */
mut G_dir: str      = "";
mut G_dir_set       = false;
mut G_dir_last: i64 = 0;
mut G_dir_done: i64 = 0;
mut G_dir_tot: i64  = 0;

private func dir_setup[] {
    if[G_dir_set] {
        return;
    };
    set G_dir_set = true;
    expr v        = env::get["SIGMA_PROGRESS_DIR"];
    if[v.len == 0 || v[0] == 0] {
        return;
    };
    set G_dir = cat[[v, "/", num[calls::sys_getpid[]]]];
}

private func dir_write[force: bool] {
    expr now = time::nanos[] / 1000000;
    if[!force && now - G_dir_last < 100] {
        return;
    };
    set G_dir_last = now;
    expr tmp       = cat[[G_dir, ".tmp"]];
    match file::save[tmp, cat[[num[G_dir_done], " ", num[G_dir_tot], "\n"]]] {
        Ok[x] => {
            match link::rename[tmp, G_dir] {
                Ok[y] => {},
                Err[e] => {},
            };
        },
        Err[e] => {},
    };
}

// a count for the directory (when there is no pipe)
private func dir_count[done: i64, total: i64, force: bool] {
    setup[];
    if[G_fd >= 0] {
        return;
    };
    dir_setup[];
    if[G_dir.len == 0] {
        return;
    };
    set G_dir_done = done;
    set G_dir_tot  = total;
    dir_write[force];
}

/*
 * The environment this process's children are given, as "NAME=VALUE" lines
 * for std::process::cmd::new_with: the event pipe's fd as "-" and an empty
 * count directory, so the programs it runs stay quiet. This is the claim
 * (the first use makes it); the environment itself is never changed.
 */
func child_env[] return[str] {
    setup[];
    dir_setup[];
    mut s: str = "";
    // "-" from above is passed on too: a tool that was told to stay quiet
    // keeps its children quiet (the old in-place claim was inherited)
    if[G_fd >= 0 || env::get["SIGMA_PROGRESS_FD"].len > 0] {
        set s = cat[[s, "SIGMA_PROGRESS_FD=-\n"]];
    };
    if[G_dir.len > 0] {
        set s = cat[[s, "SIGMA_PROGRESS_DIR=\n"]];
    };
    return s;
}

// does a renderer listen?
func on[] return[bool] {
    setup[];
    return G_fd >= 0;
}

private func send[parts: noescape slice[str]] {
    setup[];
    if[G_fd < 0] {
        return;
    };
    mut line: str = "";
    mut i: u64    = 0;
    limit[i < parts.len][i += 1] {
        if[i > 0] {
            set line = cat[[line, "\t"]];
        };
        set line = cat[[line, clean[parts[i]]]];
    };
    set line = cat[[line, "\n"]];
    @unsafe {
        calls::sys_write[G_fd, bitcast[addr[line[0]], i64], line.len as i64];
    };
}

// tabs and newlines in a field become spaces
private func clean[s: str] return[str] {
    mut bad    = false;
    mut i: u64 = 0;
    limit[i < s.len][i += 1] {
        if[s[i] == 9 || s[i] == 10 || s[i] == 13] {
            set bad = true;
        };
    };
    if[!bad] {
        return s;
    };
    mut out: str = "";
    set i        = 0;
    limit[i < s.len][i += 1] {
        if[s[i] == 9 || s[i] == 10 || s[i] == 13] {
            set out = cat[[out, " "]];
        } else {
            set out = cat[[out, s[i until i + 1] as str]];
        };
    };
    return out;
}

private func cat[parts: noescape slice[str]] return[str] {
    match text::join[parts, ""] {
        Ok[s] => { return s as str; },
        Err[e] => { return ""; },
    };
    return "";
}

private func num[v: i64] return[str] {
    mut b: array[u8, 24];
    expr n = strings::write_i64[b[0 until 24], v];
    return cat[[b[0 until n] as str]];
}

// a session: what runs ("sigc test"), what it counts ("suites"), how many
func begin[cmd: str, noun: str, total: i64] {
    send[["begin", cmd, noun, num[total]]];
    if[G_fd < 0] {
        dir_setup[]; // claim the directory before starting anything
    };
}

func count[done: i64, total: i64] {
    send[["count", num[done], num[total]]];
    dir_count[done, total, false];
}

func cases[done: i64, total: i64] {
    send[["cases", num[done], num[total]]];
    dir_count[done, total, false];
}

func phase[text: str] {
    send[["phase", text]];
}

func start[name: str] {
    send[["start", name]];
}

func stop[name: str] {
    send[["stop", name]];
}

// persisted lines: "✓ text", "✗ text", the text as it is
func ok[text: str] {
    send[["ok", text]];
}

func fail[text: str] {
    send[["fail", text]];
}

func note[text: str] {
    send[["note", text]];
}

// the receipt; "{bar}" in text is the full bar
func end[passed: bool, text: str] {
    if[G_dir.len > 0] {
        dir_write[true];
    };
    if[passed] {
        send[["end", "ok", text]];
    } else {
        send[["end", "fail", text]];
    };
}
