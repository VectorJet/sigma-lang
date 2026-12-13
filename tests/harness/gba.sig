/*
 * tests/harness/gba.sig — every GBA ROM links (no emulator), a
 * std::test::harness program (it replaced tools/gba/test_build.sh). This is
 * the regression gate for runtime/gba/gba.ld: libgcc objects with EHABI
 * unwind tables (.ARM.exidx / .ARM.extab) must land in the ROM's .text image,
 * not as orphans overlapping the .data load address.
 *
 *   tests/gba/unwind.sig     an i64 division pulls in _divdi3.o, whose
 *                            .ARM.exidx used to overlap .data
 *   packdemo                 examples/gba/packdemo, the asset-heavy pipeline
 *                            (Tiled map, Aseprite sheet, PNG, audio)
 *   actor fixture            tests/gba/pack/fixture_actor.py, generated, with
 *                            the optional top-down Y-sort path
 *   the other .sig files directly in tests/gba and examples/gba
 *
 * Every case is skipped when the ARM toolchain or gbafix is missing.
 * Run from the repository root.
 */

use[std::test];
use[std::test::harness];
use[std::core::strings];
use[std::process::cmd];

mut G_tmp: str     = "build/gba";
mut G_missing: str = "";

func r[a: slice[str]] return[own harness::Run] {
    mut c = cmd::new[];
    c.args_from[a];
    return harness::run[c];
}

func ok[x: harness::Run, what: str] {
    if[x.code != 0] {
        test::fail[harness::cat[[what, " (exit ", harness::itoa[x.code], ")\n", harness::tail[harness::cat[[x.out, x.err]], 30]]]];
    };
}

// tools/gba/build_rom.sh SRC OUT, with the GBA_* settings unset
func rom[src: str, out: str, assets: str] return[own harness::Run] {
    // each build its own intermediates directory (crt0.o, mixer.o, ...):
    // the cases run side by side
    mut c = harness::env_cmd[["-u", "GBA_ASSETS", "-u", "GBA_SAVE", "-u", "GBA_TITLE", "-u", "GBA_CODE", harness::cat[["GBA_TMP=", harness::tmpdir[]]]]];
    if[assets.len > 0] {
        c.arg[harness::cat[["GBA_ASSETS=", assets]]];
    };
    c.arg["tools/gba/build_rom.sh"]; c.arg[src]; c.arg[out];
    return harness::run[c];
}

func out_of[src: str] return[str] {
    return harness::cat[[G_tmp, "/", harness::subst[harness::with_ext[src, ".gba"], "/", "_"]]];
}

func rom_case[src: str] {
    ok[rom[src, out_of[src], ""], "build"];
}

func packdemo_case[n: str] {
    mut c = harness::env_cmd[[harness::cat[["GBA_TMP=", harness::tmpdir[]]]]];
    c.arg["sh"]; c.arg["examples/gba/packdemo/build.sh"]; c.arg[harness::cat[[G_tmp, "/packdemo.gba"]]];
    ok[harness::run[c], "examples/gba/packdemo"];
}

// the actor fixture is generated at test time, then packed and built
func actor_case[n: str] {
    expr d = harness::cat[[G_tmp, "/actor"]];
    harness::mkdirs[d];
    expr g = r[["python3", "tests/gba/pack/fixture_actor.py", d]];
    ok[g, "fixture_actor.py"];
    if[g.code != 0] {
        return;
    };
    expr p = r[["tools/gba/gba-pack", "-q", harness::cat[[d, "/assets.toml"]], "-o", d]];
    ok[p, "gba-pack"];
    if[p.code != 0] {
        return;
    };
    ok[rom[harness::cat[[d, "/main.sig"]], harness::cat[[G_tmp, "/actor.gba"]], harness::cat[[d, "/assets.s"]]], "build"];
}

func have[prog: str] return[bool] {
    return r[["sh", "-c", harness::cat[["command -v ", prog]]]].code == 0;
}

// a case, or a skip when the toolchain is missing
func add[name: str, body: func[str] return[void], arg: str] {
    if[G_missing.len > 0] {
        test::case_skip[name, G_missing];
    } else {
        test::case_arg[name, body, arg, 0];
    };
}

func main[] return[i64] {
    harness::begin[];
    expr tools = ["arm-none-eabi-as", "arm-none-eabi-ld", "arm-none-eabi-objcopy", "arm-none-eabi-gcc"];
    over[i = 0 until tools.len] {
        if[!have[tools[i]]] {
            set G_missing = harness::cat[["no ", tools[i]]];
        };
    };
    if[G_missing.len == 0 && !have["gbafix"] && !harness::exists["/opt/devkitpro/tools/bin/gbafix"]] {
        set G_missing = "gbafix not installed";
    };
    expr tmp = harness::tool["GBA_BUILD_TMP", ""];
    if[tmp.len > 0] {
        set G_tmp = tmp;
    };
    harness::mkdirs[G_tmp];
    add["tests/gba/unwind.sig", rom_case, "tests/gba/unwind.sig"];
    add["packdemo", packdemo_case, ""];
    add["actor fixture", actor_case, ""];
    expr dirs = ["tests/gba", "examples/gba"];
    over[k = 0 until dirs.len] {
        expr fs = harness::files[dirs[k], ".sig"];
        over[i = 0 until fs.count[]] {
            expr f = fs.get[i];
            // the top level only (packdemo's own modules are its build's)
            if[strings::find_byte[f[dirs[k].len as i64 + 1 until f.len as i64] as str, 47 as u8] >= 0 || strings::equal[f, "tests/gba/unwind.sig"]] {
                continue;
            };
            add[f, rom_case, f];
        };
    };
    return harness::finish[];
}
