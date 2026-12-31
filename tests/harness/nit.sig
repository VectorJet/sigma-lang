/*
 * tests/harness/nit.sig — sigc nit's tests (book 27.13), a std::test::harness
 * program (it replaced tools/compiler-tools/run_nit_tests.sh).
 *
 * Each .sig under tests/nit is linted (sigc nit FILE, with its `// nit-args:` as -A/-W/-D)
 * and its reports, as `CODE LINE`, must be exactly its `// expect:` lines; an
 * `// expect-exit: N` line gives the exit status (default 0). A SIGMA.toml
 * beside a case is its [nit] configuration. Each tests/nit/fix/NAME.fixin
 * must become NAME.fixout under --fix (--bless rewrites the .fixout) with
 * nothing left to fix. Then --fix's git check, sigc explain, the badge,
 * --deny-warnings, --pedantic, and the command line.
 *
 *   build/sigc tests/harness/nit.sig -o build/test/nit && build/test/nit [-j N] [--filter S]
 *
 * Run from the repository root. The compiler is $SIGC, else build/sigc.
 */

use[std::test];
use[std::test::harness];
use[std::core::strings];
use[std::process::cmd];
use[vector from std::collections::vector];
use[vector_new from std::collections::vector];
use[std::alloc::heap];

mut G_sigc: str   = "";
mut G_runner: str = ""; // the nit runner sigc nit built (std/nit/driver.sig)

// sigc <args...> in wd ("" = here)
func sigc[a: slice[str], wd: str] return[own harness::Run] {
    mut c = cmd::new[];
    c.arg[G_sigc];
    c.args_from[a];
    if[wd.len > 0] {
        c.cwd[wd];
    };
    return harness::run[c];
}

// stdout and stderr together, as 2>&1 gives them (stderr after)
func both[r: harness::Run] return[str] {
    return harness::cat[[r.out, r.err]];
}

// the digits at the start of s
func digits[s: str] return[str] {
    mut k: i64 = 0;
    limit[k < s.len as i64 && strings::is_digit[s[k]]][k += 1] {};
    return s[0 until k] as str;
}

// the text after key in s up to the next '"', or "" when key is missing
func after[s: str, key: str] return[str from s] {
    expr at = strings::find[s, key];
    if[at < 0] {
        return "";
    };
    expr rest       = s[at + key.len as i64 until s.len as i64] as str;
    mut k: i64 = 0;
    limit[k < rest.len as i64 && rest[k] != 34 as u8][k += 1] {};
    return rest[0 until k] as str;
}

// the zork JSON reports as sorted "CODE LINE" lines
func reports[json: str] return[str] {
    expr ls    = harness::lines[json];
    mut v = vector_new[str][heap::default_allocator[]];
    over[i = 0 until ls.count[]] {
        expr l    = ls.get[i];
        expr code = after[l, "\"ruleId\":\""];
        expr at   = strings::find[l, "\"startLine\":"];
        if[code.len > 0 && at >= 0] {
            expr line = digits[l[at + 12 until l.len as i64] as str];
            match v.push[harness::cat[[code, " ", line]]] {
                Ok[x] => {},
                Err[e] => { panic["out of memory"]; },
            };
        };
    };
    harness::sort[v];
    return harness::join_lines[v];
}

// one lint case: its reports and exit code
func check_case[p: str] {
    expr d       = harness::directives[harness::read[p], "// "];
    mut c   = cmd::new[];
    c.arg[G_sigc];
    c.arg["nit"];
    // nit-args: --nit-level name=level, as sigc nit's -A / -W / -D name
    expr na      = d.get["nit-args"];
    mut ws: i64 = 0;
    limit[ws < na.len as i64] {
        limit[ws < na.len as i64 && strings::is_space[na[ws]]][ws += 1] {};
        mut we: i64 = ws;
        limit[we < na.len as i64 && !strings::is_space[na[we]]][we += 1] {};
        if[we > ws] {
            expr w = na[ws until we] as str;
            mut eq: i64 = 0;
            limit[eq < w.len as i64 && w[eq] != 61 as u8][eq += 1] {};
            if[eq < w.len as i64] {
                expr lv = w[eq + 1 until w.len as i64] as str;
                if[strings::equal[lv, "allow"]] {
                    c.arg["-A"];
                } elif[strings::equal[lv, "deny"]] {
                    c.arg["-D"];
                } else {
                    c.arg["-W"];
                };
                c.arg[w[0 until eq] as str];
            };
        };
        set ws = we;
    };
    c.arg[p];
    c.arg["-Z"];
    c.arg["zork-format=json"];
    expr r = harness::run[c];
    test::eq[r.code, d.int["expect-exit", 0]];
    mut want = d.all["expect"];
    harness::sort[want];
    harness::eq_text["reports (CODE LINE)", reports[both[r]], harness::join_lines[want]];
}

// NAME.fixin --fix-> NAME.fixout, and then nothing to fix
func check_fix[p: str] {
    expr t = harness::tmpdir[];
    expr f = harness::cat[[t, "/case.sig"]];
    harness::write[f, harness::read[p]];
    sigc[["nit", "--fix", "--allow-dirty", f], ""];
    harness::golden[harness::with_ext[p, ".fixout"], harness::read[f]];
    expr again = sigc[["nit", f], ""];
    test::check[again.code == 0, harness::cat[["lints left after --fix: ", both[again]]]];
}

func git[a: slice[str], wd: str] return[i64] {
    mut c = cmd::new[];
    c.arg["git"];
    c.arg["-c"];
    c.arg["user.name=t"];
    c.arg["-c"];
    c.arg["user.email=t@t"];
    c.args_from[a];
    c.cwd[wd];
    return harness::run[c].code;
}

// --fix refuses a git work tree with uncommitted changes
func check_dirty[n: str] {
    expr repo = harness::tmpdir[];
    expr a    = harness::cat[[repo, "/a.sig"]];
    expr src  = harness::read["tests/nit/fix/all.fixin"];
    harness::write[a, src];
    if[git[["init", "-q"], repo] != 0] {
        test::skip["no git"];
        return;
    };
    test::eq[git[["add", "a.sig"], repo], 0];
    test::eq[git[["commit", "-qm", "x"], repo], 0];
    harness::write[a, harness::cat[[src, "// edit\n"]]];
    expr r = sigc[["nit", "--fix", "a.sig"], repo];
    test::eq[r.code, 2];
    test::check[strings::contains[harness::read[a], "func f[done: bool"], "--fix on a dirty tree changed the file"];
    sigc[["nit", "--fix", "--allow-dirty", "a.sig"], repo];
    test::check[strings::contains[harness::read[a], "if[!done]"], "--fix --allow-dirty did not fix"];
}

// sigc explain, the badge, --deny-warnings, --pedantic
func check_explain[n: str] {
    expr e = sigc[["explain", "redundant-bool"], ""];
    test::eq[e.code, 0];
    test::check[harness::has_line[e.out, "nit[redundant-bool]  N008  idiom"], "explain: card header"];
    test::check[harness::has_line[e.out, "Bad"], "explain: Bad section"];
    test::check[harness::has_line[e.out, "Idiomatic Sigma"], "explain: Idiomatic section"];
    test::check[strings::contains[sigc[["explain", "N022"], ""].out, "nit[ffi-unchecked-ret]"], "explain by code"];
    test::eq[sigc[["explain", "S006"], ""].code, 0];
    test::eq[sigc[["explain", "no-such-thing"], ""].code, 2];
    expr badge = sigc[["nit", "-W", "all", "tests/nit/fires.sig"], ""];
    test::check[strings::contains[both[badge], "warning[N008] nit[redundant-bool]:"], "badge"];
    test::eq[sigc[["nit", "--deny-warnings", "tests/nit/fires.sig"], ""].code, 1];
    expr ped = both[sigc[["nit", "-A", "all", "--pedantic", "tests/nit/fires.sig"], ""]];
    test::check[strings::contains[ped, "nit[missing-docs]"], "--pedantic"];
    test::check[!strings::contains[ped, "nit[self-assign]"], "--pedantic: -A all first"];
}

// --list, -D, -A all, an unknown lint, an invalid [nit], a directory walk
func check_cli[n: str] {
    expr l = sigc[["nit", "--list"], ""];
    test::eq[l.code, 0];
    test::check[harness::lines[l.out].count[] >= 16, "--list: too few lints"];
    test::check[harness::has_line[l.out, "N006  print-pair"], "--list: no print-pair row"];
    test::eq[sigc[["nit", "tests/nit/quiet.sig"], ""].code, 0];
    test::eq[sigc[["nit", "-D", "print-pair", "tests/nit/config"], ""].code, 1];
    expr aa = sigc[["nit", "-A", "all", "tests/nit/fires.sig"], ""];
    test::eq[aa.code, 0];
    harness::eq_text["-A all: output", both[aa], ""];
    expr un = sigc[["nit", "-W", "no_such_lint", "tests/nit/quiet.sig"], ""];
    test::eq[un.code, 2];
    test::check[strings::contains[both[un], "no lint or group named no_such_lint"], "unknown lint: no message"];

    expr bc = harness::tmpdir[];
    harness::write[harness::cat[[bc, "/SIGMA.toml"]], "[nit]\nprint_pear = \"deny\"\nstyle = \"loud\"\n"];
    harness::write[harness::cat[[bc, "/q.sig"]], harness::read["tests/nit/quiet.sig"]];
    expr b = sigc[["nit", bc], ""];
    test::eq[b.code, 1];
    test::check[harness::count_of[both[b], "D047"] >= 2, "invalid [nit]: want two D047"];
}

// a directory walk skips generated files
func check_walk[n: str] {
    expr w = harness::tmpdir[];
    harness::write[harness::cat[[w, "/gen.sig"]], harness::cat[["// Generated by gen.py. Do not edit.\n", harness::read["tests/nit/fires.sig"]]]];
    harness::write[harness::cat[[w, "/q.sig"]], harness::read["tests/nit/quiet.sig"]];
    expr r = sigc[["nit", "-W", "all", w], ""];
    test::check[r.code == 0, harness::cat[["walk: ", both[r]]]];
}

// a project's own nit.sig, outside the toolchain's tree: the runner it
// builds embeds the toolchain's files, found in the toolchain's project
func check_own_runner[n: str] {
    expr w = harness::tmpdir[];
    harness::write[harness::cat[[w, "/SIGMA.toml"]], "[package]\nname = \"own\"\n"];
    harness::write[
        harness::cat[[w, "/nit.sig"]],
        "use[std::nit::runner];\n\nfunc main[] return[i64] {\n    return runner::run[];\n}\n",
    ];
    harness::write[harness::cat[[w, "/a.sig"]], "func main[] {\n}\n"];
    expr r = sigc[["nit", "a.sig"], w];
    test::check[r.code == 0, harness::cat[["own nit.sig: ", both[r]]]];
}

// the lints reach the program only through std::syntax (N2b): no
// compiler or Zork module is imported by check.sig, lints.sig or the runner
func check_facade_only[n: str] {
    expr files = [
        "sigma/lib/std/nit/check.sig",
        "sigma/lib/std/nit/lints.sig",
        "sigma/lib/std/nit/table.sig",
        "sigma/lib/std/nit/raw.sig",
        "sigma/lib/std/nit/driver.sig",
    ];
    over[i = 0 until 5] {
        expr t = harness::read[files[i]];
        test::check[
            !strings::contains[t, "from sigma::"] && !strings::contains[t, " from rt"] && !strings::contains[t, " from util"],
            harness::cat[[files[i], " imports the compiler or Zork: go through std::syntax"]],
        ];
    };
}

func main[] return[i64] {
    harness::begin[];
    set G_sigc = harness::sigc_or["build/sigc"];
    // sigc nit builds its runner into .sigma-cache/nit/ (features/build/runner)
    mut b = cmd::new[];
    b.arg[G_sigc];
    b.arg["nit"];
    b.arg["--list"];
    b.stdout["/dev/null"];
    match b.status[] {
        Ok[k] => {},
        Err[e] => {},
    };
    set G_runner = harness::tool["SIGMA_NIT_RUNNER", ".sigma-cache/nit/nit.runner"];
    harness::each[harness::files["tests/nit", ".sig"], check_case];
    harness::each[harness::files["tests/nit/fix", ".fixin"], check_fix];
    harness::case["fix on a dirty tree", check_dirty];
    harness::case["explain", check_explain];
    harness::case["command line", check_cli];
    harness::case["walk", check_walk];
    harness::case["a project's nit.sig", check_own_runner];
    harness::case["facade only", check_facade_only];
    return harness::finish[];
}
