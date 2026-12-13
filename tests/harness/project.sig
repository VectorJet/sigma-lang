/*
 * tests/harness/project.sig — the project-layer cases, a std::test::harness
 * program (it replaces `sigc test tests/integration/project`, the project
 * half of sigma/compiler/cli/test/project.sig).
 *
 *   build/sigc tests/harness/project.sig [DIR] [names...] [-j N]
 *          [--filter S]
 *
 * A case is a directory with a `test.txt` step list, or a directory of such
 * directories (DIR defaults to tests/integration/project). Each case's whole
 * directory is copied to a fresh scratch directory and every step runs inside
 * the copy, so a case can write files, build and run programs:
 *
 *   build ARGS                sigc --build ARGS, must succeed
 *   build-fail CODE ARGS      it must fail and its output must name CODE
 *   sigc ARGS                 sigc ARGS, must succeed
 *   sigc-fail CODE ARGS       it must fail and its output must name CODE
 *   run PATH TARGET EXIT [OUT] run PATH (qemu for a foreign TARGET, "host"
 *                             for this machine), check its exit code and,
 *                             with OUT, its stdout ("\n" escapes allowed)
 *   output TEXT               TEXT appears in the last step's output
 *   no-output TEXT            it does not
 *   section PATH NAME ADDR    readelf -SW: section NAME starts at ADDR
 *   symbol-count PATH NAME N  nm: NAME is defined exactly N times
 *   size-multiple PATH N      the file's size is positive and a multiple of N
 *   exists PATH / missing PATH
 *   remove DIR/GLOB           remove the files of DIR matching GLOB
 *   needs-cc TARGET           skip the case without a C toolchain for TARGET
 *                             (cross gcc, musl gcc, or the host's own cc)
 *   touch PATH                append "// touched\n"
 *   write PATH TEXT           write TEXT ("\n" escapes allowed)
 *
 * Run from the repository root. Timeouts, in seconds, for slow machines
 * (an emulated host): $SIGMA_PROJECT_CASE_TIMEOUT per case (default 900),
 * $SIGMA_PROJECT_STEP_TIMEOUT per sigc step (default 120).
 */

use[std::test];
use[std::test::harness];
use[std::core::strings];
use[std::process::cmd];
use[std::process::args];
use[std::process::env];
use[std::fs::dir];
use[std::fs::file];
use[std::fs::path];
use[std::fs::stat];
use[vector from std::collections::vector];
use[vector_new from std::collections::vector];
use[std::alloc::heap];
use[std::io];

mut G_sigc: str      = "sigc";
mut G_host: str      = "";
mut G_qemuhost: bool = false;
mut G_last: str      = ""; // the last command's stdout, then its stderr
mut G_step_tmo: i64  = 120;

// $name as a positive count of seconds, else dflt
func env_secs[name: str, dflt: i64] return[i64] {
    expr v = env::get[name];
    if[strings::len[v] == 0] {
        return dflt;
    };
    match strings::parse_i64[v] {
        Ok[n] => {
            if[n > 0] {
                return n;
            };
        },
        Err[_] => {},
    };
    io::eprint[[name, "=", v, " is not a positive number of seconds; using ", harness::itoa[dflt], "\n"]];
    return dflt;
}

func newv[] return[vector[str]] {
    return vector_new[str][heap::default_allocator[]];
}

func addv[v: vector[str], s: str] {
    match v.push[s] {
        Ok[n] => {},
        Err[e] => { panic["project: out of memory"]; },
    };
}

// the words of s, split at blanks
func words[s: str] return[vector[str]] {
    mut v      = newv[];
    expr n     = s.len as i64;
    mut i: i64 = 0;
    limit[i < n] {
        limit[i < n && strings::is_space[s[i]]][i += 1] {};
        expr st = i;
        limit[i < n && !strings::is_space[s[i]]][i += 1] {};
        if[i > st] {
            addv[v, s[st until i] as str];
        };
    };
    return v;
}

// the end of the word at from, in s
func word_end[s: str, from: i64] return[i64] {
    mut i: i64 = from;
    expr n     = s.len as i64;
    limit[i < n && !strings::is_space[s[i]]][i += 1] {};
    return i;
}

// from, past the blanks
func skip_blanks[s: str, from: i64] return[i64] {
    mut i: i64 = from;
    expr n     = s.len as i64;
    limit[i < n && strings::is_space[s[i]]][i += 1] {};
    return i;
}

// the first n bytes of s
func first[s: str, n: i64] return[str] {
    if[s.len as i64 > n] {
        return s[0 until n] as str;
    };
    return s;
}

// a byte string as a literal: quotes around it, the controls escaped
func repr[s: str] return[str] {
    mut b      = "'";
    expr n     = s.len as i64;
    mut i: i64 = 0;
    limit[i < n] {
        expr c = s[i] as i64;
        if[c == 10] {
            set b = harness::cat[[b, "\\n"]];
        } elif[c == 9] {
            set b = harness::cat[[b, "\\t"]];
        } elif[c == 13] {
            set b = harness::cat[[b, "\\r"]];
        } elif[c == 92] {
            set b = harness::cat[[b, "\\\\"]];
        } elif[c == 39] {
            set b = harness::cat[[b, "\\'"]];
        } elif[c >= 32 && c < 127] {
            set b = harness::cat[[b, s[i until i + 1] as str]];
        } else {
            set b = harness::cat[[b, "\\x", hex_pair[c]]];
        };
        set i += 1;
    };
    return harness::cat[[b, "'"]];
}

func hex_pair[c: i64] return[str] {
    expr digits = "0123456789abcdef";
    expr hi     = c / 16 % 16;
    expr lo     = c % 16;
    return harness::cat[[digits[hi until hi + 1] as str, digits[lo until lo + 1] as str]];
}

// qemu-x86_64 for amd64 and so on; "" for a name that is not a target
func qemu_of[t: str] return[str] {
    if[strings::equal[t, "amd64"]] {
        return "qemu-x86_64";
    };
    if[strings::equal[t, "arm64"]] {
        return "qemu-aarch64";
    };
    if[strings::equal[t, "rv64"]] {
        return "qemu-riscv64";
    };
    return "";
}

// uname -m, mapped onto the target names (`host` in a run step)
func host_target[] return[str] {
    mut c = cmd::new[];
    c.arg["uname"];
    c.arg["-m"];
    expr r = harness::run[c];
    expr m = strings::trim[r.out];
    if[strings::equal[m, "x86_64"]] {
        return "amd64";
    };
    if[strings::equal[m, "aarch64"]] {
        return "arm64";
    };
    if[strings::equal[m, "riscv64"]] {
        return "rv64";
    };
    return "amd64";
}

// the case's directory copied whole: subdirectories and their files
func copy_tree[src: str, dst: str] {
    match dir::create_dir_all[dst] {
        Ok[n] => {},
        Err[e] => {
            test::fail[harness::cat[["cannot create ", dst]]];
            return;
        },
    };
    match dir::list[src] {
        Ok[t] => {
            expr ls = harness::lines[t];
            over[i = 0 until ls.count[]] {
                expr nm = ls.get[i];
                if[strings::equal[nm, "."] || strings::equal[nm, ".."]] {
                    continue;
                };
                expr sp = harness::cat[[src, "/", nm]];
                expr dp = harness::cat[[dst, "/", nm]];
                if[stat::is_dir[sp]] {
                    copy_tree[sp, dp];
                } elif[stat::is_file[sp]] {
                    harness::write[dp, harness::read[sp]];
                };
            };
        },
        Err[e] => { test::fail[harness::cat[["cannot read ", src]]]; },
    };
}

// the tail of a failure message: the last step's own output
func with_last[msg: str] return[str] {
    if[G_last.len == 0] {
        return msg;
    };
    return harness::cat[[msg, "\n", G_last]];
}

// a sigc invocation ("build" adds --build) inside the case's copy
func exec[work: str, isbuild: bool, rest: str, wantcode: str, wantfail: bool] return[str] {
    mut c = cmd::new[];
    c.arg["timeout"];
    c.arg[harness::cat[[harness::itoa[G_step_tmo], "s"]]];
    c.arg[G_sigc];
    if[isbuild] {
        c.arg["--build"];
    };
    expr ws = words[rest];
    over[i = 0 until ws.count[]] {
        c.arg[ws.get[i]];
    };
    c.cwd[work];
    expr r = harness::run[c];
    set G_last = harness::cat[[r.out, r.err]];
    if[wantfail] {
        if[r.code == 0] {
            return harness::cat[["succeeded, expected ", wantcode]];
        };
        if[!strings::contains[G_last, wantcode]] {
            return harness::cat[["no ", wantcode, " in the output"]];
        };
        return "";
    };
    if[r.code < 0] {
        return harness::cat[["the command did not start: ", r.why]];
    };
    if[r.code != 0] {
        return harness::cat[["failed (exit ", harness::itoa[r.code], ")"]];
    };
    return "";
}

// int(s, 16): an optional 0x, then hex digits
func hexval[s: str] return[i64] {
    mut i: i64 = 0;
    expr n     = s.len as i64;
    if[n > 1 && s[0] == 48 as u8 && (s[1] == 120 as u8 || s[1] == 88 as u8)] {
        set i = 2;
    };
    mut v: i64 = 0;
    limit[i < n] {
        expr c = s[i] as i64;
        mut d: i64 = 0 - 1;
        if[c >= 48 && c <= 57] {
            set d = c - 48;
        } elif[c >= 97 && c <= 102] {
            set d = c - 87;
        } elif[c >= 65 && c <= 70] {
            set d = c - 55;
        };
        if[d < 0] {
            set i = n;
        } else {
            set v = v * 16 + d;
            set i += 1;
        };
    };
    return v;
}

// run PATH TARGET EXIT [OUT]: the program in the case's copy
func do_run[work: str, rest: str] return[str] {
    expr p  = word_end[rest, 0];
    expr a1 = skip_blanks[rest, p];
    expr t  = word_end[rest, a1];
    expr a2 = skip_blanks[rest, t];
    expr e  = word_end[rest, a2];
    expr a3 = skip_blanks[rest, e];
    if[t == a1 || e == a2] {
        return "the step wants a path a target and an exit";
    };
    expr relp = rest[0 until p] as str;
    mut tgt  = rest[a1 until t] as str;
    expr code = rest[a2 until e] as str;
    if[strings::equal[tgt, "host"]] {
        set tgt = G_host;
    };
    if[strings::equal[qemu_of[tgt], ""] ]{
        return harness::cat[["unknown target ", tgt]];
    };
    mut want: i64 = 0;
    mut bad: i64  = 0;
    match strings::parse_i64[code] {
        Ok[v] => { set want = v; },
        Err[x] => { set bad = 1; },
    };
    if[bad == 1] {
        return harness::cat[["the exit code is not a number: ", code]];
    };
    mut c = cmd::new[];
    if[!strings::equal[tgt, G_host] || G_qemuhost] {
        c.arg[qemu_of[tgt]];
    };
    c.arg[harness::cat[[work, "/", relp]]];
    c.cwd[work];
    expr r = harness::run[c];
    if[r.code != want] {
        mut m = harness::cat[["exit ", harness::itoa[r.code], ", expected ", harness::itoa[want]]];
        if[r.err.len > 0] {
            set m = harness::cat[[m, ": ", repr[first[r.err, 200]]]];
        };
        return m;
    };
    if[a3 < rest.len as i64] {
        expr ob = harness::unescape[rest[a3 until rest.len as i64] as str];
        if[!strings::equal[r.out, ob] ]{
            return harness::cat[["stdout ", repr[r.out], ", expected ", repr[ob]]];
        };
    };
    return "";
}

// section PATH NAME ADDR: readelf -SW shows the section starting at ADDR
func do_section[work: str, rest: str] return[str] {
    expr p  = word_end[rest, 0];
    expr a1 = skip_blanks[rest, p];
    expr t  = word_end[rest, a1];
    expr a2 = skip_blanks[rest, t];
    expr e  = word_end[rest, a2];
    if[t == a1 || e == a2] {
        return "the step wants a path a name and an address";
    };
    expr relp = rest[0 until p] as str;
    expr nm   = rest[a1 until t] as str;
    expr ad = hexval[rest[a2 until e] as str];
    mut c = cmd::new[];
    c.arg["readelf"];
    c.arg["-SW"];
    c.arg[harness::cat[[work, "/", relp]]];
    c.cwd[work];
    expr r = harness::run[c];
    expr ls = harness::lines[r.out];
    over[i = 0 until ls.count[]] {
        expr line = ls.get[i];
        expr cb   = strings::find_byte[line, 93 as u8]; // ]
        if[cb < 0] {
            continue;
        };
        expr ws = words[line[cb + 1 until line.len as i64] as str];
        if[ws.count[] >= 3 && strings::equal[ws.get[0], nm] ]{
            if[hexval[ws.get[2]] != ad] {
                return ws.get[2]; // readelf's own wording
            };
            return "";
        };
    };
    return "no such section";
}

// symbol-count PATH NAME N: nm shows NAME defined exactly N times
func do_symbols[work: str, rest: str] return[str] {
    expr p  = word_end[rest, 0];
    expr a1 = skip_blanks[rest, p];
    expr t  = word_end[rest, a1];
    expr a2 = skip_blanks[rest, t];
    expr e  = word_end[rest, a2];
    if[t == a1 || e == a2] {
        return "the step wants a path a name and a count";
    };
    expr relp = rest[0 until p] as str;
    expr nm   = rest[a1 until t] as str;
    mut want: i64 = 0;
    mut bad: i64  = 0;
    match strings::parse_i64[rest[a2 until e] as str] {
        Ok[v] => { set want = v; },
        Err[x] => { set bad = 1; },
    };
    if[bad == 1] {
        return "the count is not a number";
    };
    mut c = cmd::new[];
    c.arg["nm"];
    c.arg[harness::cat[[work, "/", relp]]];
    c.cwd[work];
    expr r  = harness::run[c];
    expr ls = harness::lines[r.out];
    mut got: i64 = 0;
    over[i = 0 until ls.count[]] {
        expr ws = words[ls.get[i]];
        if[ws.count[] == 3 && !strings::equal[ws.get[1], "U"] && strings::equal[ws.get[2], nm] ]{
            set got += 1;
        };
    };
    if[got != want] {
        return harness::cat[["defined ", harness::itoa[got], " times"]];
    };
    return "";
}

// size-multiple PATH N: the file's size is positive and a multiple of N
func do_size[work: str, rest: str] return[str] {
    expr p  = word_end[rest, 0];
    expr a1 = skip_blanks[rest, p];
    expr e  = word_end[rest, a1];
    if[e == a1] {
        return "the step wants a path and a count";
    };
    mut want: i64 = 0;
    mut bad: i64  = 0;
    match strings::parse_i64[rest[a1 until e] as str] {
        Ok[v] => { set want = v; },
        Err[x] => { set bad = 1; },
    };
    if[bad == 1 || want <= 0] {
        return "the count is not a positive number";
    };
    expr relp = rest[0 until p] as str;
    match stat::metadata[harness::cat[[work, "/", relp]]] {
        Ok[m] => {
            if[m.len == 0 || m.len % want != 0] {
                return harness::cat[["size ", harness::itoa[m.len]]];
            };
        },
        Err[x] => { return "size missing"; },
    };
    return "";
}

// remove DIR/GLOB: the files of DIR matching GLOB (at least one)
func do_remove[work: str, rest: str] return[str] {
    expr relp = strings::trim[rest];
    expr sl   = strings::rfind_byte[relp, 47 as u8];
    if[sl < 0] {
        return "the step wants a directory and a pattern";
    };
    expr d    = harness::cat[[work, "/", relp[0 until sl] as str]];
    expr glob = relp[sl + 1 until relp.len as i64] as str;
    match dir::list[d] {
        Ok[t] => {
            expr ls = harness::lines[t];
            mut n: i64 = 0;
            over[i = 0 until ls.count[]] {
                expr nm = ls.get[i];
                if[path::fnmatch[glob, nm, 0] ]{
                    harness::rm[harness::cat[[d, "/", nm]]];
                    set n += 1;
                };
            };
            if[n == 0] {
                return "nothing matched";
            };
        },
        Err[e] => { return "nothing matched"; },
    };
    return "";
}

// one line of a test.txt: 0 pass, else the failure message
func step[work: str, line: str] return[str] {
    expr we   = word_end[line, 0];
    expr kw   = line[0 until we] as str;
    expr a1   = skip_blanks[line, we];
    expr rest = line[a1 until line.len as i64] as str;
    if[strings::equal[kw, "build"]] {
        return exec[work, true, rest, "", false];
    };
    if[strings::equal[kw, "sigc"]] {
        return exec[work, false, rest, "", false];
    };
    if[strings::equal[kw, "build-fail"]] {
        expr ce = word_end[rest, 0];
        expr ar = skip_blanks[rest, ce];
        return exec[work, true, rest[ar until rest.len as i64] as str, rest[0 until ce] as str, true];
    };
    if[strings::equal[kw, "sigc-fail"]] {
        expr ce = word_end[rest, 0];
        expr ar = skip_blanks[rest, ce];
        return exec[work, false, rest[ar until rest.len as i64] as str, rest[0 until ce] as str, true];
    };
    if[strings::equal[kw, "run"]] {
        return do_run[work, rest];
    };
    if[strings::equal[kw, "output"]] {
        if[!strings::contains[G_last, rest] ]{
            return "not in the output";
        };
        return "";
    };
    if[strings::equal[kw, "no-output"]] {
        if[strings::contains[G_last, rest] ]{
            return "in the output";
        };
        return "";
    };
    if[strings::equal[kw, "section"]] {
        return do_section[work, rest];
    };
    if[strings::equal[kw, "symbol-count"]] {
        return do_symbols[work, rest];
    };
    if[strings::equal[kw, "size-multiple"]] {
        return do_size[work, rest];
    };
    if[strings::equal[kw, "exists"]] {
        if[!stat::exists[harness::cat[[work, "/", strings::trim[rest]]]] ]{
            return "missing";
        };
        return "";
    };
    if[strings::equal[kw, "missing"]] {
        if[stat::exists[harness::cat[[work, "/", strings::trim[rest]]]] ]{
            return "exists";
        };
        return "";
    };
    if[strings::equal[kw, "needs-cc"]] {
        // a C toolchain for the target (cross gcc, musl, or the host's own)
        expr t = strings::trim[rest];
        mut a: str = "x86_64";
        if[strings::equal[t, "arm64"]] { set a = "aarch64"; };
        if[strings::equal[t, "rv64"]] { set a = "riscv64"; };
        if[!harness::have[harness::cross[a, "gcc"]]
           && !(strings::equal[a, harness::machine[]] && harness::have["cc"])] {
            return harness::cat[["SKIP: no C toolchain for ", t]];
        };
        return "";
    };
    if[strings::equal[kw, "remove"]] {
        return do_remove[work, rest];
    };
    if[strings::equal[kw, "touch"]] {
        match file::append_to[harness::cat[[work, "/", strings::trim[rest]]], "// touched\n"] {
            Ok[n] => {},
            Err[e] => { return "the write did not go through"; },
        };
        return "";
    };
    if[strings::equal[kw, "write"]] {
        expr pe = word_end[rest, 0];
        expr tx = skip_blanks[rest, pe];
        expr rel = rest[0 until pe] as str;
        if[rel.len == 0] {
            return "the step wants a path";
        };
        harness::write[harness::cat[[work, "/", rel]], harness::unescape[rest[tx until rest.len as i64] as str]];
        return "";
    };
    return "unknown step";
}

// one case: its directory copied, then every step of its test.txt
func project_case[casedir: str] {
    expr work = harness::cat[[harness::tmpdir[], "/case"]];
    copy_tree[casedir, work];
    expr txt = harness::read[harness::cat[[casedir, "/test.txt"]]];
    expr ls  = harness::lines[txt];
    set G_last = "";
    over[i = 0 until ls.count[]] {
        expr line = strings::trim[ls.get[i]];
        if[line.len == 0 || line[0] == 35 as u8] {
            continue; // blank or a # comment
        };
        expr msg = step[work, line];
        if[strings::starts_with[msg, "SKIP: "]] {
            test::skip[msg[6 until msg.len as i64] as str];
            return;
        };
        if[msg.len > 0] {
            test::fail[harness::cat[["test.txt:", harness::itoa[i + 1], ": ", line, ": ", with_last[msg]]]];
            return;
        };
    };
}

// a case dir's bare name
func base_name[d: str] return[str] {
    return path::file_name[d];
}

// the case directories under d (or d itself when it holds a test.txt), sorted
func cases_of[d: str, v: vector[str]] {
    if[stat::is_file[harness::cat[[d, "/test.txt"]]]] {
        addv[v, d];
        return;
    };
    match dir::list[d] {
        Ok[t] => {
            expr ls = harness::lines[t];
            over[i = 0 until ls.count[]] {
                expr nm = ls.get[i];
                if[nm.len > 0 && nm[0] != 46 as u8] {
                    expr p = harness::cat[[d, "/", nm]];
                    if[stat::is_file[harness::cat[[p, "/test.txt"]]]] {
                        addv[v, p];
                    };
                };
            };
        },
        Err[e] => { test::fail[harness::cat[["cannot read the directory ", d]]]; },
    };
}

func main[] return[i64] {
    harness::begin[];
    set G_sigc     = harness::sigc_or["build/sigc"];
    set G_host     = host_target[];
    set G_qemuhost = strings::equal[env::get["SIGMA_TEST_QEMU_HOST"], "1"];
    set G_step_tmo = env_secs["SIGMA_PROJECT_STEP_TIMEOUT", 120];
    expr case_tmo  = env_secs["SIGMA_PROJECT_CASE_TIMEOUT", 900];
    mut dir      = "tests/integration/project";
    mut names    = newv[];
    expr ac      = args::count[];
    mut i: i64   = 1;
    limit[i < ac] {
        expr a = args::get[i];
        if[strings::equal[a, "-j"] || strings::equal[a, "--filter"] || strings::equal[a, "--sigc"] || strings::equal[a, "--config"] || strings::equal[a, "--benchtime"]] {
            set i += 2;
        } elif[strings::starts_with[a, "-"]] {
            set i += 1;
        } elif[stat::is_dir[a] && dir == "tests/integration/project"] {
            set dir = a;
            set i += 1;
        } else {
            addv[names, a];
            set i += 1;
        };
    };
    expr cases = newv[];
    cases_of[dir, cases];
    harness::sort[cases];
    over[i = 0 until cases.count[]] {
        expr c  = cases.get[i];
        expr nm = base_name[c];
        mut pick = names.count[] == 0;
        over[j = 0 until names.count[]] {
            if[strings::contains[c, names.get[j]]] {
                set pick = true;
            };
        };
        if[pick] {
            test::case_arg[nm, project_case, c, case_tmo * 1000];
        };
    };
    return harness::finish[];
}
