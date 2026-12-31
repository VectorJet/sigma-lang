/*
 * std/test/harness — write your own test runner in Sigma (libsig test), the
 * job tools like run_all_tests.py or a run_xxx_tests.sh do, after nob.h:
 * a plain program, its building blocks small functions you call yourself.
 *
 *   use[std::test::harness];
 *
 *   func check[path: str] {                     // one case per fixture file
 *       expr d   = harness::directives[harness::read[path], "// "];
 *       mut c = cmd::new_with[progress::child_env[]];
 *       c.arg["build/sigc"]; c.arg["fmt"]; c.arg["--stdin"];
 *       expr r = harness::run_input[c, harness::read[path]];
 *       eval test::eq[r.code, d.int["expect-exit", 0]];
 *       eval harness::golden[harness::with_ext[path, ".out"], r.out];
 *   }
 *
 *   func main[] return[i64] {
 *       eval harness::begin[];                  // reads the arguments below
 *       expr fs = harness::files["tests/fmt", ".in"];
 *       eval harness::each[fs, check];
 *       eval harness::case["modes", check_modes];   // a scenario, not a file
 *       return harness::finish[];               // summary line + exit code
 *   }
 *
 * The cases run through std::test, so a runner gets what a test build gets:
 * one process per case with -j N (a crash or a hang fails that case only;
 * output stays in order), --filter a/b, --list, -q, set_timeout[ms], and the
 * checks test::check / eq / eq_str / fail / skip / run (subtests) / cleanup.
 * The harness adds the fixture tools:
 *
 *   files[dir, ext]          the files under dir ending in ext, sorted
 *   read[path] / write[p, s] whole files (a failure fails the case)
 *   directives[text, pfx]    "pfx key: value" header lines: get / all / has / int
 *   run[cmd] / run_input     run a command: exit code, stdout, stderr captured
 *   eq_text[what, got, want] text equality with the first differing line shown
 *   golden[path, got]        compare with a golden file; --bless rewrites it
 *   unescape["a\\nb"]        expect-out-raw style escapes: \n \t \r \0 \\ \" \xHH
 *   tool["SIGC", "build/sigc"]  a program from $VAR or a default, made absolute
 *   tmpdir[]                 a fresh directory for the running case, removed after
 *   lines / sort / join_lines / count_of / has_line / subst   text, lists of lines
 *   env_cmd[["K=v"]]         a Cmd whose program runs with extra environment
 *   spawn[c, out, err] / stop[pid]   a background program (a server)
 *   glob_in[s, "a*b[0-9]"]   a shell-pattern match anywhere in s
 *
 * Arguments (besides std::test's): --bless (or SIGMA_BLESS=1) to update
 * golden files instead of comparing them; --sigc PATH (see sigc[]);
 * --config FILE instead of TESTS.toml; -v for a closing paragraph (what
 * passed and failed, the slowest case, what the cache had).
 *
 * A project's tests.sig (run by a bare `sigc test`) can be just
 *
 *   func main[] return[i64] {
 *       eval harness::begin[];      // reads TESTS.toml
 *       eval harness::suites[];     // its [suite.NAME] tables, one case each
 *       return harness::finish[];
 *   }
 */

use[std::io];
use[std::test];
use[std::core::strings];
use[std::collections::text];
use[vector from std::collections::vector];
use[vector_new from std::collections::vector];
use[std::alloc::heap];
use[std::fs::file];
use[std::fs::dir];
use[std::fs::path];
use[std::build::summary];
use[std::build::walk];
use[std::process::cmd];
use[std::process::progress];
use[std::process::args];
use[std::process::env];
use[std::platform::syscall::calls];
use[std::process::proc];
use[std::encoding::document];
use[std::encoding::toml];

mut G_bless: bool = false;
mut G_tmo: i64    = 0;

// ---- the run ------------------------------------------------------------------

// read the arguments (std::test's, --bless, --sigc PATH, --config FILE) and
// TESTS.toml; call once, first. [run] jobs / timeout / quiet give the
// defaults of -j, set_timeout and -q; the command line wins.
func begin[] {
    test::begin[];
    cmd::set_echo[false];
    /*
     * -j N on the command line is also the most CPUs the run takes: each
     * suite, its compilers and its programs would otherwise use them all.
     * A runner that a capped run started keeps that run's CPUs: pinning
     * again would put every such runner on the same first ones
     */
    expr ji = args::find["-j", 1];
    if[ji > 0 && env::get["SIGMA_TEST_CPUS"].len == 0] {
        match strings::parse_i64[args::get[ji + 1]] {
            Ok[n] => {
                proc::limit_cpus[n];
                set G_cli_jobs = n;
            },
            Err[e] => {},
        };
    };
    set G_bless = args::has["--bless"] || strings::equal[env::get["SIGMA_BLESS"], "1"];
    expr ci     = args::find["--config", 1];
    if[ci > 0] {
        load_config[args::get[ci + 1], true];
    } else {
        load_config["TESTS.toml", false];
    };
    if[!args::has["-j"] && conf_has["run.jobs"]] {
        mut j = conf_int["run.jobs", 1];
        if[j == 0] {
            set j = proc::nprocs[];
        };
        test::set_jobs[j];
    };
    if[!args::has["-q"] && conf_bool["run.quiet", false]] {
        test::set_quiet[true];
    };
    set G_tmo = conf_int["run.timeout", 0];
}

// the sigc that runs this program: --sigc PATH (sigc test passes it), else
// $SIGC, else sigc on PATH; absolute
func sigc[] return[str] {
    return sigc_or["sigc"];
}

// the same with another default (e.g. "build/sigc" in a compiler tree)
func sigc_or[dflt: str] return[str] {
    expr si = args::find["--sigc", 1];
    if[si > 0] {
        return cat[[args::get[si + 1]]];
    };
    return tool["SIGC", dflt];
}

// ---- TESTS.toml ------------------------------------------------------------------

/*
 * The test configuration beside tests.sig, read by begin[] (or --config FILE):
 *
 *   [run]
 *   jobs = 1          # cases (suites) at once; 0 = every CPU
 *   timeout = 0       # ms per case, 0 = none
 *   quiet = false
 *   suite_jobs = 0    # the -j each suite gets; 0 = every CPU
 *
 *   [suite.fmt]
 *   harness = "tests/harness/fmt.sig"          # compiled, run with -q -j N
 *   [suite.term]
 *   cmd = ["sh", "tests/smoke.sh"]             # any command; exit 0 passes
 *   cmds = [["sh", "a.sh"], ["sh", "b.sh"]]    # in order, to the first failure
 *   skip = "needs a PTY"                       # reported, not run
 *   timeout = 60000                            # this suite only
 *   args = ["--fix-check"]                     # appended to each of its commands
 *
 * In a suite, harness runs first, then cmd and cmds; a failure stops the
 * steps after it.
 *
 * Keys are dotted paths ("run.jobs", "suite.fmt.cmd"). conf_* read any key, so
 * a tests.sig can add its own tables.
 */
mut G_doc: array[document::document, 1];
mut G_conf: bool = false; // a configuration was read

func load_config[p: str, must: bool] {
    expr a       = heap::default_allocator[];
    set G_doc[0] = document::document_new[a];
    mut src: str = "";
    match file::load[p] {
        Ok[t] => { set src = t; },
        Err[e] => {
            if[must] {
                io::eprint[["harness: cannot read ", p, "\n"]];
                calls::sys_exit_group[2];
            };
            return;
        },
    };
    mut d = G_doc[0];
    match toml::parse[d, src, a] {
        Ok[root] => { set G_conf = true; },
        Err[e] => {
            io::eprint[[
                p,
                ":",
                itoa[document::line_of[src, d.err_offset]],
                ": ",
                document::describe[d.err_code],
                "\n",
            ]];
            calls::sys_exit_group[2];
        },
    };
    set G_doc[0] = d;
}

func conf_node[key: str] return[i64] {
    if[!G_conf] {
        return document::NONE;
    };
    expr d = G_doc[0];
    return d.path[0, key];
}

func conf_has[key: str] return[bool] {
    return conf_node[key] != document::NONE;
}

// a string value; dflt when absent or not a string
func conf_str[key: str, dflt: str] return[str] {
    expr n = conf_node[key];
    expr d = G_doc[0];
    if[n == document::NONE || d.kind[n] != document::STRING] {
        return cat[[dflt]];
    };
    return cat[[d.text_of[n]]];
}

func conf_int[key: str, dflt: i64] return[i64] {
    expr n = conf_node[key];
    expr d = G_doc[0];
    if[n == document::NONE || d.kind[n] != document::INT] {
        return dflt;
    };
    return d.as_int[n];
}

func conf_bool[key: str, dflt: bool] return[bool] {
    expr n = conf_node[key];
    expr d = G_doc[0];
    if[n == document::NONE || d.kind[n] != document::BOOL] {
        return dflt;
    };
    return d.as_bool[n];
}

// an array of strings (a single string counts as one); empty when absent
func conf_list[key: str] return[vector[str]] {
    mut v  = vector_new[str][heap::default_allocator[]];
    expr n = conf_node[key];
    expr d = G_doc[0];
    if[n == document::NONE] {
        return v;
    };
    if[d.kind[n] == document::STRING] {
        match v.push[cat[[d.text_of[n]]]] {
            Ok[x] => {},
            Err[e] => { panic["harness: out of memory"]; },
        };
        return v;
    };
    mut c = d.first[n];
    limit[c != document::NONE] {
        if[d.kind[c] == document::STRING] {
            match v.push[cat[[d.text_of[c]]]] {
                Ok[x] => {},
                Err[e] => { panic["harness: out of memory"]; },
            };
        };
        set c = d.next[c];
    };
    return v;
}

// the keys of a table, in file order; empty when absent
func conf_keys[key: str] return[vector[str]] {
    mut v  = vector_new[str][heap::default_allocator[]];
    expr n = conf_node[key];
    expr d = G_doc[0];
    if[n == document::NONE || d.kind[n] != document::TABLE] {
        return v;
    };
    mut c = d.first[n];
    limit[c != document::NONE] {
        match v.push[cat[[d.key_of[c]]]] {
            Ok[x] => {},
            Err[e] => { panic["harness: out of memory"]; },
        };
        set c = d.next[c];
    };
    return v;
}

// ---- suites ----------------------------------------------------------------------

mut G_cli_jobs: i64 = 0;  // -j N from the command line: the run's CPUs
mut G_pool: str     = ""; // the job pool of N slots the whole run draws from

// the environment of a suite's steps: under -j, the pool, one job a compile
// and the mark that the CPUs are limited already
func suite_env[] return[str] {
    if[G_cli_jobs < 1] {
        return progress::child_env[];
    };
    mut e = cat[[progress::child_env[], "SIGMA_TEST_CPUS=1\nSIGMA_JOBS=1\n"]];
    if[G_pool.len > 0] {
        set e = cat[[e, "SIGMA_JOBSERVER=", G_pool, "\n"]];
    };
    return e;
}

// the -j a suite's own runner gets
func suite_jobs[] return[str] {
    if[G_cli_jobs > 0] {
        return itoa[G_cli_jobs];
    };
    mut j = conf_int["run.suite_jobs", 0];
    if[j <= 0] {
        set j = proc::nprocs[];
    };
    return itoa[j];
}

// the last n lines of s
func tail[s: str, n: i64] return[str] {
    expr ls    = lines[s];
    mut i: i64 = ls.count[] - n;
    if[i < 0] {
        set i = 0;
    };
    mut v = vector_new[str][heap::default_allocator[]];
    limit[i < ls.count[]][i += 1] {
        match v.push[ls.get[i]] {
            Ok[x] => {},
            Err[e] => { panic["harness: out of memory"]; },
        };
    };
    return join_lines[v];
}

// run c as one step of suite `name`; a failure fails the case and shows the
// end of its output
func suite_step[c: cmd::Cmd, what: str] {
    expr r = run[c];
    if[r.code != 0] {
        mut why = r.why;
        if[why.len == 0] {
            set why = cat[["exit ", itoa[r.code]]];
        };
        test::fail[cat[[what, ": ", why]]];
        io::print[tail[cat[[r.out, r.err]], 40]];
    } elif[!test::quiet[]] {
        expr last = tail[r.out, 1];
        if[last.len > 0] {
            io::print["  ", last];
        };
    };
}

func add_extra[c: cmd::Cmd, base: str] {
    expr extra = conf_list[cat[[base, ".args"]]];
    over[i = 0 until extra.count[]] {
        c.arg[extra.get[i]];
    };
}

// one [suite.NAME] table
func run_suite[name: str] {
    expr base = cat[["suite.", name]];
    expr sc   = sigc[];
    expr h    = conf_str[cat[[base, ".harness"]], ""];
    if[h.len > 0] {
        expr exe = cat[[".sigma-cache/test/", name, ".harness"]];
        mkdirs[".sigma-cache/test"];
        mut c = cmd::new_with[suite_env[]];
        c.arg[sc]; c.arg[h]; c.arg["-o"]; c.arg[exe];
        suite_step[c, cat[["compiling ", h]]];
        if[test::failures[] == 0] {
            c.arg[exe]; c.arg["-q"]; c.arg["-j"]; c.arg[suite_jobs[]];
            c.arg["--sigc"]; c.arg[sc];
            add_extra[c, base];
            suite_step[c, h];
        };
    };
    expr cl = conf_list[cat[[base, ".cmd"]]];
    if[cl.count[] > 0 && test::failures[] == 0] {
        mut c = cmd::new_with[suite_env[]];
        over[i = 0 until cl.count[]] {
            c.arg[cl.get[i]];
        };
        add_extra[c, base];
        suite_step[c, cl.get[0]];
    };
    // cmds = [[...], [...]]: in order, up to the first failure
    expr cs  = conf_node[cat[[base, ".cmds"]]];
    expr d   = G_doc[0];
    expr ncs = d.len[cs];
    mut k    = d.first[cs];
    limit[k != document::NONE && test::failures[] == 0] {
        mut c          = cmd::new_with[suite_env[]];
        mut w          = d.first[k];
        mut shown: str = "";
        limit[w != document::NONE] {
            expr word = cat[[d.text_of[w]]];
            c.arg[word];
            if[shown.len == 0] {
                set shown = word;
            } else {
                set shown = cat[[shown, " ", word]];
            };
            set w = d.next[w];
        };
        if[c.count[] > 0] {
            add_extra[c, base];
            suite_step[c, shown];
        };
        set k = d.next[k];
    };
    if[h.len == 0 && cl.count[] == 0 && ncs == 0] {
        test::fail[cat[[base, ": no harness, cmd or cmds"]]];
    };
}

// every [suite.NAME] of TESTS.toml as a case, in file order
func suites[] {
    expr names = conf_keys["suite"];
    if[G_cli_jobs > 0] {
        set G_pool = test::open_pool[G_cli_jobs];
    };
    over[i = 0 until names.count[]] {
        expr nm   = names.get[i];
        expr base = cat[["suite.", nm]];
        expr why  = conf_str[cat[[base, ".skip"]], ""];
        if[why.len > 0] {
            test::case_skip[nm, why];
        } else {
            test::case_arg[nm, run_suite, nm, conf_int[cat[[base, ".timeout"]], G_tmo]];
        };
    };
}

// every case after this runs in its own process, killed after ms (0 = none)
func set_timeout[ms: i64] {
    set G_tmo = ms;
}

// the case `name`: body[] (a scenario that is not one file)
func case[name: str, body: func[str] return[void]] {
    test::case_arg[name, body, name, G_tmo];
}

// one case per path, named by the path: body[path]
func each[paths: vector[str], body: func[str] return[void]] {
    over[i = 0 until paths.count[]] {
        test::case_arg[paths.get[i], body, paths.get[i], G_tmo];
    };
}

// the summary line; the exit code (0 = every case passed). -v adds what the
// run did as a paragraph (std::build::summary).
func finish[] return[i64] {
    expr code = test::finish[];
    if[!args::has["-v"] || args::has["--list"]] {
        return code;
    };
    mut names = vector_new[str][heap::default_allocator[]];
    over[i = 0 until test::failed_named[]] {
        match names.push[test::failed_name[i]] {
            Ok[x] => {},
            Err[e] => { panic["harness: out of memory"]; },
        };
    };
    summary::show[summary::tests[
        test::passed[],
        test::failed[],
        test::ignored[],
        test::cached[],
        names,
        test::slowest[],
        test::slowest_ms[],
    ]];
    return code;
}

// the program named by $var, else dflt, as an absolute path (cases may run
// it from another directory); a bare name without '/' is left for PATH
func tool[var: str, dflt: str] return[str] {
    mut p = env::get[var];
    if[p.len == 0] {
        set p = dflt;
    };
    if[p.len == 0 || p[0] == 47 as u8 || strings::find_byte[p, 47 as u8] < 0] {
        return cat[[p]];
    };
    match dir::current_dir[] {
        Ok[wd] => { return cat[[wd, "/", p]]; },
        Err[e] => {},
    };
    return cat[[p]];
}

// whether prog is on PATH
func have[prog: str] return[bool] {
    mut c = cmd::new[];
    c.args_from[["sh", "-c", cat[["command -v ", prog, " >/dev/null"]]]];
    return run[c].code == 0;
}

mut G_machine: str = "";

// uname -m (x86_64, aarch64, riscv64, ...)
func machine[] return[str] {
    if[G_machine.len == 0] {
        mut c = cmd::new[];
        c.args_from[["uname", "-m"]];
        set G_machine = cat[[strings::trim[run[c].out]]];
    };
    return G_machine;
}

// a cross tool for a triple's arch (x86_64, aarch64, riscv64, arm): the GNU
// triple, else the musl ones (musl-cross, Alpine), else the plain tool when
// arch is the host's own; the GNU name when none exists, for the message
func cross[arch: str, tool: str] return[str] {
    mut gnu  = "linux-gnu";
    mut musl = "linux-musl";
    if[strings::equal[arch, "arm"]] {
        set gnu  = "linux-gnueabihf";
        set musl = "linux-musleabihf";
    };
    expr g = cat[[arch, "-", gnu, "-", tool]];
    if[have[g]] {
        return g;
    };
    expr m = cat[[arch, "-", musl, "-", tool]];
    if[have[m]] {
        return m;
    };
    expr a = cat[[arch, "-alpine-", musl, "-", tool]];
    if[have[a]] {
        return a;
    };
    if[strings::equal[arch, machine[]] && have[tool]] {
        return cat[[tool]];
    };
    return g;
}

// --bless: golden files are rewritten instead of compared
func blessing[] return[bool] {
    return G_bless;
}

// ---- strings ------------------------------------------------------------------

// the concatenation, on the heap (it lives until the program ends)
func cat[parts: noescape slice[str]] return[str] {
    match text::join[parts, ""] {
        Ok[s] => { return s; },
        Err[e] => { panic["harness: out of memory"]; },
    };
    return "";
}

func itoa[v: i64] return[str] {
    mut b: array[u8, 24];
    expr n = strings::write_i64[b[0 until 24], v];
    return cat[[b[0 until n] as str]];
}

// path with its extension (the last ".x" of the file name) replaced by ext
func with_ext[p: str, ext: str] return[str] {
    expr e       = path::extension[p];
    mut cut: i64 = p.len as i64;
    if[e.len > 0] {
        set cut = cut - e.len as i64 - 1;
    };
    return cat[[p[0 until cut] as str, ext]];
}

func hexval[c: u8] return[i64] {
    expr v = c as i64;
    if[v >= 48 && v <= 57] { return v - 48; };
    if[v >= 97 && v <= 102] { return v - 87; };
    if[v >= 65 && v <= 70] { return v - 55; };
    return 0 - 1;
}

// \n \t \r \0 \\ \" \xHH decoded (expect-out-raw style); other bytes as they are
func unescape[s: str] return[str] {
    mut b = text::builder_new[heap::default_allocator[]];
    mut one: array[u8, 1];
    mut i: i64 = 0;
    expr n     = s.len as i64;
    limit[i < n][i += 1] {
        mut c = s[i];
        if[c == 92 as u8 && i + 1 < n] {
            set i += 1;
            expr e = s[i] as i64;
            if[e == 110] { set c = 10 as u8; }
            elif[e == 116] { set c = 9 as u8; }
            elif[e == 114] { set c = 13 as u8; }
            elif[e == 48] { set c = 0 as u8; }
            elif[e == 120 && i + 2 < n && hexval[s[i + 1]] >= 0 && hexval[s[i + 2]] >= 0] {
                set c = (hexval[s[i + 1]] * 16 + hexval[s[i + 2]]) as u8;
                set i += 2;
            } else {
                set c = s[i]; // \\ \" and anything else: the byte itself
            };
        };
        set one[0] = c;
        match b.append[one[0 until 1] as str] {
            Ok[x] => {},
            Err[e] => { panic["harness: out of memory"]; },
        };
    };
    match b.to_owned[] {
        Ok[r] => { return r; },
        Err[e] => { panic["harness: out of memory"]; },
    };
    return "";
}

// ---- files --------------------------------------------------------------------

// the whole file; a missing file fails the running case and gives ""
func read[p: str] return[str] {
    match file::load[p] {
        Ok[s] => { return s; },
        Err[e] => { test::fail[cat[["cannot read ", p]]]; },
    };
    return "";
}

// the whole file, or "" when it cannot be read (no failure)
func read_or_empty[p: str] return[str] {
    match file::load[p] {
        Ok[s] => { return s; },
        Err[e] => {},
    };
    return "";
}

func exists[p: str] return[bool] {
    match walk::kind_of[p] {
        Ok[k] => { return true; },
        Err[e] => {},
    };
    return false;
}

// create or truncate p with s; a failure fails the running case
func write[p: str, s: str] {
    match file::create[p] {
        Ok[fd] => {
            match file::write_all[fd, s] {
                Ok[n] => {},
                Err[e] => { test::fail[cat[["cannot write ", p]]]; },
            };
            file::close[fd];
        },
        Err[e] => { test::fail[cat[["cannot create ", p]]]; },
    };
}

func mkdirs[p: str] {
    match dir::create_dir_all[p] {
        Ok[n] => {},
        Err[e] => { test::fail[cat[["cannot create directory ", p]]]; },
    };
}

// ---- discovery ----------------------------------------------------------------

mut G_found: array[vector[str], 1];
mut G_fext_p: i64 = 0;
mut G_fext_n: i64 = 0;

func found_ext[] return[str] {
    @unsafe {
        return view[bitcast[G_fext_p, ptr[u8]], G_fext_n] as str;
    };
}

func visit[e: walk::Entry] return[walk::Action] {
    expr nm = path::file_name[e.path];
    if[walk::is_dir[e.kind]] {
        if[nm.len > 1 && nm[0] == 46 as u8] {
            return walk::Action.Skip; // .git, .sigma-cache, ...
        };
        return walk::Action.Continue;
    };
    if[strings::ends_with[e.path, found_ext[]]] {
        expr own_path = cat[[e.path]]; // Entry.path is the walk's own buffer
        mut v         = G_found[0];
        match v.push[own_path] {
            Ok[n] => {},
            Err[x] => { panic["harness: out of memory"]; },
        };
        set G_found[0] = v;
    };
    return walk::Action.Continue;
}

// the files under dir (recursively, dot directories left out) whose names end
// in ext, sorted bytewise
func files[d: str, ext: str] return[vector[str]] {
    set G_found[0] = vector_new[str][heap::default_allocator[]];
    @unsafe {
        set G_fext_p = bitcast[ext.data, i64];
    };
    set G_fext_n = ext.len as i64;
    match walk::walk[d, visit] {
        Ok[n] => {},
        Err[e] => { io::eprint[["harness: cannot walk ", d, "\n"]]; },
    };
    mut v = G_found[0];
    sort[v];
    return v;
}

// v sorted bytewise, in place (insertion sort: the lists are short)
func sort[v: vector[str]] {
    mut i: i64 = 1;
    limit[i < v.count[]][i += 1] {
        expr x     = v.get[i];
        mut j: i64 = i - 1;
        limit[j >= 0 && strings::compare[v.get[j], x] > 0][j -= 1] {
            v.put[j + 1, v.get[j]];
        };
        v.put[j + 1, x];
    };
}

// the lines of s, without their newlines (a last line without one counts)
func lines[s: str] return[vector[str]] {
    mut v       = vector_new[str][heap::default_allocator[]];
    mut ls: i64 = 0;
    expr n      = s.len as i64;
    limit[ls < n] {
        mut le: i64 = ls;
        limit[le < n && s[le] != 10 as u8][le += 1] {};
        match v.push[cat[[s[ls until le] as str]]] {
            Ok[x] => {},
            Err[e] => { panic["harness: out of memory"]; },
        };
        set ls = le + 1;
    };
    return v;
}

// the items, each followed by a newline
func join_lines[v: vector[str]] return[str] {
    mut b = text::builder_new[heap::default_allocator[]];
    over[i = 0 until v.count[]] {
        match b.append[v.get[i]] {
            Ok[x] => {},
            Err[e] => { panic["harness: out of memory"]; },
        };
        match b.append["\n"] {
            Ok[x] => {},
            Err[e] => { panic["harness: out of memory"]; },
        };
    };
    match b.to_owned[] {
        Ok[r] => { return r; },
        Err[e] => {},
    };
    return "";
}

// how many times needle occurs in s (not overlapping)
func count_of[s: str, needle: str] return[i64] {
    if[needle.len == 0] {
        return 0;
    };
    mut k: i64  = 0;
    mut at: i64 = 0;
    expr n      = s.len as i64;
    limit[at < n] {
        expr f = strings::find[s[at until n] as str, needle];
        if[f < 0] {
            break;
        };
        set k += 1;
        set at = at + f + needle.len as i64;
    };
    return k;
}

// does some part of s match the shell pattern pat ('*', '?', '[0-9]', ...)?
// (the whole of s is matched against *pat*, so '*' also crosses lines)
func glob_in[s: str, pat: str] return[bool] {
    return path::fnmatch[cat[["*", pat, "*"]], s, 0];
}

// does some line of s start with prefix?
func has_line[s: str, prefix: str] return[bool] {
    expr ls = lines[s];
    over[i = 0 until ls.count[]] {
        if[strings::starts_with[ls.get[i], prefix]] {
            return true;
        };
    };
    return false;
}

// ---- directives ---------------------------------------------------------------

/*
 * "pfx key: value" lines, e.g. with pfx = "// ":
 *
 *   // flags: --test
 *   // expect-out: hello
 *   // expect-out: world
 *
 * Every line of the text that starts with pfx and has a ':' after a key of
 * letters, digits, '-' and '_' counts (the key must start the line's text).
 */
store Directives {
    mut keys: vector[str];
    mut vals: vector[str];

    // the first value of key, "" when there is none
    op get[self: Directives, key: str] return[str] {
        over[i = 0 until self.keys.count[]] {
            if[strings::equal[self.keys.get[i], key]] {
                return self.vals.get[i];
            };
        };
        return "";
    }

    op has[self: Directives, key: str] return[bool] {
        over[i = 0 until self.keys.count[]] {
            if[strings::equal[self.keys.get[i], key]] {
                return true;
            };
        };
        return false;
    }

    // every value of key, in order
    op all[self: Directives, key: str] return[vector[str]] {
        mut v = vector_new[str][heap::default_allocator[]];
        over[i = 0 until self.keys.count[]] {
            if[strings::equal[self.keys.get[i], key]] {
                match v.push[self.vals.get[i]] {
                    Ok[n] => {},
                    Err[e] => { panic["harness: out of memory"]; },
                };
            };
        };
        return v;
    }

    // key's first value as an integer; dflt when absent; a bad number fails
    op int[self: Directives, key: str, dflt: i64] return[i64] {
        if[!self.has[key]] {
            return dflt;
        };
        match strings::parse_i64[self.get[key]] {
            Ok[v] => { return v; },
            Err[e] => { test::fail[cat[["directive ", key, ": not a number: ", self.get[key]]]]; },
        };
        return dflt;
    }

    op count[self: Directives] return[i64] {
        return self.keys.count[];
    }
}

func key_byte[c: u8] return[bool] {
    return strings::is_alnum[c] || c == 45 as u8 || c == 95 as u8;
}

func directives[t: str, pfx: str] return[Directives] {
    mut d = Directives[
        keys = vector_new[str][heap::default_allocator[]],
        vals = vector_new[str][heap::default_allocator[]],
    ];
    mut ls: i64 = 0;
    expr n      = t.len as i64;
    limit[ls < n] {
        mut le: i64 = ls;
        limit[le < n && t[le] != 10 as u8][le += 1] {};
        expr line = t[ls until le] as str;
        if[strings::starts_with[line, pfx]] {
            expr rest  = line[pfx.len as i64 until line.len as i64] as str;
            mut k: i64 = 0;
            limit[k < rest.len as i64 && key_byte[rest[k]]][k += 1] {};
            if[k > 0 && k < rest.len as i64 && rest[k] == 58 as u8] {
                expr key = rest[0 until k] as str;
                expr val = strings::trim[rest[k + 1 until rest.len as i64] as str];
                match d.keys.push[key] {
                    Ok[x] => {},
                    Err[e] => { panic["harness: out of memory"]; },
                };
                match d.vals.push[val] {
                    Ok[x] => {},
                    Err[e] => { panic["harness: out of memory"]; },
                };
            };
        };
        set ls = le + 1;
    };
    return d;
}

// ---- running commands ---------------------------------------------------------

// what a command did: code is its exit code, or -1 when it did not start or a
// signal ended it (then why says so)
store Run {
    code: i64;
    out:  str;
    err:  str;
    why:  str;
}

mut G_seq: i64 = 0;

// a scratch path unique to this process: <tmp>/sigma-harness.<pid>.<n><suffix>
func scratch[suffix: str] return[str] {
    mut pid: i64 = 0;
    set pid      = calls::sys_getpid[];
    set G_seq += 1;
    mut base = env::get["TMPDIR"];
    if[base.len == 0] {
        set base = "/tmp";
    };
    return cat[[base, "/sigma-harness.", itoa[pid], ".", itoa[G_seq], suffix]];
}

func rm[p: str] {
    match dir::remove_file[p] {
        Ok[n] => {},
        Err[e] => {},
    };
}

// run c to the end with stdout and stderr captured (c's own redirects of
// them are replaced); resets c
func run[c: cmd::Cmd] return[own Run] {
    // the program under test never draws progress into the captured
    // output, with or without a renderer above (a test that wants one sets
    // its own environment with cmd::new_with)
    if[c.env_put.len == 0] {
        set c.env_put = cat[[progress::child_env[], "SIGMA_PROGRESS_FD=-\n"]];
    };
    expr po = scratch[".out"];
    expr pe = scratch[".err"];
    c.stdout[po];
    c.stderr[pe];
    mut code: i64 = 0 - 1;
    mut why: str  = "";
    match c.status[] {
        Ok[k] => { set code = k; },
        Err[e] => { set why = cmd::describe[e]; },
    };
    c.reset[];
    expr r = Run[code = code, out = read_or_empty[po], err = read_or_empty[pe], why = why];
    rm[po];
    rm[pe];
    return r;
}

// a Cmd that runs with these extra environment variables ("NAME=value"
// each): it starts as `env NAME=value ...`; add the program and its arguments
func env_cmd[vars: noescape slice[str]] return[cmd::Cmd] {
    mut c = cmd::new_with[suite_env[]];
    c.arg["env"];
    over[i = 0 until vars.len] {
        c.arg[cat[[vars[i]]]];
    };
    return c;
}

// s with every `from` replaced by `to`
func subst[s: str, from: str, to: str] return[str] {
    if[from.len == 0] {
        return cat[[s]];
    };
    mut b       = text::builder_new[heap::default_allocator[]];
    mut at: i64 = 0;
    expr n      = s.len as i64;
    limit[at <= n] {
        expr f = strings::find[s[at until n] as str, from];
        if[f < 0] {
            match b.append[s[at until n] as str] {
                Ok[x] => {},
                Err[e] => { panic["harness: out of memory"]; },
            };
            break;
        };
        match b.append[s[at until at + f] as str] {
            Ok[x] => {},
            Err[e] => { panic["harness: out of memory"]; },
        };
        match b.append[to] {
            Ok[x] => {},
            Err[e] => { panic["harness: out of memory"]; },
        };
        set at = at + f + from.len as i64;
    };
    match b.to_owned[] {
        Ok[r] => { return r; },
        Err[e] => {},
    };
    return "";
}

// start c in the background with stdout and stderr into files (the paths
// out and err); its pid, or -1. Stop it with stop[pid].
func spawn[c: cmd::Cmd, out: str, err: str] return[i64] {
    c.stdout[out];
    c.stderr[err];
    mut pid: i64 = 0 - 1;
    match c.spawn[] {
        Ok[p] => { set pid = p; },
        Err[e] => { test::fail[cat[["cannot start ", c.get[0], ": ", cmd::describe[e]]]]; },
    };
    c.reset[];
    return pid;
}

// SIGTERM the process and wait for it
func stop[pid: i64] {
    if[pid <= 0] {
        return;
    };
    calls::sys_kill[pid, 15];
    match cmd::wait[pid] {
        Ok[x] => {},
        Err[e] => {},
    };
}

// run with input as the child's stdin
func run_input[c: cmd::Cmd, input: str] return[own Run] {
    expr pi = scratch[".in"];
    write[pi, input];
    c.stdin[pi];
    expr r = run[c];
    rm[pi];
    return r;
}

// ---- comparing ----------------------------------------------------------------

// s with control bytes shown as escapes, for one report line
func show[s: str] return[str] {
    mut b = text::builder_new[heap::default_allocator[]];
    mut one: array[u8, 1];
    over[i = 0 until s.len] {
        expr c         = s[i] as i64;
        mut piece: str = "";
        if[c == 9] { set piece = "\\t"; }
        elif[c == 13] { set piece = "\\r"; }
        elif[c == 92] { set piece = "\\\\"; }
        elif[c < 32 || c == 127] { set piece = "\\x??"; }
        else {
            set one[0] = s[i];
            set piece  = one[0 until 1] as str;
        };
        match b.append[piece] {
            Ok[x] => {},
            Err[e] => { panic["harness: out of memory"]; },
        };
    };
    match b.to_owned[] {
        Ok[r] => { return r; },
        Err[e] => {},
    };
    return "";
}

// got must equal want; on a difference the case fails with the first
// differing line of both (1-based) and up to 2 lines before it
func eq_text[what: str, got: str, want: str] {
    if[strings::equal[got, want]] {
        return;
    };
    // find the first differing line
    mut i: i64    = 0;
    mut line: i64 = 1;
    mut ls: i64   = 0; // start of the current line
    expr gn       = got.len as i64;
    expr wn       = want.len as i64;
    limit[i < gn && i < wn && got[i] == want[i]][i += 1] {
        if[got[i] == 10 as u8] {
            set line += 1;
            set ls = i + 1;
        };
    };
    mut ge: i64 = ls;
    limit[ge < gn && got[ge] != 10 as u8][ge += 1] {};
    mut we: i64 = ls;
    limit[we < wn && want[we] != 10 as u8][we += 1] {};
    test::fail[cat[[what, ": differs at line ", itoa[line]]]];
    if[ls >= wn] {
        io::print["    want: <end>\n"];
    } else {
        io::print["    want: ", show[want[ls until we] as str], "\n"];
    };
    if[ls >= gn] {
        io::print["    got:  <end>\n"];
    } else {
        io::print["    got:  ", show[got[ls until ge] as str], "\n"];
    };
}

// got must equal the file p; with --bless p is (re)written with got instead
func golden[p: str, got: str] {
    if[G_bless] {
        if[!exists[p] || !strings::equal[read_or_empty[p], got]] {
            write[p, got];
            io::print["  blessed ", p, "\n"];
        };
        return;
    };
    if[!exists[p]] {
        test::fail[cat[["no golden file ", p, " (run with --bless to create it)"]]];
        return;
    };
    eq_text[p, got, read[p]];
}

// ---- per-case temporary directories --------------------------------------------

mut G_tmp_p: i64 = 0;
mut G_tmp_n: i64 = 0;

func drop_tmp[] {
    if[G_tmp_n > 0] {
        @unsafe {
            expr p = view[bitcast[G_tmp_p, ptr[u8]], G_tmp_n] as str;
            match dir::remove_dir_all[p] {
                Ok[n] => {},
                Err[e] => {},
            };
        };
        set G_tmp_n = 0;
    };
}

// a fresh, empty directory for the running case, removed when the case ends
func tmpdir[] return[str] {
    expr p = scratch[".d"];
    mkdirs[p];
    drop_tmp[]; // one per case
    @unsafe {
        set G_tmp_p = bitcast[p.data, i64];
    };
    set G_tmp_n = p.len as i64;
    test::cleanup[drop_tmp];
    return p;
}
