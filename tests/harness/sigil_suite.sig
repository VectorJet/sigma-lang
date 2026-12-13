/*
 * tests/harness/sigil_suite.sig TARGET — the core sigIL fixture suite on one
 * backend (book 30.14), a std::test::harness program (it replaced
 * tools/compiler-tools/run_sigil_suite.sh). TARGET is amd64, arm64, rv64 or
 * arm32.
 *
 * Each fixture of tests/sigil/fixtures.txt is compiled with build/sigil -t
 * TARGET, assembled and linked statically with sigld (build/sigld: the
 * panic-runtime fixtures with the target gcc's static C library; before
 * sigld is built, or with SIGLD=none, the cross GCC links, or clang-19 +
 * ld.lld-19 without one), run natively on a matching host or under QEMU user
 * mode elsewhere, and its exit code compared with the table's. The last line
 * is the summary tools/tasks/sigil/fixtures.sigs reads:
 *
 *   arm64: 59/59 fixtures passed, 0 skipped
 *
 * Environment: SIGIL (the compiler), SIGIL_FLAGS (extra flags for every
 * fixture, e.g. -O0), SIGMA_SUITE_ONLY (a name prefix), SIGLD (another
 * sigld, or none), ARM32_CC (the soft-float libgcc's gcc). -j N runs N fixtures at once
 * (default: SIGMA_TEST_JOBS, else every CPU; the SIGMA_JOBSERVER pool when set).
 *
 * A fixture that passed is not run again while nothing it is made from
 * changed (.sigma-cache/test-results/sigil/): the key is the fixture's
 * contents, its expected exit code, and this run's configuration (target, flags, linker, runner, and
 * the contents of build/sigil, sigld, the panic runtime, the crt files and
 * libgcc). SIGMA_TEST_NOCACHE=1 runs everything.
 */

use[std::io];
use[std::test];
use[std::test::harness];
use[std::core::strings];
use[std::process::cmd];
use[std::process::args];
use[std::process::env];
use[std::process::proc];
use[std::fs::file];
use[rename from std::fs::link];
use[vector from std::collections::vector];

mut G_target: str  = "";
mut G_starget: str = ""; // sigil's -t name
mut G_cc: str      = ""; // the cross gcc (or the arm32 assembler)
mut G_clang: str   = "clang"; // clang-19 when installed, else clang
mut G_lld: str     = "ld.lld";
mut G_as: str      = ""; // the target GNU as sigld's inputs are assembled with, "" = G_clang
mut G_qemu: str    = ""; // "" = run natively
mut G_qcpu: str    = ""; // qemu -cpu, for --avx2
mut G_rt: str      = ""; // the per-target panic runtime
mut G_link: str    = "gcc"; // gcc | lld | sigld | arm32
mut G_start: bool  = false; // pass -e main (sigil's own _start)
mut G_clang_t: str = "";
mut G_libgcc: str  = "";
mut G_crt0: str    = ""; // sigld with the C library (panic runtime fixtures):
mut G_crt1: str    = ""; // the target gcc's static crt files and libraries
mut G_crt2: str    = "";
mut G_sigil: str   = "";
mut G_sigld: str   = "";
mut G_flags: str   = "";
mut G_work: str    = "";
mut G_cache: str   = ""; // the result cache's file stem, "" = off (cache_init)
mut G_fixsums: str = ""; // sha256sum's lines for the fixtures

func have[prog: str] return[bool] {
    mut c = cmd::new[];
    c.arg["sh"]; c.arg["-c"]; c.arg[harness::cat[["command -v ", prog]]];
    return harness::run[c].code == 0;
}

func machine[] return[str] {
    mut c = cmd::new[];
    c.arg["uname"]; c.arg["-m"];
    return strings::trim[harness::run[c].out];
}

// whitespace-separated words of s, appended to c
func words[c: cmd::Cmd, s: str] {
    mut ws: i64 = 0;
    limit[ws < s.len as i64] {
        limit[ws < s.len as i64 && strings::is_space[s[ws]]][ws += 1] {};
        mut we: i64 = ws;
        limit[we < s.len as i64 && !strings::is_space[s[we]]][we += 1] {};
        if[we > ws] {
            c.arg[harness::cat[[s[ws until we] as str]]];
        };
        set ws = we;
    };
}

// run c; false (and the case failed with its output) when it exits non-zero
func step[c: cmd::Cmd, what: str] return[bool] {
    expr r = harness::run[c];
    if[r.code != 0] {
        test::fail[harness::cat[[what, "\n", r.out, r.err]]];
        return false;
    };
    return true;
}

func link[asm: str, exe: str, libc: bool] return[bool] {
    expr obj   = harness::cat[[exe, ".o"]];
    mut c = cmd::new[];
    if[strings::equal[G_link, "gcc"]] {
        c.arg[G_cc]; c.arg["-static"]; c.arg[asm]; c.arg["-o"]; c.arg[exe];
        return step[c, "link"];
    };
    // the others assemble first
    if[strings::equal[G_target, "arm32"]] {
        c.arg["arm-none-eabi-as"]; c.arg["-march=armv4t"];
    } elif[strings::equal[G_link, "sigld"] && G_as.len > 0] {
        c.arg[G_as];
    } else {
        c.arg[G_clang]; words[c, G_clang_t]; c.arg["-c"];
    };
    c.arg[asm]; c.arg["-o"]; c.arg[obj];
    if[!step[c, "assemble"]] {
        return false;
    };
    if[strings::equal[G_link, "sigld"]] {
        c.arg[G_sigld];
        if[strings::equal[G_target, "arm32"]] {
            c.arg["--section-start=.text=0x400000"]; c.arg[obj]; c.arg["build/arm32_raise.o"]; c.arg[G_libgcc];
        } elif[libc] {
            words[c, G_crt0]; c.arg[obj]; words[c, G_crt1]; words[c, G_crt2];
        } else {
            c.arg[obj];
        };
    } elif[strings::equal[G_link, "arm32"]] {
        // 0x400000: the default 0x8000 is below this kernel's mmap_min_addr
        c.arg["arm-none-eabi-ld"]; c.arg["-Ttext=0x400000"]; c.arg[obj]; c.arg["build/arm32_raise.o"]; c.arg[G_libgcc];
    } else {
        c.arg[G_lld]; c.arg["-static"]; c.arg[obj];
    };
    c.arg["-o"]; c.arg[exe];
    return step[c, "link"];
}

// the path G_cc gives for -print-file-name=name, "" when it has none
func gcc_file[name: str] return[str] {
    mut c = cmd::new[];
    c.arg[G_cc]; c.arg[harness::cat[["-print-file-name=", name]]];
    expr p = strings::trim[harness::run[c].out];
    if[p.len == 0 || p[0] != 47] {
        return "";
    };
    return p;
}

func dir_of[p: str] return[str] {
    mut n = p.len as i64;
    limit[n > 0 && p[n - 1] != 47][n -= 1] {};
    if[n <= 1] {
        return "/";
    };
    return p[0 until n - 1] as str;
}

// G_crt0..2: what sigc's own static link passes sigld around the objects
func crt_files[] {
    expr c1 = gcc_file["crt1.o"];
    expr ci = gcc_file["crti.o"];
    expr cb = gcc_file["crtbeginT.o"];
    expr ce = gcc_file["crtend.o"];
    expr cn = gcc_file["crtn.o"];
    expr lc = gcc_file["libc.a"];
    expr lg = gcc_file["libgcc.a"];
    if[c1.len == 0 || ci.len == 0 || cb.len == 0 || ce.len == 0 || cn.len == 0 || lc.len == 0 || lg.len == 0] {
        return;
    };
    set G_crt0 = harness::cat[[c1, " ", ci, " ", cb]];
    // musl has no backtrace(), which the -g panic runtime calls: a stub
    mut dm = cmd::new[];
    dm.arg[G_cc]; dm.arg["-dumpmachine"];
    if[strings::contains[harness::run[dm].out, "musl"]] {
        expr s = harness::cat[[G_work, "/nobacktrace.s"]];
        expr o = harness::cat[[G_work, "/nobacktrace.o"]];
        mut e = cmd::new[];
        e.args_from[[G_sigil, "-t", G_starget, "runtime/arch/rt_nobacktrace.sigil"]];
        expr er = harness::run[e];
        harness::write[s, er.out];
        mut a = cmd::new[];
        a.args_from[[G_cc, "-c", s, "-o", o]];
        if[er.code == 0 && harness::run[a].code == 0] {
            set G_crt0 = harness::cat[[G_crt0, " ", o]];
        };
    };
    set G_crt1 = harness::cat[["-L", dir_of[lc], " -L", dir_of[lg], " -lm -lgcc -lgcc_eh -lc"]];
    set G_crt2 = harness::cat[[ce, " ", cn]];
}


// ── the result cache ───────────────────────────────────────────────────

// sha256sum's stdout for argv's files, "" when any is missing
func sums[c: cmd::Cmd] return[str] {
    expr r = harness::run[c];
    if[r.code != 0] {
        return "";
    };
    return r.out;
}

// the hash sha256sum gave path, in lines of its output; "" when absent
func sum_of[lines: str, path: str] return[str] {
    expr ls = harness::lines[lines];
    over[i = 0 until ls.count[]] {
        expr l = ls.get[i];
        if[l.len > 66 && strings::equal[l[66 until l.len as i64] as str, path]] {
            return l[0 until 64] as str;
        };
    };
    return "";
}

// hash this run's configuration once; fixture hashes in one more call
func cache_init[paths: vector[str]] {
    expr off = env::get["SIGMA_TEST_NOCACHE"];
    if[off.len > 0 && !strings::equal[off, "0"]] {
        return;
    };
    expr cfgp = harness::cat[[G_work, "/config"]];
    mut st: str = "";
    if[G_start] {
        set st = "start";
    };
    harness::write[cfgp, harness::cat[[
        "sigil_suite 1\n", G_target, "\n", G_starget, "\n", G_flags, "\n", G_link, "\n", st, "\n",
        G_qemu, " ", G_qcpu, "\n", G_cc, " ", G_as, " ", G_clang_t, " ", G_clang, " ", G_lld, "\n", G_crt0, "\n", G_crt1, "\n", G_crt2, "\n",
    ]]];
    // the configuration's files, hashed together (paths with them: the
    // sha256sum lines name them)
    mut c = cmd::new[];
    c.arg["sh"]; c.arg["-c"]; c.arg["sha256sum \"$@\" | sha256sum"]; c.arg["sha256sum"];
    c.arg[cfgp]; c.arg[G_sigil]; c.arg[G_rt];
    if[G_sigld.len > 0] {
        c.arg[G_sigld];
    };
    if[G_libgcc.len > 0] {
        c.arg[G_libgcc]; c.arg["build/arm32_raise.o"];
    };
    words[c, G_crt0];
    words[c, G_crt2];
    expr cfg = sums[c];
    if[cfg.len < 64] {
        return;
    };
    mut f = cmd::new[];
    f.arg["sha256sum"];
    over[i = 0 until paths.count[]] {
        f.arg[paths.get[i]];
    };
    set G_fixsums = sums[f];
    if[G_fixsums.len == 0] {
        return;
    };
    expr dir = harness::cat[[harness::tool["SIGMA_CACHE_ROOT", ".sigma-cache"], "/test-results/sigil"]];
    harness::mkdirs[dir];
    set G_cache = harness::cat[[dir, "/", cfg[0 until 64] as str, "-"]];
}

// the cache file for the fixture at path expected to exit with want, ""
// when the cache is off
func cache_key[path: str, want: str] return[str] {
    if[G_cache.len == 0] {
        return "";
    };
    expr h = sum_of[G_fixsums, path];
    if[h.len == 0] {
        return "";
    };
    return harness::cat[[G_cache, h, "-", want]];
}

// remember a pass: an empty file under a private name, renamed in (a
// failure to write it only loses the memo)
func cache_put[key: str, name: str] {
    expr tmp = harness::cat[[key, ".tmp.", name]];
    match file::create[tmp] {
        Ok[fd] => {
            file::close[fd];
            match rename[tmp, key] {
                Ok[n] => {},
                Err[e] => { harness::rm[tmp]; },
            };
        },
        Err[e] => {},
    };
}

// one table line: NAME:EXIT[:rt]
func fixture[line: str] {
    expr c1   = strings::find_byte[line, 58 as u8];
    expr name = line[0 until c1] as str;
    expr rest = line[c1 + 1 until line.len as i64] as str;
    expr c2   = strings::find_byte[rest, 58 as u8];
    mut want: str = rest;
    mut rt        = false;
    if[c2 >= 0] {
        set want = rest[0 until c2] as str;
        set rt   = strings::equal[rest[c2 + 1 until rest.len as i64] as str, "rt"];
    };
    expr out   = harness::cat[[G_work, "/", name]];
    expr key   = cache_key[harness::cat[["tests/sigil/", name, ".sigil"]], want];
    if[key.len > 0 && harness::exists[key]] {
        return; // passed before with these very inputs
    };
    mut c = cmd::new[];
    c.arg[G_sigil]; c.arg["-t"]; c.arg[G_starget];
    words[c, G_flags];
    // the panic runtime needs the C library: sigld links it with crt1's _start
    expr libc = rt && strings::equal[G_link, "sigld"] && G_crt0.len > 0;
    if[G_start && !libc] {
        c.arg["-e"]; c.arg["main"];
    };
    if[rt] {
        c.arg[G_rt];
    };
    c.arg[harness::cat[["tests/sigil/", name, ".sigil"]]];
    expr s = harness::run[c];
    if[s.code != 0] {
        test::fail[harness::cat[["compile:\n", s.err]]];
        return;
    };
    harness::write[harness::cat[[out, ".s"]], s.out];
    if[!link[harness::cat[[out, ".s"]], out, libc]] {
        return;
    };
    mut r = cmd::new[];
    if[G_qemu.len > 0] {
        r.arg[G_qemu];
        words[r, G_qcpu];
    };
    r.arg[out];
    expr got = harness::run[r].code;
    match strings::parse_i64[want] {
        Ok[w] => {
            if[got == w && key.len > 0] {
                cache_put[key, name];
            };
            test::eq[got, w];
        },
        Err[e] => { test::fail[harness::cat[["bad exit code in the table: ", want]]]; },
    };
}

// why fixture name is skipped on this configuration, "" when it runs
func skip_why[name: str, rt: bool] return[str] {
    if[strings::equal[G_target, "arm32"]] {
        if[strings::equal[name, "test_arm64_indirect_call"]] { return "arm32: function pointers held in i64 phis (64-bit pointers)"; };
        expr fp = ["test_conf_memory", "test_agg_byvalue", "test_vec_masks", "test_vec_shuffle", "test_vec_wide"];
        over[i = 0 until fp.len] {
            if[strings::equal[name, fp[i]]] { return "arm32: floating point (no FPU: soft-float not written)"; };
        };
        if[strings::equal[name, "test_wide_fpconv"]] { return "arm32: floating point conversions of wide integers"; };
        if[strings::equal[name, "test_conf_wide"]] { return "arm32: i128/i256 helpers with 64-bit pointers"; };
        if[strings::equal[name, "test_portable_ops"]] { return "arm32: atomics (the cas prelude uses 64-bit pointers)"; };
        // their float operations on constants fold away at -O2 only
        expr fo = ["test_arm64_convert", "test_conf_arith", "test_conf_compare", "test_conf_convert", "test_conf_widths", "test_vec_ops", "test_vec_native", "test_vec_lanes"];
        if[strings::contains[G_flags, "-O0"] || strings::contains[G_flags, "-O1"]] {
            over[i = 0 until fo.len] {
                if[strings::equal[name, fo[i]]] { return "arm32: floating point, which -O2 folds away but -O0/-O1 keep"; };
            };
        };
    };
    if[rt && (strings::equal[G_link, "lld"] || (strings::equal[G_link, "sigld"] && !strings::equal[G_target, "arm32"] && G_crt0.len == 0))] {
        return harness::cat[["panic runtime needs ", G_cc]];
    };
    return "";
}

// pick the toolchain for G_target; false on a usage error
func configure[] return[bool] {
    expr m = machine[];
    if[strings::equal[G_target, "amd64"]] {
        set G_starget = "amd64_sysv"; set G_cc = harness::cross["x86_64", "gcc"]; set G_qemu = "qemu-x86_64";
        if[strings::equal[m, "x86_64"]] { set G_qemu = ""; };
        // --avx2 code needs an AVX2 CPU: qemu's default x86-64 model has none
        if[strings::contains[G_flags, "--avx2"] && G_qemu.len > 0] { set G_qcpu = "-cpu max"; };
        set G_rt = "runtime/arch/rt_amd64.sigil";
    } elif[strings::equal[G_target, "arm64"]] {
        set G_starget = "arm64"; set G_cc = harness::cross["aarch64", "gcc"]; set G_qemu = "qemu-aarch64";
        set G_rt = "runtime/arch/rt_arm64.sigil";
    } elif[strings::equal[G_target, "rv64"]] {
        set G_starget = "rv64"; set G_cc = harness::cross["riscv64", "gcc"]; set G_qemu = "qemu-riscv64";
        set G_rt = "runtime/arch/rt_rv64.sigil";
    } elif[strings::equal[G_target, "arm32"]] {
        // ARMv4T (the GBA's ARM7TDMI) in ARM state, Linux EABI syscalls: no
        // arm32 Linux cross GCC, so assembled and linked by hand against a
        // soft-float libgcc (division), run under qemu-arm
        set G_starget = "arm32"; set G_cc = "arm-none-eabi-as"; set G_qemu = "qemu-arm";
        set G_rt = "runtime/arch/rt_arm32.sigil"; set G_start = true; set G_link = "arm32";
        mut acc = env::get["ARM32_CC"];
        if[acc.len == 0] {
            if[have["arm-none-eabi-gcc"]] { set acc = "arm-none-eabi-gcc"; }
            elif[have[harness::cross["arm", "gcc"]]] { set acc = harness::cross["arm", "gcc"]; };
        };
        if[acc.len == 0 || !have[acc]] {
            io::eprint[["arm32 tests need arm-none-eabi-gcc or arm-linux-gnueabihf-gcc for soft-float libgcc\n"]];
            return false;
        };
        mut lc = cmd::new[];
        lc.arg[acc]; lc.arg["-mcpu=arm7tdmi"]; lc.arg["-marm"]; lc.arg["-mfloat-abi=soft"]; lc.arg["-print-libgcc-file-name"];
        set G_libgcc = strings::trim[harness::run[lc].out];
        if[!harness::exists["build/arm32_raise.o"]] {
            mut a = cmd::new[];
            a.arg["arm-none-eabi-as"]; a.arg["-march=armv4t"]; a.arg["tools/compiler-tools/arm32_raise.s"]; a.arg["-o"]; a.arg["build/arm32_raise.o"];
            if[harness::run[a].code != 0] {
                io::eprint[["cannot assemble tools/compiler-tools/arm32_raise.s\n"]];
                return false;
            };
        };
    } else {
        io::eprint[["usage: sigil_suite <amd64|arm64|rv64|arm32> [-j N] [--filter S]\n"]];
        return false;
    };
    // without the cross GCC, clang-19 + ld.lld-19 with sigil's own _start
    if[have["clang-19"] && have["ld.lld-19"]] { set G_clang = "clang-19"; set G_lld = "ld.lld-19"; };
    if[strings::equal[G_link, "gcc"] && !have[G_cc] && have[G_clang] && have[G_lld]] {
        set G_start = true;
        set G_link  = "lld";
        if[strings::equal[G_target, "amd64"]] { set G_clang_t = "--target=x86_64-linux-gnu"; };
        if[strings::equal[G_target, "arm64"]] { set G_clang_t = "--target=aarch64-linux-gnu"; };
        if[strings::equal[G_target, "rv64"]] { set G_clang_t = "--target=riscv64-linux-gnu -march=rv64gc"; };
        io::print["note: ", G_cc, " not found; linking with ", G_clang, " + ", G_lld, " (sigil -e main)\n"];
    };
    // sigld, Sigma's own linker, by default (build/sigld; SIGLD names another,
    // SIGLD=none links with the cross gcc): the fixtures get sigil's _start, the
    // panic runtime ones the target gcc's static C runtime
    if[G_sigld.len > 0] {
        set G_start = true;
        set G_link  = "sigld";
        // the target's as, looked up once (not per fixture); gcc -c on a .s
        // only hands it to the same as
        if[!strings::equal[G_target, "arm32"] && have[G_cc]] {
            expr gas = harness::cat[[G_cc[0 until G_cc.len as i64 - 3] as str, "as"]];
            if[have[gas]] {
                set G_as = gas;
            };
            crt_files[];
        };
    };
    return true;
}

func main[] return[i64] {
    harness::begin[];
    set G_target = args::get[1];
    set G_sigil  = harness::tool["SIGIL", "build/sigil"];
    set G_sigld  = env::get["SIGLD"];
    if[G_sigld.len == 0 && harness::exists["build/sigld"]] {
        set G_sigld = "build/sigld";
    } elif[strings::equal[G_sigld, "none"]] {
        set G_sigld = "";
    };
    set G_flags  = env::get["SIGIL_FLAGS"];
    // without -j: the share gates.sh gives this gate (SIGMA_TEST_JOBS), else
    // every CPU; under gates.sh the shared job pool has the last word either way
    if[!args::has["-j"]] {
        mut j = proc::nprocs[];
        match strings::parse_i64[env::get["SIGMA_TEST_JOBS"]] {
            Ok[v] => { if[v > 0] { set j = v; }; },
            Err[e] => { },
        };
        test::set_jobs[j];
    };
    // each run its own scratch directory: concurrent runs never share files
    harness::mkdirs["build"];
    set G_work = harness::scratch[".suite"];
    harness::mkdirs[G_work];
    if[!configure[]] {
        return 2;
    };
    expr only       = env::get["SIGMA_SUITE_ONLY"];
    expr ls         = harness::lines[harness::read["tests/sigil/fixtures.txt"]];
    mut paths  = harness::lines[""];
    over[i = 0 until ls.count[]] {
        expr l = strings::trim[ls.get[i]];
        if[l.len > 0 && l[0] != 35 as u8 && strings::starts_with[l, only]] {
            expr c1 = strings::find_byte[l, 58 as u8];
            paths.push[harness::cat[["tests/sigil/", l[0 until c1] as str, ".sigil"]]];
        };
    };
    cache_init[paths];
    mut n: i64 = 0;
    over[i = 0 until ls.count[]] {
        expr l = strings::trim[ls.get[i]];
        if[l.len == 0 || l[0] == 35 as u8 || !strings::starts_with[l, only]] {
            continue;
        };
        set n += 1;
        expr c1   = strings::find_byte[l, 58 as u8];
        expr name = l[0 until c1] as str;
        expr why  = skip_why[name, strings::ends_with[l, ":rt"]];
        if[why.len > 0] {
            test::case_skip[name, why];
        } else {
            test::case_arg[name, fixture, l, 0];
        };
    };
    expr rc = harness::finish[];
    mut rm = cmd::new[];
    rm.arg["rm"]; rm.arg["-rf"]; rm.arg[G_work];
    harness::run[rm];
    if[test::failed[] > 0] {
        io::print[G_target, ": ", test::failed[], "/", n, " fixtures failed\n"];
        return 1;
    };
    io::print[G_target, ": ", test::passed[], "/", n, " fixtures passed, ", test::ignored[], " skipped\n"];
    return rc;
}
