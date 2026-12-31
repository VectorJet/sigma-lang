/*
 * std/test — the test harness behind `@test["name"] { ... }` and `sigc test`.
 *
 * In a test build (sigc test, or sigc --test) the compiler turns every
 * `@test["name", opts] { body }` item into a private function and generates
 * a main that registers each one with item[] and returns finish[]:
 *
 *   func main[] return[i64] {
 *       eval test::begin[];
 *       eval test::item["parse empty", __sigma_test_0, 0, "", 0, 0];
 *       ...
 *       return test::finish[];
 *   }
 *
 * Options: skip = "why" (SKIP, not run), should_fail (passes only when a check
 * fails), timeout = MS (own process, killed after MS ms), targets = [amd64]
 * (other targets: not compiled, SKIP).
 *
 * Inside a test, check / eq / fail record a failure and the test keeps going
 * (Go's t.Error); a failing test does not stop the others.
 *
 *   run["sub", f]        a subtest named "parent/sub"; its failure fails the parent
 *   table["n", k, f]     f[0] .. f[k-1], each a subtest "parent/n/i"
 *   cleanup[f]           run f after the current test (last registered first)
 *   skip["why"]          the rest of the checks still run but the test reports SKIP
 *
 * External tests (Go's _test.go): a file foo_test.sig that does use[foo] and
 * defines func test_xxx[] { } is a test root of its own; sigc --test on it
 * registers every test_* function, and test_setup[] / test_teardown[], when
 * defined, run before the first and after the last test. Arguments:
 *
 *   --filter S   run only the tests whose name contains S; S = "a/b/c"
 *                matches level by level (Go's -run): the test name must
 *                contain a, its subtests b, theirs c; deeper levels all run
 *   -j N         run up to N tests at once, each in its own process (a crash
 *                fails that test only); output is still printed in order
 *   --list       print the names, run nothing
 *   -q           print failures and the summary only
 *
 *   --bench      also run the benchmarks
 *   --benchtime MS   how long each benchmark runs (default 200; 0 runs it once)
 *
 * Benchmarks: `@bench["name"] { body }` items (and func bench_xxx[] in an
 * external test root) are timed by calling the body repeatedly, doubling the
 * count until it runs for --benchtime; the report is iterations and ns/op,
 * plus MB/s when the body called bytes[n] (bytes processed per call).
 *
 * A custom harness (Rust's harness = false): a test root that defines
 * func test_harness[] return[i64] gets the cases collected instead of run;
 * it walks them with count / name / is_bench / skip_reason / should_fail /
 * timeout / run_case and returns its
 * exit code (finish[] gives the standard summary).
 *
 * The exit code is 0 when every selected test passed, 1 otherwise.
 */

use[std::io];
use[std::core::strings];
use[std::process::args];
use[std::time];
use[std::platform::syscall::calls];
use[std::process::env];
use[std::process::progress];
use[std::collections::text];

mut G_t0: i64           = 0; // ms at begin (the receipt's clock)
mut G_run: i64          = 0; // tests run
mut G_failed: i64       = 0; // tests that failed
mut G_skipped: i64      = 0; // tests filtered out
mut G_cur_fail: i64     = 0; // failures recorded in the running test
mut G_list: bool        = false;
mut G_quiet: bool       = false;
mut G_filter: str       = "";
mut G_skipped_cur: bool = false;
mut G_depth: i64        = 0; // 0 in a test body, 1 in its subtests, ...
// for a harness's closing paragraph (std::build::summary)
const FAIL_MAX: i64    = 64;
mut G_cached: i64      = 0;  // cases whose result came from a cache
mut G_cached_cur: bool = false;
mut G_slow_ms: i64     = 0;  // the slowest case
mut G_slowp: i64       = 0;  // its name: address and length, as G_pnptr keeps one
mut G_slown: i64       = 0;
mut G_failp: array[i64, 64]; // the failed cases, the first FAIL_MAX
mut G_failn: array[i64, 64];
mut G_nfails: i64  = 0;
mut G_ignored: i64 = 0;       // @test[.., skip = ".."] items not run
// the running item's options (@test[.., should_fail, timeout = MS])
mut G_cur_flags: i64 = 0;     // FLAG_SHOULD_FAIL
mut G_cur_tmo: i64   = 0;     // ms, 0 for none
mut G_mute: bool     = false; // should_fail: failures are expected, not printed

const FLAG_SHOULD_FAIL: i64 = 1;

// --filter split at '/': part i is G_filter[G_fpos[i] until G_fpos[i] + G_flen[i]]
mut G_fpos: array[i64, 16];
mut G_flen: array[i64, 16];
mut G_nparts: i64 = 0;

// the full name of the running test: "case/sub/sub"
mut G_name: array[u8, 512];
mut G_nlen: i64 = 0;

// cleanups of the running test, run last-first when it ends
mut G_clean: array[func[] return[void], 32];
mut G_nclean: i64 = 0;

func cur_name[] return[str] {
    @unsafe {
        return view[bitcast[addr[G_name], ptr[u8]], G_nlen] as str;
    };
}

// append "/" (when not at the root) and s to the running name; the old length
func push_name[s: str] return[i64] {
    expr old = G_nlen;
    if[G_nlen > 0 && G_nlen < 511] {
        set G_name[G_nlen] = 47 as u8;
        set G_nlen += 1;
    };
    mut i: i64 = 0;
    limit[i < s.len as i64 && G_nlen < 512][i += 1] {
        set G_name[G_nlen] = s[i];
        set G_nlen += 1;
    };
    return old;
}

func push_int[v: i64] return[i64] {
    mut digits: array[u8, 24];
    mut n: i64 = 0;
    mut x      = v;
    if[x == 0] {
        set digits[0] = 48 as u8;
        set n         = 1;
    };
    limit[x > 0 && n < 24][x = x / 10] {
        set digits[n] = (48 + x % 10) as u8;
        set n += 1;
    };
    expr old = G_nlen;
    if[G_nlen > 0 && G_nlen < 511] {
        set G_name[G_nlen] = 47 as u8;
        set G_nlen += 1;
    };
    limit[n > 0 && G_nlen < 512][n -= 1] {
        set G_name[G_nlen] = digits[n - 1];
        set G_nlen += 1;
    };
    return old;
}

func run_cleanups[] {
    limit[G_nclean > 0] {
        set G_nclean -= 1;
        expr f = G_clean[G_nclean];
        f[];
    };
}

// register f to run when the current test ends (Go's t.Cleanup)
func cleanup[f: func[] return[void]] {
    if[G_nclean < 32] {
        set G_clean[G_nclean] = f;
        set G_nclean += 1;
    };
}

// mark the running test skipped
func skip[why: str] {
    set G_skipped_cur = true;
    io::print["  skip: ", why, "\n"];
}

// a subtest of the running test: reported under parent/name; a failure in
// it is a failure of the parent too
func run[name: str, body: func[] return[void]] {
    if[!part_matches[G_depth + 1, name]] {
        return;
    };
    set G_depth += 1;
    expr old    = push_name[name];
    expr before = G_cur_fail;
    body[];
    if[G_cur_fail != before] {
        io::print["  --- FAIL ", cur_name[], "\n"];
    } elif[!G_quiet] {
        io::print["  --- ok   ", cur_name[], "\n"];
    };
    set G_nlen = old;
    set G_depth -= 1;
}

// table-driven tests: body[i] for i in 0..n as subtests name/i
func table[name: str, n: i64, body: func[i64] return[void]] {
    if[!part_matches[G_depth + 1, name]] {
        return;
    };
    expr old   = push_name[name];
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        expr o2  = push_int[i];
        expr seg = last_segment[];
        if[!part_matches[G_depth + 2, seg]] {
            set G_nlen = o2;
            continue;
        };
        expr before = G_cur_fail;
        set G_depth += 2;
        body[i];
        set G_depth -= 2;
        if[G_cur_fail != before] {
            io::print["  --- FAIL ", cur_name[], "\n"];
        };
        set G_nlen = o2;
    };
    set G_nlen = old;
}

mut G_bench: bool    = false;
mut G_benchtime: i64 = 200;
mut G_bytes: i64     = 0;

// collected cases (custom harness)
mut G_collect: bool = false;
// names are the generated main's string literals, kept as address + length
mut G_nptr: array[i64, 1024];
mut G_nlens: array[i64, 1024];
mut G_fns: array[func[] return[void], 1024];
mut G_kinds: array[i64, 1024];
mut G_skptr: array[i64, 1024];
mut G_sklen: array[i64, 1024];
mut G_flags: array[i64, 1024];
mut G_tmos: array[i64, 1024];
mut G_ncases: i64 = 0;

// collect the cases for a custom harness instead of running them
func collect[] {
    set G_collect = true;
}

func count[] return[i64] {
    return G_ncases;
}

func name[i: i64] return[str] {
    @unsafe {
        return view[bitcast[G_nptr[i], ptr[u8]], G_nlens[i]] as str;
    };
}

func is_bench[i: i64] return[bool] {
    return G_kinds[i] == 1;
}

// case i's skip = ".." reason, "" when it runs
func skip_reason[i: i64] return[str] {
    @unsafe {
        return view[bitcast[G_skptr[i], ptr[u8]], G_sklen[i]] as str;
    };
}

func should_fail[i: i64] return[bool] {
    return (G_flags[i] & FLAG_SHOULD_FAIL) != 0;
}

// case i's timeout in ms, 0 for none
func timeout[i: i64] return[i64] {
    return G_tmos[i];
}

// run collected case i the standard way (filter, report, counts)
func run_case[i: i64] {
    expr was      = G_collect;
    set G_collect = false;
    item[name[i], G_fns[i], G_kinds[i], skip_reason[i], G_flags[i], G_tmos[i]];
    set G_collect = was;
}

func remember[name: str, body: func[] return[void], kind: i64, why: str, flags: i64, tmo: i64] return[bool] {
    if[!G_collect] {
        return false;
    };
    if[G_ncases < 1024] {
        @unsafe {
            set G_nptr[G_ncases]  = bitcast[name.data, i64];
            set G_skptr[G_ncases] = bitcast[why.data, i64];
        };
        set G_nlens[G_ncases] = name.len as i64;
        set G_sklen[G_ncases] = why.len as i64;
        set G_fns[G_ncases]   = body;
        set G_kinds[G_ncases] = kind;
        set G_flags[G_ncases] = flags;
        set G_tmos[G_ncases]  = tmo;
        set G_ncases += 1;
    };
    return true;
}

// the body of an item that is not built for this target
func nop[] {}

func nop_arg[a: str] {}

/*
 * dynamic cases (std::test::harness): a case whose body takes an argument,
 * e.g. one case per fixture file. The case runs at once (or is started, with
 * -j or a timeout), so the trampoline's argument is the one just given.
 */
mut G_argf: array[func[str] return[void], 1] = [nop_arg];
// the argument, kept as address + length: it outlives the running case
mut G_argp: i64 = 0;
mut G_argn: i64 = 0;

func arg_tramp[] {
    expr f = G_argf[0];
    @unsafe {
        f[view[bitcast[G_argp, ptr[u8]], G_argn] as str];
    };
}

// the case `name`: body[arg]; tmo > 0 = in its own process, killed after tmo ms
func case_arg[name: str, body: func[str] return[void], arg: str, tmo: i64] {
    set G_argf[0] = body;
    @unsafe {
        set G_argp = bitcast[arg.data, i64];
    };
    set G_argn    = arg.len as i64;
    expr was      = G_collect;
    set G_collect = false; // dynamic cases are never collected
    item[name, arg_tramp, 0, "", 0, tmo];
    set G_collect = was;
}

// a dynamic case reported as SKIP name (why)
func case_skip[name: str, why: str] {
    item[name, nop, 0, why, 0, 0];
}

// run up to n cases at once (what -j N sets); n <= 1 runs them here
func set_jobs[n: i64] {
    if[n > 1] {
        set G_jobs = n;
    } else {
        set G_jobs = 1;
    };
}

func set_quiet[on: bool] {
    set G_quiet = on;
}

// the counts so far (finish[] prints them): cases that passed, failed, and
// were skipped by an option (ignored)
func passed[] return[i64] {
    return G_run - G_failed;
}

func failed[] return[i64] {
    return G_failed;
}

func ignored[] return[i64] {
    return G_ignored;
}

// the running case did no work: its result is one a cache kept
func from_cache[] {
    set G_cached_cur = true;
}

func cached[] return[i64] {
    return G_cached;
}

// the i-th failed case's name; the first failed_named[] of them are kept
func failed_name[i: i64] return[str] {
    @unsafe {
        return view[bitcast[G_failp[i], ptr[u8]], G_failn[i]] as str;
    };
}

func failed_named[] return[i64] {
    return G_nfails;
}

// the case that took longest, "" before any has run, and its time
func slowest[] return[str] {
    if[G_slown == 0] {
        return "";
    };
    @unsafe {
        return view[bitcast[G_slowp, ptr[u8]], G_slown] as str;
    };
}

func slowest_ms[] return[i64] {
    return G_slow_ms;
}

// a case has ended: count a failure under its name, keep the longest time.
// Case names outlive the run (literals, or a harness's own copies).
func ended[name: str, bad: bool, ms: i64] {
    if[bad] {
        set G_failed += 1;
        if[G_nfails < FAIL_MAX] {
            @unsafe {
                set G_failp[G_nfails] = bitcast[name.data, i64];
            };
            set G_failn[G_nfails] = name.len as i64;
            set G_nfails += 1;
        };
    };
    if[ms > G_slow_ms] {
        set G_slow_ms = ms;
        @unsafe {
            set G_slowp = bitcast[name.data, i64];
        };
        set G_slown = name.len as i64;
    };
}

// failures recorded so far in the running case
func failures[] return[i64] {
    return G_cur_fail;
}

// the running case's full name ("case/sub")
func current[] return[str] {
    return cur_name[];
}

// is -q on (print failures and the summary only)?
func quiet[] return[bool] {
    return G_quiet;
}

/*
 * one @test[...] / @bench[...] item: the generated main's call.
 * kind 0 = test, 1 = bench; why != "" = skip = "why" (reported, not run);
 * flags & FLAG_SHOULD_FAIL = passes only when the body records a failure;
 * tmo > 0 = run in its own process, killed after tmo ms.
 */
func item[name: str, body: func[] return[void], kind: i64, why: str, flags: i64, tmo: i64] {
    if[remember[name, body, kind, why, flags, tmo]] {
        return;
    };
    if[why.len > 0] {
        if[!selected[name]] {
            set G_skipped += 1;
            return;
        };
        if[G_list] {
            io::print[name, " (ignored)\n"];
            return;
        };
        if[kind == 1 && !G_bench] {
            return;
        };
        wait_all[]; // keep the output in order
        set G_ignored += 1;
        io::print["SKIP ", name, " (", why, ")\n"];
        return;
    };
    if[kind == 1] {
        bench_case[name, body];
        return;
    };
    set G_cur_flags = flags;
    set G_cur_tmo   = tmo;
    case[name, body];
    set G_cur_flags = 0;
    set G_cur_tmo   = 0;
}

// bytes processed by one call of the running benchmark (for MB/s)
func bytes[n: i64] {
    set G_bytes = n;
}

// a benchmark: run only with --bench
func bench_case[name: str, body: func[] return[void]] {
    if[remember[name, body, 1, "", 0, 0]] {
        return;
    };
    if[!selected[name]] {
        set G_skipped += 1;
        return;
    };
    if[G_list] {
        io::print[name, " (bench)\n"];
        return;
    };
    if[!G_bench] {
        return;
    };
    wait_all[]; // benchmarks run alone
    set G_bytes    = 0;
    set G_cur_fail = 0;
    if[G_benchtime <= 0] {
        body[];
        io::print["bench ", name, ": 1 iters\n"];
        return;
    };
    expr target = G_benchtime * 1000000;
    mut n: i64  = 1;
    mut dt: i64 = 0;
    limit {
        expr t0    = time::nanos[];
        mut i: i64 = 0;
        limit[i < n][i += 1] {
            body[];
        };
        set dt = time::nanos[] - t0;
        if[dt >= target || n >= 1000000000] {
            break;
        };
        set n = n * 2;
    };
    io::print["bench ", name, ": ", n, " iters, ", dt / n, " ns/op"];
    if[G_bytes > 0 && dt > 0] {
        io::print[", ", G_bytes * n * 1000 / dt, " MB/s"];
    };
    io::print["\n"];
    if[G_cur_fail != 0] {
        set G_failed += 1;
        io::print["FAIL ", name, "\n"];
    };
}

func time_ms[] return[i64] {
    return time::nanos[] / 1000000;
}

func cat_s[parts: noescape slice[str]] return[str] {
    match text::join[parts, ""] {
        Ok[s] => { return s as str; },
        Err[e] => { return ""; },
    };
    return "";
}

func int_s[v: i64] return[str] {
    mut b: array[u8, 24];
    expr n = strings::write_i64[b[0 until 24], v];
    return cat_s[[b[0 until n] as str]];
}

// m:ss
func clock_s[ms: i64] return[str] {
    expr s = ms / 1000;
    mut z  = "";
    if[s % 60 < 10] {
        set z = "0";
    };
    return cat_s[[int_s[s / 60], ":", z, int_s[s % 60]]];
}

// read the harness arguments; called once by the generated main
func begin[] {
    set G_bench = args::has["--bench"];
    expr bt     = args::find["--benchtime", 1];
    if[bt > 0] {
        match strings::parse_i64[args::get[bt + 1]] {
            Ok[v] => { set G_benchtime = v; },
            Err[e] => {},
        };
    };
    set G_list  = args::has["--list"];
    set G_quiet = args::has["-q"];
    set G_t0    = time_ms[];
    if[!G_list] {
        // the footer sigc draws (std::process::progress); quiet without it
        progress::begin["sigc test", "tests", 0];
    };
    expr fi = args::find["--filter", 1];
    if[fi > 0] {
        set G_filter = args::get[fi + 1];
        split_filter[];
    };
    expr ji = args::find["-j", 1];
    if[ji > 0] {
        match strings::parse_i64[args::get[ji + 1]] {
            Ok[v] => {
                if[v > 1] {
                    set G_jobs = v;
                };
            },
            Err[e] => {},
        };
    };
}

func split_filter[] {
    set G_nparts   = 0;
    mut start: i64 = 0;
    mut i: i64     = 0;
    expr n         = G_filter.len as i64;
    limit[i <= n && G_nparts < 16][i += 1] {
        if[i == n || G_filter[i] == 47 as u8] {
            set G_fpos[G_nparts] = start;
            set G_flen[G_nparts] = i - start;
            set G_nparts += 1;
            set start = i + 1;
        };
    };
}

// does a name at this level (0 = the test, 1 = its subtests, ...) pass
// the filter part for that level?
func part_matches[level: i64, name: str] return[bool] {
    if[level >= G_nparts] {
        return true;
    };
    expr p = G_filter[G_fpos[level] until G_fpos[level] + G_flen[level]];
    return strings::contains[name, p as str];
}

// the last "/"-separated segment of the running name
func last_segment[] return[str] {
    expr full = cur_name[];
    expr k    = strings::rfind_byte[full, 47 as u8];
    if[k < 0] {
        return full;
    };
    return full[k + 1 until full.len as i64] as str;
}

// does this test's name pass the filter?
func selected[name: str] return[bool] {
    if[G_nparts == 0] {
        return true;
    };
    return part_matches[0, name];
}

/*
 * ---- -j N: one process per test ---------------------------------------------
 *
 * The child writes into a memfd (no pipe to fill up while the parent waits)
 * and exits 0 (ok), 78 (failed) or 77 (skipped); any other exit (a runtime
 * error) or a signal is a crash. The parent prints each child's output in registration order.
 */

mut G_jobs: i64     = 1;
mut G_pn: i64       = 0; // children started
mut G_pprint: i64   = 0; // next child whose output is printed
mut G_prunning: i64 = 0;
mut G_ppid: array[i64, 1024];
mut G_pfd: array[i64, 1024];
mut G_pst: array[i64, 1024]; // wait status; -1 while running
mut G_pnptr: array[i64, 1024];
mut G_pnlen: array[i64, 1024];
mut G_pms: array[i64, 1024];  // when it started, then how long it ran (ms)
mut G_ptmo: array[i64, 1024]; // the child's timeout (ms), for the report

func pname[i: i64] return[str] {
    @unsafe {
        return view[bitcast[G_pnptr[i], ptr[u8]], G_pnlen[i]] as str;
    };
}

/*
 * A client of the gates.sh job pool (SIGMA_JOBSERVER, a FIFO of one byte per
 * free CPU), like sigc test: the first child runs on the CPU this process
 * already holds; each one beyond it needs a byte, given back when a child
 * ends. Without the variable -j alone decides, as before.
 */
mut G_jsfd: i64   = 0 - 2; // -2 = not opened yet, -1 = no pool
mut G_jsheld: i64 = 0;

func js_fd[] return[i64] {
    if[G_jsfd == 0 - 2] {
        set G_jsfd = 0 - 1;
        expr p     = env::get["SIGMA_JOBSERVER"];
        if[p.len > 0] {
            @unsafe {
                // the value is a view into envp, so NUL-terminated
                expr fd = calls::sys_openat[0 - 100, bitcast[p.data, i64], 2 | 2048, 0]; // O_RDWR | O_NONBLOCK
                if[fd >= 0] {
                    set G_jsfd = fd;
                };
            };
        };
    };
    return G_jsfd;
}

// a pool of its own for a run capped at n CPUs, unless one is set already:
// a pipe holding a byte for each slot beyond this process's own. Children
// find it through SIGMA_JOBSERVER; the result is its path ("" without one)
func open_pool[n: i64] return[str] {
    expr p = env::get["SIGMA_JOBSERVER"];
    if[p.len > 0] {
        return p;
    };
    mut fds: array[i32, 2];
    mut ok: bool = false;
    @unsafe {
        set ok = calls::sys_pipe2[bitcast[addr[fds[0]], i64], 0] == 0;
    };
    if[!ok] {
        return "";
    };
    // openat takes the bytes: the path ends in a NUL
    expr path = cat_s[["/proc/", int_s[calls::sys_getpid[]], "/fd/", int_s[fds[1] as i64], "\0"]];
    if[path.len == 0] {
        return "";
    };
    mut b: array[u8, 1] = [43];
    over[i = 1 until n] {
        @unsafe {
            calls::sys_write[fds[1] as i64, bitcast[addr[b[0]], i64], 1];
        };
    };
    @unsafe {
        expr fd = calls::sys_openat[0 - 100, bitcast[path.data, i64], 2 | 2048, 0]; // O_RDWR | O_NONBLOCK
        if[fd < 0] {
            return "";
        };
        set G_jsfd = fd;
    };
    return path[0 until path.len - 1] as str;
}

// true when one more child may start now
func js_take[] return[bool] {
    expr fd = js_fd[];
    if[fd < 0] {
        return true;
    };
    mut b: array[u8, 8];
    mut n: i64 = 0;
    @unsafe {
        set n = calls::sys_read[fd, bitcast[addr[b[0]], i64], 1];
    };
    if[n == 1] {
        set G_jsheld += 1;
        return true;
    };
    return false;
}

// hand bytes back while more are held than the running children need
func js_settle[] {
    mut b: array[u8, 8];
    set b[0] = 43;
    limit[G_jsheld > 0 && G_jsheld >= G_prunning] {
        @unsafe {
            calls::sys_write[G_jsfd, bitcast[addr[b[0]], i64], 1];
        };
        set G_jsheld -= 1;
    };
}

/*
 * Memory admission under a limit: gates.sh exports SIGMA_MEMCG ("v1:DIR" or
 * "v2:DIR", the memory cgroup the run is confined to). One more child starts
 * only while the limit less what the group's processes hold (rss + swap;
 * page cache is given back) leaves SIGMA_JOB_MB (24) MB, so a container of
 * 64 MB runs the cases it can hold instead of losing them to the OOM killer.
 */
mut G_mcgbuf: array[u8, 4096];

// the file DIR/name of SIGMA_MEMCG into G_mcgbuf -> its length (-1: none)
func mcg_read[dir: str, name: str] return[i64] {
    mut path: array[u8, 512];
    if[(dir.len as i64) + (name.len as i64) + 2 > 512] {
        return 0 - 1;
    };
    mut i: i64 = 0;
    limit[i < (dir.len as i64)][i += 1] {
        set path[i] = dir[i];
    };
    set path[i] = 47;
    mut j: i64  = 0;
    limit[j < (name.len as i64)][j += 1] {
        set path[i + 1 + j] = name[j];
    };
    set path[i + 1 + j] = 0;
    mut fd: i64         = 0;
    @unsafe {
        set fd = calls::sys_openat[0 - 100, bitcast[addr[path[0]], i64], 0, 0];
    };
    if[fd < 0] {
        return 0 - 1;
    };
    mut n: i64 = 0;
    @unsafe {
        set n = calls::sys_read[fd, bitcast[addr[G_mcgbuf[0]], i64], 4095];
    };
    calls::sys_close[fd];
    return n;
}

// the number after key at a line start of G_mcgbuf[0, n) (key "" = the first number), or -1
func mcg_num[key: str, n: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < n] {
        mut hit    = true;
        mut k: i64 = 0;
        limit[k < (key.len as i64) && hit][k += 1] {
            if[i + k >= n || G_mcgbuf[i + k] != key[k]] {
                set hit = false;
            };
        };
        if[hit && (i == 0 || G_mcgbuf[i - 1] == 10)] {
            mut v: i64 = 0;
            mut q: i64 = i + (key.len as i64);
            mut any    = false;
            limit[q < n && G_mcgbuf[q] >= 48 && G_mcgbuf[q] <= 57][q += 1] {
                set v   = v * 10 + (G_mcgbuf[q] as i64 - 48);
                set any = true;
            };
            if[any] {
                return v;
            };
            return 0 - 1;
        };
        limit[i < n && G_mcgbuf[i] != 10][i += 1] {};
        set i += 1;
    };
    return 0 - 1;
}

// true when the memory left holds one more child (always without SIGMA_MEMCG)
func mem_room_ok[] return[bool] {
    expr cg = env::get["SIGMA_MEMCG"];
    if[(cg.len as i64) < 4] {
        return true;
    };
    mut need: i64 = 28;
    expr jm       = env::get["SIGMA_JOB_MB"];
    if[(jm.len as i64) > 0] {
        match strings::parse_i64[jm] {
            Ok[v] => { set need = v; },
            Err[e] => {},
        };
    };
    expr dir      = cg[3 until (cg.len as i64)] as str;
    mut lim: i64  = 0 - 1;
    mut used: i64 = 0 - 1;
    if[cg[0] == 118 && cg[1] == 49] {
        // v1
        set lim = mcg_num["", mcg_read[dir, "memory.limit_in_bytes"]];
        expr n  = mcg_read[dir, "memory.stat"];
        expr r  = mcg_num["total_rss ", n];
        expr w  = mcg_num["total_swap ", n];
        if[r >= 0] {
            set used = r;
            if[w > 0] {
                set used += w;
            };
        };
    } else {
        set lim  = mcg_num["", mcg_read[dir, "memory.max"]];
        set used = mcg_num["anon ", mcg_read[dir, "memory.stat"]];
        expr w   = mcg_num["", mcg_read[dir, "memory.swap.current"]];
        if[w > 0 && used >= 0] {
            set used += w;
        };
    };
    if[lim <= 0 || used < 0] {
        return true;
    };
    return (lim - used) / 1048576 >= need;
}

// wait for one child and print what is ready
func reap_one[] {
    mut st: array[i32, 2];
    mut pid: i64 = 0;
    @unsafe {
        set pid = calls::sys_wait4[0 - 1, bitcast[addr[st[0]], i64], 0, 0];
    };
    if[pid <= 0] {
        // nothing left to wait for: treat the running ones as crashed
        mut j: i64 = G_pprint;
        limit[j < G_pn][j += 1] {
            if[G_pst[j] < 0] {
                set G_pst[j] = 255 * 256;
                set G_pms[j] = 0;
            };
        };
        set G_prunning = 0;
        js_settle[];
    } else {
        mut j: i64 = 0;
        limit[j < G_pn][j += 1] {
            if[G_ppid[j] == pid && G_pst[j] < 0] {
                set G_pst[j] = st[0] as i64 & 65535;
                set G_pms[j] = time_ms[] - G_pms[j];
                set G_prunning -= 1;
                break;
            };
        };
    };
    js_settle[];
    print_ready[];
}

func print_ready[] {
    mut buf: array[u8, 4096];
    limit[G_pprint < G_pn && G_pst[G_pprint] >= 0][G_pprint += 1] {
        expr fd      = G_pfd[G_pprint];
        mut off: i64 = 0;
        limit {
            mut n: i64 = 0;
            @unsafe {
                set n = calls::sys_pread64[fd, bitcast[addr[buf[0]], i64], 4096, off];
            };
            if[n <= 0] {
                break;
            };
            @unsafe {
                calls::sys_write[1, bitcast[addr[buf[0]], i64], n];
            };
            set off += n;
        };
        calls::sys_close[fd];
        expr st   = G_pst[G_pprint];
        expr sig  = st & 127;
        expr code = (st >> 8) & 255;
        set G_run += 1;
        progress::stop[pname[G_pprint]];
        progress::count[G_run, 0];
        if[sig == 0 && code == 76] {
            set G_cached += 1;
        };
        ended[pname[G_pprint], sig != 0 || (code != 0 && code != 76 && code != 77), G_pms[G_pprint]];
        if[sig == 14 && G_ptmo[G_pprint] > 0] {
            io::print["FAIL ", pname[G_pprint], " (timed out after ", G_ptmo[G_pprint], " ms)\n"];
        } elif[sig != 0] {
            io::print["FAIL ", pname[G_pprint], " (killed by signal ", sig, ")\n"];
        } elif[code != 0 && code != 76 && code != 77 && code != 78] {
            io::print["FAIL ", pname[G_pprint], " (exit code ", code, ")\n"];
        };
    };
}

// run every started test to the end (before teardown, before finish)
func wait_all[] {
    limit[G_prunning > 0] {
        reap_one[];
    };
    print_ready[];
}

mut G_mfdname: array[u8, 8] = [116, 101, 115, 116, 0, 0, 0, 0];

func spawn[name: str, body: func[] return[void]] {
    // a free CPU (the shared pool) and, under a limit, the memory for one more
    limit[G_prunning >= G_jobs || (G_prunning > 0 && (!mem_room_ok[] || !js_take[]))] {
        reap_one[];
    };
    if[G_pn >= 1024] {
        wait_all[];
        set G_pn     = 0;
        set G_pprint = 0;
    };
    mut fd: i64 = 0;
    @unsafe {
        set fd = calls::sys_memfd_create[bitcast[addr[G_mfdname[0]], i64], 1];
    };
    mut pid: i64 = 0 - 1;
    if[fd >= 0] {
        set pid = calls::sys_clone[17, 0, 0, 0, 0]; // fork: SIGCHLD, no thread flags
    };
    if[pid == 0] {
        calls::sys_dup3[fd, 1, 0];
        calls::sys_dup3[fd, 2, 0];
        if[G_cur_tmo > 0] {
            // ITIMER_REAL: SIGALRM kills the child when the time is up
            mut itv: array[i64, 4];
            set itv[0] = 0;
            set itv[1] = 0;
            set itv[2] = G_cur_tmo / 1000;
            set itv[3] = (G_cur_tmo % 1000) * 1000;
            @unsafe {
                calls::sys_setitimer[0, bitcast[addr[itv[0]], i64], 0];
            };
        };
        run_one[name, body];
        mut code: i64 = 0;
        if[G_cur_fail != 0] {
            set code = 78;
        } elif[G_skipped_cur] {
            set code = 77;
        } elif[G_cached_cur] {
            set code = 76;
        };
        calls::sys_exit_group[code];
    };
    if[pid < 0] {
        // no process: run it here
        if[fd >= 0] {
            calls::sys_close[fd];
        };
        wait_all[];
        expr t0 = time_ms[];
        run_one[name, body];
        set G_run += 1;
        ended_here[name, t0];
        return;
    };
    set G_ppid[G_pn] = pid;
    set G_pfd[G_pn]  = fd;
    set G_pst[G_pn]  = 0 - 1;
    @unsafe {
        set G_pnptr[G_pn] = bitcast[name.data, i64];
    };
    set G_pnlen[G_pn] = name.len as i64;
    set G_ptmo[G_pn]  = G_cur_tmo;
    set G_pms[G_pn]   = time_ms[];
    progress::start[name];
    set G_pn += 1;
    set G_prunning += 1;
}

// run one registered test
func case[name: str, body: func[] return[void]] {
    if[remember[name, body, 0, "", G_cur_flags, G_cur_tmo]] {
        return;
    };
    if[!selected[name]] {
        set G_skipped += 1;
        return;
    };
    if[G_list] {
        io::print[name, "\n"];
        return;
    };
    if[G_jobs > 1 || G_cur_tmo > 0] {
        spawn[name, body];
        if[G_jobs <= 1] {
            wait_all[]; // a timeout alone: still one test at a time
        };
        return;
    };
    progress::start[name];
    expr t0 = time_ms[];
    run_one[name, body];
    progress::stop[name];
    set G_run += 1;
    progress::count[G_run, 0];
    ended_here[name, t0];
}

// the same for a case that ran in this process, started at t0
func ended_here[name: str, t0: i64] {
    if[G_cached_cur && G_cur_fail == 0] {
        set G_cached += 1;
    };
    ended[name, G_cur_fail != 0, time_ms[] - t0];
}

// run a test body here and print its result line (counts are the caller's)
func run_one[name: str, body: func[] return[void]] {
    set G_cur_fail    = 0;
    set G_skipped_cur = false;
    set G_cached_cur  = false;
    set G_nlen        = 0;
    push_name[name];
    expr sf    = (G_cur_flags & FLAG_SHOULD_FAIL) != 0;
    set G_mute = sf;
    body[];
    run_cleanups[];
    set G_mute = false;
    set G_nlen = 0;
    if[sf] {
        if[G_cur_fail == 0] {
            set G_cur_fail = 1;
            io::print["  failed: should_fail, but no check failed\n"];
        } else {
            set G_cur_fail = 0;
        };
    };
    if[G_cur_fail != 0] {
        io::print["FAIL ", name, "\n"];
    } elif[G_skipped_cur] {
        io::print["SKIP ", name, "\n"];
    } elif[!G_quiet && !progress::on[]] {
        // under the footer a pass is only counted
        io::print["ok   ", name, "\n"];
    };
}

// record a failure in the running test
func fail[msg: str] {
    set G_cur_fail += 1;
    if[G_mute] {
        return;
    };
    io::print["  failed: ", msg, "\n"];
}

func check[cond: bool, msg: str] {
    if[!cond] {
        fail[msg];
    };
}

func eq[got: i64, want: i64] {
    if[got != want] {
        set G_cur_fail += 1;
        if[G_mute] {
            return;
        };
        io::print["  failed: got ", got, ", want ", want, "\n"];
    };
}

func eq_str[got: str, want: str] {
    if[!strings::equal[got, want]] {
        set G_cur_fail += 1;
        if[G_mute] {
            return;
        };
        io::print["  failed: got \"", got, "\", want \"", want, "\"\n"];
    };
}

// the summary line and the exit code
func finish[] return[i64] {
    wait_all[];
    if[G_list] {
        return 0;
    };
    if[progress::on[]] {
        // the receipt sigc prints in place of the footer
        mut t = cat_s[["test {bar} ", int_s[G_run - G_failed], "/", int_s[G_run], " passed"]];
        if[G_failed > 0] {
            set t = cat_s[[t, " · ", int_s[G_failed], " failed"]];
        };
        if[G_ignored > 0] {
            set t = cat_s[[t, " · ", int_s[G_ignored], " ignored"]];
        };
        if[G_skipped > 0] {
            set t = cat_s[[t, " · ", int_s[G_skipped], " filtered out"]];
        };
        set t = cat_s[[t, " (", clock_s[time_ms[] - G_t0], ")"]];
        progress::end[G_failed == 0, t];
    } else {
        progress::end[G_failed == 0, ""]; // the last count, for a gate's directory
        io::print["test result: "];
        if[G_failed == 0] {
            io::print["ok. "];
        } else {
            io::print["FAILED. "];
        };
        io::print[G_run - G_failed, " passed; ", G_failed, " failed; "];
        if[G_ignored > 0] {
            io::print[G_ignored, " ignored; "];
        };
        io::print[G_skipped, " filtered out\n"];
    };
    if[G_failed != 0] {
        return 1;
    };
    return 0;
}
