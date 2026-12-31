/*
 * tests.sig — the repository's test program: a bare `sigc test` (no test
 * directory) compiles and runs it (book 27.11.8). The suites are the
 * [suite.NAME] tables of TESTS.toml beside it.
 *
 *   sigc test                    every suite, one after another
 *   sigc test --filter fmt       one suite
 *   sigc test --list             the suite names
 *   sigc test -j 3               three suites at once, on three CPUs
 *
 * A directory argument runs the repository's fixture harness on that
 * directory instead: tests/harness/fixtures.sig for the expect-* files (one
 * case per file and target), tests/harness/project.sig for a directory of
 * test.txt cases. Both are std::test::harness programs; the compiler carries
 * none of this (docs/internals/tooling-out-of-compiler.md, T2).
 *
 *   sigc test tests/integration/frontend [names...] [-j N] [--fix-check]
 *   sigc test tests/integration/project  [names...]
 */
use[std::test::harness];
use[std::core::strings];
use[std::process::args];
use[std::process::cmd];
use[std::fs::dir];
use[std::fs::stat];

// the first command-line argument that names a directory, "" for none (the
// values of std::test's and the harnesses' options are not paths)
func dir_arg[] return[str] {
    expr n     = args::count[];
    mut i: i64 = 1;
    limit[i < n] {
        expr a = args::get[i];
        if[a.len > 0 && a[0] == 45 as u8] {
            if[strings::equal[a, "-j"] || strings::equal[a, "--filter"] || strings::equal[a, "--sigc"] || strings::equal[a, "--config"] || strings::equal[a, "--targets"]] {
                set i += 1;
            };
        } elif[stat::is_dir[a]] {
            return a;
        };
        set i += 1;
    };
    return "";
}

// a directory of project cases: a test.txt in it or in one of its children
func project_dir[d: str] return[bool] {
    if[stat::is_file[harness::cat[[d, "/test.txt"]]]] {
        return true;
    };
    match dir::list[d] {
        Ok[t] => {
            expr ls = harness::lines[t];
            over[i = 0 until ls.count[]] {
                expr nm = ls.get[i];
                if[nm.len > 0 && nm[0] != 46 as u8 && stat::is_file[harness::cat[[d, "/", nm, "/test.txt"]]]] {
                    return true;
                };
            };
        },
        Err[e] => {},
    };
    return false;
}

func main[] return[i64] {
    expr d = dir_arg[];
    if[d.len > 0] {
        mut prog = "tests/harness/fixtures.sig";
        if[project_dir[d]] {
            set prog = "tests/harness/project.sig";
        };
        mut c = cmd::new[];
        c.arg[harness::sigc[]];
        c.arg["run"];
        c.arg[prog];
        expr n     = args::count[];
        mut i: i64 = 1;
        limit[i < n] {
            c.arg[args::get[i]];
            set i += 1;
        };
        match c.status[] {
            Ok[k] => { return k; },
            Err[e] => { return 1; },
        };
    };
    harness::begin[];
    harness::suites[];
    return harness::finish[];
}
