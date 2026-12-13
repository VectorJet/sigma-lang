/*
 * tests/harness/syntax.sig — std::syntax (docs/internals/sigma-syntax-api.md):
 * tests/syntax/dump.sig is built against the frontend, then each
 * tests/syntax/cases/NAME.sig is dumped checked (NAME.out) and parse-only
 * (NAME.parse.out); --bless rewrites the goldens. A case with
 * `// expect-exit: N` on its first line expects that exit code when checked.
 *
 *   build/sigc tests/harness/syntax.sig -o build/test/syntax && build/test/syntax [--bless]
 */

use[std::test];
use[std::test::harness];
use[std::process::cmd];
use[std::core::strings];

mut G_sigc: str = "";
mut G_dump: str = "";

func dump_of[path: str, parse_only: bool] return[own harness::Run] {
    mut c = harness::env_cmd[[harness::cat[["SIGC=", G_sigc]]]];
    c.arg[G_dump];
    if[parse_only] {
        c.arg["--parse"];
    };
    c.arg[path];
    return harness::run[c];
}

func check_case[p: str] {
    expr d  = harness::directives[harness::read[p], "// "];
    expr r  = dump_of[p, false];
    test::eq[r.code, d.int["expect-exit", 0]];
    harness::golden[harness::with_ext[p, ".out"], r.out];
    expr q = dump_of[p, true];
    test::eq[q.code, 0];
    harness::golden[harness::with_ext[p, ".parse.out"], q.out];
}

func main[] return[i64] {
    harness::begin[];
    set G_sigc = harness::sigc_or["build/sigc"];
    set G_dump = harness::tool["SIGMA_SYNTAX_DUMP", "build/test/syntax-dump"];
    harness::mkdirs["build/test"];
    mut b = cmd::new[];
    b.arg[G_sigc];
    b.arg["tests/syntax/dump.sig"];
    b.arg["--whole"];
    b.arg["-L"];
    b.arg["."];
    b.arg["-L"];
    b.arg["sigma/compiler/core"];
    b.arg["-O1"];
    b.arg["-o"];
    b.arg[G_dump];
    match b.status[] {
        Ok[k] => {
            if[k != 0] {
                return 1;
            };
        },
        Err[e] => { return 1; },
    };
    harness::each[harness::files["tests/syntax/cases", ".sig"], check_case];
    return harness::finish[];
}
