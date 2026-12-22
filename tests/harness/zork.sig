/*
 * tests/harness/zork.sig — Zork report regressions, a std::test::harness
 * program (it replaced run_zork_runtime_test.sh, run_zork_reason_test.sh,
 * run_zork_driver_test.sh and run_zork_lang_test.sh in tools/compiler-tools).
 *
 *   runtime  each tests/diag/zork-runtime/NAME.sig is built for the host and
 *            run (book 23.8-23.10): `// flags:` are sigc options,
 *            `// expect-exit: N` the status, and each `// expect-stderr:`,
 *            `// expect-stdout:` must appear in that stream and each
 *            `// expect-no-stderr:` must not
 *   reasons  split codes print reason-specific fixes, never the generic one
 *   driver   SIGMA.toml, target, output-file and missing-file reports carry a
 *            why and a fix
 *   lang     @zork declarations reach importers through the .sigi, raises
 *            (also at compile time), S103 / S104, std::zork at run time
 *
 *   build/sigc tests/harness/zork.sig -o build/test/zork && build/test/zork [-j N] [--filter S]
 */

use[std::test];
use[std::test::harness];
use[std::core::strings];
use[std::process::cmd];
use[std::fs::path];

mut G_sigc: str = "";

func sigc_in[a: slice[str], wd: str] return[own harness::Run] {
    mut c = cmd::new[];
    c.arg[G_sigc];
    c.args_from[a];
    if[wd.len > 0] {
        c.cwd[wd];
    };
    return harness::run[c];
}

// stdout then stderr, as 2>&1 collects them
func both[r: harness::Run] return[str] {
    return harness::cat[[r.out, r.err]];
}

func has[out: str, text: str, what: str] {
    if[!strings::contains[out, text]] {
        test::fail[harness::cat[[what, ": missing '", text, "'"]]];
    };
}

func lacks[out: str, text: str, what: str] {
    if[strings::contains[out, text]] {
        test::fail[harness::cat[[what, ": has '", text, "'"]]];
    };
}

// s with every run of blanks and newlines (and a wrapped report's
// indentation) as one space
func squash[s: str] return[str] {
    mut r          = "";
    mut start: i64 = 0 - 1;
    expr n              = s.len as i64;
    over[i = 0 until n + 1] {
        expr blank = i == n || strings::is_space[s[i]];
        if[blank && start >= 0] {
            set r     = harness::cat[[r, " ", s[start until i] as str]];
            set start = 0 - 1;
        } elif[!blank && start < 0] {
            set start = i;
        };
    };
    return r;
}

// ---- runtime -----------------------------------------------------------------

func runtime_case[p: str] {
    expr d   = harness::directives[harness::read[p], "// "];
    expr t   = harness::tmpdir[];
    expr exe = harness::cat[[t, "/prog"]];
    mut c = cmd::new[];
    c.arg[G_sigc];
    c.arg[p];
    expr fl = d.get["flags"];
    mut ws: i64 = 0;
    limit[ws < fl.len as i64] {
        limit[ws < fl.len as i64 && strings::is_space[fl[ws]]][ws += 1] {};
        mut we: i64 = ws;
        limit[we < fl.len as i64 && !strings::is_space[fl[we]]][we += 1] {};
        if[we > ws] {
            c.arg[fl[ws until we] as str];
        };
        set ws = we;
    };
    c.arg["-o"];
    c.arg[exe];
    expr b = harness::run[c];
    if[b.code != 0] {
        test::fail[harness::cat[["does not build:\n", both[b]]]];
        return;
    };
    c.arg[exe];
    expr r = harness::run[c];
    if[d.has["expect-exit"]] {
        test::eq[r.code, d.int["expect-exit", 0]];
    };
    expr es = d.all["expect-stderr"];
    over[i = 0 until es.count[]] {
        has[r.err, es.get[i], "stderr"];
    };
    expr os = d.all["expect-stdout"];
    over[i = 0 until os.count[]] {
        has[r.out, os.get[i], "stdout"];
    };
    expr ns = d.all["expect-no-stderr"];
    over[i = 0 until ns.count[]] {
        lacks[r.err, ns.get[i], "stderr"];
    };
}

// ---- reasons -----------------------------------------------------------------

// compile p to sigIL; it must fail; the combined output
func must_fail[p: str] return[str] {
    expr t = harness::tmpdir[];
    expr r = sigc_in[[p, "-S", "-o", harness::cat[[t, "/out"]]], ""];
    test::check[r.code != 0, harness::cat[[p, " should report an error"]]];
    return both[r];
}

func reasons_case[n: str] {
    mut o = must_fail["tests/diag/reasons/binding_no_init.sig"];
    has[o, "Write a type after ':' or a value after '='.", "keyed S006 fix"];
    lacks[o, "Sigma never converts types on its own", "keyed S006: the generic fix"];
    set o = must_fail["tests/integration/frontend/err_enum_backing_range.sig"];
    has[o, "does not fit its backing type's range", "keyed enum range why"];
    has[o, "Use a wider backing type", "keyed enum range fix"];
    set o = must_fail["tests/integration/frontend/err_enum_noninteger_discriminant.sig"];
    has[o, "must be an integer constant known", "keyed enum discriminant why"];
    set o = must_fail["tests/integration/frontend/err_s006_ctx_return.sig"];
    has[o, "The return value in the function 'g' is str", "unkeyed S006 why"];
    lacks[o, "= fix:", "unkeyed S006: a generic fix"];
    set o = must_fail["tests/integration/frontend/err_s007.sig"];
    has[o, "Convert the argument with as", "keyed S007 fix"];
    set o = must_fail["tests/integration/frontend/err_p001_fix_add.sig"];
    has[o, "Add ',' before the number 2.", "keyed P001 fix"];
    set o = must_fail["tests/integration/frontend/err_p001_ctx_params.sig"];
    has[o, "In the parameter list of the function 'f'", "P001 where context"];
    has[o, "= why:", "why row"];
    has[o, "= fix:", "fix row"];
}

// ---- driver ------------------------------------------------------------------

func driver_case[n: str] {
    expr t = harness::tmpdir[];
    harness::write[harness::cat[[t, "/main.sig"]], "func main[] return[i64] {\n    return 0;\n}\n"];
    expr toml = harness::cat[[t, "/SIGMA.toml"]];
    expr s    = ["main.sig", "-S", "-o", "out.sigil"];

    harness::write[toml, "[build]\noptimize = \"O9\"\n"];
    mut o = both[sigc_in[s, t]];
    has[o, "= why:  'build.optimize' is \"O9\", which is not one of", "D047 toml-value why"];
    has[o, "= fix:  Use one of \"O0\", \"O1\", \"O2\" or \"Os\".", "D047 toml-value fix"];

    harness::write[toml, "[build]\nmode = 3\n"];
    set o = both[sigc_in[s, t]];
    has[o, "= why:  'build.mode' must be a string.", "D047 toml-kind why"];

    harness::write[toml, "[build]\ntarget = \"mips-linux-gnu\"\n"];
    set o = both[sigc_in[s, t]];
    has[o, "= why:  The target mips-linux-gnu is not one sigil can build for.", "D046 target why"];
    has[o, "= fix:  Use one of x86_64-linux-gnu", "D046 target fix"];

    harness::rm[toml];
    expr bad = harness::cat[[t, "/no/such/dir/out.sigil"]];
    set o = both[sigc_in[["main.sig", "-S", "-o", bad], t]];
    // a long path wraps onto the next row: compare with the blanks squashed
    has[squash[o], harness::cat[["= why: The file ", bad, " could not be"]], "C041 output-write why"];
    set o = both[sigc_in[["nofile.sig"], t]];
    has[o, "error[D041]: Failed to load the file nofile.sig", "missing input is D041"];
    has[o, "= why:  The file nofile.sig could not be read.", "D041 source-read why"];
    lacks[o, "sigc: cannot read", "plain 'cannot read' text"];
    set o = both[sigc_in[["--build", "nobuild.sig"], t]];
    has[o, "error[D041]: No build file nobuild.sig", "missing build file is D041"];
    has[o, "= why:  The build file nobuild.sig does not exist.", "D041 build-file-missing why"];
    lacks[o, "no build file", "plain 'no build file' text"];

}

// ---- decl: declarations in English (book 23.22) --------------------------------

func decl_case[n: str] {
    expr t  = harness::tmpdir[];
    expr fs = harness::files["tests/diag/decl", ".sig"];
    over[i = 0 until fs.count[]] {
        expr f = fs.get[i];
        harness::write[harness::cat[[t, "/", path::file_name[f]]], harness::read[f]];
    };
    // stores, aliases, constants and specs, checked against the code
    expr ro = sigc_in[["ok.sig", "-o", "ok"], t];
    test::eq[ro.code, 0];
    test::eq_str[run_in[harness::cat[[t, "/ok"]], t].out, "6\ntrue\n1.5\n"];
    // adjectives (Definition:) become pure funcs; a condition is a pre[...]
    expr ra = sigc_in[["adj.sig", "-o", "adj"], t];
    test::eq[ra.code, 0];
    test::eq_str[run_in[harness::cat[[t, "/adj"]], t].out, "truefalsefalsetrue\n6\n"];
    // a library type's @zork noun reads as that type
    expr rn = sigc_in[["noun.sig", "-o", "noun"], t];
    test::eq[rn.code, 0];
    test::eq_str[run_in[harness::cat[[t, "/noun"]], t].out, "0.0\n"];
    // P039 at the word where reading stopped; S112 / S113 for specs
    expr rb    = sigc_in[["bad.sig", "-o", "bad"], t];
    mut o = both[rb];
    test::eq[rb.code, 1];
    has[o, "error[P039]: @decl cannot read this sentence: did you mean 'float'? (at 'flaot')", "bad"];
    has[o, "--> bad.sig:3:72", "bad"];
    has[o, "(at 'frobnicated')", "bad"];
    has[o, "expected 'is' (at 'iz')", "bad"];
    has[o, "error[S112]: the @decl sentence and the declaration of 'area' disagree", "bad"];
    has[o, "= decl: area is a function that takes w (a signed 64-bit integer) and h (a", "bad"];
    has[o, "error[S112]: the @decl sentence and the declaration of 'is_small' disagree", "bad"];
    has[o, "error[S113]: @decl describes the function 'missing', but this module never defines it", "bad"];
    has[o, "= fix:  define it: func missing[];", "bad"];
    set o = both[sigc_in[["typo.sig", "-o", "typo"], t]];
    has[o, "did you mean the adjective 'even'? (at 'evn')", "typo"];
    set o = both[sigc_in[["contract.sig", "-o", "contract"], t]];
    has[o, "error[S081]: Contract violation: a precondition of 'half'", "contract"];
    // fields, calls, indexing; the result makes a postcondition
    expr rc = sigc_in[["cond.sig", "-o", "cond"], t];
    test::eq[rc.code, 0];
    test::eq_str[run_in[harness::cat[[t, "/cond"]], t].out, "40true\n"];
    test::eq[sigc_in[["post.sig", "-o", "post"], t].code, 0];
    has[both[run_in[harness::cat[[t, "/post"]], t]], "Contract violated: @decl \"the result is positive\"", "post"];
    set o = both[sigc_in[["typetypo.sig", "-o", "typetypo"], t]];
    has[o, "did you mean 'string'? (at 'strngs')", "typetypo"];
    // an imported module's @zork noun, under the importer's name for it
    expr ti = harness::cat[[t, "/imp"]];
    harness::mkdirs[ti];
    harness::write[harness::cat[[ti, "/geo.sig"]], harness::read["tests/diag/decl/imp/geo.sig"]];
    harness::write[harness::cat[[ti, "/main.sig"]], harness::read["tests/diag/decl/imp/main.sig"]];
    expr rm = sigc_in[["main.sig", "-o", "m"], ti];
    test::eq[rm.code, 0];
    test::eq_str[run_in[harness::cat[[ti, "/m"]], ti].out, "0.0\n"];
    // pass 2: Gherkin scenarios over frame phrases
    expr rs = sigc_in[["--test", "scenario.sig", "-o", "scenario"], t];
    test::eq[rs.code, 0];
    set o = both[run_in[harness::cat[[t, "/scenario"]], t]];
    has[o, "ok   deliveries add up", "scenario"];
    has[o, "failed: Then the stock holds 2 items", "scenario"];
    has[o, "FAIL a wrong expectation fails", "scenario"];
    set o = both[sigc_in[["--test", "badstep.sig", "-o", "badstep"], t]];
    has[o, "did you mean 'stock'? (at 'stok')", "badstep"];
    has[o, "the phrases here: 'a stock of {n} items'", "badstep"];
    // a slotted frame verb in Zork's words; a predicate phrase as a contract
    set o = both[sigc_in[["phrase.sig", "-o", "phrase"], t]];
    has[o, "To place a sprite at a signed 64-bit integer, 'place' needs a sprite", "phrase"];
    set o = both[sigc_in[["divides.sig", "-o", "divides"], t]];
    has[o, "error[S081]: Contract violation: a precondition of 'third'", "divides"];
    set o = both[sigc_in[["multiarg.sig", "-o", "multiarg"], t]];
    has[o, "error[S081]: Contract violation: a precondition of 'coprime_digit'", "multiarg"];
    has[o, "multiarg.sig:16:", "multiarg"];
    // separate compilation: every item of an imported @decl block
    expr tsx = harness::cat[[t, "/sep"]];
    harness::mkdirs[tsx];
    harness::write[harness::cat[[tsx, "/shapes.sig"]], harness::read["tests/diag/decl/sep/shapes.sig"]];
    harness::write[harness::cat[[tsx, "/main.sig"]], harness::read["tests/diag/decl/sep/main.sig"]];
    expr rsx = sigc_in[["main.sig", "-o", "m"], tsx];
    test::eq[rsx.code, 0];
    test::eq_str[run_in[harness::cat[[tsx, "/m"]], tsx].out, "3.0true\n"];
}

// ---- lang: Zork as a language feature (book 23.21) ------------------------------

// run a program in wd; its output, 2>&1
func run_in[prog: str, wd: str] return[own harness::Run] {
    mut c = cmd::new[];
    c.arg[prog];
    c.cwd[wd];
    return harness::run[c];
}

func lang_case[n: str] {
    expr t  = harness::tmpdir[];
    expr fs = harness::files["tests/diag/zork-lang", ".sig"];
    over[i = 0 until fs.count[]] {
        expr f = fs.get[i];
        harness::write[harness::cat[[t, "/", path::file_name[f]]], harness::read[f]];
    };
    // warnings: compiles, runs, and the library's banner, note and fix are used
    expr rw    = sigc_in[["warn.sig", "-o", "warn"], t];
    mut o = both[rw];
    test::eq[rw.code, 0];
    has[o, "[Zork][Graphics] warning[GFX002]: Sprite is 48 pixels wide", "warn"];
    has[o, "^ 48 is not a power of two", "warn"];
    has[o, "warning[W042]: 'blit' is deprecated", "warn"];
    has[o, "= fix:  Use gfx::draw instead.", "warn"];
    has[o, "= book: 4.3", "warn"];
    test::eq_str[run_in[harness::cat[[t, "/warn"]], t].out, "ran\n"];

    // a comptime raise: only the call that reaches it, reported at that call
    expr rc = sigc_in[["comptime.sig", "-o", "ct"], t];
    set o   = both[rc];
    test::eq[rc.code, 1];
    has[o, "[Zork][Graphics] error[GFX001]: Sprite is wider than 64 pixels", "comptime"];
    has[o, "--> comptime.sig:5:", "comptime"];
    has[o, "= note: raised by @zork at gfx.sig, while this call ran at compile time", "comptime"];
    has[o, "= why:  A sprite is at most 64 by 64 pixels.", "comptime"];
    has[o, "= fix:  Split the sprite into tiles.", "comptime"];
    test::eq[harness::count_of[o, "error[GFX001]"], 1];

    // argument errors phrased from a library's @zork frame / noun, and std's nouns
    expr rf = sigc_in[["frames.sig", "-o", "frames"], t];
    set o   = both[rf];
    test::eq[rf.code, 1];
    has[o, "= why:  To place a sprite, 'place' needs a sprite as the image to draw, but", "frames"];
    has[o, "this is a signed 64-bit integer.", "frames"];
    has[o, "= why:  'scale' needs a string for 'label', but this argument is a signed", "frames"];

    // the most specific template wins, wherever it was declared
    set o = both[sigc_in[["specific.sig", "-o", "specific"], t]];
    has[o, "= why:  'f' wanted a string (str) in 'd'; i64 came.", "specific"];

    // malformed declarations, then (lines 3-4 removed) malformed raises
    expr bad = harness::cat[[t, "/bad.sig"]];
    set o    = both[sigc_in[["bad.sig", "-o", "bad"], t]];
    has[o, "error[S103]: Unknown @zork form", "bad"];
    has[o, "error[S103]: A Zork code is capital letters and then digits", "bad"];
    set o = both[sigc_in[["schema.sig", "-o", "schema"], t]];
    has[o, "error[S103]: @zork schema[name, part, ...] takes its name and at least one part, as strings", "bad schema"];
    has[o, "error[S103]: @zork schema[name, part, ...] takes its name and parts as strings", "bad schema"];
    set o = both[sigc_in[["bad.sig", "-o", "bad"], t]];
    expr bl    = harness::lines[harness::read[bad]];
    mut v = harness::lines[""];
    over[i = 0 until bl.count[]] {
        if[i != 2 && i != 3] {
            match v.push[bl.get[i]] {
                Ok[x] => {},
                Err[e] => { panic["out of memory"]; },
            };
        };
    };
    harness::write[bad, harness::join_lines[v]];
    set o = both[sigc_in[["bad.sig", "-o", "bad"], t]];
    has[o, "error[S104]: @zork raises 'NOPE001', a code no @zork code[...] declares", "bad raises"];
    has[o, "error[S103]: @zork raises 'APP001' with a severity its @zork code[...] does not declare", "bad raises"];

    // std::zork at run time
    test::eq[sigc_in[["runtime.sig", "-o", "rt"], t].code, 0];
    expr rr = run_in[harness::cat[[t, "/rt"]], t];
    set o   = both[rr];
    test::eq[rr.code, 1];
    has[o, "[Zork][Runtime] error[GFX001]: Sprite is 80 pixels wide", "runtime"];
    has[o, " --> assets/hero.png:3:7", "runtime"];
    has[o, "   = why:  A sprite is at most 64 by 64 pixels.", "runtime"];
    has[o, "[Zork][Graphics] warning[GFX002]: Sprite size is not a power of two", "runtime"];
    has[o, "1 1", "runtime"];
}

func main[] return[i64] {
    harness::begin[];
    set G_sigc = harness::sigc_or["build/sigc"];
    harness::each[harness::files["tests/diag/zork-runtime", ".sig"], runtime_case];
    harness::case["reasons", reasons_case];
    harness::case["driver", driver_case];
    harness::case["lang", lang_case];
    harness::case["decl", decl_case];
    return harness::finish[];
}
