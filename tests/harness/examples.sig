/*
 * tests/harness/examples.sig — example programs end to end, a std::test::harness
 * program (it replaced tests/examples/{cat,radio,legacy,standalone}.sh and
 * tests/bootstrap/min-host.sh, whose program is now tests/bootstrap/min-host-features.sig).
 *
 *   min-host        the frozen stage-0 compiler (build/sigc0) still builds the
 *                   features the modular frontend needs
 *   standalone      small examples outside build.sig's target matrix (host)
 *   cat-T           examples/basics/cat.sig on target T under QEMU
 *   radio-T         examples/apps/radio.sig: a TCP server and client under QEMU
 *   legacy-T        the ports of the pre-bootstrap samples under QEMU
 *   editor          examples/apps/editor.sig in a pseudo-terminal
 *
 * T is amd64, arm64 and rv64. Run from the repository root.
 */

use[std::test];
use[std::test::harness];
use[std::core::strings];
use[std::process::cmd];
use[std::time];
use[std::platform::syscall::calls];

mut G_sigc: str = "";
mut G_dir: str  = "build/test/examples";

func at[name: str] return[str] {
    return harness::cat[[G_dir, "/", name]];
}

func qemu[t: str] return[str] {
    if[strings::equal[t, "amd64"]] { return "qemu-x86_64"; };
    if[strings::equal[t, "arm64"]] { return "qemu-aarch64"; };
    return "qemu-riscv64";
}

// sigc SRC -t T -o OUT (T "" = the host); false (and the case failed) when it does not build
func build[sigc: str, src: str, t: str, out: str] return[bool] {
    mut c = cmd::new[];
    c.arg[sigc]; c.arg[src];
    if[t.len > 0] {
        c.arg["-t"]; c.arg[t];
    };
    c.arg["-o"]; c.arg[out];
    expr r = harness::run[c];
    if[r.code != 0] {
        test::fail[harness::cat[["does not build: ", src, " ", t, "\n", r.out, r.err]]];
        return false;
    };
    return true;
}

// exe args... on target T (under its QEMU), with input on stdin
func on[t: str, exe: str, a: slice[str], input: str] return[own harness::Run] {
    mut c = cmd::new[];
    c.arg[qemu[t]];
    c.arg[exe];
    c.args_from[a];
    return harness::run_input[c, input];
}

func host[exe: str, a: slice[str], input: str] return[own harness::Run] {
    mut c = cmd::new[];
    c.arg[exe];
    c.args_from[a];
    return harness::run_input[c, input];
}

func has[out: str, text: str, what: str] {
    if[!strings::contains[out, text]] {
        test::fail[harness::cat[[what, ": missing '", text, "' in:\n", out]]];
    };
}

// ---- min-host ------------------------------------------------------------------

func min_host_case[n: str] {
    expr sigc0 = "build/sigc0";
    expr t     = harness::tmpdir[];
    expr f     = harness::cat[[t, "/features.sig"]];
    harness::write[f, harness::read["tests/bootstrap/min-host-features.sig"]];
    if[build[sigc0, f, "amd64", harness::cat[[t, "/features"]]]] {
        test::eq[on["amd64", harness::cat[[t, "/features"]], [], ""].code, 40];
    };
    // a fallthrough guard is S088; continue outside a loop is S010
    expr bad = [
        ["func main[] {\n    guard[true] else {};\n}\n", "S088"],
        ["func main[] {\n    continue;\n}\n", "S010"],
    ];
    over[i = 0 until bad.len] {
        expr src = harness::cat[[t, "/bad", harness::itoa[i], ".sig"]];
        harness::write[src, bad[i][0]];
        mut c = cmd::new[];
        c.arg[sigc0]; c.arg[src]; c.arg["-S"]; c.arg["-t"]; c.arg["amd64"]; c.arg["-o"]; c.arg[harness::cat[[src, "il"]]];
        expr r = harness::run[c];
        test::check[r.code != 0, harness::cat[["accepted: ", bad[i][1]]]];
        has[harness::cat[[r.out, r.err]], bad[i][1], "diagnostic"];
    };
}

// ---- standalone (host) -------------------------------------------------------------

func standalone_case[n: str] {
    expr names = ["celsius", "fahr", "yent", "term_demo", "huge_widths", "metaprog", "meta_types", "meta_extension", "decl_english"];
    expr dirs  = ["basics", "basics", "basics", "term", "language", "language", "language", "language", "language"];
    over[i = 0 until names.len] {
        if[!build[G_sigc, harness::cat[["examples/", dirs[i], "/", names[i], ".sig"]], "", at[names[i]]]] {
            return;
        };
    };
    test::check[harness::glob_in[host[at["celsius"], [], ""].out, "0.0[ \t]-17.777778"], "celsius: 0.0 -17.777778"];
    expr fahr = host[at["fahr"], [], ""].out;
    test::check[harness::glob_in[fahr, "Fahrenheit[ \t]Celsius"], "fahr: header"];
    test::check[harness::glob_in[fahr, "300.0[ \t]148.888889"], "fahr: 300.0"];
    has[host[at["yent"], [], "Sigma\n"].out, "You entered: Sigma", "yent"];
    // term_demo: piped output has no escapes and lines up; forced color gets 24-bit escapes
    expr td = host[at["term_demo"], [], ""].out;
    test::check[strings::find_byte[td, 27 as u8] < 0, "term_demo: an escape in piped output"];
    has[td, "\n  this stream gets none\n", "term_demo"];
    has[td, "\n  |a name too …|truncated with an ellipsis|\n", "term_demo"];
    mut fc = harness::env_cmd[["FORCE_COLOR=3"]];
    fc.arg[at["term_demo"]];
    has[harness::run[fc].out, harness::unescape["\\x1b[48;2;"], "term_demo FORCE_COLOR=3"];
    // huge_widths: u[2^1000] constants fold exactly; u[2^14] runs
    expr hw = host[at["huge_widths"], [], ""].out;
    test::check[harness::glob_in[hw, "u[[]2^1000]:*646068149\n"], "u[2^1000]"];
    test::check[harness::glob_in[hw, "width):*292136291\n"], "width)"];
    test::check[harness::glob_in[hw, "i[[]2^1000]:*-179424786\n"], "i[2^1000]"];
    test::check[harness::glob_in[hw, "u[[]2^14]:*641419708\n"], "u[2^14]"];
    // decl_english: declarations, adjectives and contracts in English (book 23.22)
    expr de = host[at["decl_english"], [], ""].out;
    has[de, "items in stock: 14\n", "decl_english total"];
    has[de, "item 2: scarce, restocked to 5\n", "decl_english adjective"];
    has[de, "item 3: gone\n", "decl_english gone"];
    // metaprog: the tour of compile-time Sigma (book ch. 22) runs every part
    expr mp = host[at["metaprog"], [], ""].out;
    has[mp, "point { x: i64 y: i64 label: str }\n", "metaprog describe"];
    has[mp, "checks passed: 4 of 4\n", "metaprog checks"];
    // meta_types: the tour of meta-types (book ch. 1)
    expr mt = host[at["meta_types"], [], ""].out;
    has[mt, "twice[1.25]   = 2.5\n", "meta_types num"];
    has[mt, "counter  -> optype (aggregate)\n", "meta_types match typeof"];
    has[mt, "typeof (typeof i64) == meta: true\n", "meta_types ladder"];
    // meta_extension: syntax forms and a listener driven by meta-types
    expr me = host[at["meta_extension"], [], ""].out;
    has[me, "meters 3.5, ticks 12\n", "meta_extension quantity"];
    has[me, "rgb_total 60.0, span_total 2.5\n", "meta_extension listener"];
    has[me, "within: true false true false\n", "meta_extension within"];
}

// ---- cat --------------------------------------------------------------------------

// stdout, then "[stderr] " and stderr when there is any (as the old script compared)
func shown[r: harness::Run] return[str] {
    mut o = r.out;
    if[strings::ends_with[o, "\n"]] {
        set o = o[0 until o.len as i64 - 1] as str;
    };
    if[r.err.len == 0] {
        return o;
    };
    mut e = r.err;
    if[strings::ends_with[e, "\n"]] {
        set e = e[0 until e.len as i64 - 1] as str;
    };
    if[o.len == 0] {
        return harness::cat[["[stderr] ", e]];
    };
    return harness::cat[[o, "\n[stderr] ", e]];
}

func cat_check[what: str, r: harness::Run, want: str, code: i64] {
    test::eq[r.code, code];
    harness::eq_text[what, shown[r], want];
}

func cat_case[t: str] {
    expr d  = harness::tmpdir[];
    expr f1 = harness::cat[[d, "/f1.txt"]];
    expr f2 = harness::cat[[d, "/f2.txt"]];
    harness::write[f1, "one\n\n\ntwo\nthree"];
    harness::write[f2, "second\n"];
    expr exe = harness::cat[[d, "/cat"]];
    if[!build[G_sigc, "examples/basics/cat.sig", t, exe]] {
        return;
    };
    cat_check["concatenate", on[t, exe, [f1, f2], ""], "one\n\n\ntwo\nthreesecond", 0];
    cat_check["stdin by default", on[t, exe, [], "piped\n"], "piped", 0];
    cat_check["dash is stdin", on[t, exe, [f2, "-", f2], "mid\n"], "second\nmid\nsecond", 0];
    cat_check["-n", on[t, exe, ["-n", f1, f2], ""], "     1\tone\n     2\t\n     3\t\n     4\ttwo\n     5\tthreesecond", 0];
    cat_check["-b", on[t, exe, ["-b", f1], ""], "     1\tone\n\n\n     2\ttwo\n     3\tthree", 0];
    cat_check["-E", on[t, exe, ["-E", f1], ""], "one$\n$\n$\ntwo$\nthree", 0];
    cat_check["-sn", on[t, exe, ["-sn", f1], ""], "     1\tone\n     2\t\n     3\ttwo\n     4\tthree", 0];
    expr nothing = harness::cat[[d, "/nothing"]];
    cat_check["missing file", on[t, exe, [nothing, f2], ""], harness::cat[["second\n[stderr] cat: ", nothing, ": No such file or directory"]], 1];
    cat_check["directory", on[t, exe, ["/tmp"], ""], "[stderr] cat: /tmp: Is a directory", 1];
    cat_check["bad option", on[t, exe, ["-x", f2], ""], "[stderr] cat: invalid option -- 'x'\nusage: cat [-nbEs] [--] [FILE ...]", 1];
    cat_check["-- ends options", on[t, exe, ["--", "-n"], ""], "[stderr] cat: -n: No such file or directory", 1];
}

// ---- radio ------------------------------------------------------------------------

func radio_case[t: str] {
    expr d   = harness::tmpdir[];
    expr exe = harness::cat[[d, "/radio"]];
    if[!build[G_sigc, "examples/apps/radio.sig", t, exe]] {
        return;
    };
    mut pid: i64 = 0;
    @unsafe {
        set pid = calls::sys_getpid[];
    };
    mut port = 43000 + pid % 1000;
    if[strings::equal[t, "arm64"]] { set port += 1000; };
    if[strings::equal[t, "rv64"]] { set port += 2000; };
    expr ps    = harness::itoa[port];
    expr sout  = harness::cat[[d, "/server.out"]];
    mut c = cmd::new[];
    c.arg[qemu[t]]; c.arg[exe]; c.arg["server"]; c.arg[ps];
    expr spid = harness::spawn[c, sout, harness::cat[[d, "/server.err"]]];
    mut ready = false;
    over[i = 0 until 100] {
        if[strings::contains[harness::read_or_empty[sout], "listening on"]] {
            set ready = true;
            break;
        };
        time::sleep[50];
    };
    if[!ready] {
        test::fail[harness::cat[["server startup:\n", harness::read_or_empty[sout], harness::read_or_empty[harness::cat[[d, "/server.err"]]]]]];
        harness::stop[spid];
        return;
    };
    expr r = on[t, exe, ["tune", "localhost", ps], "88\n101\n404\n777\n9001\nquit\n"];
    harness::stop[spid];
    test::eq[r.code, 0];
    expr want = ["moon is on hold", "blue whale", "universe misplaced", "FUTURE YOU", "OVER 9000", "Radio silence"];
    over[i = 0 until want.len] {
        has[r.out, want[i], "client"];
    };
}

// ---- legacy ports -------------------------------------------------------------------

func legacy_case[t: str] {
    expr d     = harness::tmpdir[];
    expr names = ["brainfuck", "calculator", "editor", "goto", "hash_map", "json_parser", "linked_list"];
    over[i = 0 until names.len] {
        if[!build[G_sigc, harness::cat[["examples/apps/", names[i], ".sig"]], t, harness::cat[[d, "/", names[i]]]]] {
            return;
        };
    };
    expr bf = harness::cat[[d, "/brainfuck"]];
    harness::write[harness::cat[[d, "/hello.bf"]], "++++++++++[>+++++++>++++++++++>+++>+<<<<-]>++.>+.+++++++..+++.>++.<<+++++++++++++++.>.+++.------.--------.>+.>.\n"];
    harness::write[harness::cat[[d, "/echo.bf"]], ",[.,]\n"];
    harness::write[harness::cat[[d, "/bad.bf"]], "++[\n"];
    harness::eq_text["brainfuck hello", strings::trim[on[t, bf, [harness::cat[[d, "/hello.bf"]]], ""].out], "Hello World!"];
    harness::eq_text["brainfuck input", strings::trim[on[t, bf, [harness::cat[[d, "/echo.bf"]]], "abc\n"].out], "abc"];
    expr bad = on[t, bf, [harness::cat[[d, "/bad.bf"]]], ""];
    test::eq[bad.code, 2];
    has[bad.err, "unmatched loop bracket", "brainfuck malformed program"];

    expr calc = harness::cat[[d, "/calculator"]];
    has[on[t, calc, [], "42\n+\n7\n"].out, "result: 49", "calculator add"];
    expr ov = on[t, calc, [], "9223372036854775807\n*\n2\n"];
    test::eq[ov.code, 1];
    has[ov.err, "integer overflow", "calculator overflow"];

    has[on[t, harness::cat[[d, "/goto"]], [], ""].out, "sum: 15", "goto state machine"];
    expr hm = on[t, harness::cat[[d, "/hash_map"]], [], ""].out;
    has[hm, "bob -> 100", "hashmap update"];
    has[hm, "remaining entries: 3", "hashmap removal"];
    has[on[t, harness::cat[[d, "/linked_list"]], [], ""].out, "100 -> 200 -> 300 -> null", "linked list walk"];
    expr js = on[t, harness::cat[[d, "/json_parser"]], [], "{\"name\":\"Sigma\",\"version\":2,\"negative\":-42,\"safe\":true,\"retired\":false,\"extra\":null}\n"].out;
    has[js, "name: \"Sigma\"", "JSON string"];
    has[js, "negative: -42", "JSON integer"];
    has[js, "extra: null", "JSON null"];
}

// the editor needs a real terminal: built for the host, driven in a PTY
func editor_case[n: str] {
    expr d   = harness::tmpdir[];
    expr exe = harness::cat[[d, "/editor"]];
    if[!build[G_sigc, "examples/apps/editor.sig", "", exe]] {
        return;
    };
    mut c = cmd::new[];
    c.arg[G_sigc]; c.arg["run"]; c.arg["tests/examples/editor_pty.sigs"]; c.arg[exe]; c.arg[harness::cat[[d, "/editor-pty.txt"]]];
    expr r = harness::run[c];
    if[r.code != 0] {
        test::fail[harness::cat[["editor PTY: ", r.out, r.err]]];
    };
}

func targets[name: str, body: func[str] return[void]] {
    expr ts = ["amd64", "arm64", "rv64"];
    over[i = 0 until ts.len] {
        test::case_arg[harness::cat[[name, "-", ts[i]]], body, ts[i], 0];
    };
}

func main[] return[i64] {
    harness::begin[];
    set G_sigc = harness::sigc_or["build/sigc"];
    harness::mkdirs[G_dir];
    harness::case["min-host", min_host_case];
    harness::case["standalone", standalone_case];
    targets["cat", cat_case];
    targets["radio", radio_case];
    targets["legacy", legacy_case];
    harness::case["editor", editor_case];
    return harness::finish[];
}
