// std::test::harness: discovery (sorted, recursive, by extension), directives,
// unescape, a command with stdin and captured streams, eq_text's report,
// a missing golden file, tmpdir, and the std::test summary.
// args: -j 2
// expect-exit: 1
// expect-out-raw: ok   tests/integration/unit/harness_fx/b.case\n  failed: directive expect-exit: not a number: x\nFAIL tests/integration/unit/harness_fx/sub/a.case\nok   run\n  failed: text: differs at line 2\n    want: two\n    got:  2\\t\nFAIL compare\n  failed: no golden file /nonexistent/g.out (run with --bless to create it)\nFAIL golden\ntest result: FAILED. 2 passed; 3 failed; 0 filtered out\n
use[std::test];
use[std::test::harness];
use[std::process::cmd];
use[vector from std::collections::vector];

func each_case[p: str] {
    expr d = harness::directives[harness::read[p], "// "];
    test::eq[d.int["expect-exit", 3], 3]; // a.case: "x" fails, gives 3
    expr outs = d.all["expect-out"];
    if[d.has["expect-out"]] {
        test::eq[outs.count[], 2];
        test::eq_str[outs.get[1], "b"];
    };
    test::check[!d.has["bogus"], "a line without a key"];
}

func run_case[n: str] {
    mut c = cmd::new[];
    c.arg["sh"]; c.arg["-c"]; c.arg["tr a-z A-Z; echo oops >&2; exit 4"];
    expr r = harness::run_input[c, "hi\n"];
    test::eq[r.code, 4];
    test::eq_str[r.out, "HI\n"];
    test::eq_str[r.err, "oops\n"];
    test::eq_str[harness::unescape["a\\tb\\x41\\\\\\n"], "a\tbA\\\n"];
    test::eq_str[harness::with_ext["x/y.in", ".out"], "x/y.out"];
    expr t = harness::tmpdir[];
    expr f = harness::cat[[t, "/f.txt"]];
    harness::write[f, "data"];
    test::eq_str[harness::read[f], "data"];
    test::check[harness::exists[f], "written file exists"];
}

func compare_case[n: str] {
    harness::eq_text["text", "one\n2\t\nthree\n", "one\ntwo\nthree\n"];
}

func golden_case[n: str] {
    harness::golden["/nonexistent/g.out", "x"];
}

func main[] return[i64] {
    harness::begin[];
    expr fs = harness::files["tests/integration/unit/harness_fx", ".case"];
    harness::each[fs, each_case];
    harness::case["run", run_case];
    harness::case["compare", compare_case];
    harness::case["golden", golden_case];
    return harness::finish[];
}
