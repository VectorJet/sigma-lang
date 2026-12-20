/*
 * tests/harness/sigcc.sig — sigcc and the C-facing links, a std::test::harness
 * program (it replaced tools/compiler-tools/run_sigcc_tests.sh).
 *
 *   NAME-T          tests/integration/sigcc/NAME.c through sigcc -c (ELF ET_REL
 *                   via sigil's assembler), linked with the target gcc around a
 *                   small harness, run under qemu: sigcc_features_main = 42
 *   decls/NAME-T    --emit-decls of decls/NAME.h is NAME.decls (but its first
 *                   line, which names the target)
 *   invalid/NAME    invalid/NAME.h is rejected for the reason it is about
 *   idirafter       -idirafter appends its operand, searched after -I
 *   pic-T-MODE      tests/integration/sigcc-pic: TLS and data in another object,
 *                   -fPIE / -fPIC / no PIC, linked by sigld static, as a static
 *                   PIE, dynamically and as a shared library
 *   sigc-T          sigc --shared (loaded by a C program) and sigc --pie
 *
 * T is amd64, arm64 and rv64. Run from the repository root.
 */

use[std::test];
use[std::test::harness];
use[std::core::strings];
use[std::process::cmd];
use[std::io];
use[vector from std::collections::vector];

mut G_sigcc: str = "";
mut G_cc1: str   = ""; // tools/compiler-tools/sigcc (the driver script)
mut G_sigld: str = "";
mut G_sigc: str  = "";

mut G_host: str = ""; // the host's target name (amd64/arm64/rv64)

func host[] return[str] {
    if[G_host.len == 0] {
        expr m = strings::trim[r[["uname", "-m"]].out];
        set G_host = "amd64";
        if[strings::equal[m, "aarch64"] || strings::equal[m, "arm64"]] { set G_host = "arm64"; };
        if[strings::equal[m, "riscv64"]] { set G_host = "rv64"; };
    };
    return G_host;
}

// the triple's arch for a sigil target name
func arch[t: str] return[str] {
    if[strings::equal[t, "amd64"]] { return "x86_64"; };
    if[strings::equal[t, "arm64"]] { return "aarch64"; };
    return "riscv64";
}

// the target's C compiler: its GNU triple, else its musl one, else the
// host's own cc for the host's target (Alpine has no triple names)
mut G_gcc_amd64: str = "";
mut G_gcc_arm64: str = "";
mut G_gcc_rv64: str  = "";

func pick_gcc[t: str] return[str] {
    expr g = harness::cross[arch[t], "gcc"];
    if[!have[g] && strings::equal[t, host[]] && have["cc"]] { return "cc"; };
    return g;
}

func gcc[t: str] return[str] {
    if[strings::equal[t, "amd64"]] {
        if[G_gcc_amd64.len == 0] { set G_gcc_amd64 = harness::cat[[pick_gcc[t]]]; };
        return G_gcc_amd64;
    };
    if[strings::equal[t, "arm64"]] {
        if[G_gcc_arm64.len == 0] { set G_gcc_arm64 = harness::cat[[pick_gcc[t]]]; };
        return G_gcc_arm64;
    };
    if[G_gcc_rv64.len == 0] { set G_gcc_rv64 = harness::cat[[pick_gcc[t]]]; };
    return G_gcc_rv64;
}

func qemu[t: str] return[str] {
    if[strings::equal[t, "amd64"]] { return "qemu-x86_64"; };
    if[strings::equal[t, "arm64"]] { return "qemu-aarch64"; };
    return "qemu-riscv64";
}

// qemu's -L: /usr/<triple> of the GNU cross toolchain, else the musl one
func sysroot[t: str] return[str] {
    expr g = harness::cat[["/usr/", arch[t], "-linux-gnu"]];
    if[harness::exists[g]] { return g; };
    expr m = harness::cat[["/usr/", arch[t], "-linux-musl"]];
    if[harness::exists[m]] { return m; };
    return g;
}

func r[a: slice[str]] return[own harness::Run] {
    mut c = cmd::new[];
    c.args_from[a];
    return harness::run[c];
}

// a step that must succeed; false (the case failed with its output) if not
func ok[a: slice[str], what: str] return[bool] {
    expr x = r[a];
    if[x.code != 0] {
        test::fail[harness::cat[[what, " (exit ", harness::itoa[x.code], ")\n", x.out, x.err]]];
        return false;
    };
    return true;
}

// run exe under the target's qemu with its sysroot
func on[t: str, exe: str] return[own harness::Run] {
    if[strings::equal[t, host[]]] {
        return r[[exe]];
    };
    return r[[qemu[t], "-L", sysroot[t], exe]];
}

func have[prog: str] return[bool] {
    return r[["sh", "-c", harness::cat[["command -v ", prog]]]].code == 0;
}

func file_of[t: str, name: str] return[str] {
    return strings::trim[r[[gcc[t], harness::cat[["-print-file-name=", name]]]].out];
}

func dir_of[p: str] return[str] {
    expr k = strings::rfind_byte[p, 47 as u8];
    if[k < 0] {
        return ".";
    };
    return harness::cat[[p[0 until k] as str]];
}

// the case name's last "-" part is the target
func target_of[name: str] return[str] {
    expr k = strings::rfind_byte[name, 45 as u8];
    return harness::cat[[name[k + 1 until name.len as i64] as str]];
}

func base_of[name: str] return[str] {
    expr k = strings::rfind_byte[name, 45 as u8];
    return harness::cat[[name[0 until k] as str]];
}

// ---- C fixtures ---------------------------------------------------------------------

func fixture_case[name: str] {
    expr t   = target_of[name];
    expr src = harness::cat[["tests/integration/sigcc/", base_of[name], ".c"]];
    expr d   = harness::tmpdir[];
    expr obj = harness::cat[[d, "/f.o"]];
    expr h   = harness::cat[[d, "/harness.c"]];
    if[!have[gcc[t]]] {
        test::skip[harness::cat[["no ", gcc[t]]]];
        return;
    };
    harness::write[h, "extern int sigcc_features_main(void);\nint main(void) { return sigcc_features_main() == 42 ? 0 : 1; }\n"];
    if[!ok[[G_cc1, harness::cat[["--sigil-target=", t]], "-Dmain=sigcc_features_main", "-c", "-o", obj, src], "sigcc"]] {
        return;
    };
    if[!ok[["readelf", "-h", obj], "readelf"]] {
        return;
    };
    expr exe = harness::cat[[d, "/f"]];
    expr ho  = harness::cat[[d, "/harness.o"]];
    if[!ok[[gcc[t], "-c", h, "-o", ho], "harness.c"]] {
        return;
    };
    // sigld, with the target's static C library (as sigc links)
    expr lgcc = dir_of[strings::trim[r[[gcc[t], "-print-libgcc-file-name"]].out]];
    expr libc = dir_of[file_of[t, "libc.a"]];
    if[!ok[[G_sigld, "--no-incremental", file_of[t, "crt1.o"], file_of[t, "crti.o"], file_of[t, "crtbeginT.o"], ho, obj,
            harness::cat[["-L", lgcc]], harness::cat[["-L", libc]], "-lm", "-lgcc", "-lgcc_eh", "-lc", file_of[t, "crtend.o"],
            file_of[t, "crtn.o"], "-o", exe], "sigld link"]] {
        return;
    };
    test::eq[on[t, exe].code, 0];
}

// everything after the first line
func tail1[s: str] return[str] {
    expr k = strings::find_byte[s, 10 as u8];
    if[k < 0] {
        return "";
    };
    return harness::cat[[s[k + 1 until s.len as i64] as str]];
}

func decls_case[name: str] {
    expr t   = target_of[name];
    expr hdr = harness::cat[["tests/integration/sigcc/", base_of[name], ".h"]];
    expr d   = harness::tmpdir[];
    expr out = harness::cat[[d, "/x.decls"]];
    if[!ok[[G_cc1, "--emit-decls", "-x", "c", harness::cat[["--sigil-target=", t]], "-o", out, hdr], "sigcc --emit-decls"]] {
        return;
    };
    harness::eq_text["the decls (after the target line)", tail1[harness::read[out]], tail1[harness::read[harness::with_ext[hdr, ".decls"]]]];
}

func invalid_case[name: str] {
    expr hdr = harness::cat[["tests/integration/sigcc/", name, ".h"]];
    expr d   = harness::tmpdir[];
    mut want: str = "";
    if[strings::ends_with[name, "/unsigned_enum_overflow"]] { set want = "integer literal exceeds the 64-bit range"; };
    if[strings::ends_with[name, "/mixed_signed_u64_enum"]] { set want = "128-bit backing type, which sigcc does not support"; };
    if[strings::ends_with[name, "/static_assert"]] { set want = "static assertion failed: intentional static assertion failure"; };
    expr x = r[[G_cc1, "--emit-decls", "-x", "c", "-o", harness::cat[[d, "/x.decls"]], hdr]];
    test::check[x.code != 0, "unexpectedly accepted"];
    test::check[want.len > 0 && strings::contains[harness::cat[[x.out, x.err]], want], harness::cat[["rejected for an unexpected reason:\n", x.out, x.err]]];
}

func idirafter_case[n: str] {
    expr d = harness::tmpdir[];
    harness::mkdirs[harness::cat[[d, "/inc"]]];
    harness::write[harness::cat[[d, "/inc/sigma_idirafter_only.h"]], "#define SIGMA_IDIRAFTER_VALUE 42\n"];
    harness::write[harness::cat[[d, "/probe.c"]], "#include <sigma_idirafter_only.h>\n#if SIGMA_IDIRAFTER_VALUE != 42\n#error \"-idirafter did not load the requested header\"\n#endif\nint main(void) { return SIGMA_IDIRAFTER_VALUE; }\n"];
    ok[[G_sigcc, "-idirafter", harness::cat[[d, "/inc"]], "-S", "-o", harness::cat[[d, "/probe.sigil"]], harness::cat[[d, "/probe.c"]]], "the header in the -idirafter directory"];
}

// GNU attributes sigcc cannot honour are errors, not silently dropped
func unsupported_attr_case[n: str] {
    expr d   = harness::tmpdir[];
    expr src = ["int f(void) { return 1; }\nint g(void) __attribute__((alias(\"f\")));\n", "void done(int *p);\nint f(void) { int x __attribute__((__cleanup__(done))) = 1; return x; }\n"];
    over[i = 0 until 2] {
        harness::write[harness::cat[[d, "/a.c"]], src[i]];
        expr x = r[[G_sigcc, "-S", "-o", harness::cat[[d, "/a.sigil"]], harness::cat[[d, "/a.c"]]]];
        test::check[x.code != 0, "unexpectedly accepted"];
        test::check[strings::contains[harness::cat[[x.out, x.err]], "this attribute is not supported"], harness::cat[["rejected for an unexpected reason:\n", x.out, x.err]]];
    };
}

// vectors, and the structs and unions that hold them, between sigcc's code
// and gcc's, each way. gcc stays at -O0: at -O2 its own arm64 va_arg of a
// struct of vectors does not read what its own calls pass.
func vector_abi_case[name: str] {
    expr t   = harness::cat[[name[11 until name.len as i64] as str]]; // after vector-abi-
    expr d   = harness::tmpdir[];
    expr src = "tests/integration/sigcc/vector_abi.c";
    expr tgt = harness::cat[["--sigil-target=", t]];
    expr p   = [harness::cat[[d, "/sr.o"]], harness::cat[[d, "/sv.o"]], harness::cat[[d, "/se.o"]], harness::cat[[d, "/gr.o"]], harness::cat[[d, "/ge.o"]]];
    if[!ok[[G_sigcc, tgt, "-O2", "-DCALLER", "-c", src, "-o", p[0]], "sigcc caller"]] { return; };
    if[!ok[[G_sigcc, tgt, "-O2", "-DCALLER", "-DVARIADIC", "-c", src, "-o", p[1]], "sigcc variadic caller"]] { return; };
    if[!ok[[G_sigcc, tgt, "-O2", "-DCALLEE", "-c", src, "-o", p[2]], "sigcc callee"]] { return; };
    if[!ok[[gcc[t], "-w", "-Wno-psabi", "-DCALLER", "-c", src, "-o", p[3]], "gcc caller"]] { return; };
    if[!ok[[gcc[t], "-w", "-Wno-psabi", "-DCALLEE", "-c", src, "-o", p[4]], "gcc callee"]] { return; };
    expr mix = [[p[1], p[4], "sigcc calls gcc"], [p[3], p[2], "gcc calls sigcc"], [p[0], p[2], "sigcc calls sigcc"]];
    over[i = 0 until 3] {
        expr exe = harness::cat[[d, "/x"]];
        if[!ok[[gcc[t], "-static", mix[i][0], mix[i][1], "-o", exe], "link"]] { return; };
        expr x = on[t, exe];
        test::check[x.code == 42, harness::cat[[mix[i][2], ":\n", x.out, x.err]]];
    };
}

// ---- PIC, GOT and TLS through sigcc -c and sigld ------------------------------------

mut G_rv64_rcrt1: bool = false;

func relocs_ie[t: str] return[vector[str]] {
    mut v = harness::lines[""];
    expr a     = [["R_X86_64_GOTTPOFF", "R_X86_64_REX_GOTPCRELX"], ["R_AARCH64_TLSIE_ADR_GOTTPREL_PAGE21", "R_AARCH64_ADR_GOT_PAGE"], ["R_RISCV_TLS_GOT_HI20", "R_RISCV_GOT_HI20"]];
    mut k: i64 = 2;
    if[strings::equal[t, "amd64"]] { set k = 0; };
    if[strings::equal[t, "arm64"]] { set k = 1; };
    over[i = 0 until 2] {
        match v.push[a[k][i]] {
            Ok[x] => {},
            Err[e] => {},
        };
    };
    return v;
}

func reloc_gd[t: str] return[str] {
    if[strings::equal[t, "amd64"]] { return "R_X86_64_TLSGD"; };
    if[strings::equal[t, "arm64"]] { return "R_AARCH64_TLSGD_ADR_PAGE21"; };
    return "R_RISCV_TLS_GD_HI20";
}

// pic-T-MODE: MODE is fPIE, fPIC or nopic
func pic_case[name: str] {
    expr mode = target_of[name];
    expr t    = target_of[base_of[name]];
    expr cc   = gcc[t];
    if[!have[cc]] {
        test::skip[harness::cat[["no ", cc]]];
        return;
    };
    mut flag: str = "";
    if[strings::equal[mode, "fPIE"]] { set flag = "-fPIE"; };
    if[strings::equal[mode, "fPIC"]] { set flag = "-fPIC"; };
    expr pic = "tests/integration/sigcc-pic";
    expr d   = harness::tmpdir[];
    expr o   = harness::cat[[d, "/pic"]];
    expr st  = harness::cat[["--sigil-target=", t]];
    // the flag is an argument only when there is one
    mut lib  = cmd::new[];
    lib.arg[G_sigcc]; lib.arg[st]; lib.arg["-c"];
    if[flag.len > 0] { lib.arg[flag]; };
    lib.arg[harness::cat[[pic, "/tls_lib.c"]]]; lib.arg["-o"]; lib.arg[harness::cat[[o, ".lib.o"]]];
    mut mn = cmd::new[];
    mn.arg[G_sigcc]; mn.arg[st]; mn.arg["-c"];
    if[flag.len > 0] { mn.arg[flag]; };
    mn.arg[harness::cat[[pic, "/tls_main.c"]]]; mn.arg["-o"]; mn.arg[harness::cat[[o, ".main.o"]]];
    if[harness::run[lib].code != 0 || harness::run[mn].code != 0] {
        test::fail["compile"];
        return;
    };
    // -fPIE: initial-exec TLS through the GOT; -fPIC: general-dynamic TLS;
    // neither: direct and local-exec forms
    expr relocs = r[["readelf", "-rW", harness::cat[[o, ".main.o"]]]].out;
    mut want = relocs_ie[t];
    if[strings::equal[mode, "fPIC"]] {
        set want = harness::lines[reloc_gd[t]];
    } elif[strings::equal[mode, "nopic"]] {
        match want.push[reloc_gd[t]] {
            Ok[x] => {},
            Err[e] => {},
        };
    };
    over[i = 0 until want.count[]] {
        if[flag.len > 0] {
            test::check[strings::contains[relocs, want.get[i]], harness::cat[["no ", want.get[i]]]];
        } else {
            test::check[!strings::contains[relocs, want.get[i]], harness::cat[["unexpected ", want.get[i]]]];
        };
    };
    expr libc = dir_of[file_of[t, "libc.a"]];
    expr lgcc = dir_of[strings::trim[r[[cc, "-print-libgcc-file-name"]].out]];
    expr dso  = dir_of[file_of[t, "libc.so"]];
    if[ok[[G_sigld, "--no-incremental", file_of[t, "crt1.o"], file_of[t, "crti.o"], file_of[t, "crtbeginT.o"],
           harness::cat[[o, ".lib.o"]], harness::cat[[o, ".main.o"]], harness::cat[["-L", lgcc]], harness::cat[["-L", libc]],
           "-lm", "-lgcc", "-lgcc_eh", "-lc", file_of[t, "crtend.o"], file_of[t, "crtn.o"], "-o", harness::cat[[o, ".static"]]], "sigld static"]] {
        test::eq[on[t, harness::cat[[o, ".static"]]].code, 0];
    };
    if[strings::equal[mode, "fPIE"]] {
        if[!strings::equal[t, "rv64"] || G_rv64_rcrt1] {
            expr pie = harness::cat[[o, ".pie"]];
            if[ok[[G_sigld, "--no-incremental", "-static-pie", file_of[t, "rcrt1.o"], file_of[t, "crti.o"], file_of[t, "crtbeginS.o"],
                   harness::cat[[o, ".lib.o"]], harness::cat[[o, ".main.o"]], harness::cat[["-L", lgcc]], harness::cat[["-L", libc]],
                   "-lgcc", "-lgcc_eh", "-lc", file_of[t, "crtendS.o"], file_of[t, "crtn.o"], "-o", pie], "sigld static PIE"]] {
                test::check[strings::contains[r[["readelf", "-h", pie]].out, "DYN"], "the static PIE is not ET_DYN"];
                test::eq[on[t, pie].code, 0];
            };
        };
        // (the rv64 cross sysroot may ship no rcrt1.o: then no static PIE)
        expr dyn = harness::cat[[o, ".dyn"]];
        if[ok[[G_sigcc, st, "-c", "-fPIE", harness::cat[[pic, "/dyn_main.c"]], "-o", harness::cat[[o, ".dyn.o"]]], "dyn_main.c"]
           && ok[[G_sigld, "--no-incremental", "-dynamic", "-rpath", dso, file_of[t, "crt1.o"], file_of[t, "crti.o"], file_of[t, "crtbegin.o"],
                  harness::cat[[o, ".lib.o"]], harness::cat[[o, ".dyn.o"]], harness::cat[["-L", dso]], "-lc",
                  file_of[t, "crtend.o"], file_of[t, "crtn.o"], "-o", dyn], "sigld dynamic"]] {
            test::eq_str[strings::trim[on[t, dyn].out], "env"];
        };
    };
    if[strings::equal[mode, "fPIC"]] {
        // general-dynamic objects into a sigld -shared library, loaded by a
        // sigld-linked and by a GNU-ld-linked program
        expr sod = harness::cat[[o, ".so"]];
        harness::mkdirs[sod];
        expr so = harness::cat[[sod, "/libpic.so"]];
        if[ok[[G_sigld, "--no-incremental", "-shared", "-soname", "libpic.so", harness::cat[[o, ".lib.o"]], harness::cat[["-L", dso]], "-lc", "-o", so], "sigld -shared"]] {
            test::check[strings::contains[r[["readelf", "-h", so]].out, "DYN (Shared"], "not a shared object"];
            test::check[harness::glob_in[r[["readelf", "-d", so]].out, "SONAME*libpic.so"], "no SONAME"];
        };
        expr eo = harness::cat[[o, ".exe.o"]];
        if[ok[[G_sigcc, st, "-c", "-fPIE", harness::cat[[pic, "/tls_main.c"]], "-o", eo], "tls_main.c -fPIE"]] {
            expr se = harness::cat[[sod, "/sigld-exe"]];
            if[ok[[G_sigld, "--no-incremental", "-dynamic", "-rpath", harness::cat[[dso, ":", sod]], file_of[t, "crt1.o"], file_of[t, "crti.o"],
                   file_of[t, "crtbegin.o"], eo, so, harness::cat[["-L", dso]], "-lc", file_of[t, "crtend.o"], file_of[t, "crtn.o"], "-o", se], "sigld program + sigld -shared library"]] {
                test::eq[on[t, se].code, 0];
            };
            expr ge = harness::cat[[sod, "/gnu-exe"]];
            if[ok[[cc, eo, harness::cat[["-L", sod]], "-lpic", harness::cat[["-Wl,-rpath,", sod]], "-o", ge], "GNU ld program + sigld -shared library"]] {
                test::eq[on[t, ge].code, 0];
            };
        };
    };
}

// ---- sigc --shared and --pie --------------------------------------------------------

func sigc_case[name: str] {
    expr t  = target_of[name];
    expr cc = gcc[t];
    if[!have[cc]] {
        test::skip[harness::cat[["no ", cc]]];
        return;
    };
    expr pic = "tests/integration/sigcc-pic";
    expr w   = harness::tmpdir[];
    expr so  = harness::cat[[w, "/libmath.so"]];
    if[ok[[G_sigc, harness::cat[[pic, "/mathlib.sig"]], "-t", t, "--shared", "-o", so], "sigc --shared"]] {
        test::check[strings::contains[r[["readelf", "-h", so]].out, "DYN (Shared"], "sigc --shared: not a shared object"];
        expr user = harness::cat[[w, "/use"]];
        if[ok[[cc, harness::cat[[pic, "/use_mathlib.c"]], harness::cat[["-L", w]], "-lmath", harness::cat[["-Wl,-rpath,", w]], "-o", user], "use_mathlib.c"]] {
            test::eq[on[t, user].code, 0];
        };
    };
    if[strings::equal[t, "rv64"] && !G_rv64_rcrt1] {
        io::print["  sigc --pie [rv64]: skipped, the sysroot has no rcrt1.o (static-PIE CRT)\n"];
        return;
    };
    expr pie = harness::cat[[w, "/pie"]];
    if[ok[[G_sigc, harness::cat[[pic, "/pie_prog.sig"]], "-t", t, "--pie", "-o", pie], "sigc --pie"]] {
        test::check[strings::contains[r[["readelf", "-h", pie]].out, "DYN (Position"], "sigc --pie: not a PIE"];
        test::eq_str[strings::trim[on[t, pie].out], "pie 42"];
    };
}

func main[] return[i64] {
    harness::begin[];
    set G_sigc  = harness::sigc_or["build/sigc"];
    set G_sigcc = harness::tool["SIGCC", "build/sigcc"];
    set G_cc1   = harness::tool["SIGCC_DRIVER", "tools/compiler-tools/sigcc"];
    set G_sigld = harness::tool["SIGLD", "build/sigld"];
    // Ubuntu 24.04's libc6-dev-riscv64-cross ships no rcrt1.o (static PIE's
    // startup object): a sysroot gap, not a linker regression
    if[have[gcc["rv64"]]] {
        expr rc = file_of["rv64", "rcrt1.o"];
        set G_rv64_rcrt1 = !strings::equal[rc, "rcrt1.o"] && harness::exists[rc];
    };
    expr ts = ["amd64", "arm64", "rv64"];
    expr cs = harness::files["tests/integration/sigcc", ".c"];
    over[i = 0 until cs.count[]] {
        expr f = cs.get[i];
        if[strings::contains[f, "/sigcc/decls/"] || strings::contains[f, "/sigcc/invalid/"]] {
            continue;
        };
        expr base = harness::cat[[f[24 until f.len as i64 - 2] as str]]; // after tests/integration/sigcc/
        over[j = 0 until ts.len] {
            test::case_arg[harness::cat[[base, "-", ts[j]]], fixture_case, harness::cat[[base, "-", ts[j]]], 0];
        };
    };
    expr hs = harness::files["tests/integration/sigcc/decls", ".h"];
    over[i = 0 until hs.count[]] {
        expr f    = hs.get[i];
        expr base = harness::cat[[f[24 until f.len as i64 - 2] as str]];
        over[j = 0 until ts.len] {
            test::case_arg[harness::cat[[base, "-", ts[j]]], decls_case, harness::cat[[base, "-", ts[j]]], 0];
        };
    };
    expr iv = harness::files["tests/integration/sigcc/invalid", ".h"];
    over[i = 0 until iv.count[]] {
        expr f    = iv.get[i];
        expr base = harness::cat[[f[24 until f.len as i64 - 2] as str]];
        test::case_arg[base, invalid_case, base, 0];
    };
    harness::case["idirafter", idirafter_case];
    harness::case["unsupported-attributes", unsupported_attr_case];
    over[j = 0 until ts.len] {
        expr nm = harness::cat[["vector-abi-", ts[j]]];
        test::case_arg[nm, vector_abi_case, nm, 0];
    };
    if[harness::exists[G_sigld]] {
        expr modes = ["fPIE", "fPIC", "nopic"];
        over[j = 0 until ts.len] {
            over[k = 0 until modes.len] {
                expr nm = harness::cat[["pic-", ts[j], "-", modes[k]]];
                test::case_arg[nm, pic_case, nm, 0];
            };
        };
        if[harness::exists[G_sigc]] {
            over[j = 0 until ts.len] {
                expr nm = harness::cat[["sigc-", ts[j]]];
                test::case_arg[nm, sigc_case, nm, 0];
            };
        };
    } else {
        test::case_skip["pic", harness::cat[[G_sigld, " not built"]]];
    };
    return harness::finish[];
}
