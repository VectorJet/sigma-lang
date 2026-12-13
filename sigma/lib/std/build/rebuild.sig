/*
 * std/build/rebuild — a build program that rebuilds itself (libsig build),
 * after nob.h's NOB_GO_REBUILD_URSELF.
 *
 *   func main[] {
 *       rebuild::rebuild_self[["nob.sig"]];    // first: maybe recompile + re-run
 *       ... the build ...
 *   }
 *
 * When the running program's binary (argument 0) is older than any of the
 * sources, it is renamed to <binary>.old, the first source is compiled to
 * the binary again, and the new binary runs with the same arguments; its
 * exit code becomes this process's. If the compile fails the old binary is
 * put back and the process exits 1. When nothing changed it returns at once.
 *
 * The compiler is $SIGC when set, else "sigc" on PATH. Bootstrap once with
 * `sigc nob.sig -o nob`; after that `./nob` keeps itself current.
 */

mode[functional];

use[std::collections::text];
use[std::process::args];
use[std::process::env];
use[std::process::cmd];
use[std::build::stale];
use[std::build::log];
use[std::platform::syscall::calls];
use[std::platform::syscall::posix];

// the compiler a rebuild runs
func compiler[] return[str] {
    if[env::has["SIGC"] && env::get["SIGC"].len > 0] {
        return env::get["SIGC"];
    };
    return "sigc";
}

private func exit_with[code: i64] {
    calls::sys_exit_group[code];
}

// rename with C strings built on the heap
private func rename_path[a: str, b: str] return[bool] {
    mut ok: bool = false;
    match text::concat[a, "\0"] {
        Ok[ca] => {
            match text::concat[b, "\0"] {
                Ok[cb] => {
                    @unsafe {
                        set ok = posix::rename[bitcast[ca.data, i64], bitcast[cb.data, i64]] == 0;
                    };
                    text::free[cb];
                },
                Err[e] => {},
            };
            text::free[ca];
        },
        Err[e] => {},
    };
    return ok;
}

// recompile and re-run when the binary is older than sources; returns only
// when nothing changed (sources[0] is the file compiled)
func rebuild_self[sources: noescape slice[str]] {
    if[sources.len == 0] {
        return;
    };
    expr bin            = args::program[];
    mut stale_now: bool = false;
    match stale::needs_rebuild[bin, sources] {
        Ok[b] => { set stale_now = b; },
        Err[e] => {
            log::error[["rebuild_self: cannot check ", bin, " against its sources"]];
            exit_with[1];
        },
    };
    if[!stale_now] {
        return;
    };
    mut old: str = "";
    match text::concat[bin, ".old"] {
        Ok[s] => { set old = s; },
        Err[e] => { exit_with[1]; },
    };
    if[!rename_path[bin, old]] {
        log::error[["rebuild_self: cannot rename ", bin]];
        exit_with[1];
    };
    mut c = cmd::new[];
    c.arg[compiler[]];
    c.arg[sources[0]];
    c.arg["-o"];
    c.arg[bin];
    match c.run[] {
        Ok[x] => {},
        Err[e] => {
            log::error[[
                "rebuild_self: ",
                compiler[],
                " ",
                sources[0],
                ": ",
                cmd::describe[e],
                " (set SIGC to the compiler)",
            ]];
            rename_path[old, bin];
            exit_with[1];
        },
    };
    c.arg[bin];
    over[i = 1 until args::count[]] {
        c.arg[args::get[i as i64]];
    };
    match c.status[] {
        Ok[code] => { exit_with[code]; },
        Err[e] => { exit_with[1]; },
    };
}
