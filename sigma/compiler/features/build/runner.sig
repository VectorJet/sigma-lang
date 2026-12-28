/*
 * features/build/runner — a build file is a program (book 24.3): build.sig
 * defines `func main`, which declares the targets with std::build::plan. It
 * is compiled to .sigma-cache/build/<stem>.runner beside it, run, and the
 * plan it writes is executed by schedule.sig.
 *
 * The runner is recompiled when it is missing, when this sigc is newer, or
 * when any file its last compile read (the --deps list) is newer: so
 * editing build.sig, a module it imports, or std::build rebuilds it, as
 * nob.h's go_rebuild_urself does. The runner's arguments:
 *   --plan-out FILE --build-dir DIR --build-file PATH --default-arch ARCH
 */

use[SYS_ACCESS, SYS_CHDIR, SYS_CLOSE, SYS_FLOCK, SYS_GETPID, SYS_OPEN, SYS_RENAME, SYS_STAT, SYS_UTIMENSAT from defs];
use[N_FUNC from syntax];
use[
    buf_data,
    buf_len,
    byte_at,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_eq,
    cstr_len,
    err_cstr,
    fe_alloc,
    fe_cstr_of,
    fe_syscall,
    read_file,
    write_file,
    from rt
];
use[node_a, node_kind, node_next from node];
use[build_env_init, default_arch from sigma::compiler::features::build::project];
use[path_abs, path_dir, project_root_dir, project_toml from sigma::compiler::driver::toml];
use[settings_jobs from sigma::compiler::driver::settings];
use[
    drv_getenv,
    drv_jobs,
    drv_libdir,
    drv_run,
    drv_tool,
    drv_verbose,
    gget_G_force,
    gget_G_jobs,
    gget_G_self,
    from sigma::compiler::driver::driver
];
use[pr_plain_run, pr_run from sigma::compiler::driver::progress];
use[cpu_count, plan_load from sigma::compiler::features::build::schedule];
use[handoff_dump from sigma::compiler::features::build::handoff];
use[host_arch from sigma::compiler::features::build::schedule];
use[cat2, cat3, int_text, mkdir_parents, vec_at, vec_len, vec_new, vec_push from util];
use[cli_argv_at from sigma::compiler::cli::args];
use[func_name, func_name_len from sigma::compiler::features::functions::ast];

// 1 when the parsed build file has a top-level func main
export func build_has_main[prog: i64] return[i64] {
    mut it: i64 = node_a[prog];
    limit[it != 0] {
        if[node_kind[it] == N_FUNC && func_name_len[it] == 4] {
            expr p = func_name[it];
            if[byte_of[p] == 'm' as i64 && byte_at[p, 1] == 'a' as i64
                && byte_at[p, 2] == 'i' as i64 && byte_at[p, 3] == 'n' as i64] {
                return 1;
            };
        };
        set it = node_next[it];
    };
    return 0;
}

// mtime in nanoseconds, -1 when the file is missing
func rn_mtime[p_text: cstr] return[i64] {
    @unsafe {
        expr st = fe_alloc[160];
        if[fe_syscall[SYS_STAT, p_text, st, 0, 0, 0] != 0] {
            return 0 -% 1;
        };
        return deref[bitcast[st +% 88, rawptr], i64] *% 1000000000 +% deref[bitcast[st +% 96, rawptr], i64];
    };
}

// a rebuild with the same bytes leaves the runner as it was: mark it fresh,
// or rn_stale finds it stale at every later run and builds it again
func rn_fresh[runner: cstr] {
    fe_syscall[SYS_UTIMENSAT, cstr_at[0 -% 100], cstr_addr[runner], 0, 0, 0]; // utimensat(AT_FDCWD, p, NULL)
}

// 1 when the runner must be compiled again
func rn_stale[runner: i64, deps: i64] return[i64] {
    expr rt = rn_mtime[cstr_at[runner]];
    if[rt < 0 || rn_mtime[gget_G_self[]] >= rt] {
        return 1;
    };
    expr d = read_file[deps];
    if[d == 0] {
        return 1;
    };
    expr p     = buf_data[d];
    expr n     = buf_len[d];
    mut i: i64 = 0;
    limit[i < n] {
        mut j: i64 = i;
        limit[j < n && byte_at[p, j] != '\n' as i64][j +%= 1] {};
        if[j > i] {
            if[byte_at[p, i] == '!' as i64] {
                return 1; // !nocache
            };
            expr f: cstr = cstr_at[fe_cstr_of[p +% i, j -% i]];
            expr ft      = rn_mtime[f];
            if[ft < 0 || ft >= rt] {
                return 1;
            };
        };
        set i = j +% 1;
    };
    return 0;
}

// sigc --build with a build file that has func main
export func build_runner_main[bname: i64, host: i64, want: i64] return[i64] {
    expr plan = build_plan_text[bname, host];
    if[plan == 0] {
        return 1;
    };
    // the build executor is std's driver (std/build/driver.sig)
    return build_driver_run[plan, want, bname];
}

// the plan build file bname's runner writes (compiled again when stale); 0
// after an error, which is reported
func build_plan_text[bname: i64, host: i64] return[i64] {
    build_env_init[bname, host];
    expr bfile     = cstr_addr[path_abs[cstr_at[bname]]];
    mut bdir: cstr = path_dir[bfile];
    expr bl        = cstr_len[bdir];
    if[bl > 1] {
        set bdir = cstr_at[fe_cstr_of[cstr_addr[bdir], bl -% 1]];
    };
    expr cdir = cat2[bdir, "/.sigma-cache/build/"];
    mkdir_parents[cstr_addr[cat2[cdir, "x"]]];
    // one runner per build file: <stem>.runner, <stem>.d, <stem>.plan
    mut stem: i64 = bfile +% cstr_len[path_dir[bfile]];
    mut sl: i64   = cstr_len[cstr_at[stem]];
    if[sl > 4 && cstr_eq[stem +% sl -% 4, ".sig"] == 1] {
        set stem = fe_cstr_of[stem, sl -% 4];
    };
    expr cbase  = cat2[cdir, cstr_at[stem]];
    expr runner = cat2[cbase, ".runner"];
    expr deps   = cat2[cbase, ".d"];
    expr planf  = cat2[cbase, ".plan"];
    if[rn_stale[cstr_addr[runner], cstr_addr[deps]] == 1] {
        expr cav = vec_new[];
        vec_push[cav, gget_G_self[]];
        /*
         * The build runner is executed immediately by this host process.
         * SIGMA.toml's target applies to the artifacts in its plan, not
         * to the runner itself; compiling it for the project target makes
         * cross-target builds try to exec a foreign-architecture binary.
         */
        vec_push[cav, "-t"];
        vec_push[cav, cstr_at[host]];
        vec_push[cav, cstr_at[bfile]];
        vec_push[cav, "-o"];
        vec_push[cav, runner];
        vec_push[cav, "--deps"];
        vec_push[cav, deps];
        vec_push[cav, "--no-receipt"]; // a tool's runner: no receipt line
        vec_push[cav, "--no-settings"]; // nor the project's [build] and [checks]
        if[drv_run[cav, cstr_at[0], 0] != 0] {
            err_cstr["sigc --build: the build program did not compile\n"];
            return 1;
        };
    };
    expr rav = vec_new[];
    vec_push[rav, runner];
    vec_push[rav, "--plan-out"];
    vec_push[rav, planf];
    vec_push[rav, "--build-dir"];
    vec_push[rav, bdir];
    vec_push[rav, "--build-file"];
    vec_push[rav, cstr_at[bname]];
    vec_push[rav, "--default-arch"];
    vec_push[rav, default_arch[]];
    if[drv_run[rav, cstr_at[0], 0] != 0] {
        return 0;
    };
    expr plan = read_file[cstr_addr[planf]];
    if[plan == 0] {
        err_cstr["sigc --build: the build program wrote no plan (did main call plan::emit[]?)\n"];
        return 0;
    };
    return plan;
}

/*
 * sigc NAME [args...] through a build task (std::build::plan's task[...]):
 * the plan of build file bname has a line "task<TAB>NAME<TAB>arg<TAB>arg...";
 * its command runs from the build file's directory with extra appended.
 * -1 when the plan names no such task (or its build program failed: then
 * that was reported), else the command's exit status.
 */
export func build_task_run[bname: i64, host: i64, name: cstr, extra: i64] return[i64] {
    expr plan = build_plan_text[bname, host];
    if[plan == 0] {
        return 0 -% 1;
    };
    expr p     = buf_data[plan];
    expr n     = buf_len[plan];
    mut i: i64 = 0;
    limit[i < n] {
        mut j: i64 = i;
        limit[j < n && byte_at[p, j] != 10][j +%= 1] {};
        // the fields of this line
        expr av    = vec_new[];
        mut s: i64 = i;
        mut k: i64 = i;
        limit[k <= j][k +%= 1] {
            if[k == j || byte_at[p, k] == 9] {
                vec_push[av, cstr_at[fe_cstr_of[p +% s, k -% s]]];
                set s = k +% 1;
            };
        };
        if[vec_len[av] >= 3 && cstr_eq[vec_at[av, 0], "task"] == 1 && cstr_eq[vec_at[av, 1], name] == 1] {
            expr cmd   = vec_new[];
            mut a: i64 = 2;
            // a word that is exactly sig or sigc is this toolchain, on
            // PATH or not (sig init's library template runs its tests so)
            limit[a < vec_len[av]][a += 1] {
                expr w = vec_at[av, a];
                if[cstr_eq[w, "sig"] == 1 || cstr_eq[w, "sigc"] == 1] {
                    vec_push[cmd, gget_G_self[]];
                } else {
                    vec_push[cmd, cstr_at[w]];
                };
            };
            mut e: i64 = 0;
            limit[e < vec_len[extra]][e += 1] {
                vec_push[cmd, cstr_at[vec_at[extra, e]]];
            };
            fe_syscall[SYS_CHDIR, path_dir[cstr_addr[path_abs[cstr_at[bname]]]], 0, 0, 0, 0];
            return drv_run[cmd, cstr_at[0], 0];
        };
        set i = j +% 1;
    };
    return 0 -% 1;
}

// B2a: the plan, dumped for std::build's driver, which runs the build. The driver is
// compiled to .sigma-cache/build/driver.runner (each run for now) and run with the dump
// and the job options; its exit status is the build's.
func build_driver_run[plan: i64, want: i64, bname: i64] return[i64] {
    write_file[".sigma-cache/plan", plan];
    plan_load[plan];
    mkdir_parents[cstr_addr[cat2[".sigma-cache/build/", "x"]]];
    expr dump: cstr = ".sigma-cache/build/dump";
    if[handoff_dump[dump, want, bname] != 0] {
        return 2;
    };
    mut jobs: i64 = gget_G_jobs[];
    if[drv_getenv["SIGMA_MEMCG"] != 0] {
        set jobs = 1;
    };
    if[jobs < 1 && drv_getenv["SIGMA_JOBS"] == 0] {
        set jobs = settings_jobs[project_toml[]];
    };
    if[jobs < 1] {
        set jobs = cpu_count[];
    };
    expr src: cstr   = cat2[drv_libdir[], "/std/build/driver.sig"];
    mut runner: cstr = ".sigma-cache/build/driver.runner";
    expr deps: cstr  = ".sigma-cache/build/driver.d";
    expr pre: cstr   = tool_prebuilt["build"];
    if[pre != null] {
        set runner = pre;
    } elif[rn_stale[cstr_addr[runner], cstr_addr[deps]] == 1] {
        // compiled again only when stale: sigc, the driver or what it imports changed
        expr cav = runner_argv[src, runner, deps];
        if[drv_run[cav, cstr_at[0], 0] != 0] {
            err_cstr["sigc --build: the build driver did not compile\n"];
            return 1;
        };
    };
    expr rav = vec_new[];
    vec_push[rav, runner];
    vec_push[rav, "--sigc"];
    vec_push[rav, gget_G_self[]];
    vec_push[rav, "--dump"];
    vec_push[rav, dump];
    vec_push[rav, "--jobs"];
    vec_push[rav, cstr_at[int_text[jobs]]];
    vec_push[rav, "--cjobs"];
    vec_push[rav, cstr_at[int_text[drv_jobs[]]]];
    vec_push[rav, "--force"];
    vec_push[rav, cstr_at[int_text[gget_G_force[]]]];
    vec_push[rav, "--summary"];
    vec_push[rav, cstr_at[int_text[drv_verbose[]]]]; // -v
    vec_push[rav, "--bname"];
    vec_push[rav, cstr_at[bname]];
    return pr_run[rav, "sigc build"];
}

// the project root (wrapper step 1): the nearest SIGMA.toml's directory above
// the working directory, else the working directory; ends in '/'
export func tool_root[] return[cstr] {
    expr r = project_root_dir[];
    if[r == 0] {
        return "./";
    };
    return cstr_at[r];
}

// the project's own program for tool name (wrapper step 2): <root>/name.sig,
// for test <root>/tests.sig or <root>/test.sig; null when there is none
export func tool_own[name: cstr] return[cstr] {
    mut f: cstr = cat3[tool_root[], name, ".sig"];
    if[cstr_eq[cstr_addr[name], "test"] == 1] {
        set f = cat2[tool_root[], "tests.sig"];
        if[rn_mtime[f] < 0] {
            set f = cat2[tool_root[], "test.sig"];
        };
    };
    if[rn_mtime[f] < 0] {
        return null;
    };
    return path_abs[f];
}

/*
 * sigc test [args...] (book 27.11.8): the project's own test program is
 * <root>/tests.sig (or test.sig); without one, std's default driver. It is
 * compiled for the host to .sigma-cache/test/tests.runner (again only when it,
 * a module it imports, or this sigc changed) and run with --sigc <this sigc>
 * and the rest of the command line; its exit code is sigc test's. The program
 * usually calls std::test::harness, which reads TESTS.toml beside it.
 */
export func test_cli[argc: i64, argv: i64] return[i64] {
    mut tfile: cstr = tool_own["test"];
    expr pre: cstr  = tool_prebuilt["test"];
    mut use_pre     = false;
    if[tfile == null && pre != null] {
        // an installed toolchain's own build of std's test driver
        set tfile   = pre;
        set use_pre = true;
    } elif[tfile == null] {
        set tfile = harness_default["test"];
        if[rn_mtime[tfile] < 0] {
            err_cstr["sigc test: no tests.sig, no test.sig and no default "];
            err_cstr[tfile];
            err_cstr["\n"];
            return 2;
        };
    };
    expr cdir: cstr  = ".sigma-cache/test/";
    mut runner: cstr = cat2[cdir, "tests.runner"];
    expr deps        = cat2[cdir, "tests.d"];
    if[use_pre] {
        set runner = pre;
    } else {
        mkdir_parents[cstr_addr[cat2[cdir, "x"]]];
    };
    if[!use_pre && rn_stale[cstr_addr[runner], cstr_addr[deps]] == 1] {
        // several gates may run sigc test at once: each compiles into a file
        // of its own, and the two are renamed into place when done, so no
        // process execs or reads a runner or deps file half-written
        expr pid        = cstr_at[int_text[fe_syscall[SYS_GETPID, cstr_at[0], 0, 0, 0, 0]]];
        expr runner_tmp = cat3[runner, ".", pid];
        expr deps_tmp   = cat3[deps, ".", pid];
        expr cav        = vec_new[];
        vec_push[cav, gget_G_self[]];
        vec_push[cav, "-t"];
        vec_push[cav, host_arch[]];
        vec_push[cav, tfile];
        vec_push[cav, "-o"];
        vec_push[cav, runner_tmp];
        vec_push[cav, "--deps"];
        vec_push[cav, deps_tmp];
        vec_push[cav, "--no-receipt"]; // a tool's runner: no receipt line
        vec_push[cav, "--no-settings"]; // nor the project's [build] and [checks]
        if[drv_run[cav, cstr_at[0], 0] != 0] {
            err_cstr["sigc test: "];
            err_cstr[tfile];
            err_cstr[" did not compile\n"];
            return 1;
        };
        if[fe_syscall[SYS_RENAME, deps_tmp, cstr_addr[deps], 0, 0, 0] != 0 || fe_syscall[SYS_RENAME, runner_tmp, cstr_addr[runner], 0, 0, 0] != 0] {
            err_cstr["sigc test: cannot install "];
            err_cstr[runner];
            err_cstr["\n"];
            return 70;
        };
        rn_fresh[runner];
    };
    expr rav = vec_new[];
    vec_push[rav, runner];
    vec_push[rav, "--sigc"];
    vec_push[rav, gget_G_self[]];
    mut i: i64 = 2;
    limit[i < argc][i += 1] {
        vec_push[rav, cli_argv_at[argv, i]];
    };
    return pr_run[rav, "sigc test"];
}

/*
 * sigc CMD [args...] for a tool the language does not ship (nit; see
 * docs/internals/tooling-out-of-compiler.md): run the project's ./CMD.sig, or
 * else the toolchain's default (harness_default), compiled to
 * .sigma-cache/CMD/ and rerun only when stale, with --sigc SELF and args
 */
export func harness_cli[name_text: cstr, argc: i64, argv: i64] return[i64] {
    expr extra = vec_new[];
    mut i: i64 = 2;
    limit[i < argc][i += 1] {
        vec_push[extra, cli_argv_at[argv, i]];
    };
    return harness_run[name_text, extra];
}

// the toolchain tree <root>/sigma/ (the parent of the std lib dir)
func sigma_tree[] return[cstr] {
    return path_dir[cstr_addr[path_abs[drv_libdir[]]]];
}

// the argv that compiles a runner from src to runner, with its deps file: the
// runner links the frontend (sigma::... from the tree's parent) and the
// compiler's core modules (rt, defs, node, ...) by bare name
func runner_argv[src: cstr, runner: cstr, deps: cstr] return[i64] {
    expr tree = sigma_tree[];
    expr cav  = vec_new[];
    vec_push[cav, gget_G_self[]];
    vec_push[cav, "-t"];
    vec_push[cav, host_arch[]];
    vec_push[cav, path_abs[src]];
    vec_push[cav, "--whole"];
    vec_push[cav, "-O1"];
    vec_push[cav, "-L"];
    vec_push[cav, path_dir[fe_cstr_of[cstr_addr[tree], cstr_len[tree] -% 1]]];
    vec_push[cav, "-L"];
    vec_push[cav, cat2[tree, "compiler/core"]];
    vec_push[cav, "-o"];
    vec_push[cav, runner];
    vec_push[cav, "--deps"];
    vec_push[cav, deps];
    vec_push[cav, "--no-receipt"]; // a tool's runner: no receipt line
    vec_push[cav, "--no-settings"]; // nor the project's [build] and [checks]
    return cav;
}

// a tool's default program: std's <lib>/std/CMD/driver.sig (nit's links
// the frontend through std::syntax)
func harness_default[name: cstr] return[cstr] {
    return cat3[drv_libdir[], "/std/", cat2[name, "/driver.sig"]];
}

/*
 * where a tool's runner is built: a project's own CMD.sig in the working
 * directory's .sigma-cache/CMD/; std's default driver once per toolchain tree,
 * in <root>/.sigma-cache/tool/CMD/, so a fresh project (or a subdirectory)
 * does not compile the driver again (15 s, 400 MB for fmt)
 */
func tool_cache_dir[name: cstr, src: cstr] return[cstr] {
    if[cstr_eq[cstr_addr[src], harness_default[name]] == 1] {
        expr tree    = sigma_tree[];
        expr root    = path_dir[fe_cstr_of[cstr_addr[tree], cstr_len[tree] -% 1]];
        expr d: cstr = cat3[cat2[root, "/.sigma-cache/tool/"], name, "/"];
        mkdir_parents[cstr_addr[cat2[d, "x"]]];
        if[fe_syscall[SYS_ACCESS, d, 2, 0, 0, 0] == 0] {
            return d;
        };
    };
    return cat3[".sigma-cache/", name, "/"];
}

// the same with the program's arguments given as a vector of cstr
export func harness_run[name_text: cstr, extra: i64] return[i64] {
    expr name: cstr = name_text;
    mut src: cstr   = tool_own[name];
    // an installed toolchain's own build of the default program
    if[src == null && tool_prebuilt[name] != null] {
        return harness_exec[tool_prebuilt[name], name, extra];
    };
    if[src == null] {
        set src = harness_default[name];
        if[rn_mtime[src] < 0] {
            err_cstr["sigc "];
            err_cstr[name];
            err_cstr[": no "];
            err_cstr[name];
            err_cstr[".sig and no default "];
            err_cstr[src];
            err_cstr["\n"];
            return 2;
        };
    };
    expr cdir: cstr = tool_cache_dir[name, src];
    mkdir_parents[cstr_addr[cat2[cdir, "x"]]];
    expr runner = cat3[cdir, name, ".runner"];
    expr deps   = cat3[cdir, name, ".d"];
    // one builder at a time: a tool that runs its own workers (sigc fmt,
    // sigc nit) starts many at once, and each finds the runner stale
    expr lfd = fe_syscall[SYS_OPEN, cat2[cdir, "lock"], 66, 420, 0, 0];
    if[lfd >= 0] {
        fe_syscall[SYS_FLOCK, cstr_at[lfd], 2, 0, 0, 0]; // flock(LOCK_EX): let it finish
    };
    if[rn_stale[cstr_addr[runner], cstr_addr[deps]] == 1] {
        // a runner may link the frontend: sigma::... from the tree's parent,
        // the compiler's core modules (rt, defs, node, ...) by bare name
        expr cav = runner_argv[src, runner, deps];
        if[drv_run[cav, cstr_at[0], 0] != 0] {
            err_cstr["sigc "];
            err_cstr[name];
            err_cstr[": "];
            err_cstr[src];
            err_cstr[" did not compile\n"];
            return 1;
        };
        rn_fresh[runner];
    };
    if[lfd >= 0] {
        fe_syscall[SYS_CLOSE, cstr_at[lfd], 0, 0, 0, 0];
    };
    return harness_exec[runner, name, extra];
}

// run a tool's runner with --sigc and the arguments
func harness_exec[runner: cstr, name: cstr, extra: i64] return[i64] {
    expr rav = vec_new[];
    vec_push[rav, runner];
    vec_push[rav, "--sigc"];
    vec_push[rav, gget_G_self[]];
    mut i: i64 = 0;
    limit[i < vec_len[extra]][i += 1] {
        vec_push[rav, cstr_at[vec_at[extra, i]]];
    };
    /*
     * A server is meant to keep this process alive until Ctrl-C. Running it
     * under pr_run would keep the compiler's live progress footer in its
     * "starting" state for the entire lifetime of the server. Keep the
     * foreground process and its output, but do not install that footer.
     */
    if[cstr_eq[cstr_addr[name], "doc"] == 1
        && vec_len[extra] > 0
        && cstr_eq[vec_at[extra, 0], "serve"] == 1] {
        return pr_plain_run[rav];
    };
    return pr_run[rav, cat2["sigc ", name]];
}

/*
 * an installed toolchain's prebuilt default program for tool name (build,
 * fmt, nit, test): <root>/build/tools/NAME.runner, which make install
 * compiles, so the install needs no std sources; null when there is none
 * (a dev tree compiles std's driver into .sigma-cache/)
 */
export func tool_prebuilt[name: cstr] return[cstr] {
    expr p: cstr = drv_tool["SIGMA_TOOL_RUNNERS", cat3["build/tools/", name, ".runner"]];
    if[rn_mtime[p] < 0] {
        return null;
    };
    return p;
}
