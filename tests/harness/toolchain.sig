/*
 * tests/harness/toolchain.sig — report and option regressions across sigc and
 * sigil; a std::test::harness program. It replaced these scripts in
 * tools/compiler-tools: run_zork_fix_test.sh, run_zork_interface_test.sh,
 * run_zork_library_hint_test.sh, run_sigdecl_test.sh, run_sigil_e035_test.sh,
 * run_sigil_srcpos_test.sh, run_runtime_z9_test.sh,
 * run_driver_option_tests.sh and run_sigil_regressions.sh.
 *
 *   build/sigc tests/harness/toolchain.sig -o build/test/toolchain && build/test/toolchain [-j N] [--filter S]
 *
 * Run from the repository root. $SIGC / --sigc and $SIGIL name the tools.
 */

use[std::test];
use[std::test::harness];
use[std::core::strings];
use[std::process::cmd];
use[std::encoding::document];
use[std::encoding::json];
use[std::alloc::heap];
use[vector from std::collections::vector];

mut G_sigc: str  = "";
mut G_sigil: str = "";

// prog args... in wd ("" = here)
func tool[prog: str, a: slice[str], wd: str] return[own harness::Run] {
    mut c = cmd::new[];
    c.arg[prog];
    c.args_from[a];
    if[wd.len > 0] {
        c.cwd[wd];
    };
    return harness::run[c];
}

func sigc[a: slice[str], wd: str] return[own harness::Run] {
    return tool[G_sigc, a, wd];
}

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

func p[dir: str, name: str] return[str] {
    return harness::cat[[dir, "/", name]];
}

// ---- zork fixes (Z8) ------------------------------------------------------------

func fix_case[n: str] {
    expr t = harness::tmpdir[];
    // a machine edit is applied in place, and the fixed program compiles
    expr fx = p[t, "fixme.sig"];
    harness::write[fx, harness::read["tests/integration/frontend/diag_mut_expr.sig"]];
    expr r = sigc[["--fix", fx], ""];
    test::check[r.code == 0, harness::cat[["--fix should apply the binding edit: ", both[r]]]];
    has[harness::read[fx], "mut name", "the binding edit"];
    test::eq[sigc[["-S", fx, "-o", p[t, "fixme.sigil"]], ""].code, 0];

    // a formula's own name is never offered for an unbound variable in it
    expr ub   = p[t, "unbound.sig"];
    expr orig = harness::read["tests/integration/frontend/err_sym_unbound.sig"];
    harness::write[ub, orig];
    expr u = sigc[["--fix", ub], ""];
    test::eq[u.code, 1];
    harness::eq_text["--fix must leave the file", harness::read[ub], orig];
    has[both[u], "Undefined variable 'y'", "C020"];
    lacks[both[u], "did you mean 'f'", "self-suggestion"];

    // JSON Lines: one result object per report, with a machine edit
    expr j = sigc[["-Z", "zork-format=json", "-S", "tests/integration/frontend/diag_mut_expr.sig", "-o", p[t, "json.sigil"]], ""];
    test::check[j.code != 0, "the JSON fixture should report an error"];
    check_json[both[j]];
}

func str_at[d: document::document, n: i64, path: str] return[str] {
    expr x = d.path[n, path];
    if[x == document::NONE] {
        return "";
    };
    return harness::cat[[d.text_of[x]]];
}

func check_json[out: str] {
    expr ls              = harness::lines[out];
    mut docs: i64   = 0;
    mut edits: i64  = 0;
    mut machine: i64 = 0;
    over[i = 0 until ls.count[]] {
        expr l = strings::trim[ls.get[i]];
        if[l.len == 0] {
            continue;
        };
        mut d = document::document_new[heap::default_allocator[]];
        match json::parse[d, l] {
            Ok[root] => {
                set docs += 1;
                expr rule = str_at[d, root, "ruleId"];
                test::check[rule.len > 0, "a result without ruleId"];
                expr lv = str_at[d, root, "level"];
                test::check[strings::equal[lv, "error"] || strings::equal[lv, "warning"], harness::cat[["level ", lv]]];
                test::check[str_at[d, root, "message.text"].len > 0, "no message.text"];
                expr loc = d.at[d.get[root, "locations"], 0];
                test::check[strings::ends_with[str_at[d, loc, "physicalLocation.artifactLocation.uri"], "diag_mut_expr.sig"], "location uri"];
                test::check[d.as_int[d.path[loc, "physicalLocation.region.startLine"]] >= 1, "startLine"];
                test::check[d.as_int[d.path[loc, "physicalLocation.region.startColumn"]] >= 1, "startColumn"];
                test::eq_str[str_at[d, root, "properties.code"], rule];
                test::check[str_at[d, root, "properties.phase"].len > 0, "properties.phase"];
                expr es    = d.path[root, "properties.edits"];
                mut e = d.first[es];
                limit[e != document::NONE] {
                    set edits += 1;
                    if[strings::equal[str_at[d, e, "applicability"], "machine"] && str_at[d, e, "replacement"].len > 0] {
                        set machine += 1;
                    };
                    set e = d.next[e];
                };
            },
            Err[x] => { test::fail[harness::cat[["not JSON: ", l]]]; },
        };
        d.deinit[];
    };
    test::check[docs > 0, "no JSON diagnostics"];
    test::check[edits > 0, "no edits"];
    test::check[machine > 0, "no machine edit with a replacement"];
}

// ---- zork interface / library hints (diagnostics through a .sigi) --------------

func two_target_build[t: str, lib: str, app: str] {
    harness::write[p[t, "build.sig"], harness::cat[[
        "use[std::build::plan];\nfunc main[] {\n    expr a = plan::target[\"", lib, "\"];\n    a.source[\"", lib, ".sig\"];\n    a.output[\"build/", lib,
        "\"];\n    expr app = plan::target[\"", app, "\"];\n    app.source[\"", app, ".sig\"];\n    app.output[\"build/", app,
        "\"];\n    app.depends[a];\n    plan::emit[];\n}\n",
    ]]];
}

func interface_case[n: str] {
    expr t = harness::tmpdir[];
    harness::write[p[t, "a.sig"], "export func plus1[T][x: T] return[T] {\n    return x + 1;\n}\n"];
    harness::write[p[t, "app.sig"], "use[plus1 from a];\nfunc main[] return[i64] {\n    return plus1[i64][2];\n}\n"];
    two_target_build[t, "a", "app"];
    test::eq[sigc[["--build", "build.sig", "a"], t].code, 0];
    expr r = sigc[["--build", "build.sig", "app"], t];
    expr o = both[r];
    test::check[r.code != 0, "the app should fail on the interface body"];
    has[o, "in the interface of a", "interface note"];
    has[o, "a.sig", "source path"];
    lacks[o, ".sigi", "the cache interface path"];
    lacks[o, "return x + 1", "the interface text as a snippet"];
    // no "--> ...a.sig:LINE": an interface line is not a source line
    expr ls = harness::lines[o];
    over[i = 0 until ls.count[]] {
        expr l  = ls.get[i];
        expr at = strings::find[l, "a.sig:"];
        if[strings::contains[l, "-->"] && at >= 0 && at + 6 < l.len as i64 && strings::is_digit[l[at + 6]]] {
            test::fail[harness::cat[["a canonical interface line shown as a source line: ", l]]];
        };
    };
}

func hint_case[n: str] {
    expr t    = harness::tmpdir[];
    harness::write[p[t, "io.sig"], harness::cat[[
        "mode[functional];\nexport func println[args: slice[any]];\n",
        "#[zork misuse[\n    \"scan-into-slice\",\n    \"LIBRARY WHY SLICE: scan expects an assignable scalar, not a byte slice.\",\n    \"LIBRARY FIX SLICE: use readln with a mutable byte buffer.\",\n    \"mut $name: array[u8, 32];\\nexpr len = io::readln[$name[..]];\",\n    \"25.5.2\"\n]]\n",
        "#[zork misuse[\n    \"scan-text-value\",\n    \"LIBRARY WHY TEXT: scan expects an assignable scalar; typed text needs a writable buffer.\",\n    \"LIBRARY FIX TEXT: use readln with a mutable byte buffer.\",\n    \"mut $name: array[u8, 32];\\nexpr len = io::readln[$name[..]];\",\n    \"25.5.2\"\n]]\n",
        "#[zork misuse[\n    \"scan-non-place\",\n    \"LIBRARY WHY PLACE: scan writes into its argument, so it must be assignable.\",\n    \"LIBRARY FIX PLACE: pass a mutable variable.\",\n    \"mut $name: i64 = 0;\\nio::scan[$name];\",\n    \"25.5.2\"\n]]\n",
        "#[zork misuse[\n    \"scan-into-string\",\n    \"LIBRARY WHY STRING: a str has no writable capacity for input.\",\n    \"LIBRARY FIX STRING: read text into a byte buffer.\",\n    \"mut $name: array[u8, 32];\\nexpr len = io::readln[$name[..]];\",\n    \"25.5.2\"\n]]\n",
        "export func readln[buf: mut slice[u8]] return[i64];\n",
    ]]];
    harness::write[p[t, "app.sig"], "use[io];\nfunc main[] {\n    mut bytes: array[u8, 32];\n    io::scan[bytes[..]];\n    io::scan[\"typed text\"];\n    io::scan[42];\n    mut name = \"\";\n    io::scan[name];\n}\n"];
    two_target_build[t, "io", "app"];
    test::eq[sigc[["--build", "build.sig", "io"], t].code, 0];
    expr r = sigc[["--build", "build.sig", "app"], t];
    expr o = both[r];
    test::check[r.code != 0, "the app should reject all four io::scan misuses"];
    expr marks = ["SLICE", "TEXT", "PLACE", "STRING"];
    over[i = 0 until marks.len] {
        has[o, harness::cat[["LIBRARY WHY ", marks[i]]], "survives .sigi"];
        has[o, harness::cat[["LIBRARY FIX ", marks[i]]], "survives .sigi"];
    };
    has[o, "io::readln[buf[..]]", "default example template"];
    has[o, "io::readln[name[..]]", "named example template"];
}

// ---- sigdecl ---------------------------------------------------------------------

func decl[a: slice[str]] return[own harness::Run] {
    mut c = cmd::new[];
    c.arg[G_sigc];
    c.arg["decl"];
    c.args_from[a];
    return harness::run[c];
}

// the output's lines joined with '|', as cases.tsv writes them
func joined[r: harness::Run] return[str] {
    expr ls    = harness::lines[both[r]];
    mut s = "";
    over[i = 0 until ls.count[]] {
        if[i > 0] {
            set s = harness::cat[[s, "|"]];
        };
        set s = harness::cat[[s, ls.get[i]]];
    };
    return s;
}

// one cases.tsv line: VERB \t INPUT \t EXPECTED
func decl_line[line: str] {
    expr t1 = strings::find_byte[line, 9 as u8];
    if[t1 < 0] {
        test::fail["a line without tabs"];
        return;
    };
    expr rest = line[t1 + 1 until line.len as i64] as str;
    expr t2   = strings::find_byte[rest, 9 as u8];
    expr verb = line[0 until t1] as str;
    expr inp  = rest[0 until t2] as str;
    expr want = rest[t2 + 1 until rest.len as i64] as str;
    expr r    = decl[[verb, inp]];
    expr got  = joined[r];
    test::check[r.code == 0, harness::cat[[verb, " exited ", harness::itoa[r.code]]]];
    harness::eq_text[harness::cat[[verb, " '", inp, "'"]], got, want];
    if[strings::equal[verb, "declare"] || strings::equal[verb, "c"]] {
        // Sigma that sigdecl wrote prints back as itself
        harness::eq_text["print round trip", joined[decl[["print", got]]], got];
    };
    if[strings::equal[verb, "explain"] && strings::find_byte[got, 124 as u8] < 0] {
        // canonical Sigma reads back to the same English
        expr printed = joined[decl[["print", inp]]];
        harness::eq_text["explain round trip", joined[decl[["explain", printed]]], got];
        // one grammar, both directions: the English reads back to itself
        // (explain(declare(e)) == e, zork/sigdecl/grammar)
        expr back = joined[decl[["declare", got]]];
        harness::eq_text[harness::cat[["declare round trip '", got, "'"]], joined[decl[["explain", back]]], got];
    };
}

func decl_case[n: str] {
    expr ls = harness::lines[harness::read["tests/diag/sigdecl/cases.tsv"]];
    over[i = 0 until ls.count[]] {
        expr l = ls.get[i];
        if[l.len == 0 || l[0] == 35 as u8] {
            continue;
        };
        decl_line[l];
    };
    // query: the facts Zork reads
    expr q1 = harness::lines[decl[["query", "mut b: own mut slice[u8]"]].out];
    expr f1 = ["kind=binding", "name=b", "mut=1", "owns=1", "elem=u8"];
    over[i = 0 until f1.len] {
        test::check[has_exact[q1, f1[i]], harness::cat[["query binding: ", f1[i]]]];
    };
    expr q2 = harness::lines[decl[["query", "pure func sq[x: i64, y: i64] return[i64]"]].out];
    expr f2 = ["kind=func", "arity=2", "effect=1", "mut=0"];
    over[i = 0 until f2.len] {
        test::check[has_exact[q2, f2[i]], harness::cat[["query func: ", f2[i]]]];
    };
    // English that is not a declaration says where it stopped
    expr be = decl[["declare", "function f taking x i64"]];
    test::eq[be.code, 1];
    has[both[be], "expected 'NAME as TYPE' for a parameter (at 'x')", "bad English"];
    // S009 says what the binding is
    expr t = harness::tmpdir[];
    harness::write[p[t, "s009.sig"], "type Bytes = own mut slice[u8];\nfunc main[] return[i64] {\n    mut raw: array[u8, 4] = [1, 2, 3, 4];\n    expr b: Bytes = raw[..];\n    set b = raw[0 until 2];\n    return 0;\n}\n"];
    has[both[sigc[[p[t, "s009.sig"], "-o", p[t, "s009"]], ""]], "= decl: b is an immutable binding holding a Bytes value (an owned, mutable", "S009 decl row"];
    // a parse error is a Zork report, exit 1; no arguments is usage, exit 2
    expr pe = decl[["explain", "expr x: ="]];
    test::eq[pe.code, 1];
    has[both[pe], "error[P001]", "bad text"];
    has[both[pe], "--> <decl>:1:", "bad text location"];
    test::eq[decl[[]].code, 2];
}

// ---- sig explain and sig doc ------------------------------------------------------

func explain[a: slice[str]] return[own harness::Run] {
    mut c = cmd::new[];
    c.arg[G_sigc];
    c.arg["explain"];
    c.args_from[a];
    return harness::run[c];
}

func realise_case[n: str] {
    // sentence specs: the paragraph engine's clause realiser (zork/nlg)
    expr ls = harness::lines[harness::read["tests/diag/realise/cases.tsv"]];
    over[i = 0 until ls.count[]] {
        expr l = ls.get[i];
        if[l.len == 0 || l[0] == 35 as u8] {
            continue;
        };
        expr t1   = strings::find_byte[l, 9 as u8];
        expr inp  = l[0 until t1] as str;
        expr want = l[t1 + 1 until l.len as i64] as str;
        expr r    = explain[["--realise", inp]];
        test::check[r.code == 0, harness::cat[["realise exited ", harness::itoa[r.code], ": ", inp]]];
        harness::eq_text[harness::cat[["realise '", inp, "'"]], joined[r], want];
    };
}

func explain_case[n: str] {
    // inline declarations: Zork's English (cases.tsv)
    expr ls = harness::lines[harness::read["tests/diag/explain/cases.tsv"]];
    over[i = 0 until ls.count[]] {
        expr l = ls.get[i];
        if[l.len == 0 || l[0] == 35 as u8] {
            continue;
        };
        expr t1 = strings::find_byte[l, 9 as u8];
        expr inp  = l[0 until t1] as str;
        expr want = l[t1 + 1 until l.len as i64] as str;
        expr r    = explain[[inp]];
        test::check[r.code == 0, harness::cat[["explain exited ", harness::itoa[r.code], ": ", inp]]];
        harness::eq_text[harness::cat[["explain '", inp, "'"]], joined[r], want];
    };
    // a file, and its facts for sig doc
    harness::eq_text["explain ring.sig", both[explain[["tests/diag/explain/ring.sig"]]], harness::read["tests/diag/explain/ring.expected"]];
    harness::eq_text["explain --facts ring.sig", both[explain[["--facts", "tests/diag/explain/ring.sig"]]], harness::read["tests/diag/explain/ring.facts"]];
    // one declaration; an op by Store::op and Store.op
    expr one = both[explain[["tests/diag/explain/ring.sig::median"]]];
    has[one, "[Zork][Explain] func median", "file::NAME"];
    lacks[one, "func fill", "file::NAME"];
    has[both[explain[["tests/diag/explain/ring.sig::Ring::push"]]], "op Ring.push", "Store::op"];
    has[both[explain[["tests/diag/explain/ring.sig::Ring.count"]]], "It keeps Ring's invariant.", "Store.op"];
    expr miss = explain[["tests/diag/explain/ring.sig::nope"]];
    test::eq[miss.code, 1];
    has[both[miss], "declares no nope (it declares Ring, fill, median", "missing name"];
    // private declarations only with --all
    lacks[both[explain[["tests/diag/explain/ring.sig"]]], "func helper", "private hidden"];
    has[both[explain[["--all", "tests/diag/explain/ring.sig"]]], "func helper", "--all"];
    // a std module path
    has[both[explain[["std::uuid::v7_at"]]], "v7_at is a function that takes ms", "std::module::NAME"];
    // concepts: by name and by alias, Markdown, the list, a near miss
    expr pv = both[explain[["provenance"]]];
    has[pv, "[Zork][Explain] provenance: Pointer provenance tracking", "concept"];
    has[pv, "= book: 5.8", "concept book row"];
    has[both[explain[["Escape-Invariants"]]], "[Zork][Explain] escape:", "concept alias"];
    has[both[explain[["--md", "own"]]], "## own", "concept --md"];
    has[both[explain[["--concepts"]]], "provenance", "--concepts"];
    expr nf = explain[["provenanc"]];
    test::eq[nf.code, 2];
    has[both[nf], "(concepts: provenance", "near concept"];
    // codes still explain as before
    has[both[explain[["S009"]]], "[Zork][Explain] S009", "code"];
    test::eq[explain[[]].code, 2];
}

// a report's explanation as a paragraph (-Z zork-prose), the names the errors
// share in the closing box, and one report at length (sig explain --about)
func prose_case[n: str] {
    expr t  = harness::tmpdir[];
    expr f  = "tests/diag/prose/shared.sig";
    expr o  = p[t, "out.sigil"];
    mut c   = harness::env_cmd[["LC_ALL=C"]]; // the box in ASCII
    c.arg[G_sigc];
    c.args_from[["-S", "-Z", "zork-prose", f, "-o", o]];
    expr r = harness::run[c];
    test::eq[r.code, 1];
    harness::eq_text["-Z zork-prose", both[r], harness::read["tests/diag/prose/shared.expected"]];
    // the rows are the default
    expr rows = both[sigc[["-S", f, "-o", o], ""]];
    has[rows, "= why:", "rows by default"];
    has[rows, "= because: buf is i64 because of line 8", "the because row by default"];
    lacks[rows, "Start with line", "no shared names by default"];
    // [zork] prose = true, and the command line over it
    harness::write[p[t, "SIGMA.toml"], "[zork]\nprose = true\n"];
    harness::write[p[t, "a.sig"], harness::read[f]];
    has[both[sigc[["-S", p[t, "a.sig"], "-o", o], ""]], "Start with line 9", "[zork] prose"];
    has[both[sigc[["-S", "-Z", "zork-prose=off", p[t, "a.sig"], "-o", o], ""]], "= why:", "zork-prose=off"];
    harness::write[p[t, "SIGMA.toml"], "[zork]\nprose = 3\n"];
    has[both[sigc[["-S", p[t, "a.sig"], "-o", o], ""]], "zork.prose must be true or false", "D047"];

    expr at = explain[["S009", "--about", "tests/diag/prose/shared.sig:10"]];
    test::eq[at.code, 0];
    harness::eq_text["--about", both[at], harness::read["tests/diag/prose/about.expected"]];
    // the other ways to say where a report is; what the because row says is
    // in the paragraph
    expr arg = both[explain[["S007", "--about", "tests/diag/provenance/because_wrap.sig:10"]]];
    has[arg, "This is an argument of the call to 'takes_i64' in the function 'main'.", "where: an argument"];
    has[arg, "got its type at line 9.", "because, as a sentence"];
    lacks[arg, "= because:", "no because row"];
    has[both[explain[["S005", "--about", "tests/diag/prose/shared.sig:11"]]], "This is in the initializer of 'y'", "where: an initializer"];
    // the code may be left out
    has[both[explain[["--about", "tests/diag/prose/shared.sig:11"]]], "error[S005]", "--about without a code"];
    expr no = explain[["S009", "--about", "tests/diag/prose/shared.sig:3"]];
    test::eq[no.code, 1];
    has[both[no], "no S009 is reported at tests/diag/prose/shared.sig:3 (the check reports S009 at lines 9, 10 and 12, and S005 at line 11)", "--about elsewhere"];
    test::eq[explain[["S009", "--about", "tests/diag/prose/shared.sig"]].code, 2];
    test::eq[explain[["S009", "--about", "tests/diag/prose/none.sig:3"]].code, 2];
}

// sigc test -v / sigc build -v end with a paragraph (std::build::summary)
func summary_case[n: str] {
    expr t = harness::tmpdir[];
    harness::mkdirs[p[t, "f"]];
    harness::write[p[t, "f/ok.sig"], "func main[] return[i64] { return 0; }\n"];
    harness::write[p[t, "f/bad.sig"], "// targets: host\n// expect-exit: 3\nfunc main[] return[i64] { return 0; }\n"];
    expr tr = both[tool[G_sigc, ["run", "tests/harness/fixtures.sig", "--sigc", G_sigc, p[t, "f"], "--no-cache", "-v"], ""]];
    has[tr, "tests passed, and one failed. The failure was bad.sig@", "test -v"];
    lacks[both[tool[G_sigc, ["run", "tests/harness/fixtures.sig", "--sigc", G_sigc, p[t, "f"], "--no-cache"], ""]], "The failure was", "test without -v"];

    harness::mkdirs[p[t, "b"]];
    harness::write[p[t, "b/SIGMA.toml"], "[sigma]\n"];
    harness::write[p[t, "b/a.sig"], "func main[] return[i64] { return 0; }\n"];
    harness::write[p[t, "b/b.sig"], "func main[] return[i64] { return 0; }\n"];
    harness::write[
        p[t, "b/build.sig"],
        "use[std::build::plan];\nfunc main[] {\n    expr a = plan::target[\"one\"];\n    a.source[\"a.sig\"];\n    expr b = plan::target[\"two\"];\n    b.source[\"b.sig\"];\n    b.depends[a];\n    plan::emit[];\n}\n",
    ];
    expr bd = p[t, "b"];
    has[both[sigc[["build", "-v"], bd]], "one and two were built.", "build -v, cold"];
    has[both[sigc[["build", "-v"], bd]], "All 2 targets were up to date.", "build -v, warm"];
    lacks[both[sigc[["build"], bd]], "up to date.", "build without -v"];
    harness::write[p[t, "b/a.sig"], "func main[] return[i64] { return x; }\n"];
    has[both[sigc[["build", "-v"], bd]], "one failed, so one target was not built.", "build -v, failing"];
}

func doc_case[n: str] {
    expr t = harness::tmpdir[];
    mut c  = cmd::new[];
    c.arg[G_sigc];
    c.args_from[["doc", "tests/diag/explain", "-o", p[t, "md"]]];
    expr r = harness::run[c];
    test::check[r.code == 0, harness::cat[["doc exited ", harness::itoa[r.code], ": ", both[r]]]];
    has[r.out, "1 modules", "doc summary"];
    expr page = harness::read[p[t, "md/explain/ring.md"]];
    has[page, "# `explain::ring`", "module page"];
    has[page, "### `fill`", "exported func"];
    lacks[page, "### `median`", "public hidden by default"];
    has[page, "[pre](../concepts/pre.md)", "concept link"];
    has[harness::read[p[t, "md/concepts/pre.md"]], "## pre", "concept page"];
    has[harness::read[p[t, "md/index.md"]], "[`explain::ring`](explain/ring.md)", "index"];
    // --public and --html
    mut h = cmd::new[];
    h.arg[G_sigc];
    h.args_from[["doc", "gen", "tests/diag/explain", "--public", "--html", "-o", p[t, "html"]]];
    expr rh = harness::run[h];
    test::check[rh.code == 0, harness::cat[["doc gen --html exited ", harness::itoa[rh.code]]]];
    expr hp = harness::read[p[t, "html/explain/ring.html"]];
    has[hp, "<h3><code>median</code></h3>", "--public"];
    has[hp, "<a href=\"../concepts/pre.html\">pre</a>", "html link"];
    has[harness::read[p[t, "html/concepts/pre.html"]], "<h2>pre</h2>", "concept page html"];
}

func has_exact[ls: vector[str], s: str] return[bool] {
    over[i = 0 until ls.count[]] {
        if[strings::equal[ls.get[i], s]] {
            return true;
        };
    };
    return false;
}

// ---- sigil reports (Z10) and sigIL source positions --------------------------------

func e035_case[n: str] {
    expr t  = harness::tmpdir[];
    expr in = p[t, "in.sigil"];
    harness::write[in, harness::read["tests/sigil/test_agg_byvalue.sigil"]];
    mut c = harness::env_cmd[[harness::cat[["TMPDIR=", t]], "SIGIL_ZORK_SELFTEST=1"]];
    c.arg[G_sigil]; c.arg[in]; c.arg["-o"]; c.arg[p[t, "out.s"]];
    expr o = both[harness::run[c]];
    has[o, "error[E035]: self-test of the internal-error report", "E035"];
    has[o, harness::cat[["--> ", in, ":7:1"]], "E035 points at the function"];
    has[o, "= note: in function 'sum' (sigIL line 7)", "E035 names the function"];
    has[o, "this is a bug in sigil, not in your program", "E035 says whose bug"];
    lacks[o, "dying:", "raw 'dying:' text"];
    // the input is kept for the repro, and the repro command uses it
    expr kept = harness::files[t, ".sigil"];
    mut repro: str = "";
    over[i = 0 until kept.count[]] {
        if[strings::contains[kept.get[i], "/sigil-repro-"]] {
            set repro = kept.get[i];
        };
    };
    test::check[repro.len > 0, "no kept sigil-repro-*.sigil"];
    if[repro.len > 0] {
        harness::eq_text["the kept input", harness::read[repro], harness::read[in]];
        has[o, harness::cat[["this reproduces it: ", G_sigil, " ", repro, " -o ", t, "/out.s"]], "the repro command"];
    };
    expr c85 = both[tool[G_sigil, ["tests/sigil/test_err_syscall_num.sigil", "-o", p[t, "out.s"]], ""]];
    has[c85, "error[C085]", "C085"];
    has[c85, "test_err_syscall_num.sigil:3:1", "C085 carries its function's line"];
    has[c85, "= note: in function 'main' (sigIL line 3)", "C085 names its function"];
}

func srcpos_case[n: str] {
    test::check[!harness::exists["build/sigil.stage0"], "build/sigil is stage 0 (no Sigma parts); run make build/sigil once build/sigc exists"];
    expr t  = harness::tmpdir[];
    expr sp = "tests/sigil/srcpos";
    expr os = p[t, "o.s"];
    mut o = both[tool[G_sigil, [p[sp, "ret_mismatch.sigil"], "-o", os], ""]];
    has[o, "error[S078]", "S078"];
    has[o, "--> src/app.sig:8:5", "S078 points at the Sigma statement"];
    has[o, harness::cat[["= note: in the sigIL: ", sp, "/ret_mismatch.sigil:"]], "S078 keeps the sigIL position"];

    mut c = harness::env_cmd[[harness::cat[["TMPDIR=", t]], "SIGIL_ZORK_SELFTEST=1"]];
    c.arg[G_sigil]; c.arg[p[sp, "selftest.sigil"]]; c.arg["-o"]; c.arg[os];
    set o = both[harness::run[c]];
    has[o, "error[E035]", "E035"];
    has[o, "--> src/a.sig:3:5", "E035 points at the first Sigma statement"];
    has[o, harness::cat[["= note: in the sigIL: ", sp, "/selftest.sigil:4"]], "E035 keeps the sigIL line"];

    has[both[tool[G_sigil, [p[sp, "undeclared.sigil"], "-o", os], ""]], "loc names file 2, which no `file` declaration declares", "undeclared file id"];
    set o = both[tool[G_sigil, [p[sp, "redeclared.sigil"], "-o", os], ""]];
    has[o, "file 1 is already declared with another path", "redeclared file id"];
    has[o, "redeclared.sigil:3:", "only the conflicting declaration"];
    has[both[tool[G_sigil, [p[sp, "bad_id.sigil"], "-o", os], ""]], "file id 0 is out of range (1 to 4095)", "file id range"];
    has[both[tool[G_sigil, [p[sp, "bad_escape.sigil"], "-o", os], ""]], "file paths allow only the escapes", "path escapes"];
    has[both[tool[G_sigil, [p[sp, "bad_line.sigil"], "-o", os], ""]], "the line must be 1 or more", "loc line range"];

    // -g: .loc names the Sigma file; code before the first loc keeps the sigIL's
    expr ds = p[t, "dbg.s"];
    expr g  = tool[G_sigil, ["-g", p[sp, "dbg.sigil"], "-o", ds], ""];
    harness::eq_text["dbg.sigil compiles quietly", both[g], ""];
    expr asm = harness::read[ds];
    has[asm, ".file 2 \"src/a.sig\"", "-g declares the Sigma file"];
    has[asm, ".file 3 \"src/b\\\"q.sig\"", "-g escapes the path"];
    has[asm, ".loc 1 6 5", "code before the first loc"];
    has[asm, ".loc 2 3 5", "-g uses the Sigma line"];
    has[asm, ".loc 3 10 9", "-g switches files"];
    expr dobj = p[t, "dbg.o"];
    test::eq[tool["cc", ["-c", ds, "-o", dobj], ""].code, 0];
    has[tool["objdump", ["--dwarf=decodedline", dobj], ""].out, "src/b\"q.sig", "gas: .debug_line names the Sigma file"];
    test::eq[tool[G_sigil, ["-g", "--object", p[sp, "dbg.sigil"], "-o", dobj], ""].code, 0];
    has[tool["objdump", ["--dwarf=decodedline", dobj], ""].out, "src/b\"q.sig", "native: .debug_line names the Sigma file"];

    // sigc writes the directives (a private module cache: suites run side by side)
    expr ps = p[t, "p.sig"];
    harness::write[ps, "func add[a: i64, b: i64] return[i64] {\n    expr c = a + b;\n    return c * 2;\n}\n\nfunc main[] return[i64] {\n    return add[1, 2] - 6;\n}\n"];
    mut sc = harness::env_cmd[[harness::cat[["SIGMA_CACHE=", t, "/cache"]]]];
    sc.arg[G_sigc]; sc.arg[ps]; sc.arg["-S"]; sc.arg["-o"]; sc.arg[p[t, "p.sigil"]];
    test::eq[harness::run[sc].code, 0];
    expr il = harness::read[p[t, "p.sigil"]];
    has[il, "file 1 \"", "sigc declares the source file"];
    has[il, "    loc 1 2 ", "sigc marks line 2"];
    has[il, "    loc 1 7 ", "sigc marks line 7"];
    mut sb = harness::env_cmd[[harness::cat[["SIGMA_CACHE=", t, "/cache"]]]];
    sb.arg[G_sigc]; sb.arg[ps]; sb.arg["-o"]; sb.arg[p[t, "p"]];
    test::eq[harness::run[sb].code, 0];
    test::eq[tool[p[t, "p"], [], ""].code, 0];
}

// ---- runtime traps (Z9) --------------------------------------------------------

// build src, run it: the run
func build_run[src: str, exe: str] return[own harness::Run] {
    expr b = sigc[[src, "-o", exe], ""];
    if[b.code != 0] {
        test::fail[harness::cat[["does not build: ", src, "\n", both[b]]]];
    };
    return tool[exe, [], ""];
}

func z9_case[n: str] {
    expr t  = harness::tmpdir[];
    expr rs = p[t, "r001.sig"];
    harness::write[rs, "func main[] return[i64] {\n    expr xs: array[i64, 3] = [1, 2, 3];\n    mut i: i64 = 4;\n    return xs[i] as i64;\n}\n"];
    expr r = build_run[rs, p[t, "r001"]];
    test::eq[r.code, 1];
    has[r.err, "error[R001]: Array index out of bounds (index 4, length 3)", "R001 index and length"];
    has[r.err, harness::cat[[" --> ", rs, ":4:"]], "R001 location"];
    expr s = build_run["tests/integration/frontend/slice_until_trap.sig", p[t, "slice"]];
    test::eq[s.code, 1];
    has[s.err, "error[R001]: Array index out of bounds (index 4, length 3)", "slice R001 end and length"];
    has[s.err, " --> tests/integration/frontend/slice_until_trap.sig:4:", "slice R001 location"];
    expr pn = build_run["tests/integration/frontend/panic.sig", p[t, "panic"]];
    test::eq[pn.code, 12];
    has[pn.err, "error[R012]: config directory missing", "panic message"];
    has[pn.err, " --> tests/integration/frontend/panic.sig:4:", "panic location"];
}

// ---- driver options and sigIL regressions ----------------------------------------

func options_case[n: str] {
    expr t = harness::tmpdir[];
    expr v = p[t, "valid.sig"];
    harness::write[v, "func main[] {}\n"];
    expr bad = [
        "zork-max-errors=garbage", "zork-max-errors=12junk", "zork-max-errors=",
        "zork-max-errors=999999999999999999999999999999999999999999999999",
        "cte-ops=garbage", "cte-ops=1000junk", "cte-ops=999999999999999999999999999999999999999999999999",
        "cte-depth=-1", "cte-depth=12junk", "cte-depth=999999999999999999999999999999999999999999999999",
    ];
    over[i = 0 until bad.len] {
        expr r = sigc[[v, "-S", "-o", p[t, "out.s"], "-Z", bad[i]], ""];
        test::check[r.code != 0, harness::cat[[bad[i], ": accepted an invalid number"]]];
        has[both[r], "invalid unsigned integer for -Z", bad[i]];
    };
    // zero stays valid: zork-max-errors=0 disables the cap
    test::eq[sigc[[v, "-S", "-o", p[t, "zero.s"], "-Z", "zork-max-errors=0"], ""].code, 0];
}

func host_target[] return[str] {
    expr m = strings::trim[tool["uname", ["-m"], ""].out];
    if[strings::equal[m, "aarch64"] || strings::equal[m, "arm64"]] { return "arm64"; };
    if[strings::equal[m, "x86_64"] || strings::equal[m, "amd64"]] { return "amd64_sysv"; };
    if[strings::equal[m, "riscv64"]] { return "rv64"; };
    return "";
}

func sigil_regress_case[n: str] {
    expr tgt = host_target[];
    if[tgt.len == 0] {
        test::skip["unsupported host architecture"];
        return;
    };
    expr t = harness::tmpdir[];
    expr s = tool[G_sigil, ["-s", "-t", tgt, "-e", "main", "tests/integration/sigil/and_mask_int64_max.sigil"], ""];
    test::eq[s.code, 0];
    harness::write[p[t, "and-mask.s"], s.out];
    test::eq[tool[harness::tool["CC", "cc"], ["-c", p[t, "and-mask.s"], "-o", p[t, "and-mask.o"]], ""].code, 0];
    test::eq[tool[harness::tool["SIGLD", "build/sigld"], [p[t, "and-mask.o"], "-o", p[t, "and-mask"]], ""].code, 0];
    test::eq[tool[p[t, "and-mask"], [], ""].code, 5];
}

func main[] return[i64] {
    harness::begin[];
    set G_sigc  = harness::sigc_or["build/sigc"];
    set G_sigil = harness::tool["SIGIL", "build/sigil"];
    harness::case["zork fix", fix_case];
    harness::case["zork interface", interface_case];
    harness::case["zork library hint", hint_case];
    harness::case["sigdecl", decl_case];
    harness::case["explain", explain_case];
    harness::case["realise", realise_case];
    harness::case["prose", prose_case];
    harness::case["summary", summary_case];
    harness::case["doc", doc_case];
    harness::case["sigil E035", e035_case];
    harness::case["sigil srcpos", srcpos_case];
    harness::case["runtime Z9", z9_case];
    harness::case["driver options", options_case];
    harness::case["sigil regressions", sigil_regress_case];
    return harness::finish[];
}
