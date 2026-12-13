/*
 * tests/harness/cli.sig — sigc's command and help dispatch, and sigc cache on
 * a scratch cache; a std::test::harness program (it replaced
 * tools/compiler-tools/run_cli_tests.sh).
 *
 *   build/sigc tests/harness/cli.sig -o build/test/cli && build/test/cli [-j N] [--filter S]
 *
 * Run from the repository root. The compiler is $SIGC, else build/sigc.
 */

use[std::test];
use[std::test::harness];
use[std::core::strings];
use[std::process::cmd];

mut G_sigc: str = "";

// sigc <args...>, with VAR=value words first when given (run through env)
func sigc[a: slice[str]] return[own harness::Run] {
    mut c = cmd::new[];
    if[a.len > 0 && strings::find_byte[a[0], 61 as u8] > 0] {
        c.arg["env"];
        c.arg[a[0]];
        c.arg[G_sigc];
        c.args_from[a[1 until a.len]];
    } else {
        c.arg[G_sigc];
        c.args_from[a];
    };
    return harness::run[c];
}

// sigc a... exits with code and its output contains every needle
func expect[a: slice[str], code: i64, needles: slice[str]] {
    expr r   = sigc[a];
    expr out = harness::cat[[r.out, r.err]];
    test::eq[r.code, code];
    over[i = 0 until needles.len] {
        if[!strings::contains[out, needles[i]]] {
            test::fail[harness::cat[["missing '", needles[i], "' in the output of sigc ", a[0]]]];
        };
    };
}

func help_cases[n: str] {
    expect[["help"], 0, ["Commands:", "  fmt ", "  nit ", "  decl ", "  --build ", "  --tokens "]];
    expect[["--help"], 0, ["-t, --target ARCH", "--dynamic-linker PATH", "--allow-dirty", "--unit NAME", "--internc-decl FILE"]];
    expect[["-h"], 0, ["complete flag reference"]];
    expect[["compile", "--help"], 0, ["sigc <file.sig>"]];
    expect[["--build", "--help"], 0, ["sigc --build"]];
    expect[["test", "--help"], 0, ["tests.sig"]];
    expect[["fmt", "--help"], 0, ["--diff"]];
    expect[["nit", "--help"], 0, ["--deny-warnings"]];
    expect[["decl", "--help"], 0, ["to-c"]];
    expect[["explain", "--help"], 0, ["diagnostic code"]];
    expect[["--tokens", "--help"], 0, ["sigc --tokens"]];
    expect[["--ast", "--help"], 0, ["sigc --ast"]];
    expect[["--parse", "--help"], 0, ["sigc --parse"]];
    expect[["help", "unknown"], 2, ["unknown command"]];
}

// stats, verify, a broken group, gc --dry-run, gc, clean
func cache_cases[n: str] {
    expr p  = harness::tmpdir[];
    expr m  = harness::cat[[p, "/.sigma-cache/mod/amd64"]];
    expr k2 = harness::cat[[m, "/m.k2.o"]];
    harness::mkdirs[m];
    harness::write[harness::cat[[m, "/m.k1.o"]], "x\n"];
    harness::write[harness::cat[[m, "/m.k1.sigil"]], "x\n"];
    harness::write[harness::cat[[m, "/m.k1.ok"]], "x\n"];
    harness::write[k2, "x\n"];
    mut t = cmd::new[];
    t.arg["touch"]; t.arg["-d"]; t.arg["2 hours ago"]; t.arg[k2];
    test::eq[harness::run[t].code, 0];
    expect[["help", "cache"], 0, ["sigc cache verify"]];
    expect[["cache", "stats", p], 0, ["module cache", "1 committed module group"]];
    expect[["cache", "verify", p], 0, ["1 uncommitted object"]];
    harness::write[harness::cat[[m, "/m.k1.ok"]], ".o\n.sigi\n"];
    expect[["cache", "verify", p], 1, ["is listed but missing"]];
    expr std = harness::cat[["SIGMA_STD_CACHE=", p, "/std"]];
    expect[[std, "cache", "gc", "--dry-run", p], 0, ["would free"]];
    test::check[harness::exists[k2], "gc --dry-run removed a file"];
    expect[[std, "cache", "gc", p], 0, []];
    test::check[!harness::exists[k2], "gc kept an uncommitted group"];
    expect[["cache", "clean", p], 0, []];
    test::check[!harness::exists[harness::cat[[p, "/.sigma-cache"]]], "cache clean left the cache"];
}

// a bare sigc test runs ./tests.sig, which reads TESTS.toml: a passing, a
// failing and a skipped suite, --filter and --list
func tests_sig_cases[n: str] {
    expr p = harness::tmpdir[];
    harness::write[harness::cat[[p, "/tests.sig"]], "use[std::test::harness];\nfunc main[] return[i64] {\n    harness::begin[];\n    harness::suites[];\n    return harness::finish[];\n}\n"];
    harness::write[harness::cat[[p, "/TESTS.toml"]], "[suite.good]\ncmd = [\"true\"]\n[suite.bad]\ncmd = [\"sh\", \"-c\", \"echo broken; exit 3\"]\n[suite.later]\ncmd = [\"false\"]\nskip = \"not yet\"\n"];
    mut c = cmd::new[];
    c.arg[G_sigc]; c.arg["test"]; c.cwd[p];
    expr r = harness::run[c];
    test::eq[r.code, 1];
    harness::eq_text["sigc test", r.out, "ok   good\n  failed: sh: exit 3\nbroken\nFAIL bad\nSKIP later (not yet)\ntest result: FAILED. 1 passed; 1 failed; 1 ignored; 0 filtered out\n"];
    c.arg[G_sigc]; c.arg["test"]; c.arg["--filter"]; c.arg["good"]; c.cwd[p];
    test::eq[harness::run[c].code, 0];
    c.arg[G_sigc]; c.arg["test"]; c.arg["--list"]; c.cwd[p];
    harness::eq_text["sigc test --list", harness::run[c].out, "good\nbad\nlater (ignored)\n"];
}

func main[] return[i64] {
    harness::begin[];
    set G_sigc = harness::sigc_or["build/sigc"];
    harness::case["help", help_cases];
    harness::case["cache", cache_cases];
    harness::case["tests.sig", tests_sig_cases];
    return harness::finish[];
}
