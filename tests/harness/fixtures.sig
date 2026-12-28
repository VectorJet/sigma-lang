/*
 * tests/harness/fixtures.sig — the expect-* fixture runner, a std::test::harness
 * program (it replaces `sigc test DIR`, sigma/compiler/cli/test/run.sig).
 *
 *   build/sigc tests/harness/fixtures.sig DIR... [names...] [-j N]
 *          [--targets amd64,arm64,rv64] [--filter S] [--fix-check]
 *
 * Every non-hidden .sig/.sigs file at the top of each DIR is one fixture; it
 * states its expectations in comments at the top:
 *
 *   // expect-exit: 42         the process exit code (default 0)
 *   // expect-out: hello       one line of expected stdout
 *   // expect-out-raw: a\nb    stdout given with escapes, exact
 *   // expect-out-emulated: x  stdout lines instead of expect-out on a target
 *                              that is not the machine's own
 *   // expect-error: S009      compilation must fail with this code
 *   // targets: amd64          only these targets ("host" is the machine's own)
 *   // flags: -Z contract-off  extra sigc options
 *   // timeout: 120            run timeout in seconds (default 60)
 *   // expect-warn: W031       the compile output must contain this code
 *   // expect-diag: p.sig:4:19 the compile output must contain this text
 *   // expect-errors: 1        exactly this many errors
 *   // expect-golden: x.out    the whole compile output must equal this file,
 *                              trailing newlines aside (no program run)
 *   // stdin: text             a line of the program's input
 *   // args: a b c             command-line arguments for the program
 *
 * A compile that must fail is compiled for the host's target only (the same
 * error on all of them); SIGMA_TEST_ALL_TARGETS=1 compiles it for every
 * target. SIGMA_TEST_QEMU_HOST=1 runs the host's own target under qemu too.
 * Every (file, target) pair is one std::test case, so -j, --filter, --list and
 * the per-case process (a crash or a hang fails that case only) come from
 * std::test. Run from the repository root.
 */

use[std::test];
use[std::test::harness];
use[std::core::strings];
use[std::process::cmd];
use[std::process::args];
use[std::process::env];
use[std::fs::dir];
use[std::fs::path];
use[std::fs::stat];
use[std::build::walk];
use[std::time];
use[std::platform::syscall::calls];
use[vector from std::collections::vector];
use[vector_new from std::collections::vector];
use[std::alloc::heap];

mut G_sigc: str      = "sigc"; // --sigc, else $SIGC, else sigc on PATH
mut G_host: str      = "";     // the machine's own target name
mut G_tgs: str       = "amd64,arm64,rv64";
mut G_fixcheck: bool = false;
mut G_opt: str       = "";     // -O0 / -O1 / -O2 for every compile
mut G_allt: bool     = false;  // SIGMA_TEST_ALL_TARGETS=1
mut G_qemuhost: bool = false;  // SIGMA_TEST_QEMU_HOST=1
mut G_nocache: bool  = false;  // --no-cache / SIGMA_TEST_NOCACHE=1
mut G_cdir: str      = ".sigma-cache/test-results/fixtures/";
mut G_world: i64     = 0;      // what every fixture depends on (below)
mut G_datadir: str   = "";     // the directory being hashed
mut G_datah: i64     = 0;

func newv[] return[vector[str]] {
    return vector_new[str][heap::default_allocator[]];
}

func addv[v: vector[str], s: str] {
    match v.push[s] {
        Ok[n] => {},
        Err[e] => { panic["fixtures: out of memory"]; },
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

// the comma-separated pieces of s, trimmed, none empty
func commas[s: str] return[vector[str]] {
    mut v      = newv[];
    expr n     = s.len as i64;
    mut i: i64 = 0;
    limit[i <= n] {
        mut j: i64 = i;
        limit[j < n && s[j] != 44 as u8][j += 1] {};
        expr p = strings::trim[s[i until j] as str];
        if[p.len > 0] {
            addv[v, p];
        };
        set i = j + 1;
    };
    return v;
}

// the first n bytes of s
func first[s: str, n: i64] return[str] {
    if[s.len as i64 > n] {
        return s[0 until n] as str;
    };
    return s;
}

// s without its trailing newlines
func trim_nl[s: str] return[str] {
    mut e: i64 = s.len as i64;
    limit[e > 0 && s[e - 1] == 10 as u8][e -= 1] {};
    return s[0 until e] as str;
}

// the first maxn lines of s, each on its own line after a "  "
func head_lines[s: str, maxn: i64] return[str] {
    expr ls  = harness::lines[trim_nl[s]];
    mut b    = "";
    mut k    = 0;
    over[i = 0 until ls.count[]] {
        if[k < maxn] {
            set b = harness::cat[[b, "\n  ", ls.get[i]]];
            set k += 1;
        };
    };
    return b;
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

// uname -m, mapped onto the target names (`host` in a targets line)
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

// the target names of a comma list, "host" for the machine's own
func split_targets[s: str] return[vector[str]] {
    mut v      = newv[];
    expr listed = commas[s];
    over[i = 0 until listed.count[]] {
        expr x = listed.get[i];
        if[strings::equal[x, "host"]] {
            addv[v, G_host];
        } else {
            addv[v, x];
        };
    };
    return v;
}

// the targets a fixture runs on, honouring `targets:` and the host-only rule
// for a compile that must fail
func targets_of[src: str] return[vector[str]] {
    mut v   = newv[];
    expr d  = dirs[src];
    expr ts = d.get["targets"];
    if[ts.len == 0] {
        set v = split_targets[G_tgs];
    } else {
        set v = split_targets[ts];
    };
    if[v.count[] > 1 && d.has["expect-error"] && !G_allt] {
        expr one = newv[];
        mut have: i64 = 0;
        over[i = 0 until v.count[]] {
            if[strings::equal[v.get[i], G_host]] {
                addv[one, G_host];
                set have = 1;
            };
        };
        if[have == 0] {
            addv[one, v.get[0]];
        };
        return one;
    };
    return v;
}

// a test file's bare name: a .sig or .sigs file, not hidden
func fixture_file[nm: str] return[bool] {
    if[nm.len < 5 || nm[0] == 46 as u8] {
        return false;
    };
    return strings::ends_with[nm, ".sig"] || strings::ends_with[nm, ".sigs"];
}

// one directory's top-level fixtures, name by name, appended to v
func scan_dir[d: str, v: vector[str]] {
    match dir::list[d] {
        Ok[t] => {
            expr ls = harness::lines[t];
            over[i = 0 until ls.count[]] {
                expr nm = ls.get[i];
                if[fixture_file[nm]] {
                    expr p = harness::cat[[d, "/", nm]];
                    if[stat::is_file[p]] {
                        addv[v, p];
                    };
                };
            };
        },
        Err[e] => { test::fail[harness::cat[["cannot read the directory ", d]]]; },
    };
}

// does the path pass the names given on the command line (substrings)?
func selected[names: vector[str], p: str] return[bool] {
    if[names.count[] == 0] {
        return true;
    };
    over[i = 0 until names.count[]] {
        if[strings::contains[p, names.get[i]]] {
            return true;
        };
    };
    return false;
}

// a fixture's "// key: value" header lines, the value taken verbatim (one
// blank after the colon aside), so an expect-out line keeps its own spaces
store Dirs {
    mut keys: vector[str];
    mut vals: vector[str];

    // the first value of key, "" when there is none
    op get[self: Dirs, key: str] return[str] {
        over[i = 0 until self.keys.count[]] {
            if[strings::equal[self.keys.get[i], key]] {
                return self.vals.get[i];
            };
        };
        return "";
    }

    op has[self: Dirs, key: str] return[bool] {
        over[i = 0 until self.keys.count[]] {
            if[strings::equal[self.keys.get[i], key]] {
                return true;
            };
        };
        return false;
    }

    // every value of key, in order
    op all[self: Dirs, key: str] return[vector[str]] {
        mut v = newv[];
        over[i = 0 until self.keys.count[]] {
            if[strings::equal[self.keys.get[i], key]] {
                addv[v, self.vals.get[i]];
            };
        };
        return v;
    }

    // key's first value as an integer; dflt when absent, a bad number fails
    op int[self: Dirs, key: str, dflt: i64] return[i64] {
        if[!self.has[key]] {
            return dflt;
        };
        match strings::parse_i64[self.get[key]] {
            Ok[v] => { return v; },
            Err[e] => { test::fail[harness::cat[["directive ", key, ": not a number: ", self.get[key]]]]; },
        };
        return dflt;
    }
}

func dkey_byte[c: u8] return[bool] {
    return strings::is_alnum[c] || c == 45 as u8 || c == 95 as u8;
}

// parse the header lines of a fixture
func dirs[src: str] return[Dirs] {
    mut d  = Dirs[keys = newv[], vals = newv[]];
    expr ls = harness::lines[src];
    over[n = 0 until ls.count[]] {
        expr line = ls.get[n];
        mut ln: i64 = line.len as i64;
        if[ln > 0 && line[ln - 1] == 13 as u8] {
            set ln -= 1; // a CRLF line's CR is not part of the value
        };
        mut i: i64 = 0;
        limit[i < ln && strings::is_space[line[i]]][i += 1] {};
        if[i + 2 > ln || line[i] != 47 as u8 || line[i + 1] != 47 as u8] {
            continue;
        };
        set i += 2;
        limit[i < ln && strings::is_space[line[i]]][i += 1] {};
        expr ks = i;
        limit[i < ln && dkey_byte[line[i]]][i += 1] {};
        if[i == ks || i >= ln || line[i] != 58 as u8] {
            continue;
        };
        expr key = line[ks until i] as str;
        set i += 1;
        if[i < ln && strings::is_space[line[i]]] {
            set i += 1;
        };
        addv[d.keys, key];
        addv[d.vals, line[i until ln] as str];
    };
    return d;
}

// ---- the result cache ---------------------------------------------------------

// one mixing step
func mix[h: i64, v: i64] return[i64] {
    return (h ^^ v) *% 1099511628211;
}

// a file's identity: its size and modification time
func mix_file[h: i64, p: str] return[i64] {
    match stat::metadata[p] {
        Ok[m] => {
            expr t = m.modified_secs *% 1000000000 +% m.modified_nanos;
            return mix[mix[h, m.len], t];
        },
        Err[x] => { return mix[h, 0 - 1]; },
    };
}

// what every fixture's result depends on: the compiler binaries and the
// sigma/ and runtime/ sources. The tests have keys of their own (below).
func world_visit[e: walk::Entry] return[walk::Action] {
    if[walk::is_dir[e.kind]] {
        expr nm = path::file_name[e.path];
        if[nm.len > 1 && nm[0] == 46 as u8] {
            return walk::Action.Skip;
        };
        return walk::Action.Continue;
    };
    if[strings::ends_with[e.path, ".sig"] || strings::ends_with[e.path, ".sigs"] || strings::ends_with[e.path, ".toml"]] {
        set G_world = mix_file[G_world, e.path];
    };
    return walk::Action.Continue;
}

func world_digest[] return[i64] {
    set G_world = 1469598103934665603;
    match walk::walk["sigma", world_visit] {
        Ok[n] => {},
        Err[e] => {},
    };
    match walk::walk["runtime", world_visit] {
        Ok[n] => {},
        Err[e] => {},
    };
    set G_world = mix_file[G_world, G_sigc];
    set G_world = mix_file[G_world, "build/sigil"];
    set G_world = mix_file[G_world, "build/sigld"];
    set G_world = mix_file[G_world, "tests/harness/fixtures.sig"];
    set G_world = mix_file[G_world, "tests/harness/project.sig"];
    return G_world;
}

// the files beside a test that it may read: everything under its directory
// but the test files at its top (each of them has a key of its own)
func data_visit[e: walk::Entry] return[walk::Action] {
    if[walk::is_dir[e.kind]] {
        expr nm = path::file_name[e.path];
        if[nm.len > 1 && nm[0] == 46 as u8] {
            return walk::Action.Skip;
        };
        return walk::Action.Continue;
    };
    if[e.depth == 0 && strings::equal[path::dirname[e.path], G_datadir] && fixture_file[path::file_name[e.path]]] {
        return walk::Action.Continue;
    };
    set G_datah = mix_file[G_datah, e.path];
    return walk::Action.Continue;
}

func data_digest[p: str] return[i64] {
    set G_datadir = harness::cat[[path::dirname[p]]];
    set G_datah   = G_world;
    match walk::walk[G_datadir, data_visit] {
        Ok[n] => {},
        Err[e] => {},
    };
    return G_datah;
}

// one empty file per passed case, named by its key
func cache_path[k: i64] return[str] {
    return harness::cat[[G_cdir, harness::itoa[k]]];
}

func cache_hit[k: i64] return[bool] {
    return !G_nocache && stat::exists[cache_path[k]];
}

func cache_put[k: i64] {
    if[!G_nocache] {
        harness::write[cache_path[k], ""];
    };
}

// the stdin text of a fixture: its stdin: lines, each with a newline
func stdin_text[d: Dirs] return[str] {
    expr ls = d.all["stdin"];
    mut b   = "";
    over[i = 0 until ls.count[]] {
        set b = harness::cat[[b, ls.get[i], "\n"]];
    };
    return b;
}

// the program arguments of a fixture: the words of its args: lines
func arg_words[d: Dirs] return[vector[str]] {
    mut v   = newv[];
    expr ls = d.all["args"];
    over[i = 0 until ls.count[]] {
        expr ws = words[ls.get[i]];
        over[j = 0 until ws.count[]] {
            addv[v, ws.get[j]];
        };
    };
    return v;
}

// a byte string as a literal: quotes around it, the controls escaped
func repr[s: str] return[str] {
    mut b   = "'";
    expr n  = s.len as i64;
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

// the expected stdout bytes, "" for none
func expected_out[d: Dirs, tgt: str] return[str] {
    if[d.has["expect-out-raw"]] {
        return harness::unescape[d.get["expect-out-raw"]];
    };
    mut ls = d.all["expect-out"];
    expr em = d.all["expect-out-emulated"];
    if[em.count[] > 0 && !strings::equal[tgt, G_host]] {
        set ls = em;
    };
    mut b = "";
    over[i = 0 until ls.count[]] {
        set b = harness::cat[[b, ls.get[i], "\n"]];
    };
    return b;
}

// ---- one case -----------------------------------------------------------------

// sigc SRC -t TGT -o EXE [opt] [flags]: its exit code, stdout and stderr
func compile[src: str, exe: str, tgt: str, d: Dirs] return[own harness::Run] {
    mut c = cmd::new[];
    c.arg[G_sigc];
    c.arg[src];
    c.arg["-t"];
    c.arg[tgt];
    c.arg["-o"];
    c.arg[exe];
    if[G_opt.len > 0] {
        c.arg[G_opt];
    };
    expr fl = words[d.get["flags"]];
    over[i = 0 until fl.count[]] {
        c.arg[fl.get[i]];
    };
    return harness::run[c];
}

/*
 * --fix-check: the machine fixes of a failed compile are applied to a copy of
 * the test beside it, and the result must compile with fewer errors (and
 * without the expected one). A fixture with no machine edits is skipped.
 */
func fix_check[tp: str, tgt: str, d: Dirs, was: str, work: str] {
    expr stem = harness::cat[[work, "/fix."]];
    expr fp   = harness::cat[[path::dirname[tp], "/.fixcheck.", tgt, ".", harness::itoa[calls::sys_getpid[]], ".sig"]];
    harness::write[fp, harness::read[tp]];
    mut c = cmd::new[];
    c.arg[G_sigc];
    c.arg["--fix"];
    c.arg[fp];
    c.arg["-o"];
    c.arg[harness::cat[[stem, "out"]]];
    c.arg["-t"];
    c.arg[tgt];
    if[G_opt.len > 0] {
        c.arg[G_opt];
    };
    expr fl = words[d.get["flags"]];
    over[i = 0 until fl.count[]] {
        c.arg[fl.get[i]];
    };
    expr fr    = harness::run[c];
    expr fixed = harness::read_or_empty[fp];
    if[strings::equal[fixed, harness::read[tp]]] {
        // no machine edit applied: nothing to compile-check
        harness::rm[fp];
        return;
    };
    if[fr.code == 2] {
        test::fail["the fix could not write the source"];
        harness::rm[fp];
        return;
    };
    mut s = cmd::new[];
    s.arg[G_sigc];
    s.arg["-S"];
    s.arg[fp];
    s.arg["-o"];
    s.arg[harness::cat[[stem, "sigil"]]];
    s.arg["-t"];
    s.arg[tgt];
    if[G_opt.len > 0] {
        s.arg[G_opt];
    };
    expr fl2 = words[d.get["flags"]];
    over[i = 0 until fl2.count[]] {
        s.arg[fl2.get[i]];
    };
    expr sr = harness::run[s];
    if[sr.code != 0] {
        test::fail[harness::cat[["the fixed program does not compile:", head_lines[sr.err, 4]]]];
    } else {
        expr errt = d.get["expect-error"];
        expr n1   = harness::count_of[was, "] error["];
        expr n2   = harness::count_of[sr.err, "] error["];
        if[errt.len > 0 && strings::contains[sr.err, harness::cat[["[", errt, "]"]]]] {
            test::fail[harness::cat[["the fix left ", errt, ":", head_lines[sr.err, 4]]]];
        } elif[n2 > 0 && n2 >= n1] {
            test::fail[harness::cat[["the fix did not reduce the errors:", head_lines[sr.err, 4]]]];
        };
    };
    harness::rm[fp];
    harness::rm[harness::cat[[stem, "out"]]];
    harness::rm[harness::cat[[stem, "sigil"]]];
}

/*
 * one fixture and one target. A test may write to a fixed path under /tmp
 * (std::fs does), so the runs of one test across targets are serialized with
 * a mkdir lock; different tests still run together.
 */
func lock_take[src: str] return[str] {
    expr p     = harness::cat[["build/test/.runlock/", path::file_name[src]]];
    mut i: i64 = 0;
    limit[i < 3000] {
        match dir::mkdir[p] {
            Ok[n] => { return p; },
            Err[e] => {},
        };
        time::sleep[20];
        set i += 1;
    };
    return "";
}

func fixture_case[arg: str] {
    expr b1 = strings::find_byte[arg, 124 as u8];
    expr b2 = strings::rfind_byte[arg, 124 as u8];
    mut key: i64 = 0;
    match strings::parse_i64[arg[0 until b1] as str] {
        Ok[v] => { set key = v; },
        Err[e] => {},
    };
    expr tp  = arg[b1 + 1 until b2] as str;
    expr tgt = arg[b2 + 1 until arg.len as i64] as str;
    if[cache_hit[key]] {
        test::from_cache[];
        return; // passed before with everything it can see unchanged
    };
    expr src  = harness::read[tp];
    expr d    = dirs[src];
    expr work = harness::tmpdir[];
    expr exe  = harness::cat[[work, "/a.out"]];
    expr cr   = compile[tp, exe, tgt, d];
    // the warning codes, every one of them
    expr wr = d.all["expect-warn"];
    over[i = 0 until wr.count[]] {
        expr w = wr.get[i];
        if[!strings::contains[cr.err, harness::cat[["[", w, "]"]]]] {
            test::fail[harness::cat[["expected warning ", w, ", got:", head_lines[cr.err, 2]]]];
            return;
        };
    };
    // an expected error: it skips the run entirely
    mut done  = false;
    expr errt = d.get["expect-error"];
    if[errt.len > 0] {
        if[cr.code == 0] {
            test::fail[harness::cat[["compiled, but ", errt, " was expected"]]];
            return;
        };
        if[!strings::contains[cr.err, harness::cat[["[", errt, "]"]]]] {
            test::fail[harness::cat[["expected ", errt, ", got:", head_lines[cr.err, 2]]]];
            return;
        };
        set done = true;
    };
    // the diagnostic texts, and the exact error count
    expr dg = d.all["expect-diag"];
    over[i = 0 until dg.count[]] {
        if[!strings::contains[cr.err, dg.get[i]]] {
            test::fail[harness::cat[["expected the diagnostic text '", dg.get[i], "', got:", head_lines[cr.err, 6]]]];
            return;
        };
    };
    if[d.has["expect-errors"]] {
        expr want = d.int["expect-errors", 0];
        expr got  = harness::count_of[cr.err, "] error["];
        if[got != want] {
            test::fail[harness::cat[["expected ", harness::itoa[want], " error(s), got ", harness::itoa[got], ":", head_lines[cr.err, 4]]]];
            return;
        };
    };
    // the whole compile output
    if[d.has["expect-golden"]] {
        expr gp   = harness::cat[[path::dirname[tp], "/", d.get["expect-golden"]]];
        expr want = trim_nl[harness::read[gp]];
        expr got  = trim_nl[cr.err];
        if[!strings::equal[got, want]] {
            harness::eq_text[harness::cat[["golden output ", d.get["expect-golden"]]], got, want];
            return;
        };
        set done = true;
    };
    // --fix-check: the machine fixes of a failed compile
    if[G_fixcheck && cr.code != 0 && (errt.len > 0 || dg.count[] > 0)] {
        fix_check[tp, tgt, d, cr.err, work];
        return;
    };
    if[!done && cr.code != 0] {
        test::fail[harness::cat[["compile failed:", head_lines[cr.err, 3]]]];
        return;
    };
    if[done] {
        cache_put[key];
        return;
    };
    // run the program: the per-file timeout, qemu for a foreign target
    mut secs = d.int["timeout", 60];
    if[secs <= 0 || secs > 3600] {
        set secs = 60;
    };
    expr inp = harness::cat[[work, "/stdin"]];
    harness::write[inp, stdin_text[d]];
    mut c = cmd::new[];
    c.arg["timeout"];
    c.arg[harness::cat[[harness::itoa[secs], "s"]]];
    if[!strings::equal[tgt, G_host] || G_qemuhost] {
        c.arg[qemu_of[tgt]];
    };
    c.arg[exe];
    expr av = arg_words[d];
    over[i = 0 until av.count[]] {
        c.arg[av.get[i]];
    };
    c.stdin[inp];
    expr lock = lock_take[tp];
    expr rr   = harness::run[c];
    if[lock.len > 0] {
        match dir::remove_dir[lock] {
            Ok[n] => {},
            Err[e] => {},
        };
    };
    expr want = d.int["expect-exit", 0];
    if[rr.code != want] {
        test::fail[harness::cat[["exit ", harness::itoa[rr.code], ", expected ", harness::itoa[want], " (stderr: ", repr[first[rr.err, 120]], ")"]]];
        return;
    };
    if[d.has["expect-out"] || d.has["expect-out-raw"] || d.has["expect-out-emulated"]] {
        expr eo = expected_out[d, tgt];
        if[!strings::equal[rr.out, eo]] {
            harness::eq_text["stdout", rr.out, eo];
        };
    };
    if[test::failures[] == 0] {
        cache_put[key];
    };
}

// one fixture's cases, one per target
func add_cases[path: str, dhash: i64] {
    expr src  = harness::read[path];
    expr d    = dirs[src];
    expr tgs  = targets_of[src];
    mut secs = d.int["timeout", 60];
    if[secs <= 0 || secs > 3600] {
        set secs = 60;
    };
    mut base = mix[dhash, strings::hash[path] as[truncate, i64]];
    set base = mix[base, strings::hash[src] as[truncate, i64]];
    set base = mix[base, strings::hash[G_opt] as[truncate, i64]];
    if[G_fixcheck] {
        set base = mix[base, 1];
    };
    if[G_qemuhost] {
        set base = mix[base, 1];
    };
    over[i = 0 until tgs.count[]] {
        expr t = tgs.get[i];
        if[strings::equal[qemu_of[t], ""]] {
            test::fail[harness::cat[[path, ": unknown target ", t]]];
            continue;
        };
        expr name = harness::cat[[path, "@", t]];
        expr key  = mix[base, strings::hash[t] as[truncate, i64]];
        expr arg  = harness::cat[[harness::itoa[key], "|", path, "|", t]];
        test::case_arg[name, fixture_case, arg, (secs + 120) * 1000];
    };
}

func main[] return[i64] {
    harness::begin[];
    set G_sigc     = harness::sigc_or["build/sigc"];
    set G_host     = host_target[];
    set G_allt     = strings::equal[env::get["SIGMA_TEST_ALL_TARGETS"], "1"];
    set G_qemuhost = strings::equal[env::get["SIGMA_TEST_QEMU_HOST"], "1"];
    set G_nocache  = strings::equal[env::get["SIGMA_TEST_NOCACHE"], "1"];
    mut dirs      = newv[];
    mut names     = newv[];
    expr ac       = args::count[];
    mut i: i64    = 1;
    limit[i < ac] {
        expr a = args::get[i];
        if[strings::equal[a, "-j"] || strings::equal[a, "--filter"] || strings::equal[a, "--sigc"] || strings::equal[a, "--config"] || strings::equal[a, "--benchtime"]] {
            set i += 2;
        } elif[strings::equal[a, "--targets"]] {
            if[i + 1 < ac] {
                set G_tgs = args::get[i + 1];
            };
            set i += 2;
        } elif[strings::equal[a, "--fix-check"]] {
            set G_fixcheck = true;
            set i += 1;
        } elif[strings::equal[a, "--no-cache"]] {
            set G_nocache = true;
            set i += 1;
        } elif[strings::equal[a, "-O0"] || strings::equal[a, "-O1"] || strings::equal[a, "-O2"]] {
            set G_opt = a;
            set i += 1;
        } elif[strings::starts_with[a, "-"]] {
            set i += 1; // -q, --list, --keep, --no-cache, --bless: std::test's own
        } elif[stat::is_dir[a]] {
            addv[dirs, a];
            set i += 1;
        } else {
            addv[names, a];
            set i += 1;
        };
    };
    if[dirs.count[] == 0] {
        test::fail["usage: fixtures.sig DIR... [names...]"];
        return harness::finish[];
    };
    harness::mkdirs["build/test/.runlock"];
    if[!G_nocache] {
        harness::mkdirs[".sigma-cache/test-results/fixtures"];
        set G_world = world_digest[];
    };
    expr files = newv[];
    over[i = 0 until dirs.count[]] {
        scan_dir[dirs.get[i], files];
    };
    harness::sort[files];
    mut dcur: str = "";
    mut dhash: i64 = 0;
    over[i = 0 until files.count[]] {
        expr p = files.get[i];
        if[selected[names, p]] {
            expr dd = path::dirname[p];
            if[!strings::equal[dd, dcur]] {
                set dcur  = dd;
                set dhash = data_digest[p];
            };
            add_cases[p, dhash];
        };
    };
    return harness::finish[];
}

