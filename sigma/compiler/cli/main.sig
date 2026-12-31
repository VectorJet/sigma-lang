/*
 * compiler/cli/main.sig — sigc's entry (book 32.4, 28.1).
 *
 *   sigc <file.sig> [more.sig ...] [-o exe]   compile and link (driver.sig)
 *   sigc -S <file.sig> [-o out.sigil]         stop at sigIL
 *   sigc --build [build.sig | dir] [target ...]   run a build file (book 24.3)
 *   sigc --tokens / --ast [--fragment] / --parse <file.sig>
 *
 * More than one source compiles them as one program (a build target's
 * sources): the file defining main is the root, the others are modules.
 *
 * A program is compiled module by module (book 18.12, unit.sig): this
 * process loads the modules, then runs itself with --unit for each one
 * whose key changed, and links. -S, --library and --whole compile the
 * whole program in this process instead.
 *
 * Exit status: 0 on success, 1 when diagnostics reported errors, 2 on
 * usage or I/O failure, 3 when sigil or a C compile fails, 4 when the link
 * fails.
 */

use[
    pr_abort,
    pr_begin,
    pr_build_receipt,
    pr_outer,
    pr_set_receipt,
    progress_cli,
    from sigma::compiler::driver::progress
];
use[tok_pos from sigma::compiler::infrastructure::lexer::scanner];
use[
    F_ZORK,
    OPT_CONTRACT_OFF,
    OPT_DENY_UNCHECKED,
    OPT_INTERNALS,
    OPT_LIBRARY,
    OPT_NO_BOUNDS,
    OPT_NO_TRACES,
    OPT_REPORT_CHECKS,
    OPT_UNSAFE_PTRS,
    OPT_UNSAFE_UNION,
    PH_CODEGEN,
    PH_DRIVER,
    TOK_SIZE,
    T_BANG,
    from defs
];
use[N_BINARY, N_ERRSET, N_FUNC, N_STORE, N_TYPEDEF from syntax];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_data,
    buf_int,
    buf_len,
    buf_mem,
    buf_new,
    byte_at,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_eq,
    cstr_len,
    dir_exists,
    err_cstr,
    fe_alloc,
    fe_alloc_log,
    fe_alloc_total,
    fe_cstr_of,
    fe_fa_check_set,
    fe_fa_peak,
    fe_region_set,
    fe_syscall,
    fe_waste_buf,
    fe_waste_grow,
    mem_eq,
    opt_clear,
    opt_on,
    opt_set,
    out_buf,
    path_exists,
    read_file,
    rt_install_segv,
    write_file,
    from rt
];
use[
    node_a,
    node_b,
    node_c,
    node_flags,
    node_kind,
    node_next,
    node_set_a,
    node_set_b,
    node_set_next,
    node_src,
    from node
];
use[as_tok, tok_txt from records];
use[zork_add_source from sigma::zork::sources];
use[hooks_init from sigma::compiler::cli::hooks_init];
use[
    hook_add_icdecl,
    hook_dir_of,
    hook_main_internc_names,
    hook_module_name_of,
    hook_test_member_begin,
    hook_test_member_end,
    hook_test_member_index,
    from sigma::compiler::core::hooks
];
use[lex_tokens_mapped from sigma::compiler::infrastructure::lexer::scanner];
use[use_graph_only, use_mod_path from sigma::compiler::features::use::resolve];
use[lz_test_build from sigma::compiler::features::use::resolve];
use[zork_reason, zork_ref, zork_what from sigma::zork::context];
use[zork_set_tone from sigma::zork::tone];
use[zork_set_prose from sigma::zork::prose];
use[zh_about_found, zh_about_on, zh_about_set from sigma::zork::related];
use[zork_explain_card from sigma::zork::render];
use[explain_cli from sigma::compiler::cli::explain];
use[
    zork_apply_fixes,
    zork_error_count,
    zork_finish,
    zork_fix_enabled,
    zork_flush,
    zork_init,
    zork_report,
    zork_report_total,
    zork_set_fix_mode,
    zork_set_format,
    zork_set_max_errors,
    zork_set_utf8,
    from sigma::zork::zork
];
use[sd_cli from sigma::compiler::cli::decl];
use[lex_count, lex_init, lex_source from sigma::compiler::infrastructure::lexer::scanner];
use[zork_source_len, zork_source_text from sigma::zork::sources];
use[
    parse_program,
    parse_reset_test_glue,
    parse_set_testmode,
    parse_test_glue,
    from sigma::compiler::infrastructure::parser::program
];
use[parse_set_skip_bodies from sigma::compiler::features::functions::parse];
use[
    add_script_main,
    script_blank_shebang,
    script_caps_begin,
    script_check_tokens,
    script_path,
    script_set_mode,
    from sigma::compiler::features::script::script
];
use[
    load_module_uses,
    package_unit_members,
    try_module,
    use_add_header,
    use_add_libdir,
    use_add_unit_source,
    use_check_cycles,
    use_init,
    use_ntopo,
    use_set_progdir,
    use_set_root,
    use_topo,
    from sigma::compiler::features::use::resolve
];
use[ast_dump from sigma::compiler::infrastructure::parser::astdump];
use[types_init from sigma::compiler::infrastructure::types::database];
use[types_set_modpath from sigma::compiler::infrastructure::types::scope];
use[sema_run from sigma::compiler::infrastructure::sema::driver];
use[
    sema_add_module,
    sema_module_count,
    sema_module_prog,
    sema_set_module_script,
    sema_set_module_sym,
    sema_set_order,
    sema_set_unit,
    from sigma::compiler::infrastructure::sema::modules
];
use[cte_set_limit from sigma::compiler::features::comptime::eval];
use[gen_program from sigma::compiler::infrastructure::sigil::program];
use[cdecls_translate from sigma::compiler::features::interop::cdecls];
use[project_apply_mode from sigma::compiler::features::build::project];
use[
    fe_note_input,
    fe_note_nocache,
    module_root_dir,
    module_toml,
    path_abs,
    project_root_dir,
    project_set_root,
    write_deps,
    from sigma::compiler::driver::toml
];
use[
    profile_debug,
    profile_known,
    profile_opt,
    settings_check,
    settings_words,
    from sigma::compiler::driver::settings
];
use[
    drv_cleanup,
    drv_config,
    drv_defaults,
    drv_emit,
    drv_entry,
    drv_file_cfg,
    drv_finish,
    drv_forcelink,
    drv_getenv,
    drv_init,
    drv_internc,
    drv_libdir,
    drv_link_dir,
    drv_opt_flag,
    drv_set_emit,
    drv_set_option,
    drv_set_outbase,
    drv_spawn,
    drv_style_init,
    drv_utf8,
    drv_wait,
    drv_wstatus,
    gget_G_self,
    from sigma::compiler::driver::driver
];
use[drv_build_file, drv_build_target, drv_host from sigma::compiler::features::build::schedule];
use[
    build_has_main,
    build_runner_main,
    build_task_run,
    harness_cli,
    test_cli,
    tool_own,
    tool_root,
    from sigma::compiler::features::build::runner
];
use[SYS_CLOSE, SYS_DUP2, SYS_OPEN, SYS_WRITE from defs];
use[
    cat2,
    dir_or_dot,
    ends_with,
    int_text,
    line_end,
    starts_with,
    vec_at,
    vec_len,
    vec_new,
    vec_push,
    vec_words,
    from util
];
use[
    unit_batch_member,
    unit_cache_gc,
    unit_cache_gc_auto,
    unit_canon,
    unit_child_finish,
    unit_forward,
    unit_library,
    unit_load_deplibs,
    unit_mode,
    unit_prebuilt_off,
    unit_program,
    unit_set,
    unit_set_test,
    unit_tmp_base,
    from sigma::compiler::driver::unit
];
use[cli_argv_at, cli_parse_uint from sigma::compiler::cli::args];
use[cli_driver_option, cli_option_forward, cli_unit_option from sigma::compiler::cli::options];
use[cache_cli from sigma::compiler::cli::cache];
use[buildlib_cli from sigma::compiler::cli::buildlib];
use[run_cli, run_program from sigma::compiler::cli::run];
use[handoff_query from sigma::compiler::features::build::handoff];
use[repl_cli from sigma::compiler::cli::repl];
use[env_cli, init_cli, targets_cli, version_cli from sigma::compiler::cli::env];
use[cli_help_command, cli_help_commands, cli_help_flags, cli_version from sigma::compiler::cli::help];
use[binary_lhs, binary_operator from sigma::compiler::features::expressions::ast];
use[func_ret from sigma::compiler::features::functions::ast];

mut G_whole: i64       = 0; // --whole: one process compiles the whole program
mut G_harness: i64     = 0; // --harness NAME: the custom test harness function, or 0
mut G_test: i64        = 0; // --test: compile the root's tests with the std::test harness
mut G_testmembers: i64 = 0; // --test-members: a sigc test batch of test builds
mut G_nosettings: i64  = 0; // --no-settings: SIGMA.toml's settings do not apply
mut G_profile: i64     = 0; // --profile NAME, or 0
mut G_fix: i64         = 0; // --fix: apply machine edits after checking
mut G_fix_maybe: i64   = 0; // --maybe: include maybe edits too
mut G_nit: i64         = 0; // --nit: lint the checked program (an analyzer, see below)
mut G_parse_only: i64  = 0; // --syntax-parse: the analyzer gets the root's parse, no sema

/*
 * The analyzer: what --nit runs on the checked program. sigc has none; the
 * nit runner (std/nit/driver.sig) links this frontend, sets its lints here
 * and calls fe_main (docs/internals/tooling-out-of-compiler.md, N2).
 */
func no_analyze[prog: i64, path: i64] return[i64] {
    err_cstr["sigc: --nit needs the nit runner: use sigc nit\n"];
    return 2;
}

func no_tokens[toks: i64, n: i64] {}

func no_level[arg: i64] {}

mut H_analyze: func[i64, i64] return[i64] = no_analyze;
mut H_tokens: func[i64, i64] return[void] = no_tokens;
mut H_level: func[i64] return[void]       = no_level;

export func fe_set_analyzer[
    run: func[i64, i64] return[i64],
    tokens: func[i64, i64] return[void],
    level: func[i64] return[void],
] {
    set H_analyze = run;
    set H_tokens  = tokens;
    set H_level   = level;
}

export func usage[] return[i64] {
    return cli_help_commands[2];
}

/*
 * one -C or -Z option (a is which): 0, or the exit status of a bad one. An
 * option that SIGMA.toml's [checks] can turn on has an off form, for the
 * command line to win with (driver/settings)
 */
func check_option[a: cstr, zo: i64] return[i64] {
    if[cstr_eq[zo, "contract-off"] == 1] {
        opt_set[OPT_CONTRACT_OFF];
    } elif[cstr_eq[zo, "contract-on"] == 1] {
        opt_clear[OPT_CONTRACT_OFF];
    } elif[cstr_eq[zo, "zork-traces=off"] == 1] {
        // no return traces (book 23.5.1)
        opt_set[OPT_NO_TRACES];
    } elif[cstr_eq[zo, "zork-traces=on"] == 1] {
        // the default
    } elif[cstr_eq[zo, "report-checks"] == 1] {
        opt_set[OPT_REPORT_CHECKS];
    } elif[cstr_eq[zo, "report-checks=off"] == 1] {
        opt_clear[OPT_REPORT_CHECKS];
    } elif[cstr_eq[zo, "deny-unchecked"] == 1] {
        opt_set[OPT_DENY_UNCHECKED];
    } elif[cstr_eq[zo, "deny-unchecked=off"] == 1] {
        opt_clear[OPT_DENY_UNCHECKED];
    } elif[cstr_eq[zo, "bounds-check=off"] == 1] {
        opt_set[OPT_NO_BOUNDS];
    } elif[cstr_eq[zo, "unsafe-pointers"] == 1] {
        opt_set[OPT_UNSAFE_PTRS];
    } elif[cstr_eq[zo, "unsafe-pointers=off"] == 1] {
        opt_clear[OPT_UNSAFE_PTRS];
    } elif[cstr_eq[zo, "internals"] == 1] {
        opt_set[OPT_INTERNALS];
    } elif[cstr_eq[zo, "unsafe-union-cast"] == 1] {
        opt_set[OPT_UNSAFE_UNION];
    } elif[cstr_eq[zo, "unsafe-union-cast=off"] == 1] {
        opt_clear[OPT_UNSAFE_UNION];
    } elif[starts_with[zo, "zork-tone="] == 1] {
        // the voice of Zork's explanations (an easter egg, sigma/zork/tone)
        if[zork_set_tone[zo +% 10] == 0] {
            err_cstr["sigc: unknown zork tone "];
            err_cstr[cstr_at[zo +% 10]];
            err_cstr["\n"];
            return 2;
        };
    } elif[cstr_eq[zo, "zork-prose"] == 1 || cstr_eq[zo, "zork-prose=on"] == 1] {
        // a report's explanation as a paragraph (book 23.12.1)
        zork_set_prose[1];
    } elif[cstr_eq[zo, "zork-prose=off"] == 1] {
        zork_set_prose[0];
    } elif[starts_with[zo, "zork-about="] == 1] {
        // sig explain --about (cli/explain): one report only
        if[zh_about_set[zo +% 11] == 0] {
            return usage[];
        };
    } elif[starts_with[zo, "zork-format="] == 1] {
        if[cstr_eq[zo +% 12, "json"] == 1] {
            zork_set_format[1];
        } elif[cstr_eq[zo +% 12, "text"] == 1] {
            zork_set_format[0];
        } else {
            err_cstr["sigc: unknown zork format "];
            err_cstr[cstr_at[zo +% 12]];
            err_cstr["\n"];
            return 2;
        };
    } elif[starts_with[zo, "zork-max-errors="] == 1] {
        // stop after N errors (0: never), default 20
        expr n = cli_parse_uint[zo +% 16, 1];
        if[n < 0] {
            err_cstr["sigc: invalid unsigned integer for -Z zork-max-errors: "];
            err_cstr[cstr_at[zo +% 16]];
            err_cstr["\n"];
            return 2;
        };
        zork_set_max_errors[n];
    } elif[starts_with[zo, "cte-ops="] == 1] {
        expr n = cli_parse_uint[zo +% 8, 1];
        if[n < 0] {
            err_cstr["sigc: invalid unsigned integer for -Z cte-ops: "];
            err_cstr[cstr_at[zo +% 8]];
            err_cstr["\n"];
            return 2;
        };
        cte_set_limit[1, n];
    } elif[starts_with[zo, "cte-depth="] == 1] {
        expr n = cli_parse_uint[zo +% 10, 1];
        if[n < 0] {
            err_cstr["sigc: invalid unsigned integer for -Z cte-depth: "];
            err_cstr[cstr_at[zo +% 10]];
            err_cstr["\n"];
            return 2;
        };
        cte_set_limit[2, n];
    } elif[cstr_eq[zo, "bounds-check=on"] == 1] {
        opt_clear[OPT_NO_BOUNDS];
    } else {
        err_cstr["sigc: unknown option "];
        err_cstr[a];
        err_cstr[" "];
        err_cstr[cstr_at[zo]];
        err_cstr["\n"];
        return 2;
    };
    return 0;
}

/*
 * the root module's SIGMA.toml settings (driver/settings), applied and
 * forwarded as if they had been typed; what was typed wins
 */
func apply_settings[path: i64, argc: i64, argv: i64] {
    expr t = module_toml[path];
    if[G_profile != 0] {
        // read even when -O decides: a bad value is reported either way
        expr popt = profile_opt[t, G_profile];
        if[byte_of[cstr_addr[drv_opt_flag[]]] == 0] {
            drv_set_option["opt", popt];
        };
        if[profile_debug[t, G_profile] == 1] {
            drv_set_option["debug", 1];
            unit_forward["-g"];
        };
    };
    expr words = settings_words[t, argc, argv, (drv_getenv["SIGMA_JOBS"] != 0) as i64];
    expr n     = vec_len[words];
    mut k: i64 = 0;
    limit[k < n][k +%= 1] {
        expr a     = vec_at[words, k];
        expr first = k;
        if[cstr_eq[a, "-C"] == 1 || cstr_eq[a, "-Z"] == 1] {
            set k +%= 1;
            check_option[cstr_at[a], vec_at[words, k]];
        } elif[cstr_eq[a, "-L"] == 1] {
            set k +%= 1;
            use_add_libdir[vec_at[words, k]];
            drv_link_dir[vec_at[words, k]];
        } else {
            set k +%= cli_driver_option[vec_words[words], k, n] -% 1;
        };
        if[cli_option_forward[a, 0] == 1] {
            mut f: i64 = first;
            limit[f <= k][f +%= 1] {
                unit_forward[cstr_at[vec_at[words, f]]];
            };
        };
    };
}

export func fe_main[argc: i64, argv: i64] return[i64] {
    // the late-bound calls of core/hooks, before anything runs
    hooks_init[];
    // and this module's own (core/hooks: the root is imported by none)
    hook_add_icdecl[add_icdecl];
    hook_dir_of[dir_of];
    hook_main_internc_names[main_internc_names];
    hook_module_name_of[module_name_of];
    hook_test_member_begin[test_member_begin];
    hook_test_member_end[test_member_end];
    hook_test_member_index[test_member_index];
    @unsafe {
        drv_style_init[argc, argv];
        if[argc < 2] {
            return usage[];
        };
        expr first = cstr_addr[cli_argv_at[argv, 1]];
        if[cstr_eq[first, "help"] == 1] {
            if[argc < 3] {
                return cli_help_commands[0];
            };
            expr help_arg = cstr_addr[cli_argv_at[argv, 2]];
            if[cstr_eq[help_arg, "--help"] == 1 || cstr_eq[help_arg, "-h"] == 1] {
                return cli_help_flags[];
            };
            return cli_help_command[help_arg];
        };
        if[cstr_eq[first, "--help"] == 1 || cstr_eq[first, "-h"] == 1] {
            return cli_help_flags[];
        };
        if[cstr_eq[first, "--version"] == 1] {
            return cli_version[];
        };
        if[argc >= 3] {
            expr second = cstr_addr[cli_argv_at[argv, 2]];
            if[cstr_eq[second, "--help"] == 1 || cstr_eq[second, "-h"] == 1] {
                return cli_help_command[first];
            };
        };
        zork_init[];
        lex_init[];
        types_init[];
        drv_init[argc, argv];
        zork_set_utf8[drv_utf8[]];
        drv_defaults[];
        // sigc env / targets / version: the toolchain's paths and targets (cli/env)
        if[cstr_eq[first, "env"] == 1] {
            return env_cli[argc, argv];
        };
        if[cstr_eq[first, "targets"] == 1] {
            return targets_cli[argc, argv];
        };
        if[cstr_eq[first, "version"] == 1] {
            return version_cli[];
        };
        if[cstr_eq[first, "init"] == 1] {
            return init_cli[argc, argv];
        };
        // sigc decl explain|print|query <text>: declaration command (cli/decl)
        if[cstr_eq[cstr_addr[cli_argv_at[argv, 1]], "decl"] == 1] {
            return sd_cli[argc, argv];
        };
        // sigc explain WHAT: a code, lint, concept, file or declaration (cli/explain)
        if[cstr_eq[cstr_addr[cli_argv_at[argv, 1]], "explain"] == 1] {
            return explain_cli[argc, argv];
        };
        // sigc repl: the SigScript REPL (cli/repl); sigc run with no file too
        if[cstr_eq[cstr_addr[cli_argv_at[argv, 1]], "repl"] == 1 || (argc == 2 && cstr_eq[cstr_addr[cli_argv_at[argv, 1]], "run"] == 1)] {
            return repl_cli[argc, argv];
        };
        // sigc run FILE [args...]: build a program (a .sigs script) and run it (cli/run)
        if[cstr_eq[cstr_addr[cli_argv_at[argv, 1]], "run"] == 1] {
            return run_cli[argc, argv];
        };
        // sigc progress CMD [args...]: CMD under the live footer (driver/progress)
        if[cstr_eq[cstr_addr[cli_argv_at[argv, 1]], "progress"] == 1] {
            return progress_cli[argc, argv];
        };
        // sigc cache stats|gc|clean|verify: the build cache (cli/cache)
        if[cstr_eq[cstr_addr[cli_argv_at[argv, 1]], "cache"] == 1] {
            return cache_cli[argc, argv];
        };
        // sigc --build-query OP ARG...: a build driver's question (handoff.sig)
        if[cstr_eq[cstr_addr[cli_argv_at[argv, 1]], "build-query"] == 1] {
            return handoff_query[argc, argv];
        };
        // sigc build [targets...]: the project's build (build_cli below)
        if[cstr_eq[cstr_addr[cli_argv_at[argv, 1]], "build"] == 1] {
            // sigc build --lib SRC -o DIR: a library package (cli/buildlib);
            // the older `build lib` spelling still works
            if[argc > 2 && (cstr_eq[cstr_addr[cli_argv_at[argv, 2]], "--lib"] == 1 || cstr_eq[cstr_addr[cli_argv_at[argv, 2]], "lib"] == 1)] {
                return buildlib_cli[argc, argv];
            };
            return build_cli[argc, argv];
        };
        /*
         * sigc nit / fmt / test [args...]: the wrapper contract (tool_cli):
         * nit and fmt default to std's drivers (std::nit, std::fmt::source),
         * test to std::test's; test's program reads TESTS.toml or routes a
         * directory to the repo's harness
         */
        if[cstr_eq[cstr_addr[cli_argv_at[argv, 1]], "nit"] == 1 || cstr_eq[cstr_addr[cli_argv_at[argv, 1]], "fmt"] == 1 || cstr_eq[cstr_addr[cli_argv_at[argv, 1]], "doc"] == 1] {
            return tool_cli[cli_argv_at[argv, 1], argc, argv];
        };
        if[cstr_eq[cstr_addr[cli_argv_at[argv, 1]], "test"] == 1] {
            // a source file: its own tests, not the project's test program
            if[argc > 2] {
                expr tf = cli_argv_at[argv, 2];
                if[(ends_with[cstr_addr[tf], ".sig"] == 1 || ends_with[cstr_addr[tf], ".sigs"] == 1) && path_exists[cstr_addr[tf]] == 1] {
                    expr rest  = vec_new[];
                    mut k: i64 = 2;
                    limit[k < argc][k +%= 1] {
                        vec_push[rest, cli_argv_at[argv, k]];
                    };
                    return run_program[tf, 2, rest];
                };
            };
            expr trc = tool_cli["test", argc, argv];
            // the module caches stay under SIGMA_CACHE_MAX (unit.sig)
            unit_cache_gc[];
            return trc;
        };
        // a bare word that names no file and has no '.' or '/' is a command:
        // the project's CMD.sigs / CMD.sig or a build.sig task (tool_cli)
        if[byte_at[first, 0] != 45 && path_exists[first] == 0] {
            mut i: i64     = 0;
            mut plain: i64 = 1;
            limit[byte_at[first, i] != 0][i +%= 1] {
                if[byte_at[first, i] == 46 || byte_at[first, i] == 47] {
                    set plain = 0;
                };
            };
            if[plain == 1] {
                return tool_cli[cstr_at[first], argc, argv];
            };
        };
        mut mode_tokens: i64 = 0;
        mut mode_ast: i64    = 0;
        mut mode_parse: i64  = 0;
        mut fragment: i64    = 0;
        mut path: i64        = 0;
        mut outp: i64        = 0;
        mut mode_build: i64  = 0;
        mut depsp: i64       = 0;
        expr paths           = fe_alloc[argc *% 8];
        mut npaths: i64      = 0;
        // one entry per option at most
        // the module table, with the standard library root first (book 25.4)
        use_init[argc, cstr_addr[drv_libdir[]]];
        set G_icdecls = fe_alloc[(argc +% 256) *% 8];
        mut k: i64    = 1;
        limit[k < argc][k +%= 1] {
            expr a  = cstr_addr[cli_argv_at[argv, k]];
            expr k0 = k;
            // the options the per-module compiles are given too (book 18.12)
            expr uo  = cli_unit_option[a];
            expr fwd = cli_option_forward[a, uo];
            if[cstr_eq[a, "--help"] == 1 || cstr_eq[a, "-h"] == 1] {
                return cli_help_flags[];
            };
            expr taken = cli_driver_option[argv, k, argc];
            if[uo != 0] {
                // --unit NAME / --unit-root / --unit-map F / --unit-cache D / --unit-key K
                if[uo == 2] {
                    unit_set[2, 0];
                } elif[uo == 7] {
                    // --unit-with NAME PATH: another unit of this one's
                    // import cycle, compiled here (driver/unit)
                    set k += 2;
                    if[k >= argc] {
                        return usage[];
                    };
                    use_add_unit_source[cstr_addr[cli_argv_at[argv, k -% 1]], cstr_addr[cli_argv_at[argv, k]]];
                } elif[uo == 6] {
                    set k += 1;
                    if[k >= argc] {
                        return usage[];
                    };
                    use_set_progdir[cstr_addr[cli_argv_at[argv, k]]];
                } else {
                    set k += 1;
                    if[k >= argc] {
                        return usage[];
                    };
                    unit_set[uo, cstr_addr[cli_argv_at[argv, k]]];
                };
            } elif[cstr_eq[a, "--whole"] == 1] {
                set G_whole = 1;
            } elif[cstr_eq[a, "--no-receipt"] == 1] {
                // the footer while it compiles, no receipt line (sigc run)
                pr_set_receipt[0];
            } elif[cstr_eq[a, "--no-settings"] == 1] {
                // SIGMA.toml's settings do not apply (a tool's own compile)
                set G_nosettings = 1;
            } elif[cstr_eq[a, "--profile"] == 1] {
                // a build mode's level and debug info (book 24.2)
                set k += 1;
                if[k >= argc] {
                    return usage[];
                };
                set G_profile = cstr_addr[cli_argv_at[argv, k]];
                if[profile_known[G_profile] == 0] {
                    err_cstr["sigc: unknown profile "];
                    err_cstr[cstr_at[G_profile]];
                    err_cstr[" (debug, release, size or profile)\n"];
                    return 2;
                };
            } elif[cstr_eq[a, "--test-members"] == 1] {
                // a test batch (sigc test): each imported b<K>.sig is a
                // test build of its own, run by its batch_main_<K>
                set G_testmembers = 1;
            } elif[cstr_eq[a, "--test"] == 1] {
                // a test build: the root's test items and a generated main
                set G_test = 1;
            } elif[cstr_eq[a, "--harness"] == 1] {
                // a test build whose cases go to this function (book 27.11.6)
                set k += 1;
                if[k >= argc] {
                    return usage[];
                };
                set G_harness = cstr_addr[cli_argv_at[argv, k]];
                set G_test    = 1;
            } elif[cstr_eq[a, "--nit"] == 1] {
                // a file is linted as a module: no root-only checks (C045)
                set G_nit = 1;
                opt_set[OPT_LIBRARY];
            } elif[cstr_eq[a, "--syntax-parse"] == 1] {
                // std::syntax's parse: the analyzer runs on the parsed root
                set G_nit        = 1;
                set G_parse_only = 1;
                opt_set[OPT_LIBRARY];
            } elif[cstr_eq[a, "--nit-level"] == 1] {
                // name=level, from sigc nit's -A / -W / -D
                set k += 1;
                if[k >= argc] {
                    return usage[];
                };
                H_level[cstr_addr[cli_argv_at[argv, k]]];
            } elif[cstr_eq[a, "--fix"] == 1] {
                set G_fix = 1;
            } elif[cstr_eq[a, "--explain"] == 1] {
                // the code's catalog entry and templates, as a worked example
                set k += 1;
                if[k >= argc] {
                    return usage[];
                };
                expr ec = cli_argv_at[argv, k];
                if[zork_explain_card[cstr_addr[ec]] == 0] {
                    err_cstr["sigc: --explain: unknown code "];
                    err_cstr[ec];
                    err_cstr[" (book Appendix A lists every code)\n"];
                    return 2;
                };
                return 0;
            } elif[cstr_eq[a, "--maybe"] == 1] {
                set G_fix_maybe = 1;
            } elif[taken > 0] {
                set k += taken -% 1;
            } elif[cstr_eq[a, "--tokens"] == 1] {
                set mode_tokens = 1;
            } elif[cstr_eq[a, "--ast"] == 1] {
                set mode_ast = 1;
            } elif[cstr_eq[a, "--parse"] == 1] {
                set mode_parse = 1;
            } elif[cstr_eq[a, "--fragment"] == 1] {
                set fragment = 1;
            } elif[cstr_eq[a, "--build"] == 1] {
                set mode_build = 1;
            } elif[cstr_eq[a, "--library"] == 1] {
                opt_set[OPT_LIBRARY];
            } elif[cstr_eq[a, "--root"] == 1 || cstr_eq[a, "--deps"] == 1] {
                set k += 1;
                if[k >= argc] {
                    return usage[];
                };
                if[cstr_eq[a, "--root"] == 1] {
                    project_set_root[cstr_addr[cli_argv_at[argv, k]]];
                } else {
                    set depsp = cstr_addr[cli_argv_at[argv, k]];
                };
            } elif[cstr_eq[a, "-L"] == 1] {
                set k += 1;
                if[k >= argc] {
                    return usage[];
                };
                use_add_libdir[cstr_addr[cli_argv_at[argv, k]]];
                drv_link_dir[cstr_addr[cli_argv_at[argv, k]]];
            } elif[cstr_eq[a, "-Z"] == 1 || cstr_eq[a, "-C"] == 1] {
                // -Z contract-off / report-checks / deny-unchecked (book 17.4,
                // 17.13), -C bounds-check=off (book 27.5.1)
                set k += 1;
                if[k >= argc] {
                    return usage[];
                };
                expr zrc = check_option[cstr_at[a], cstr_addr[cli_argv_at[argv, k]]];
                if[zrc != 0] {
                    return zrc;
                };
            } elif[cstr_eq[a, "--internc-decl"] == 1] {
                // an internc block's C, preprocessed: its declarations
                set k += 1;
                if[k >= argc] {
                    return usage[];
                };
                set deref[bitcast[G_icdecls +% G_nicdecl *% 8, rawptr], i64] = cstr_addr[cli_argv_at[argv, k]];
                set G_nicdecl += 1;
            } elif[cstr_eq[a, "--header"] == 1] {
                // a preprocessed C header for use header (book 26.4.3)
                set k += 2;
                if[k >= argc] {
                    return usage[];
                };
                use_add_header[
                    cstr_addr[cli_argv_at[argv, k -% 1]],
                    cstr_addr[cli_argv_at[argv, k]],
                ];
            } elif[cstr_eq[a, "-o"] == 1] {
                set k += 1;
                if[k >= argc] {
                    return usage[];
                };
                set outp = cstr_addr[cli_argv_at[argv, k]];
            } elif[byte_of[a] == '-' as i64 && byte_at[a, 1] != 0] {
                err_cstr["sigc: unknown option "];
                err_cstr[cstr_at[a]];
                err_cstr["\n"];
                return usage[];
            } else {
                set deref[bitcast[paths +% npaths *% 8, rawptr], i64] = a;
                set npaths += 1;
            };
            if[fwd == 1] {
                mut kf: i64 = k0;
                limit[kf <= k][kf +%= 1] {
                    unit_forward[cli_argv_at[argv, kf]];
                };
            };
        };
        if[G_fix_maybe == 1 && G_fix == 0] {
            return usage[];
        };
        if[G_fix == 1] {
            zork_set_fix_mode[1 +% G_fix_maybe];
            zork_set_max_errors[0];
        };
        // the module compiles of a test build (driver/unit)
        if[G_testmembers == 1 || G_test == 1] {
            lz_test_build[1];
        };
        if[G_testmembers == 1] {
            unit_set_test[2, 0];
        } elif[G_test == 1] {
            unit_set_test[1, G_harness];
        };
        if[drv_getenv["SIGMA_FA_CHECK"] != 0] {
            fe_fa_check_set[1];
        };
        expr msv = drv_getenv["SIGMA_MEMSTAT"];
        if[msv != 0 && byte_of[msv] >= '2' as i64] {
            fe_alloc_log[byte_of[msv] -% 49];
        };
        if[mode_build == 1] {
            return build_mode[paths, npaths];
        };
        if[npaths == 0] {
            return usage[];
        };
        set path = deref[bitcast[paths, rawptr], i64];
        if[npaths > 1 && mode_build == 0 && mode_tokens == 0 && mode_ast == 0 && mode_parse == 0] {
            // several sources: the one that defines main is the root
            set path = pick_root[paths, npaths];
        };
        if[mode_tokens == 0 && mode_ast == 0 && mode_parse == 0] {
            // the output (and the intermediate files named after it)
            if[unit_mode[] != 0] {
                // a --unit compile's intermediate files live in the cache
                set outp = unit_tmp_base[];
            } elif[outp == 0 && drv_emit[] == 1] {
                set outp = default_output[path];
            } elif[outp == 0] {
                set outp = strip_sig[path];
            };
            if[ends_with[outp, ".sigil"] == 1] {
                drv_set_emit[];
            };
            drv_set_outbase[outp];
            // a module compile is given the program's settings as options
            if[unit_mode[] == 0 && G_nosettings == 0] {
                apply_settings[path, argc, argv];
                if[G_fix == 1] {
                    zork_set_max_errors[0];
                };
            };
            drv_config[path];
            if[zork_error_count[] > 0] {
                return 1;
            };
        };
        // from here on, the compile's own memory: released whole once its
        // sigIL is written (driver: drv_finish, rt: regions)
        fe_region_set[1];
        mut src: i64 = read_file[path];
        expr pkgunit = (unit_mode[] == 1 && ends_with[path, "/"] == 1) as i64;
        if[pkgunit == 1] {
            // a directory package compiled as one unit: its aggregate module
            // has no text; the members load below (features/use)
            set src = buf_new[1];
        };
        if[src == 0] {
            zork_reason["source-read"];
            zork_what[cstr_at[path]];
            zork_report[PH_DRIVER, "D041", cat2["Failed to load the file ", cstr_at[path]], 0 -% 1, 0];
            return 2;
        };
        expr is_script = script_path[path];
        if[is_script == 1] {
            script_blank_shebang[buf_data[src], buf_len[src]];
        };
        expr sid  = zork_add_source[cstr_at[path], buf_data[src], buf_len[src]];
        expr toks = lex_source[sid, buf_data[src], buf_len[src]];
        expr ntok = lex_count[];
        // a script's capabilities are checked by the top-level compile
        if[is_script == 1 && unit_mode[] == 0] {
            script_caps_begin[1];
        } else {
            script_caps_begin[0];
        };
        if[G_nit == 1] {
            // the lints' edits are spans of these tokens
            H_tokens[toks, lex_count[]];
        };
        if[mode_tokens == 1] {
            dump_tokens[toks, lex_count[]];
            if[zork_error_count[] > 0] {
                return 1;
            };
            return 0;
        };
        parse_set_testmode[G_test];
        script_set_mode[is_script, sid];
        // a batch member compiled as its own unit: a test build of its own
        mut tmk: i64 = 0 -% 1;
        if[unit_mode[] == 1] {
            set tmk = test_member_index[path];
        };
        if[tmk >= 0] {
            test_member_begin[];
        };
        expr prog = parse_program[toks, lex_count[], sid, fragment];
        if[tmk >= 0] {
            test_member_end[prog, tmk];
        };
        parse_set_testmode[0];
        memstat["parse"];
        script_check_tokens[toks, ntok, sid];
        if[G_parse_only == 1] {
            if[zork_error_count[] > 0] {
                return 1;
            };
            expr prc = H_analyze[prog, path];
            drv_cleanup[];
            return prc;
        };
        // a .sigs body becomes main (features/script); an imported script
        // compiled as its own unit drops its body (sigscript 2.3)
        if[unit_mode[] == 1] {
            script_set_mode[0, 0];
        } else {
            add_script_main[prog];
        };
        if[G_test == 1] {
            add_test_main[prog];
        } else {
            add_result_main[prog];
        };
        if[mode_ast == 1] {
            ast_dump[prog];
        };
        if[zork_error_count[] > 0] {
            return 1;
        };
        if[mode_ast == 1 || mode_parse == 1] {
            return 0;
        };
        // module by module (book 18.12) unless a mode needs the whole program
        expr um           = unit_mode[];
        mut progmode: i64 = 0;
        if[um == 0 && drv_emit[] == 0 && opt_on[OPT_LIBRARY] == 0 && G_whole == 0 && G_fix == 0 && G_nit == 0 && drv_getenv["SIGMA_WHOLE"] == 0] {
            set progmode = 1;
        };
        if[um == 0 && progmode == 0] {
            // a whole-program compile reads std's source: no prebuilt libsig
            unit_prebuilt_off[];
        };
        if[um == 2 || (um == 0 && progmode == 0)] {
            // the root's own: internc's C, the zork handler's glue
            if[drv_internc[prog, path] != 0] {
                return 3;
            };
            add_internc_decls[prog];
            add_zork_glue[prog];
        };
        // this compile's own file: its @build[...] and build.sig rules (24.19)
        if[(um != 0 || progmode == 0) && (drv_file_cfg[path, buf_data[src], buf_len[src], sid] != 0)] {
            return 1;
        };
        project_apply_mode[prog, path];
        fe_note_input[path];
        // the modules the program imports, depth first (book 18.5, 18.6)
        if[um == 1] {
            // compiled on its own: its symbols carry its canonical name
            sema_add_module[prog, unit_canon[]];
            sema_set_module_sym[0, unit_canon[]];
            // its import cycle's other units reach it again: from here
            use_add_unit_source[cstr_addr[unit_canon[]], path];
        } else {
            sema_add_module[prog, cstr_at[module_name_of[path]]];
            sema_set_module_sym[0, ""];
        };
        sema_set_module_script[0, is_script];
        if[um != 0] {
            sema_set_unit[um];
        };
        use_set_root[path];
        types_set_modpath[0, path];
        // the modules of the libraries this target depends on (book 24.5)
        if[unit_load_deplibs[] != 0] {
            return 1;
        };
        if[progmode == 1] {
            // the units parse the bodies (functions/parse.sig); this process
            // only schedules them, so a module's tokens go after its parse
            parse_set_skip_bodies[1];
            lex_tokens_mapped[1];
            use_graph_only[1];
        };
        if[pkgunit == 1] {
            package_unit_members[path];
        } else {
            load_module_uses[0, prog, path];
        };
        // a build target's other sources join as modules (book 24.4)
        mut pi: i64 = 0;
        limit[pi < npaths][pi +%= 1] {
            expr op2: cstr = cstr_at[deref[bitcast[paths +% pi *% 8, rawptr], i64]];
            if[cstr_addr[op2] != path] {
                expr tried0 = buf_new[64];
                if[try_module[cstr_addr[op2], tried0, 0] == 0] {
                    zork_reason["source-read"];
                    zork_what[op2];
                    zork_report[PH_DRIVER, "D041", cat2["Failed to load the file ", op2], 0 -% 1, 0];
                    return 2;
                };
            };
        };
        parse_set_skip_bodies[0];
        if[um == 0 && G_nit == 0 && G_nosettings == 0] {
            // sigc nit keeps no result of a file whose check reports something
            settings_check[module_toml[path]];
            // shown now: the module compiles make the driver drop the
            // warnings it holds, and none of them reports this one again
            zork_flush[];
        };
        if[um == 0] {
            // import cycles may not order two initializations (book 18.6)
            use_check_cycles[];
        };
        if[zork_error_count[] > 0] {
            return 1;
        };
        if[progmode == 1] {
            // every module on its own, then the link (unit.sig); a build target
            // with no main is a library, its artifact a manifest (book 24.5)
            mut rdir: cstr = cstr_at[module_root_dir[path]];
            if[rdir == null] {
                set rdir = path_abs[dir_or_dot[path]];
            };
            memstat["load"];
            mut urc: i64 = 0;
            // the live footer (driver/progress): a compile of its own, not
            // one a tool or another sigc runs (SIGMA_PROGRESS_FD set)
            if[pr_outer[] == 0] {
                pr_begin["sigc build", "modules", 0, 0];
            };
            if[build_is_library[path] == 1] {
                set urc = unit_library[cstr_addr[path_abs[rdir]], outp, cstr_addr[dir_of[path]]];
            } else {
                set urc = unit_program[cstr_addr[path_abs[rdir]], outp, cstr_addr[dir_of[path]]];
            };
            memstat["units"];
            if[urc == 0] {
                pr_build_receipt[outp];
            } else {
                pr_abort[];
            };
            if[urc == 0] {
                // the project cache's GC, at most hourly (unit.sig)
                unit_cache_gc_auto[cstr_addr[path_abs[rdir]]];
            };
            if[urc == 0 && depsp != 0 && write_deps[depsp, 0] != 0] {
                zork_reason["deps-write"];
                zork_what[cstr_at[depsp]];
                zork_report[PH_DRIVER, "D041", "Failed to write the dependency file", 0 -% 1, 0];
                return 1;
            };
            return urc;
        };
        memstat["load"];
        sema_set_order[use_topo[], use_ntopo[]];
        if[sema_run[prog] != 0] {
            return 1;
        };
        if[G_nit == 1] {
            /*
             * the lints, then the temporary files a compile leaves (C
             * headers). SIGMA_NIT_DEPS=FILE: std::nit's result cache. Each
             * linted file's reports go to FILE.N as well as stderr ("file
             * PATH RC FILE.N"), and every module the check read is listed
             * ("dep PATH"). Reports from the check itself, before the lints,
             * belong to no one file: then nothing is listed or cached.
             */
            expr ndf       = drv_getenv["SIGMA_NIT_DEPS"];
            expr ndb       = buf_new[4096];
            mut cache: i64 = 0;
            if[ndf != 0 && byte_of[ndf] != 0 && zork_report_total[] == 0] {
                set cache = 1;
            };
            mut nrc: i64 = nit_one[prog, path, cache, ndf, 0, ndb];
            // a batch (sigc nit's workers: several FILEs): the whole program
            // was checked once, so the other sources are linted from it too
            mut bi: i64 = 0;
            limit[bi < npaths][bi +%= 1] {
                expr bp = deref[bitcast[paths +% bi *% 8, rawptr], i64];
                if[bp != path] {
                    expr brc = nit_one[0, bp, cache, ndf, bi +% 1, ndb];
                    if[brc > nrc] {
                        set nrc = brc;
                    };
                };
            };
            if[cache == 1] {
                mut m: i64 = 0;
                limit[m < sema_module_count[]][m +%= 1] {
                    expr mp: cstr = use_mod_path[m];
                    if[mp != null] {
                        buf_cstr[ndb, "dep "];
                        buf_cstr[ndb, path_abs[mp]];
                        buf_byte[ndb, 10];
                    };
                };
                write_file[cstr_at[ndf], ndb];
            };
            drv_cleanup[];
            return nrc;
        };
        if[G_fix == 1] {
            return 0;
        };
        memstat["sema"];
        expr out = gen_program[prog];
        memstat["gen"];
        if[zork_error_count[] > 0] {
            return 1;
        };
        if[depsp != 0 && write_deps[depsp, 0] != 0] {
            zork_reason["deps-write"];
            zork_what[cstr_at[depsp]];
            zork_report[PH_DRIVER, "D041", "Failed to write the dependency file", 0 -% 1, 0];
            return 1;
        };
        if[um != 0] {
            // a --unit compile: its interface, sigIL and object (unit.sig)
            expr ucr = unit_child_finish[out, prog];
            drv_cleanup[];
            return ucr;
        };
        if[drv_emit[] == 0] {
            return drv_finish[out];
        };
        if[write_file[cstr_at[outp], out] != 0] {
            zork_reason["output-write"];
            zork_what[cstr_at[outp]];
            zork_report[PH_CODEGEN, "C041", "Failed to open the output file for writing", 0 -% 1, 0];
            return 1;
        };
        drv_cleanup[];
        return 0;
    };
}

/*
 * sigc CMD [args...] (the wrapper contract, docs/internals/
 * tooling-out-of-compiler.md): from the project root (tool_root), run
 * <root>/CMD.sigs as sigc run does; else <root>/CMD.sig (tests.sig or
 * test.sig for test), compiled and cached; else the task CMD declared in
 * <root>/build.sig (plan::task); else, for nit, fmt and test, std's default
 * driver; else it is an error.
 */
func tool_cli[name: cstr, argc: i64, argv: i64] return[i64] {
    expr root = tool_root[];
    expr sigs = cat2[root, cat2[name, ".sigs"]];
    if[path_exists[cstr_addr[sigs]] == 1] {
        expr rest = vec_new[];
        vec_push[rest, sigs];
        mut k: i64 = 2;
        limit[k < argc][k +%= 1] {
            vec_push[rest, cli_argv_at[argv, k]];
        };
        return run_program[sigs, 0, rest];
    };
    expr is_test = cstr_eq[cstr_addr[name], "test"] == 1;
    expr has_default = is_test || cstr_eq[
        cstr_addr[name],
        "nit",
    ] == 1 || cstr_eq[cstr_addr[name], "fmt"] == 1 || cstr_eq[cstr_addr[name], "doc"] == 1;
    if[tool_own[name] == null] {
        expr bfile = cat2[root, "build.sig"];
        if[path_exists[cstr_addr[bfile]] == 1] {
            expr extra = vec_new[];
            mut k: i64 = 2;
            limit[k < argc][k +%= 1] {
                vec_push[extra, cli_argv_at[argv, k]];
            };
            expr trc = build_task_run[cstr_addr[bfile], drv_host[], name, extra];
            if[trc >= 0] {
                return trc;
            };
        };
        if[!has_default] {
            err_cstr["sigc: no "];
            err_cstr[name];
            err_cstr[" task (add "];
            err_cstr[name];
            err_cstr[".sigs or a task in build.sig; sigc help lists the commands)\n"];
            return 2;
        };
    };
    if[is_test] {
        return test_cli[argc, argv];
    };
    return harness_cli[name, argc, argv];
}

/*
 * sigc build [target ...] (the wrapper contract): the project is the nearest
 * SIGMA.toml above the working directory, else the working directory. A
 * <root>/build.sigs is a program, run as sigc run with the arguments. Else
 * <root>/build.sig is the build file and the arguments are its targets, as
 * sigc --build. Nothing there is an error.
 */
export func build_cli[argc: i64, argv: i64] return[i64] {
    expr root     = project_root_dir[];
    mut dir: cstr = "./";
    if[root != 0] {
        set dir = cstr_at[root];
    };
    expr sigs = cat2[dir, "build.sigs"];
    if[path_exists[cstr_addr[sigs]] == 1] {
        expr rest = vec_new[];
        vec_push[rest, sigs];
        mut k: i64 = 2;
        limit[k < argc][k +%= 1] {
            vec_push[rest, cli_argv_at[argv, k]];
        };
        return run_program[sigs, 0, rest];
    };
    expr bfile = cat2[dir, "build.sig"];
    if[path_exists[cstr_addr[bfile]] == 0] {
        err_cstr["sigc build: no build.sig or build.sigs in "];
        err_cstr[dir];
        err_cstr["\n"];
        return 2;
    };
    // the same as sigc --build FILE ARGS: its flags (-j, --force, --plan)
    // are the build mode's, so a child runs it rather than repeat them
    expr av = vec_new[];
    vec_push[av, gget_G_self[]];
    vec_push[av, "--build"];
    vec_push[av, bfile];
    mut j: i64 = 2;
    limit[j < argc][j +%= 1] {
        vec_push[av, cli_argv_at[argv, j]];
    };
    expr pid = drv_spawn[av, 0, 0];
    if[pid < 0] {
        return 2;
    };
    drv_wait[pid];
    return drv_wstatus[];
}

// sigc --build [file | dir] [target ...] (book 24.3-24.9)
export func build_mode[paths: i64, n: i64] return[i64] {
    @unsafe {
        mut bfarg: i64 = 0;
        expr want      = vec_new[];
        mut i: i64     = 0;
        limit[i < n][i +%= 1] {
            expr a = deref[bitcast[paths +% i *% 8, rawptr], i64];
            if[bfarg == 0 && i == 0 && (ends_with[a, ".sig"] == 1 || dir_exists[a] == 1)] {
                set bfarg = a;
            } else {
                vec_push[want, cstr_at[a]];
            };
        };
        expr bname: cstr = cstr_at[drv_build_file[bfarg]];
        if[bname == null] {
            return 2;
        };
        expr src = read_file[cstr_addr[bname]];
        if[src == 0] {
            zork_reason["source-read"];
            zork_what[bname];
            zork_report[PH_DRIVER, "D041", cat2["Failed to load the file ", bname], 0 -% 1, 0];
            return 2;
        };
        expr sid  = zork_add_source[bname, buf_data[src], buf_len[src]];
        expr toks = lex_source[sid, buf_data[src], buf_len[src]];
        expr prog = parse_program[toks, lex_count[], sid, 0];
        if[zork_error_count[] > 0] {
            return 1;
        };
        // a build file is a program: compile it, run it, execute its plan
        if[build_has_main[prog] == 0] {
            zork_ref["24.3"];
            zork_reason["no-main"];
            zork_report[
                PH_DRIVER,
                "D043",
                "A build file is a program: define func main, which declares the targets with std::build::plan and calls plan::emit[]",
                sid,
                0,
            ];
            return 1;
        };
        return build_runner_main[cstr_addr[bname], drv_host[], want];
    };
}

// a build target with no main, no entry and no link[]: a library, whose
// artifact is a manifest (book 24.5)
export func build_is_library[path: i64] return[i64] {
    if[drv_build_target[] != 1 || drv_entry[] != 0 || drv_forcelink[] != 0 || G_test == 1] {
        return 0;
    };
    expr src = read_file[path];
    if[src == 0] {
        return 0;
    };
    if[defines_main[buf_data[src], buf_len[src]] == 1] {
        return 0;
    };
    return 1;
}

// x.sig -> x (the executable)
export func strip_sig[p: i64] return[i64] {
    if[ends_with[p, ".sig"] == 1] {
        return fe_cstr_of[p, cstr_len[cstr_at[p]] -% 4];
    };
    if[ends_with[p, ".sigs"] == 1] {
        return fe_cstr_of[p, cstr_len[cstr_at[p]] -% 5];
    };
    return cstr_addr[cat2[cstr_at[p], ".out"]];
}

// an internc block's preprocessed C (driver.sig)
export func add_icdecl[p: i64] {
    @unsafe {
        set deref[bitcast[G_icdecls +% G_nicdecl *% 8, rawptr], i64] = p;
        set G_nicdecl += 1;
    };
}

// of several sources, the root is the first that declares func main
export func pick_root[paths: i64, n: i64] return[i64] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < n][i +%= 1] {
            expr p   = deref[bitcast[paths +% i *% 8, rawptr], i64];
            expr src = read_file[p];
            if[src != 0 && defines_main[buf_data[src], buf_len[src]] == 1] {
                return p;
            };
        };
        return deref[bitcast[paths, rawptr], i64];
    };
}

// a line starting (after blanks) with `func main[`, `func main(` or a
// modifier before it: the text-level test pick_root needs
export func defines_main[p: i64, n: i64] return[i64] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < n] {
            mut j: i64 = i;
            limit[j < n && ((deref[
                bitcast[p +% j, rawptr],
                u8,
            ] as i64) == 32 || byte_at[p, j] == '\t' as i64)][j +%= 1] {};
            if[j +% 10 <= n && mem_eq[p +% j, 9, "func main", 9] == 1 && (byte_of[p +% j +% 9] == '[' as i64 || byte_of[p +% j +% 9] == '(' as i64 || byte_of[p +% j +% 9] == ' ' as i64)] {
                return 1;
            };
            set i = line_end[p, n, i];
            set i += 1;
        };
        return 0;
    };
}

// one line per token: line:col kind text
export func dump_tokens[toks: i64, n: i64] {
    expr b     = buf_new[65536];
    mut k: i64 = 0;
    limit[k < n][k +%= 1] {
        expr t   = toks +% k *% TOK_SIZE;
        expr pos = tok_pos[t];
        buf_int[b, pos >> 24];
        buf_byte[b, 58];
        buf_int[b, pos & 16777215];
        buf_byte[b, 32];
        buf_int[b, as_tok[t].kind];
        buf_byte[b, 32];
        buf_mem[b, tok_txt[t], as_tok[t].len];
        buf_byte[b, 10];
    };
    out_buf[1, b];
}

// x.sig -> x.sigil (any other name gets .sigil appended)
export func default_output[path: i64] return[i64] {
    expr n = cstr_len[cstr_at[path]];
    expr b = buf_new[n +% 8];
    if[n > 4 && byte_at[path, n -% 4] == '.' as i64 && byte_at[path, n -% 3] == 's' as i64 && byte_at[path, n -% 2] == 'i' as i64 && byte_at[path, n -% 1] == 'g' as i64] {
        buf_mem[b, path, n -% 4];
    } else {
        buf_mem[b, path, n];
    };
    buf_cstr[b, ".sigil"];
    return buf_cstr_copy[b];
}

// the module name of a path: its file name without .sig
export func module_name_of[path: i64] return[i64] {
    expr n      = cstr_len[cstr_at[path]];
    mut st: i64 = n;
    limit[st > 0 && byte_at[path, st -% 1] != '/' as i64][st -%= 1] {};
    mut en: i64 = n;
    if[n -% st > 4 && byte_at[path, n -% 4] == '.' as i64] {
        set en = n -% 4;
    } elif[n -% st > 5 && byte_at[path, n -% 5] == '.' as i64 && script_path[path] == 1] {
        set en = n -% 5;
    };
    return fe_cstr_of[path +% st, en -% st];
}

// the directory part of a path, with its trailing slash ("" for none)
export func dir_of[path: i64] return[cstr] {
    mut n: i64 = cstr_len[cstr_at[path]];
    limit[n > 0 && byte_at[path, n -% 1] != '/' as i64][n -%= 1] {};
    return cstr_at[fe_cstr_of[path, n]];
}

// ── the loaded program, for unit.sig ────────────────────────────────────

// main returning T!E (book 23.8): the root's main becomes __sigma_main and
// a glue main reports an Err through std::zork::boundary (exit status 1).
// Only T = i64 gives the Ok value as the status; any other T exits 0.
export func add_result_main[prog: i64] {
    mut it: i64   = node_a[prog];
    mut last: i64 = 0;
    mut fn: i64   = 0;
    limit[it != 0] {
        if[node_kind[it] == N_FUNC && node_b[it] == 4 && mem_eq[node_a[it], 4, "main", 4] == 1] {
            set fn = it;
        };
        set last = it;
        set it   = node_next[it];
    };
    if[fn == 0 || node_c[fn] != 0] {
        return;
    };
    expr rt = func_ret[fn];
    if[rt == 0 || node_kind[rt] != N_BINARY || binary_operator[rt] != T_BANG] {
        return;
    };
    node_set_a[fn, "__sigma_main"];
    node_set_b[fn, cstr_at[12]];
    expr lhs = binary_lhs[rt];
    expr b   = buf_new[256];
    buf_cstr[b, "use[std::zork as __sigma_zork];\n"];
    if[lhs != 0 && node_b[lhs] == 3 && mem_eq[node_a[lhs], 3, "i64", 3] == 1] {
        buf_cstr[
            b,
            "func main[] return[i64] {\n    expr v = __sigma_main[] catch[e] { return __sigma_zork::boundary[e]; };\n    return v;\n}\n",
        ];
    } else {
        buf_cstr[
            b,
            "func main[] return[i64] {\n    __sigma_main[] catch[e] { return __sigma_zork::boundary[e]; };\n    return 0;\n}\n",
        ];
    };
    expr sid  = node_src[prog];
    expr toks = lex_source[sid, buf_data[b], buf_len[b]];
    expr glue = parse_program[toks, lex_count[], sid, 0];
    node_set_next[last, node_a[glue]];
}

/*
 * a zork handler (book 23.9): the runtime's panic path calls
 * __sigma_zork_entry[msg, len, code], which hands the handler an Error.
 * Error is a built-in store unless the program declares its own.
 * a test build: drop the root's own main and add one that runs every
 * test item through std::test (the case lines come from the parser)
 */
export func add_test_main[prog: i64] {
    add_test_main_as[prog, 0];
}

// SIGMA_MEMSTAT=1: what the arena has handed out by the end of a phase
// the analyzer on one file of a nit run (prog 0: a batch member, found by
// path); with cache 1 its reports are kept in NDF.N too, for std::nit
func nit_one[prog: i64, path: i64, cache: i64, ndf: i64, n: i64, ndb: i64] return[i64] {
    mut fd: i64   = 0 -% 1;
    mut cap: cstr = null;
    if[cache == 1] {
        set cap = cat2[cat2[cstr_at[ndf], "."], cstr_at[int_text[n]]];
        set fd  = fe_syscall[SYS_OPEN, cap, 577, 420, 0, 0]; // O_WRONLY|O_CREAT|O_TRUNC
    };
    if[fd >= 0] {
        zork_flush[];
        fe_syscall[SYS_DUP2, cstr_at[2], 99, 0, 0, 0]; // stderr kept in fd 99
        fe_syscall[SYS_DUP2, cstr_at[fd], 2, 0, 0, 0];
    };
    mut rc: i64 = 0;
    if[prog == 0] {
        set rc = nit_member[path];
    } else {
        set rc = H_analyze[prog, path];
    };
    if[fd < 0] {
        return rc;
    };
    zork_flush[];
    fe_syscall[SYS_DUP2, cstr_at[99], 2, 0, 0, 0];
    fe_syscall[SYS_CLOSE, cstr_at[99], 0, 0, 0, 0];
    fe_syscall[SYS_CLOSE, cstr_at[fd], 0, 0, 0, 0];
    // what it reported goes to stderr too
    expr got = read_file[cstr_addr[cap]];
    if[got != 0 && buf_len[got] > 0] {
        fe_syscall[SYS_WRITE, cstr_at[2], buf_data[got], buf_len[got], 0, 0];
    };
    buf_cstr[ndb, "file "];
    buf_cstr[ndb, path_abs[cstr_at[path]]];
    buf_byte[ndb, 32];
    buf_cstr[ndb, cstr_at[int_text[rc]]];
    buf_byte[ndb, 32];
    buf_cstr[ndb, cap];
    buf_byte[ndb, 10];
    return rc;
}

// the analyzer on one more source of a checked batch: its module's tree, and
// its tokens lexed again (the module's own were let go after its parse)
func nit_member[bp: i64] return[i64] {
    expr ab    = path_abs[cstr_at[bp]];
    mut m: i64 = 0;
    limit[m < sema_module_count[]][m +%= 1] {
        expr mp: cstr = use_mod_path[m];
        if[mp != null && (cstr_eq[bp, mp] == 1 || cstr_eq[cstr_addr[ab], path_abs[mp]] == 1)] {
            expr mprog = sema_module_prog[m];
            expr sid   = node_src[mprog];
            expr toks  = lex_source[sid, zork_source_text[sid], zork_source_len[sid]];
            H_tokens[toks, lex_count[]];
            return H_analyze[mprog, bp];
        };
    };
    err_cstr["sigc nit: "];
    err_cstr[cstr_at[bp]];
    err_cstr[" was not loaded\n"];
    return 2;
}

func memstat[tag: cstr] {
    if[drv_getenv["SIGMA_MEMSTAT"] != 0] {
        err_cstr["memstat "];
        err_cstr[tag];
        if[unit_mode[] != 0] {
            err_cstr[" ["];
            err_cstr[unit_canon[]];
            err_cstr["]"];
        };
        err_cstr[" "];
        err_cstr[cstr_at[int_text[fe_alloc_total[] / 1024]]];
        err_cstr[" KB handed out (grow waste "];
        err_cstr[cstr_at[int_text[fe_waste_grow[] / 1024]]];
        err_cstr[" KB, buf waste "];
        err_cstr[cstr_at[int_text[fe_waste_buf[] / 1024]]];
        err_cstr[" KB, largest function "];
        err_cstr[cstr_at[int_text[fe_fa_peak[] / 1024]]];
        err_cstr[" KB), rss "];
        // /proc/self/statm: size resident ... in pages
        expr sm = read_file[cstr_addr["/proc/self/statm"]];
        if[sm != 0] {
            expr d     = buf_data[sm];
            mut i: i64 = 0;
            limit[i < buf_len[sm] && byte_at[d, i] != 32][i +%= 1] {};
            mut v: i64 = 0;
            set i +%= 1;
            limit[i < buf_len[sm] && byte_at[d, i] >= 48 && byte_at[d, i] <= 57][i +%= 1] {
                set v = v *% 10 +% byte_at[d, i] -% 48;
            };
            err_cstr[cstr_at[int_text[v *% 4]]];
        };
        err_cstr[" KB\n"];
    };
}

// --test-members: the module at path b<K>.sig is batch member K (else -1)
export func test_member_index[path: i64] return[i64] {
    if[G_testmembers == 0] {
        return 0 -% 1;
    };
    return unit_batch_member[path];
}

// parse the batch member's test items (before its parse) / give it its
// entry, export func batch_main_<K>[] return[i64] (after)
export func test_member_begin[] {
    parse_reset_test_glue[];
    parse_set_testmode[1];
}

export func test_member_end[prog: i64, k: i64] {
    parse_set_testmode[0];
    add_test_main_as[prog, cstr_addr[cat2["batch_main_", cstr_at[int_text[k]]]]];
    parse_reset_test_glue[];
}

// entry 0: the program's main; else an exported function of that name
export func add_test_main_as[prog: i64, entry: i64] {
    mut prev: i64 = 0;
    mut last: i64 = 0;
    mut it: i64   = node_a[prog];
    // external tests (Go's _test files): func test_xxx[] in the root
    expr ext          = buf_new[256];
    mut setup: i64    = 0;
    mut teardown: i64 = 0;
    mut harness: i64  = 0;
    limit[it != 0] {
        expr nx = node_next[it];
        if[node_kind[it] == 2 && node_c[it] == 0 && node_b[it] == 10 && mem_eq[node_a[it], 10, "test_setup", 10] == 1] {
            set setup = 1;
        } elif[node_kind[it] == 2 && node_c[it] == 0 && node_b[it] == 13 && mem_eq[node_a[it], 13, "test_teardown", 13] == 1] {
            set teardown = 1;
        } elif[node_kind[it] == 2 && node_c[it] == 0 && node_b[it] == 12 && mem_eq[node_a[it], 12, "test_harness", 12] == 1] {
            set harness = 1;
        } elif[node_kind[it] == 2 && node_c[it] == 0 && node_b[it] > 6 && mem_eq[node_a[it], 6, "bench_", 6] == 1] {
            buf_cstr[ext, "    test::bench_case[\""];
            buf_mem[ext, node_a[it] +% 6, node_b[it] -% 6];
            buf_cstr[ext, "\", "];
            buf_mem[ext, node_a[it], node_b[it]];
            buf_cstr[ext, "];\n"];
        } elif[node_kind[it] == 2 && node_c[it] == 0 && node_b[it] > 5 && mem_eq[node_a[it], 5, "test_", 5] == 1] {
            buf_cstr[ext, "    test::case[\""];
            buf_mem[ext, node_a[it] +% 5, node_b[it] -% 5];
            buf_cstr[ext, "\", "];
            buf_mem[ext, node_a[it], node_b[it]];
            buf_cstr[ext, "];\n"];
        };
        if[node_kind[it] == 2 && node_b[it] == 4 && mem_eq[node_a[it], 4, "main", 4] == 1] {
            if[prev == 0] {
                node_set_a[prog, cstr_at[nx]];
            } else {
                node_set_next[prev, nx];
            };
        } else {
            set prev = it;
            set last = it;
        };
        set it = nx;
    };
    expr b = buf_new[1024];
    if[entry == 0] {
        buf_cstr[b, "use[std::test];\nfunc main[] return[i64] {\n    test::begin[];\n"];
    } else {
        buf_cstr[b, "use[std::test];\nexport func "];
        buf_cstr[b, cstr_at[entry]];
        buf_cstr[b, "[] return[i64] {\n    test::begin[];\n"];
    };
    expr g = parse_test_glue[];
    if[G_harness != 0] {
        set harness = 1;
    };
    if[harness == 1] {
        // a custom harness gets the cases collected, then takes over
        buf_cstr[b, "    test::collect[];\n"];
    };
    if[setup == 1] {
        buf_cstr[b, "    test_setup[];\n"];
    };
    if[g != 0] {
        buf_mem[b, buf_data[g], buf_len[g]];
    };
    buf_mem[b, buf_data[ext], buf_len[ext]];
    if[teardown == 1] {
        // -j: the started tests finish before teardown
        buf_cstr[b, "    test::wait_all[];\n"];
        buf_cstr[b, "    test_teardown[];\n"];
    };
    if[harness == 1] {
        buf_cstr[b, "    return "];
        if[G_harness != 0] {
            buf_cstr[b, cstr_at[G_harness]];
        } else {
            buf_cstr[b, "test_harness"];
        };
        buf_cstr[b, "[];\n}\n"];
    } else {
        buf_cstr[b, "    return test::finish[];\n}\n"];
    };
    expr sid  = node_src[prog];
    expr toks = lex_source[sid, buf_data[b], buf_len[b]];
    expr glue = parse_program[toks, lex_count[], sid, 0];
    if[last == 0] {
        node_set_a[prog, cstr_at[node_a[glue]]];
    } else {
        node_set_next[last, node_a[glue]];
    };
}

export func add_zork_glue[prog: i64] {
    mut h: i64         = 0;
    mut has_error: i64 = 0;
    mut last: i64      = 0;
    mut it: i64        = node_a[prog];
    limit[it != 0] {
        if[node_kind[it] == N_STORE && (node_flags[it] & F_ZORK) != 0 && h == 0] {
            set h = it;
        };
        if[node_b[it] == 5 && (node_kind[it] == N_STORE || node_kind[it] == N_ERRSET || node_kind[it] == N_TYPEDEF) && mem_eq[node_a[it], 5, "Error", 5] == 1] {
            set has_error = 1;
        };
        set last = it;
        set it   = node_next[it];
    };
    if[h == 0] {
        return;
    };
    expr b = buf_new[1024];
    if[has_error == 0] {
        // the built-in Error: message, code and where (path "" and line
        // 0 when the panic has no location)
        buf_cstr[
            b,
            "store Error {\n    code_value: i64;\n    text: str;\n    path_text: str;\n    line_no: i64;\n    col_no: i64;\n",
        ];
        buf_cstr[b, "    op message[self: Error] return[str] {\n        return self.text;\n    }\n"];
        buf_cstr[b, "    op code[self: Error] return[i64] {\n        return self.code_value;\n    }\n"];
        buf_cstr[b, "    op path[self: Error] return[str] {\n        return self.path_text;\n    }\n"];
        buf_cstr[b, "    op line[self: Error] return[i64] {\n        return self.line_no;\n    }\n"];
        buf_cstr[b, "    op col[self: Error] return[i64] {\n        return self.col_no;\n    }\n}\n"];
    };
    buf_cstr[
        b,
        "func __sigma_zork_entry[m: rawptr, l: i64, c: i64, p: rawptr, pos: i64] {\n    expr zh = ",
    ];
    buf_mem[b, node_a[h], node_b[h]];
    if[has_error == 0] {
        buf_cstr[
            b,
            "[];\n    mut pl: i64 = 0;\n    @unsafe {\n        if[bitcast[p, i64] != 0] {\n            limit[(deref[bitcast[bitcast[p, i64] +% pl, rawptr], u8] as i64) != 0][pl +%= 1] { };\n        };\n    };\n",
        ];
        buf_cstr[
            b,
            "    zh.handle[Error[code_value = c, text = __sigma_mkstr[m, l], path_text = __sigma_mkstr[p, pl], line_no = pos >> 24, col_no = pos & 16777215]];\n    halt;\n}\n",
        ];
    } else {
        buf_cstr[
            b,
            "[];\n    zh.handle[Error[code_value = c, text = __sigma_mkstr[m, l]]];\n    halt;\n}\n",
        ];
    };
    // the root's source id: a node's source is also its module (NSRC)
    expr sid  = node_src[prog];
    expr toks = lex_source[sid, buf_data[b], buf_len[b]];
    expr glue = parse_program[toks, lex_count[], sid, 0];
    if[last == 0] {
        node_set_a[prog, cstr_at[node_a[glue]]];
    } else {
        node_set_next[last, node_a[glue]];
    };
}

mut G_icdecls: i64 = 0; // the internc blocks' preprocessed C (add_icdecl)
mut G_nicdecl: i64 = 0;
mut G_icnames: i64 = 0;

// inspect one preprocessed line for a non-static function definition
func main_ic_scan_line[p: i64, k: i64, e: i64] {
    guard[e -% k > 5 && mem_eq[p +% k, 5, "func ", 5] == 1] else { return; };
    mut w: i64 = k +% 5;
    limit[w < e && byte_at[p, w] != ' ' as i64][w +%= 1] {};
    expr nm      = k +% 5;
    expr nl      = w -% nm;
    mut def: i64 = 0;
    mut st: i64  = 0;
    mut q: i64   = w;
    limit[q < e][q +%= 1] {
        if[byte_at[p, q] == ' ' as i64] {
            if[q +% 4 <= e && mem_eq[p +% q +% 1, 3, "def", 3] == 1 && (q +% 4 == e || byte_of[p +% q +% 4] == ' ' as i64)] {
                set def = 1;
            };
            if[q +% 7 <= e && mem_eq[p +% q +% 1, 6, "static", 6] == 1 && (q +% 7 == e || byte_of[p +% q +% 7] == ' ' as i64)] {
                set st = 1;
            };
        };
    };
    if[def == 1 && st == 0] {
        buf_byte[G_icnames, 10];
        buf_mem[G_icnames, p +% nm, nl];
        buf_byte[G_icnames, 10];
    };
}

func main_ic_scan_file[src: i64] {
    if[src == 0] {
        return;
    };
    expr p     = buf_data[src];
    expr n     = buf_len[src];
    mut k: i64 = 0;
    limit[k < n] {
        mut e: i64 = line_end[p, n, k];
        main_ic_scan_line[p, k, e];
        set k = e +% 1;
    };
}

// the functions the internc blocks define (non-static), as "\nname\n" for
// each: sigcc compiles them, so a header that declares one declares a native
// function
export func main_internc_names[] return[i64] {
    @unsafe {
        if[G_icnames != 0] {
            return G_icnames;
        };
        set G_icnames = buf_new[64];
        mut i: i64    = 0;
        limit[i < G_nicdecl][i +%= 1] {
            expr src = read_file[deref[bitcast[G_icdecls +% i *% 8, rawptr], i64]];
            main_ic_scan_file[src];
        };
        return G_icnames;
    };
}

// the declarations of the functions the internc blocks define, in the root
// module (with its source id: NSRC is also the module)
export func add_internc_decls[prog: i64] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < G_nicdecl][i +%= 1] {
            fe_note_nocache[];
            expr src = read_file[deref[bitcast[G_icdecls +% i *% 8, rawptr], i64]];
            if[src == 0] {
                zork_reason["internc-missing"];
                zork_report[
                    PH_DRIVER,
                    "D040",
                    "internc: the preprocessed C block is missing",
                    node_src[prog],
                    0,
                ];
                return;
            };
            expr text     = cdecls_translate[buf_data[src], buf_len[src], node_src[prog], 0, 1];
            expr sid      = node_src[prog];
            expr toks     = lex_source[sid, buf_data[text], buf_len[text]];
            expr decls    = parse_program[toks, lex_count[], sid, 0];
            mut last: i64 = node_a[prog];
            if[last == 0] {
                node_set_a[prog, cstr_at[node_a[decls]]];
            } else {
                limit[node_next[last] != 0] {
                    set last = node_next[last];
                };
                node_set_next[last, node_a[decls]];
            };
        };
    };
}

// fe_main with what a process around it does: the pending --fix edits, then
// the held diagnostics. sigc's main and the nit runner's worker call it.
export func fe_run[argc: i64, argv: i64] return[i64] {
    rt_install_segv[fe_alloc[65536]];
    mut rc = fe_main[argc, argv];
    drv_cleanup[];
    if[zork_fix_enabled[] != 0] {
        expr fr = zork_apply_fixes[];
        if[fr == 0] {
            set rc = 0;
        } elif[fr == 1] {
            set rc = 1;
        } elif[fr == 2] {
            set rc = 2;
        };
    };
    // held diagnostics (zork/zork) go out before the process does
    zork_finish[];
    if[zh_about_on[] == 1] {
        // sig explain --about: 0 when the report was there
        return 1 -% zh_about_found[];
    };
    return rc;
}
