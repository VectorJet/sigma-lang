/*
 * compiler/cli/options.sig — command-line syntax for compiler and build flags.
 *
 * This module recognizes argv words. The driver owns the target, linker,
 * optimization and build state that those options configure.
 */

use[byte_at, cstr_addr, cstr_at, cstr_eq, cstr_len, str_of from rt];
use[drv_set_option from sigma::compiler::driver::driver];
use[cli_argv_at, cli_parse_uint from sigma::compiler::cli::args];

// An option at argv[k]: number of words consumed, zero when not a driver flag.
export func cli_driver_option[argv: i64, k: i64, argc: i64] return[i64] {
    expr a     = cstr_addr[cli_argv_at[argv, k]];
    mut v: i64 = 0;
    if[k +% 1 < argc] {
        set v = cstr_addr[cli_argv_at[argv, k +% 1]];
    };
    if[cstr_eq[a, "-O0"] == 1 || cstr_eq[a, "-O1"] == 1 || cstr_eq[a, "-O2"] == 1] {
        drv_set_option["opt", a];
        return 1;
    };
    if[cstr_eq[a, "-g"] == 1] { drv_set_option["debug", 1]; return 1; };
    if[cstr_eq[a, "-S"] == 1] { drv_set_option["emit", 1]; return 1; };
    if[cstr_eq[a, "--keep"] == 1] { drv_set_option["keep", 1]; return 1; };
    if[cstr_eq[a, "--freestanding"] == 1] { drv_set_option["freestanding", 1]; return 1; };
    if[cstr_eq[a, "--link"] == 1] { drv_set_option["link", 1]; return 1; };
    if[cstr_eq[a, "--libc"] == 1] { drv_set_option["libc", 1]; return 1; };
    if[cstr_eq[a, "--dynamic"] == 1] { drv_set_option["dynamic", 1]; return 1; };
    if[cstr_eq[a, "--pie"] == 1] { drv_set_option["pie", 1]; return 1; };
    if[cstr_eq[a, "--no-libc"] == 1] { drv_set_option["no-libc", 1]; return 1; };
    if[cstr_eq[a, "--linker=sigld"] == 1] { drv_set_option["linker", 1]; return 1; };
    if[cstr_eq[a, "--linker=cc"] == 1] { drv_set_option["linker", 2]; return 1; };
    if[cstr_eq[a, "--shared"] == 1] { drv_set_option["shared", 1]; return 1; };
    if[cstr_eq[a, "--pic-shared"] == 1] { drv_set_option["pic-shared", 1]; return 1; };
    if[cstr_eq[a, "--small-image"] == 1] { drv_set_option["small-image", 1]; return 1; };
    if[cstr_eq[a, "--build-target"] == 1] { drv_set_option["build-target", 1]; return 1; };
    if[cstr_eq[a, "--force"] == 1] { drv_set_option["force", 1]; return 1; };
    if[cstr_eq[a, "--plan"] == 1] { drv_set_option["plan", 1]; return 1; };
    if[cstr_eq[a, "-v"] == 1] { drv_set_option["verbose", 1]; return 1; };
    if[v == 0] {
        return 0;
    };
    if[cstr_eq[a, "-t"] == 1 || cstr_eq[a, "--target"] == 1] {
        drv_set_option["target", v];
        return 2;
    };
    if[cstr_eq[a, "--runtime"] == 1] {
        drv_set_option["runtime", v];
        return 2;
    };
    if[cstr_eq[a, "--entry"] == 1] { drv_set_option["entry", v]; return 2; };
    if[cstr_eq[a, "-l"] == 1] { drv_set_option["library-name", v]; return 2; };
    if[cstr_eq[a, "--rpath"] == 1] { drv_set_option["rpath", v]; return 2; };
    if[cstr_eq[a, "--dynamic-linker"] == 1] { drv_set_option["dynamic-linker", v]; return 2; };
    if[cstr_eq[a, "--link-output"] == 1] { drv_set_option["link-output", v]; return 2; };
    if[cstr_eq[a, "--script"] == 1] { drv_set_option["script", v]; return 2; };
    if[cstr_eq[a, "--section"] == 1] { drv_set_option["section", v]; return 2; };
    if[cstr_eq[a, "--file-cfg"] == 1] { drv_set_option["file-cfg", v]; return 2; };
    if[cstr_eq[a, "--file-rule"] == 1] { drv_set_option["file-rule", v]; return 2; };
    if[cstr_eq[a, "--lib"] == 1] { drv_set_option["lib-manifest", v]; return 2; };
    if[cstr_eq[a, "--provenance"] == 1] { drv_set_option["provenance", v]; return 2; };
    if[cstr_eq[a, "--kind-file"] == 1] { drv_set_option["kind-file", v]; return 2; };
    if[cstr_eq[a, "-j"] == 1] {
        drv_set_option["jobs", cli_parse_uint[v, 0]];
        return 2;
    };
    return 0;
}

// is s an option sigc knows?
func is_known_flag[s: str] return[i64] {
    return match s {
        "-o" => 1,
        "--deps" => 1,
        "--kind-file" => 1,
        "-j" => 1,
        "--plan" => 1,
        "--force" => 1,
        "-v" => 1,
        "--keep" => 1,
        "--build" => 1,
        "--build-target" => 1,
        "--lib" => 1,
        "--whole" => 1,
        "--no-receipt" => 1,
        "--no-settings" => 1,
        "--profile" => 1,
        "--test" => 1,
        "--test-members" => 1,
        "--harness" => 1,
        "--file-cfg" => 1,
        "--file-rule" => 1,
        "--fix" => 1,
        "--maybe" => 1,
        _ => 0,
    };
}

// 0: parent-only, do not forward; 1: also pass to separate module compiles.
export func cli_option_forward[a: i64, unit_mode: i64] return[i64] {
    if[byte_at[a, 0] != '-' as i64] { return 0; };
    if[is_known_flag[str_of[a, cstr_len[cstr_at[a]]]] == 1 || unit_mode != 0] {
        return 0;
    };
    return 1;
}

// Internal separate-compilation options: 0 when argv[k] is not one.
export func cli_unit_option[a: i64] return[i64] {
    if[cstr_eq[a, "--unit"] == 1] { return 1; };
    if[cstr_eq[a, "--unit-root"] == 1] { return 2; };
    if[cstr_eq[a, "--unit-cache"] == 1] { return 3; };
    if[cstr_eq[a, "--unit-key"] == 1] { return 4; };
    if[cstr_eq[a, "--unit-map"] == 1] { return 5; };
    if[cstr_eq[a, "--unit-progdir"] == 1] { return 6; };
    if[cstr_eq[a, "--unit-with"] == 1] { return 7; };
    return 0;
}
