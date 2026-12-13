/*
 * std/nit/runner.sig — the nit runner (std/nit/driver.sig is its program,
 * and sig carries run[]): what `sigc nit` runs when the
 * project has no nit.sig of its own. It links the compiler's frontend and the
 * lints (check.sig, the group files, over std::syntax), so sigc carries neither
 * (docs/internals/tooling-out-of-compiler.md, N2).
 *
 *   RUNNER [sigc nit options] paths...   std::nit's driver: one worker per file
 *   RUNNER --nit-one SIGC FILE --nit ... a worker: the frontend on FILE as
 *                                        `SIGC FILE --nit ...` would, then
 *                                        the lints
 *   RUNNER --nit-list                    the lints as data (std::nit)
 *   RUNNER --explain NAME                a lint's card (sigc explain)
 *
 * A project's nit.sig can do the same with its own defaults: use[std::nit::runner]
 * is not needed; copy this file and change run[]'s arguments.
 */

use[std::nit];
use[std::process::args];
use[std::syntax];
use[nit_check, nit_override from std::nit::check];
use[nit_config_set, nit_explain, nit_list_tsv from std::nit::lints];

// the runner on std::process::args
func run[] return[i64] {
    expr a1 = args::get[1];
    if[a1 == "--nit-one" && args::count[] >= 4] {
        // FILE and the frontend's options; --nit-level name=level goes to
        // the lints, and analyze adds --nit itself
        syntax::use_sigc[args::get[2]];
        mut v: array[str, 128];
        mut n: i64 = 0;
        mut i: i64 = 3;
        limit[i < args::count[] && n < 128][i += 1] {
            expr a = args::get[i];
            if[a == "--nit"] {
                continue;
            };
            if[a == "--nit-level" && i + 1 < args::count[]] {
                set i += 1;
                @unsafe {
                    nit_override[deref[bitcast[args::argv_addr[] + i * 8, rawptr], i64]];
                };
                continue;
            };
            if[a == "--nit-config" && i + 1 < args::count[]] {
                set i += 1;
                @unsafe {
                    nit_config_set[deref[bitcast[args::argv_addr[] + i * 8, rawptr], i64]];
                };
                continue;
            };
            set v[n] = a;
            set n += 1;
        };
        return syntax::analyze[v[0 until n], nit_check];
    };
    if[a1 == "--nit-list"] {
        return nit_list_tsv[];
    };
    // sigc explain NAME runs RUNNER --sigc SIGC --explain NAME
    mut at: i64 = 1;
    if[a1 == "--sigc"] {
        set at = 3;
    };
    if[args::get[at] == "--explain" && args::count[] > at + 1] {
        @unsafe {
            if[nit_explain[deref[bitcast[args::argv_addr[] + (at + 1) * 8, rawptr], i64]] == 1] {
                return 0;
            };
        };
        return 1;
    };
    return nit::run[];
}
