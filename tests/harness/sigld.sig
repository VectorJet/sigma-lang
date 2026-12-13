/*
 * tests/harness/sigld.sig — sigld's own tests (tools/tasks/sigld.sigs;
 * tests/sigld/README.md), a std::test::harness program (it replaced
 * tools/compiler-tools/run_sigld_tests.sh).
 *
 *   object-T        sigil emits ET_REL and keeps / appends the assembly
 *   static, dynamic sigc's default static link; --dynamic with DT_RUNPATH
 *   incremental     a two-module program relinked in place, grown, outgrown,
 *                   and linked fresh (K901 full / K902 in place)
 *   ctx             @ctx[].link_image_bytes and sigld --ctx-query
 *   small-image     arm64 one-adr addressing from the link context, and the
 *                   retry when the prediction is wrong
 *   objects         K002, K001, --gc-sections, deterministic output
 *   script          MEMORY, regions, AT, symbols, --flat
 *   libc-CC         C programs against static glibc, as a static PIE,
 *                   dynamically against libc.so, COPY relocations
 *   fixtures-T      the sigIL fixture suite (tests/harness/sigil_suite.sig)
 *                   linked by sigld
 *
 * Run from the repository root. $SIGLD, $SIGIL and --sigc name the tools.
 */

use[std::test];
use[std::test::harness];
use[std::core::strings];
use[std::process::cmd];
use[std::io];

mut G_sigld: str = "";
mut G_sigc: str  = "";
mut G_sigil: str = "";
mut G_host: str  = "arm64";
mut G_hostq: str = ""; // "" = the host runs it

func r[a: slice[str]] return[own harness::Run] {
    mut c = cmd::new[];
    c.args_from[a];
    return harness::run[c];
}

func rin[a: slice[str], wd: str] return[own harness::Run] {
    mut c = cmd::new[];
    c.args_from[a];
    c.cwd[wd];
    return harness::run[c];
}

func both[x: harness::Run] return[str] {
    return harness::cat[[x.out, x.err]];
}

func ok[a: slice[str], what: str] return[bool] {
    expr x = r[a];
    if[x.code != 0] {
        test::fail[harness::cat[[what, " (exit ", harness::itoa[x.code], ")\n", both[x]]]];
        return false;
    };
    return true;
}

// a program for the host target, run as the host runs it
func run_host[exe: str] return[own harness::Run] {
    if[G_hostq.len > 0] {
        return r[[G_hostq, exe]];
    };
    return r[[exe]];
}

// sigc with SIGLD set
func sigc[a: slice[str], wd: str] return[own harness::Run] {
    mut c = harness::env_cmd[[harness::cat[["SIGLD=", G_sigld]]]];
    // small-image addressing is opt-in (the small-image case tests it)
    c.arg["SIGMA_SMALL_IMAGE=1"];
    c.arg[G_sigc];
    c.args_from[a];
    if[wd.len > 0] {
        c.cwd[wd];
    };
    return harness::run[c];
}

func check[cond: bool, what: str] {
    test::check[cond, what];
}

// ---- sigil object output; sigc's static and dynamic links -----------------------------

func object_case[t: str] {
    mut cc: str = harness::cross["x86_64", "gcc"];
    mut st: str = "amd64_sysv";
    if[strings::equal[t, "arm64"]] { set cc = harness::cross["aarch64", "gcc"]; set st = "arm64"; };
    if[strings::equal[t, "rv64"]] { set cc = harness::cross["riscv64", "gcc"]; set st = "rv64"; };
    if[strings::equal[t, "arm32"]] { set cc = harness::cross["arm", "gcc"]; set st = "arm32"; };
    expr w  = harness::tmpdir[];
    expr il = harness::cat[[w, "/object.sigil"]];
    harness::write[harness::cat[[w, "/object.sig"]], "func main[] return[i64] {\n  return 0;\n}\n"];
    if[!ok[[G_sigc, harness::cat[[w, "/object.sig"]], "-t", G_host, "-S", "-o", il], "sigc -S"]] {
        return;
    };
    expr extra = harness::cat[[w, "/extra.s"]];
    harness::write[extra, ".section .sigld_sigil_object_test,\"a\"\n.globl __sigld_sigil_object_test\n__sigld_sigil_object_test:\n.byte 42\n"];
    if[!have[cc]] {
        test::skip[harness::cat[["no ", cc]]];
        return;
    };
    expr asmr = strings::trim[r[[cc, "-print-prog-name=as"]].out];
    expr obj = harness::cat[[w, "/object.o"]];
    expr asm = harness::cat[[w, "/object.s"]];
    mut c = cmd::new[];
    c.arg[G_sigil]; c.arg["-t"]; c.arg[st]; c.arg["-e"]; c.arg["main"]; c.arg["--assembler"]; c.arg[asmr];
    c.arg["--assembly-output"]; c.arg[asm]; c.arg["--append-assembly"]; c.arg[extra]; c.arg["-o"]; c.arg[obj];
    if[!strings::equal[t, "arm32"]] {
        c.arg["runtime/sigma_rt.sigil"];
    };
    c.arg[il];
    expr x = harness::run[c];
    if[x.code != 0] {
        test::fail[harness::cat[["sigil --object: ", both[x]]]];
        return;
    };
    check[strings::contains[r[["readelf", "-h", obj]].out, "REL (Relocatable file)"], "not ET_REL"];
    check[strings::contains[r[["readelf", "-SW", obj]].out, ".sigld_sigil_object_test"], "the appended section is missing"];
    check[strings::contains[r[["readelf", "-sW", obj]].out, "__sigld_sigil_object_test"], "the appended symbol is missing"];
    check[harness::read_or_empty[asm].len > 0, "the assembly was not kept"];
}

func links_case[n: str] {
    expr w = harness::tmpdir[];
    expr s = harness::cat[[w, "/object.sig"]];
    harness::write[s, "func main[] return[i64] {\n  return 0;\n}\n"];
    // static by default
    expr sp = harness::cat[[w, "/static-program"]];
    expr a  = sigc[[s, "-t", G_host, "-o", sp], ""];
    if[a.code == 0] {
        check[!strings::contains[r[["readelf", "-l", sp]].out, "INTERP"], "the default link has an INTERP"];
        test::eq[run_host[sp].code, 0];
    } else {
        test::fail[harness::cat[["static link: ", both[a]]]];
    };
    // --dynamic through sigld with DT_RUNPATH
    expr dp = harness::cat[[w, "/dynamic-program"]];
    expr b  = sigc[[s, "-t", G_host, "--dynamic", "--rpath", w, "-o", dp], ""];
    if[b.code == 0] {
        expr dd = r[["readelf", "-d", dp]].out;
        // glibc: libc.so.6; musl: libc.musl-<arch>.so.1
        check[harness::glob_in[dd, "NEEDED*libc.*so"], "no NEEDED libc"];
        check[strings::contains[dd, harness::cat[["Library runpath: [", w, "]"]]], "no DT_RUNPATH"];
        test::eq[run_host[dp].code, 0];
    } else {
        test::fail[harness::cat[["--dynamic: ", both[b]]]];
    };
}

// ---- incremental relinks ------------------------------------------------------------

mut G_inc: array[str, 1]  = [""];
mut G_wrap: array[str, 1] = [""];

// build with the wrapper; the notes (sigld -v) of this link
func link_inc[] return[str] {
    expr notes = harness::cat[[G_inc[0], "/../notes"]];
    harness::write[notes, ""];
    // no cross-module inlining: an edit to inc::lib must change only its
    // object (inlined into main, value[] would rebuild main too)
    mut c = harness::env_cmd[[harness::cat[["SIGLD=", G_wrap[0]]], "SIGIL_SKIP=xinline"]];
    c.arg[G_sigc]; c.arg["main.sig"]; c.arg["-t"]; c.arg[G_host]; c.arg["-o"]; c.arg["prog"];
    c.cwd[G_inc[0]];
    expr x = harness::run[c];
    if[x.code != 0] {
        test::fail[harness::cat[["build: ", both[x], harness::read_or_empty[notes]]]];
    };
    return harness::read_or_empty[notes];
}

func expect_prog[what: str, out: str, code: i64] {
    expr x = run_host[harness::cat[[G_inc[0], "/prog"]]];
    harness::eq_text[harness::cat[[what, ": output"]], strings::trim[x.out], out];
    test::eq[x.code, code];
}

func incremental_case[n: str] {
    expr w = harness::tmpdir[];
    test::eq[r[["cp", "-r", "tests/sigld/inc", harness::cat[[w, "/inc"]]]].code, 0];
    set G_inc[0]  = harness::cat[[w, "/inc"]];
    set G_wrap[0] = harness::cat[[w, "/sigld-v"]];
    harness::write[G_wrap[0], harness::cat[["#!/bin/sh\nexec \"", G_sigld, "\" -v \"$@\" 2>>\"", w, "/notes\"\n"]]];
    test::eq[r[["chmod", "+x", G_wrap[0]]].code, 0];
    expr lib = harness::cat[[G_inc[0], "/inc/lib.sig"]];

    mut nt = link_inc[];
    check[strings::contains[nt, "K901"], "the first link is not a full link"];
    expect_prog["first program", "value 7 twice 42", 3];

    harness::write[lib, harness::subst[harness::read[lib], "return 7; // VALUE", "return 1234567; // VALUE"]];
    set nt = link_inc[];
    check[strings::contains[nt, "K902"] && !strings::contains[nt, "K901"], harness::cat[["a small edit was not relinked in place:\n", nt]]];
    expect_prog["edited program", "value 1234567 twice 42", 3];

    // the symbol's neighbours move: callers in the other module are relocated
    harness::write[lib, harness::subst[harness::read[lib], "    return x * 2;", "    mut y = x;\n    set y = y * 2;\n    return y;"]];
    set nt = link_inc[];
    check[strings::contains[nt, "K902"], harness::cat[["a grown function no longer fits:\n", nt]]];
    expect_prog["grown program", "value 1234567 twice 42", 3];

    // far more code than the slack: a full link, still correct
    mut pad = "";
    over[i = 0 until 120] {
        expr si = harness::itoa[i];
        set pad = harness::cat[[pad, "func pad", si, "[x: i64] return[i64] { return x * ", si, " + ", harness::itoa[i * 7], " - (x / (", si, " + 1)); }\n"]];
    };
    set pad = harness::cat[[pad, "func code[] return[i64] { return pad3[1] - 21; }\n"]];
    // drop the old code[] function, append the padding
    expr ls    = harness::lines[harness::read[lib]];
    mut v = harness::lines[""];
    mut skipping = false;
    over[i = 0 until ls.count[]] {
        expr l = ls.get[i];
        if[strings::equal[l, "func code[] return[i64] {"]] {
            set skipping = true;
        };
        if[!skipping] {
            match v.push[l] {
                Ok[x] => {},
                Err[e] => {},
            };
        };
        if[skipping && strings::equal[l, "}"]] {
            set skipping = false;
        };
    };
    harness::write[lib, harness::cat[[harness::join_lines[v], pad]]];
    set nt = link_inc[];
    check[strings::contains[nt, "K901"], harness::cat[["an outgrown slot did not fall back to a full link:\n", nt]]];
    expect_prog["outgrown program", "value 1234567 twice 42", 3];

    // a from-scratch link of the same objects behaves the same
    harness::rm[harness::cat[[G_inc[0], "/.prog.sigld"]]];
    link_inc[];
    expect_prog["fresh link of the same program", "value 1234567 twice 42", 3];
}

// ---- the linker in the toolchain context --------------------------------------------

func ctx_case[n: str] {
    expr w = harness::tmpdir[];
    expr d = harness::cat[[w, "/ctx"]];
    test::eq[r[["cp", "-r", "tests/sigld/ctx", d]].code, 0];
    expr p = harness::cat[[d, "/p"]];
    test::eq[sigc[["main.sig", "-t", G_host, "-o", "p"], d].code, 0];
    harness::eq_text["first link", strings::trim[run_host[p].out], "first link"];
    test::eq[sigc[["main.sig", "-t", G_host, "-o", "p"], d].code, 0];
    harness::eq_text["second link", strings::trim[run_host[p].out], "relinked"];
    expr q = strings::trim[r[[G_sigld, "--ctx-query", "image_bytes", "-o", p]].out];
    mut qv: i64 = 0;
    match strings::parse_i64[q] {
        Ok[v] => { set qv = v; },
        Err[e] => {},
    };
    check[qv > 0, harness::cat[["sigld --ctx-query image_bytes: '", q, "'"]]];
    test::eq[r[[G_sigld, "--ctx-query", "symbol_offset", "main", "-o", p]].code, 0];
}

// arm64: once the last link fits adr's reach, data addresses take one adr; a
// program too big for that link (same output) still builds, by the retry
func small_case[n: str] {
    expr w = harness::tmpdir[];
    expr s = harness::cat[[w, "/small"]];
    harness::mkdirs[harness::cat[[s, "/examples/apps"]]];
    test::eq[r[["cp", "examples/basics/primes.sig", "examples/basics/sieve.sig", s]].code, 0];
    // siglisp's modules beside it, and examples/apps/siglisp/ for its @embedFile
    test::eq[r[["cp", "-r", "examples/apps/siglisp", harness::cat[[s, "/examples/apps/"]]]].code, 0];
    test::eq[r[["cp", "-r", "examples/apps/siglisp", "examples/apps/siglisp.sig", s]].code, 0];
    test::eq[sigc[["primes.sig", "-t", "arm64", "-o", "out"], s].code, 0];
    test::eq[sigc[["primes.sig", "-t", "arm64", "-o", "out"], s].code, 0];
    // the second build's primes object: its adr relocations
    expr objs = harness::files[harness::cat[[s, "/.sigma-cache/mod/arm64"]], ".o"];
    mut nadr: i64 = 0;
    over[i = 0 until objs.count[]] {
        expr o = objs.get[i];
        if[strings::contains[o, "/primes."]] {
            set nadr += harness::count_of[r[["readelf", "-rW", o]].out, "ADR_PREL_LO21"];
        };
    };
    // natively on an arm64 host, else under qemu-aarch64
    mut q: str = "qemu-aarch64";
    if[strings::equal[harness::machine[], "aarch64"]] { set q = "env"; };
    expr pr = harness::tail[r[[q, harness::cat[[s, "/out"]]]].out, 1];
    check[nadr > 0, "no adr relocations from the link context"];
    harness::eq_text["primes", strings::trim[pr], "primes below 100: 25"];
    expr lb = sigc[["siglisp.sig", "-t", "arm64", "-o", "out"], s];
    test::eq[lb.code, 0];
    check[!strings::contains[lb.err, "K006"], "a K006 escaped the retry"];
    mut lc = cmd::new[];
    lc.arg[q]; lc.arg[harness::cat[[s, "/out"]]];
    harness::eq_text["siglisp", strings::trim[harness::tail[harness::run_input[lc, "\n"].out, 1]], "Σ-Lisp: session closed."];
}

// ---- objects by hand (the host's assembler) ------------------------------------------

mut G_as: str   = "as";
mut G_call: str = "bl";

func asm_obj[w: str, name: str, text: str] return[str] {
    expr s = harness::cat[[w, "/", name, ".s"]];
    expr o = harness::cat[[w, "/", name, ".o"]];
    harness::write[s, text];
    ok[[G_as, s, "-o", o], harness::cat[["assemble ", name]]];
    return o;
}

// a malformed input is a K012 report, never a crash (found by fuzzing:
// docs/security/AUDIT.md). sh does the byte surgery on a good object
func malformed_one[w: str, what: str, script: str] {
    expr bad = harness::cat[[w, "/bad.o"]];
    ok[["sh", "-c", script, "sh", bad], harness::cat[["make ", what]]];
    expr m = r[[G_sigld, bad, "-o", harness::cat[[w, "/bad"]]]];
    check[m.code == 1, harness::cat[[what, ": sigld did not exit 1 (a crash is 128 and up): ", m.err]]];
    check[strings::contains[m.err, "K012"], harness::cat[[what, ": no K012 report: ", m.err]]];
}

func malformed_case[w: str, good: str] {
    expr g = harness::cat[["cp '", good, "' \"$1\" && "]];
    malformed_one[w, "a truncated object", harness::cat[["head -c 40 '", good, "' > \"$1\""]]];
    // e_shoff = 0xffff..: an off + size check that wraps would pass it
    malformed_one[w, "a section table offset past the end", harness::cat[[g, "printf '\\377\\377\\377\\377\\377\\377\\377\\177' | dd of=\"$1\" bs=1 seek=40 conv=notrunc 2>/dev/null"]]];
    // an archive member that is cut short
    expr ar = harness::cat[[w, "/libbad.a"]];
    ok[["sh", "-c", harness::cat[["head -c 200 '", good, "' > \"$1.o\" && rm -f '", ar, "' && ar rcS '", ar, "' \"$1.o\""]], "sh", harness::cat[[w, "/mem"]]], "make a bad archive"];
    expr m = r[[G_sigld, good, ar, "-o", harness::cat[[w, "/bad"]]]];
    check[m.code == 1 && strings::contains[m.err, "K012"], harness::cat[["a bad archive member: ", m.err]]];
}

func objects_case[n: str] {
    expr w = harness::tmpdir[];
    expr undef = asm_obj[w, "undef", harness::cat[[".globl _start\n.section .text._start,\"ax\"\n_start: ", G_call, " missing_function\nret\n"]]];
    expr u     = r[[G_sigld, undef, "-o", harness::cat[[w, "/undef"]]]];
    check[u.code != 0, "K002: linked with an undefined symbol"];
    check[harness::glob_in[u.err, "K002*missing_function"], harness::cat[["K002 report: ", u.err]]];

    expr d1 = asm_obj[w, "dup1", ".globl f\n.section .text.f,\"ax\"\nf: ret\n"];
    expr d2 = harness::cat[[w, "/dup2.o"]];
    test::eq[r[["cp", d1, d2]].code, 0];
    expr du = r[[G_sigld, d1, d2, "-e", "f", "-o", harness::cat[[w, "/dup"]]]];
    check[du.code != 0, "K001: linked a duplicate"];
    check[harness::glob_in[du.err, "K001*duplicate symbol: f"], harness::cat[["K001 report: ", du.err]]];

    expr gc = asm_obj[w, "gc", harness::cat[[".globl _start\n.section .text._start,\"ax\"\n_start: ", G_call, " used\nret\n.section .text.used,\"ax\"\nused: ret\n.section .text.unused_function,\"ax\"\nunused_function: ret\n"]]];
    expr ge = harness::cat[[w, "/gc"]];
    if[ok[[G_sigld, "--gc-sections", gc, "-o", ge], "--gc-sections link"]] {
        expr syms = r[["nm", ge]].out;
        check[!strings::contains[syms, "unused_function"], "--gc-sections kept unused_function"];
        check[strings::contains[syms, " used"], "--gc-sections dropped a referenced section"];
    };
    // SHF_COMPRESSED debug sections (Alpine's musl crt1.o) are inflated,
    // then relocated: the output holds the raw 72 bytes
    expr zs = harness::cat[[w, "/z.s"]];
    expr zo = harness::cat[[w, "/z.o"]];
    expr ze = harness::cat[[w, "/z"]];
    harness::write[zs, ".globl _start\n.section .text._start,\"ax\"\n_start: ret\n.section .debug_info,\"\",%progbits\n.quad _start\n.fill 64,1,7\n"];
    if[ok[[G_as, "--compress-debug-sections=zlib-gabi", zs, "-o", zo], "assemble a compressed .debug_info"]
        && ok[[G_sigld, zo, "-o", ze], "link a compressed .debug_info"]] {
        expr sh = r[["readelf", "-SW", ze]].out;
        check[harness::glob_in[sh, "*.debug_info*PROGBITS*000048 00 *"], harness::cat[["compressed .debug_info not inflated: ", sh]]];
        expr hx = r[["readelf", "-x", ".debug_info", ze]].out;
        check[strings::contains[hx, "00000000 07070707"], harness::cat[["inflated .debug_info: ", hx]]];
    };
    malformed_case[w, gc];
    expr o1 = harness::cat[[w, "/d1"]];
    expr o2 = harness::cat[[w, "/d2"]];
    if[ok[[G_sigld, "--no-incremental", gc, "-o", o1], "link 1"] && ok[[G_sigld, "--no-incremental", gc, "-o", o2], "link 2"]] {
        check[r[["cmp", "-s", o1, o2]].code == 0, "two links of the same input differ"];
    };
}

func script_case[n: str] {
    expr w  = harness::tmpdir[];
    expr ld = harness::cat[[w, "/t.ld"]];
    harness::write[ld, "ENTRY(_start)\nMEMORY { ram (rwx) : ORIGIN = 0x500000, LENGTH = 1M }\nSECTIONS {\n  .text : { *(.text*) } > ram\n  text_end = .;\n  .data : AT(0x600000) { data_start = .; *(.data*) } > ram\n  /DISCARD/ : { *(.note*) }\n}\n"];
    expr o   = asm_obj[w, "scr", ".globl _start\n.section .text._start,\"ax\"\n_start: ret\n.data\n.word 1\n"];
    expr exe = harness::cat[[w, "/scr"]];
    expr bin = harness::cat[[w, "/scr.bin"]];
    if[!ok[[G_sigld, "-T", ld, o, "-o", exe, "--flat", bin], "script link"]] {
        return;
    };
    expr syms = harness::lines[r[["nm", exe]].out];
    mut at = false;
    over[i = 0 until syms.count[]] {
        expr l = syms.get[i];
        if[strings::ends_with[l, " _start"] && harness::glob_in[l, "500000 "]] {
            set at = true;
        };
    };
    check[at, "_start is not at 0x500000"];
    check[harness::glob_in[r[["readelf", "-lW", exe]].out, "0x*600000"], "no load address 0x600000"];
    check[harness::read_or_empty[bin].len > 0, "--flat image empty"];
}

// ---- C programs against glibc ---------------------------------------------------------

func libc_case[cc: str] {
    expr m = strings::trim[r[["uname", "-m"]].out];
    mut q: str = "qemu-riscv64";
    if[strings::starts_with[cc, "x86_64"]] {
        set q = "qemu-x86_64";
        if[strings::equal[m, "x86_64"]] { set q = ""; };
    } elif[strings::starts_with[cc, "aarch64"]] {
        set q = "qemu-aarch64";
        if[strings::equal[m, "aarch64"]] { set q = ""; };
    };
    expr libc = strings::trim[r[[cc, "-print-file-name=libc.a"]].out];
    if[!harness::exists[libc]] {
        test::skip[harness::cat[["no libc.a for ", cc]]];
        return;
    };
    expr d = dir_of[libc];
    expr g = dir_of[strings::trim[r[[cc, "-print-libgcc-file-name"]].out]];
    expr w = harness::tmpdir[];
    expr o = harness::cat[[w, "/libc.o"]];
    if[!ok[[cc, "-O1", "-fPIE", "-c", "tests/sigld/libc.c", "-o", o], "compile tests/sigld/libc.c"]] {
        return;
    };
    expr ref = harness::cat[[w, "/ref"]];
    r[[cc, "-static", "tests/sigld/libc.c", "-o", ref, "-lm"]];
    expr want = outcome[q, "", ref];
    expr st   = harness::cat[[w, "/static"]];
    if[ok[[G_sigld, "--no-incremental", f[cc, "crt1.o"], f[cc, "crti.o"], f[cc, "crtbeginT.o"], o, harness::cat[["-L", g]], harness::cat[["-L", d]],
           "-lm", "-lgcc", "-lgcc_eh", "-lc", f[cc, "crtend.o"], f[cc, "crtn.o"], "-o", st], "static glibc link"]] {
        harness::eq_text["static glibc", outcome[q, "", st], want];
    };
    expr pie = harness::cat[[w, "/pie"]];
    if[ok[[G_sigld, "-static-pie", f[cc, "rcrt1.o"], f[cc, "crti.o"], f[cc, "crtbeginS.o"], o, harness::cat[["-L", g]], harness::cat[["-L", d]],
           "-lm", "-lgcc", "-lgcc_eh", "-lc", f[cc, "crtendS.o"], f[cc, "crtn.o"], "-o", pie], "static PIE link"]] {
        harness::eq_text["static PIE", outcome[q, "", pie], want];
        check[strings::contains[r[["readelf", "-h", pie]].out, "DYN"], "the static PIE is not ET_DYN"];
    };
    // dynamically against libc.so (under qemu, the target's sysroot)
    if[!harness::exists[harness::cat[[d, "/libc.so"]]]] {
        return;
    };
    mut sysroot: str = "";
    if[q.len > 0 && !strings::starts_with[cc, "aarch64"]] {
        set sysroot = dir_of[d];
    };
    expr dy = harness::cat[[w, "/dyn"]];
    if[ok[[G_sigld, "-dynamic", "-rpath", d, f[cc, "crt1.o"], f[cc, "crti.o"], f[cc, "crtbegin.o"], o, harness::cat[["-L", g]], harness::cat[["-L", d]],
           "-lm", "-lc", "-lgcc", f[cc, "crtend.o"], f[cc, "crtn.o"], "-o", dy], "dynamic link"]] {
        harness::eq_text["dynamic against libc.so", outcome[q, sysroot, dy], want];
        expr dd = r[["readelf", "-d", dy]].out;
        check[harness::glob_in[dd, "NEEDED*libc.*so"], "no NEEDED libc"];
        check[strings::contains[dd, harness::cat[["Library runpath: [", d, "]"]]], "no RUNPATH"];
    };
    expr co = harness::cat[[w, "/copy.o"]];
    expr ce = harness::cat[[w, "/copy"]];
    if[ok[[cc, "-O1", "-fno-pic", "-c", "tests/sigld/copy.c", "-o", co], "compile tests/sigld/copy.c"]
       && ok[[G_sigld, "-dynamic", f[cc, "crt1.o"], f[cc, "crti.o"], f[cc, "crtbegin.o"], co, harness::cat[["-L", g]], harness::cat[["-L", d]],
              "-lc", "-lgcc", f[cc, "crtend.o"], f[cc, "crtn.o"], "-o", ce], "COPY relocations link"]] {
        harness::eq_text["COPY relocations", outcome[q, sysroot, ce], "env0=y out=1\nexit 3"];
    };
}

// stdout (without its last newline) and "exit N", as the old script compared
func outcome[q: str, sysroot: str, exe: str] return[str] {
    mut c = cmd::new[];
    if[q.len > 0] {
        c.arg[q];
        if[sysroot.len > 0] {
            c.arg["-L"]; c.arg[sysroot];
        };
    };
    c.arg[exe];
    expr x     = harness::run[c];
    mut o = x.out;
    if[o.len > 0] {
        set o = harness::cat[[o, "exit ", harness::itoa[x.code]]];
    } else {
        set o = harness::cat[["exit ", harness::itoa[x.code]]];
    };
    return o;
}

func f[cc: str, name: str] return[str] {
    return strings::trim[r[[cc, harness::cat[["-print-file-name=", name]]]].out];
}

func dir_of[p: str] return[str] {
    expr k = strings::rfind_byte[p, 47 as u8];
    if[k < 0] {
        return ".";
    };
    return harness::cat[[p[0 until k] as str]];
}

// ---- the fixture suite, linked by sigld ---------------------------------------------

func fixtures_case[t: str] {
    mut c = harness::env_cmd[[harness::cat[["SIGLD=", G_sigld]]]];
    c.arg["build/test/harness-sigil_suite"]; c.arg[t]; c.arg["-q"];
    expr x = harness::run[c];
    if[x.code != 0] {
        test::fail[harness::tail[both[x], 30]];
    } elif[!test::quiet[]] {
        io::print["  ", harness::tail[x.out, 1]];
    };
}

func have[prog: str] return[bool] {
    return r[["sh", "-c", harness::cat[["command -v ", prog]]]].code == 0;
}

func main[] return[i64] {
    harness::begin[];
    set G_sigld = harness::tool["SIGLD", "build/sigld"];
    set G_sigc  = harness::sigc_or["build/sigc"];
    set G_sigil = harness::tool["SIGIL", "build/sigil"];
    if[!harness::exists[G_sigld]] {
        io::eprint[[G_sigld, " is not built (make build/sigld)\n"]];
        return 1;
    };
    expr m = strings::trim[r[["uname", "-m"]].out];
    if[strings::equal[m, "x86_64"]] {
        set G_host = "amd64";
        set G_as   = harness::cross["x86_64", "as"];
        set G_call = "call";
    } elif[strings::equal[m, "aarch64"] || strings::equal[m, "arm64"]] {
        set G_as = harness::cross["aarch64", "as"];
    } else {
        set G_hostq = "qemu-aarch64";
        set G_as    = harness::cross["aarch64", "as"];
    };
    if[!have[G_as]] {
        set G_as = "as";
    };
    // the fixture runner the fixtures-T cases call (sigc's cache makes this quick)
    harness::mkdirs["build/test"];
    if[r[[G_sigc, "tests/harness/sigil_suite.sig", "-o", "build/test/harness-sigil_suite"]].code != 0] {
        io::eprint[["cannot build tests/harness/sigil_suite.sig\n"]];
        return 1;
    };
    expr ts = ["amd64", "arm64", "rv64", "arm32"];
    over[i = 0 until ts.len] {
        test::case_arg[harness::cat[["object-", ts[i]]], object_case, ts[i], 0];
    };
    harness::case["links", links_case];
    harness::case["incremental", incremental_case];
    harness::case["ctx", ctx_case];
    harness::case["small-image", small_case];
    harness::case["objects", objects_case];
    harness::case["script", script_case];
    expr ccs = [harness::cross["x86_64", "gcc"], harness::cross["aarch64", "gcc"], harness::cross["riscv64", "gcc"]];
    over[i = 0 until ccs.len] {
        if[have[ccs[i]]] {
            test::case_arg[harness::cat[["libc-", ccs[i]]], libc_case, ccs[i], 0];
        };
    };
    over[i = 0 until ts.len] {
        test::case_arg[harness::cat[["fixtures-", ts[i]]], fixtures_case, ts[i], 0];
    };
    return harness::finish[];
}
