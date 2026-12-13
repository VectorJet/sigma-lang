// compiler/production/main.sig — sigc's entry (book 32.4, 28.1).
//
//   sigc <file.sig> [more.sig ...] [-o exe]   compile and link (driver.sig)
//   sigc -S <file.sig> [-o out.sigil]         stop at sigIL
//   sigc --build [build.sig | dir] [target ...]   run a build file (book 24.3)
//   sigc --tokens / --ast [--fragment] / --parse <file.sig>
//
// More than one source compiles them as one program (a build target's
// sources): the file defining main is the root, the others are modules.
//
// A program is compiled module by module (book 18.12, unit.sig): this
// process loads the modules, then runs itself with --unit for each one
// whose key changed, and links. -S, --library and --whole compile the
// whole program in this process instead.
//
// Exit status: 0 on success, 1 when diagnostics reported errors, 2 on
// usage or I/O failure, 3 when sigil or a C compile fails, 4 when the link
// fails.

declare op[main_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text
};

expr[G_libdirs] = 0;     // -L directories (the standard library root)
expr[G_nlib] = 0;
expr[G_modpaths] = 0;    // module id -> file path
expr[G_modkeys] = 0;     // module id -> its absolute, normalized path
expr[G_modstate] = 0;    // module id -> 1 while its imports load, 2 once loaded
expr[G_topo] = 0;        // module ids in import order, dependencies first
expr[G_ntopo] = 0;
expr[G_stack] = 0;       // the modules whose imports are loading, outermost first
expr[G_nstack] = 0;
expr[G_nmods] = 0;
expr[G_modhdr] = 0;      // module id -> 1 for a C header's module
expr[G_whole] = 0;       // --whole: one process compiles the whole program
expr[G_progdir] = 0;     // --unit-progdir: the program root module's directory

declare func[usage()] return[int] {
    eval err_cstr["usage: sigc <file.sig> [more.sig ...] [-t amd64|arm64|rv64] [-o exe] [-O0|-O1|-O2] [-g]\n"];
    eval err_cstr["            [-S] [-L dir] [--lib manifest] [--root dir] [--keep] [-Z check-mode] [-C codegen-option]\n"];
    eval err_cstr["            [-v] (module cache hits) [-j N] (modules at once)\n"];
    eval err_cstr["            [--whole] (no separate compilation)\n"];
    eval err_cstr["       sigc --build [build.sig | dir] [target ...] [-j N] [--force] [--plan]\n"];
    eval err_cstr["       sigc test [dir] [names...] [-j N] [--keep] [--targets t] [-O0|-O1|-O2]\n"];
    eval err_cstr["       sigc --tokens | --ast [--fragment] | --parse <file.sig>\n"];
    return 2;
}

declare func[fe_main(argc[int], argv[ptr])] return[int] {
    if[argc < 2] {
        return usage[];
    };
    eval diag_init[];
    eval lex_init[];
    eval types_init[];
    eval drv_init[argc, argv];
    eval drv_defaults[];
    // sigc test [dir] [names...]: the frontend's .sig programs, or a test
    // dir of project cases (tester.sig — the tests dir picks)
    if[cstr_eq[qword[argv + 8], "test"] == 1] {
        if[tstp_pick[argc, argv] == 1] {
            return tstp_mode[argc, argv];
        };
        return tst_mode[argc, argv];
    };
    mut expr[mode_tokens] = 0;
    mut expr[mode_ast] = 0;
    mut expr[mode_parse] = 0;
    mut expr[fragment] = 0;
    mut expr[path] = 0;
    mut expr[outp] = 0;
    mut expr[mode_build] = 0;
    mut expr[depsp] = 0;
    expr[paths] = fe_alloc[argc * 8];
    mut expr[npaths] = 0;
    // one entry per option at most
    op set[G_libdirs] = fe_alloc[(argc + 1) * 8];
    // the standard library root comes first (book 25.4)
    op set[qword[G_libdirs]] = drv_libdir[];
    op set[G_nlib] = 1;
    op set[G_modpaths] = fe_alloc[1024 * 8];
    op set[G_modkeys] = fe_alloc[1024 * 8];
    op set[G_modstate] = fe_alloc[1024 * 8];
    op set[G_topo] = fe_alloc[1024 * 8];
    op set[G_stack] = fe_alloc[1024 * 8];
    op set[G_modhdr] = fe_alloc[1024 * 8];
    op set[G_hdrnames] = fe_alloc[argc * 8];
    op set[G_icdecls] = fe_alloc[(argc + 256) * 8];
    op set[G_hdrpaths] = fe_alloc[argc * 8];
    mut expr[k] = 1;
    limit[][k < argc][k += 1] {
        expr[a] = qword[argv + k * 8];
        expr[k0] = k;
        // the options the per-module compiles are given too (book 18.12)
        mut expr[fwd] = 1;
        if[deref[a] != 45 || cstr_eq[a, "-o"] == 1 || cstr_eq[a, "--deps"] == 1 || cstr_eq[a, "--kind-file"] == 1 || cstr_eq[a, "-j"] == 1 || cstr_eq[a, "--plan"] == 1 || cstr_eq[a, "--force"] == 1 || cstr_eq[a, "-v"] == 1 || cstr_eq[a, "--keep"] == 1 || cstr_eq[a, "--build"] == 1 || cstr_eq[a, "--build-target"] == 1 || cstr_eq[a, "--lib"] == 1 || cstr_eq[a, "--whole"] == 1 || unit_option[a] != 0] {
            op set[fwd] = 0;
        };
        expr[taken] = drv_option[argv, k, argc];
        if[unit_option[a] != 0] {
            // --unit NAME / --unit-root / --unit-map F / --unit-cache D / --unit-key K
            expr[uo] = unit_option[a];
            if[uo == 2] {
                eval unit_set[2, 0];
            } elif[uo == 6] {
                op set[k] += 1;
                if[k >= argc] {
                    return usage[];
                };
                op set[G_progdir] = qword[argv + k * 8];
            } else {
                op set[k] += 1;
                if[k >= argc] {
                    return usage[];
                };
                eval unit_set[uo, qword[argv + k * 8]];
            };
        } elif[cstr_eq[a, "--whole"] == 1] {
            op set[G_whole] = 1;
        } elif[taken > 0] {
            op set[k] += taken - 1;
        } elif[cstr_eq[a, "--tokens"] == 1] {
            op set[mode_tokens] = 1;
        } elif[cstr_eq[a, "--ast"] == 1] {
            op set[mode_ast] = 1;
        } elif[cstr_eq[a, "--parse"] == 1] {
            op set[mode_parse] = 1;
        } elif[cstr_eq[a, "--fragment"] == 1] {
            op set[fragment] = 1;
        } elif[cstr_eq[a, "--build"] == 1] {
            op set[mode_build] = 1;
        } elif[cstr_eq[a, "--library"] == 1] {
            eval opt_set[OPT_LIBRARY];
        } elif[cstr_eq[a, "--root"] == 1 || cstr_eq[a, "--deps"] == 1] {
            op set[k] += 1;
            if[k >= argc] {
                return usage[];
            };
            if[cstr_eq[a, "--root"] == 1] {
                eval project_set_root[qword[argv + k * 8]];
            } else {
                op set[depsp] = qword[argv + k * 8];
            };
        } elif[cstr_eq[a, "-L"] == 1] {
            op set[k] += 1;
            if[k >= argc] {
                return usage[];
            };
            op set[qword[G_libdirs + G_nlib * 8]] = qword[argv + k * 8];
            op set[G_nlib] += 1;
        } elif[cstr_eq[a, "-Z"] == 1 || cstr_eq[a, "-C"] == 1] {
            // -Z contract-off / report-checks / deny-unchecked (book 17.4,
            // 17.13), -C bounds-check=off (book 27.5.1)
            op set[k] += 1;
            if[k >= argc] {
                return usage[];
            };
            expr[zo] = qword[argv + k * 8];
            if[cstr_eq[zo, "contract-off"] == 1] {
                eval opt_set[OPT_CONTRACT_OFF];
            } elif[cstr_eq[zo, "report-checks"] == 1] {
                eval opt_set[OPT_REPORT_CHECKS];
            } elif[cstr_eq[zo, "deny-unchecked"] == 1] {
                eval opt_set[OPT_DENY_UNCHECKED];
            } elif[cstr_eq[zo, "bounds-check=off"] == 1] {
                eval opt_set[OPT_NO_BOUNDS];
            } elif[cstr_eq[zo, "unsafe-pointers"] == 1] {
                eval opt_set[OPT_UNSAFE_PTRS];
            } elif[cstr_eq[zo, "internals"] == 1] {
                eval opt_set[OPT_INTERNALS];
            } elif[cstr_eq[zo, "unsafe-union-cast"] == 1] {
                eval opt_set[OPT_UNSAFE_UNION];
            } elif[starts_with[zo, "cte-ops="] == 1] {
                eval cte_set_limit[1, parse_uint[zo + 8]];
            } elif[starts_with[zo, "cte-depth="] == 1] {
                eval cte_set_limit[2, parse_uint[zo + 10]];
            } elif[cstr_eq[zo, "bounds-check=on"] == 0] {
                eval err_cstr["sigc: unknown option "];
                eval err_cstr[a];
                eval err_cstr[" "];
                eval err_cstr[zo];
                eval err_cstr["\n"];
                return 2;
            };
        } elif[cstr_eq[a, "--internc-decl"] == 1] {
            // an internc block's C, preprocessed: its declarations
            op set[k] += 1;
            if[k >= argc] {
                return usage[];
            };
            op set[qword[G_icdecls + G_nicdecl * 8]] = qword[argv + k * 8];
            op set[G_nicdecl] += 1;
        } elif[cstr_eq[a, "--header"] == 1] {
            // a preprocessed C header for use header (book 26.4.3)
            op set[k] += 2;
            if[k >= argc] {
                return usage[];
            };
            op set[qword[G_hdrnames + G_nhdr * 8]] = qword[argv + (k - 1) * 8];
            op set[qword[G_hdrpaths + G_nhdr * 8]] = qword[argv + k * 8];
            op set[G_nhdr] += 1;
        } elif[cstr_eq[a, "-o"] == 1] {
            op set[k] += 1;
            if[k >= argc] {
                return usage[];
            };
            op set[outp] = qword[argv + k * 8];
        } elif[deref[a] == 45 && deref[a + 1] != 0] {
            eval err_cstr["sigc: unknown option "];
            eval err_cstr[a];
            eval err_cstr["\n"];
            return usage[];
        } else {
            op set[qword[paths + npaths * 8]] = a;
            op set[npaths] += 1;
        };
        if[fwd == 1] {
            mut expr[kf] = k0;
            limit[][kf <= k][kf += 1] {
                eval unit_forward[qword[argv + kf * 8]];
            };
        };
    };
    if[mode_build == 1] {
        return build_mode[paths, npaths];
    };
    if[npaths == 0] {
        return usage[];
    };
    op set[path] = qword[paths];
    if[npaths > 1 && mode_build == 0 && mode_tokens == 0 && mode_ast == 0 && mode_parse == 0] {
        // several sources: the one that defines main is the root
        op set[path] = pick_root[paths, npaths];
    };
    if[mode_tokens == 0 && mode_ast == 0 && mode_parse == 0] {
        // the output (and the intermediate files named after it)
        if[unit_mode[] != 0] {
            // a --unit compile's intermediate files live in the cache
            op set[outp] = unit_tmp_base[];
        } elif[outp == 0 && drv_emit[] == 1] {
            op set[outp] = default_output[path];
        } elif[outp == 0] {
            op set[outp] = strip_sig[path];
        };
        if[ends_with[outp, ".sigil"] == 1] {
            eval drv_set_emit[];
        };
        eval drv_set_outbase[outp];
        eval drv_config[path];
        if[diag_error_count[] > 0] {
            return 1;
        };
    };
    expr[src] = read_file[path];
    if[src == 0] {
        eval err_cstr["sigc: cannot read "];
        eval err_cstr[path];
        eval err_cstr["\n"];
        return 2;
    };
    expr[sid] = diag_add_source[path, buf_data[src], buf_len[src]];
    expr[toks] = lex_source[sid, buf_data[src], buf_len[src]];
    if[mode_tokens == 1] {
        eval dump_tokens[toks, lex_count[]];
        if[diag_error_count[] > 0] {
            return 1;
        };
        return 0;
    };
    expr[prog] = parse_program[toks, lex_count[], sid, fragment];
    if[mode_ast == 1] {
        eval ast_dump[prog];
    };
    if[diag_error_count[] > 0] {
        return 1;
    };
    if[mode_ast == 1 || mode_parse == 1] {
        return 0;
    };
    // module by module (book 18.12) unless a mode needs the whole program
    expr[um] = unit_mode[];
    mut expr[progmode] = 0;
    if[um == 0 && drv_emit[] == 0 && opt_on[OPT_LIBRARY] == 0 && G_whole == 0 && drv_getenv["SIGMA_WHOLE"] == 0] {
        op set[progmode] = 1;
    };
    if[um == 2 || (um == 0 && progmode == 0)] {
        // the root's own: internc's C, the zork handler's glue
        if[drv_internc[prog, path] != 0] {
            return 3;
        };
        eval add_internc_decls[prog];
        eval add_zork_glue[prog];
    };
    eval check_no_build[prog];
    eval project_apply_mode[prog, path];
    eval fe_note_input[path];
    // the modules the program imports, depth first (book 18.5, 18.6)
    if[um == 1] {
        // compiled on its own: its symbols carry its canonical name
        eval sema_add_module[prog, unit_canon[]];
        eval sema_set_module_sym[0, unit_canon[]];
    } else {
        eval sema_add_module[prog, module_name_of[path]];
        eval sema_set_module_sym[0, ""];
    };
    if[um != 0] {
        eval sema_set_unit[um];
    };
    op set[qword[G_modpaths]] = path;
    eval types_set_modpath[0, path];
    op set[qword[G_modkeys]] = path_abs[path];
    op set[G_nmods] = 1;
    // the modules of the libraries this target depends on (book 24.5)
    if[unit_load_deplibs[] != 0] {
        return 1;
    };
    eval load_module_uses[0, prog, path];
    // a build target's other sources join as modules (book 24.4)
    mut expr[pi] = 0;
    limit[][pi < npaths][pi += 1] {
        expr[op2] = qword[paths + pi * 8];
        if[op2 != path] {
            expr[tried0] = buf_new[64];
            if[try_module[op2, tried0, 0] == 0] {
                eval err_cstr["sigc: cannot read "];
                eval err_cstr[op2];
                eval err_cstr["\n"];
                return 2;
            };
        };
    };
    if[diag_error_count[] > 0] {
        return 1;
    };
    if[progmode == 1] {
        // every module on its own, then the link (unit.sig); a build target
        // with no main is a library, its artifact a manifest (book 24.5)
        mut expr[rdir] = module_root_dir[path];
        if[rdir == 0] {
            op set[rdir] = path_abs[dir_or_dot[path]];
        };
        mut expr[urc] = 0;
        if[build_is_library[path] == 1] {
            op set[urc] = unit_library[path_abs[rdir], outp, dir_of[path]];
        } else {
            op set[urc] = unit_program[path_abs[rdir], outp, dir_of[path]];
        };
        if[urc == 0 && depsp != 0 && write_deps[depsp] != 0] {
            eval diag_report[PH_DRIVER, "D041", "Failed to write the dependency file", 0 - 1, 0];
            return 1;
        };
        return urc;
    };
    eval sema_set_order[G_topo, G_ntopo];
    if[sema_run[prog] != 0] {
        return 1;
    };
    expr[out] = gen_program[prog];
    if[diag_error_count[] > 0] {
        return 1;
    };
    if[depsp != 0 && write_deps[depsp] != 0] {
        eval diag_report[PH_DRIVER, "D041", "Failed to write the dependency file", 0 - 1, 0];
        return 1;
    };
    if[um != 0] {
        // a --unit compile: its interface, sigIL and object (unit.sig)
        expr[ucr] = unit_child_finish[out, prog];
        eval drv_cleanup[];
        return ucr;
    };
    if[drv_emit[] == 0] {
        return drv_finish[out];
    };
    if[write_file[outp, out] != 0] {
        eval diag_report[PH_CODEGEN, "C041", "Failed to open the output file for writing", 0 - 1, 0];
        return 1;
    };
    eval drv_cleanup[];
    return 0;
}

// sigc --build [file | dir] [target ...] (book 24.3-24.9)
declare func[build_mode(paths[ptr], n[int])] return[int] {
    mut expr[bfarg] = 0;
    expr[want] = vec_new[];
    mut expr[i] = 0;
    limit[][i < n][i += 1] {
        expr[a] = qword[paths + i * 8];
        if[bfarg == 0 && i == 0 && (ends_with[a, ".sig"] == 1 || dir_exists[a] == 1)] {
            op set[bfarg] = a;
        } else {
            eval vec_push[want, a];
        };
    };
    expr[bname] = drv_build_file[bfarg];
    if[bname == 0] {
        return 2;
    };
    expr[src] = read_file[bname];
    if[src == 0] {
        eval err_cstr["sigc --build: cannot read "];
        eval err_cstr[bname];
        eval err_cstr["\n"];
        return 2;
    };
    expr[sid] = diag_add_source[bname, buf_data[src], buf_len[src]];
    expr[toks] = lex_source[sid, buf_data[src], buf_len[src]];
    eval parse_set_buildfile[1];
    expr[prog] = parse_program[toks, lex_count[], sid, 0];
    eval parse_set_buildfile[0];
    if[diag_error_count[] > 0] {
        return 1;
    };
    if[build_main[bname, prog, drv_host[]] != 0] {
        return 1;
    };
    return drv_build_run[build_plan[], want, bname];
}

// a build target with no main, no entry and no link[]: a library, whose
// artifact is a manifest (book 24.5)
declare func[build_is_library(path[ptr])] return[int] {
    if[drv_build_target[] != 1 || drv_entry[] != 0 || drv_forcelink[] != 0] {
        return 0;
    };
    expr[src] = read_file[path];
    if[src == 0] {
        return 0;
    };
    if[defines_main[buf_data[src], buf_len[src]] == 1] {
        return 0;
    };
    return 1;
}

// x.sig -> x (the executable)
declare func[strip_sig(p[ptr])] return[ptr] {
    if[ends_with[p, ".sig"] == 1] {
        return fe_cstr_of[p, cstr_len[p] - 4];
    };
    return cat2[p, ".out"];
}

// an internc block's preprocessed C (driver.sig)
declare func[add_icdecl(p[ptr])] return[void] {
    op set[qword[G_icdecls + G_nicdecl * 8]] = p;
    op set[G_nicdecl] += 1;
}

// of several sources, the root is the first that declares func main
declare func[pick_root(paths[ptr], n[int])] return[ptr] {
    mut expr[i] = 0;
    limit[][i < n][i += 1] {
        expr[p] = qword[paths + i * 8];
        expr[src] = read_file[p];
        if[src != 0 && defines_main[buf_data[src], buf_len[src]] == 1] {
            return p;
        };
    };
    return qword[paths];
}

// a line starting (after blanks) with `func main[`, `func main(` or a
// modifier before it: the text-level test pick_root needs
declare func[defines_main(p[ptr], n[int])] return[int] {
    mut expr[i] = 0;
    limit[][i < n][] {
        mut expr[j] = i;
        limit[][j < n && (deref[p + j] == 32 || deref[p + j] == 9)][j += 1] { };
        if[j + 10 <= n && mem_eq[p + j, 9, "func main", 9] == 1 && (deref[p + j + 9] == 91 || deref[p + j + 9] == 40 || deref[p + j + 9] == 32)] {
            return 1;
        };
        limit[][i < n && deref[p + i] != 10][i += 1] { };
        op set[i] += 1;
    };
    return 0;
}

// build / link declarations belong to build files (book 24.3)
declare func[check_no_build(prog[ptr])] return[void] {
    mut expr[it] = qword[prog + NA];
    limit[][it != 0][] {
        if[qword[it] == N_BUILD || qword[it] == N_LINK] {
            eval diag_report[PH_DRIVER, "D043", "A build declaration belongs in a build file: run sigc --build (book 24.3)", qword[it + NSRC], qword[it + NPOS]];
        };
        op set[it] = qword[it + NNEXT];
    };
}

// one line per token: line:col kind text
declare func[dump_tokens(toks[ptr], n[int])] return[void] {
    expr[b] = buf_new[65536];
    mut expr[k] = 0;
    limit[][k < n][k += 1] {
        expr[t] = toks + k * TOK_SIZE;
        expr[pos] = qword[t + 24];
        eval buf_int[b, pos >> 24];
        eval buf_byte[b, 58];
        eval buf_int[b, pos & 16777215];
        eval buf_byte[b, 32];
        eval buf_int[b, qword[t]];
        eval buf_byte[b, 32];
        eval buf_mem[b, qword[t + 8], qword[t + 16]];
        eval buf_byte[b, 10];
    };
    eval out_buf[1, b];
}

// x.sig -> x.sigil (any other name gets .sigil appended)
declare func[default_output(path[ptr])] return[ptr] {
    expr[n] = cstr_len[path];
    expr[b] = buf_new[n + 8];
    if[n > 4 && deref[path + n - 4] == 46 && deref[path + n - 3] == 115 && deref[path + n - 2] == 105 && deref[path + n - 1] == 103] {
        eval buf_mem[b, path, n - 4];
    } else {
        eval buf_mem[b, path, n];
    };
    eval buf_cstr[b, ".sigil"];
    return buf_cstr_copy[b];
}

// the module name of a path: its file name without .sig
declare func[module_name_of(path[ptr])] return[ptr] {
    expr[n] = cstr_len[path];
    mut expr[st] = n;
    limit[][st > 0 && deref[path + st - 1] != 47][st -= 1] { };
    mut expr[en] = n;
    if[n - st > 4 && deref[path + n - 4] == 46] {
        op set[en] = n - 4;
    };
    return fe_cstr_of[path + st, en - st];
}

// the directory part of a path, with its trailing slash ("" for none)
declare func[dir_of(path[ptr])] return[ptr] {
    mut expr[n] = cstr_len[path];
    limit[][n > 0 && deref[path + n - 1] != 47][n -= 1] { };
    return fe_cstr_of[path, n];
}

// load every module a program uses; each use node's e slot records the
// module id + 1 (0 = the builtin std.io)
declare func[load_uses(prog[ptr], ppath[ptr])] return[void] {
    mut expr[it] = qword[prog + NA];
    limit[][it != 0][] {
        if[qword[it] == N_USE && qword[prog + NF] == 1 && (qword[it + NFLAGS] & F_FOREIGN) == 0] {
            // an interface's imports name canonical modules (book 18.12)
            eval load_iface_use[it];
        } elif[qword[it] == N_USE] {
            eval load_one_use[it, ppath];
        };
        op set[it] = qword[it + NNEXT];
    };
}

declare func[load_one_use(u[ptr], ppath[ptr])] return[void] {
    if[(qword[u + NFLAGS] & F_FOREIGN) != 0] {
        eval load_header_use[u];
        return;
    };
    // the relative file: a/b/c.sig
    expr[rel] = buf_new[64];
    mut expr[c] = qword[u + NA];
    mut expr[ncomp] = 0;
    limit[][c != 0][] {
        if[ncomp > 0] {
            eval buf_byte[rel, 47];
        };
        eval buf_mem[rel, qword[c + NA], qword[c + NB]];
        op set[ncomp] += 1;
        op set[c] = qword[c + NNEXT];
    };
    expr[relname] = buf_cstr_copy[rel];
    expr[modname] = module_path_name[relname];
    eval buf_cstr[rel, ".sig"];
    expr[relpath] = buf_cstr_copy[rel];
    expr[tried] = buf_new[256];
    // 1. next to the importing file, 2. the working directory, 3. -L dirs
    mut expr[found] = 0;
    // std.* is the standard library: only the library roots provide it
    expr[is_std] = range_is[qword[qword[u + NA] + NA], qword[qword[u + NA] + NB], "std"];
    if[is_std == 0] {
        expr[cand1] = buf_new[128];
        eval buf_cstr[cand1, dir_of[ppath]];
        eval buf_cstr[cand1, relpath];
        op set[found] = try_module[buf_cstr_copy[cand1], tried, modname];
        if[found == 0] {
            // the project root (book 18.6): the importer's SIGMA.toml
            // directory (nested roots), else the root module's directory
            expr[cand2] = buf_new[128];
            expr[rdir] = module_root_dir[ppath];
            if[rdir != 0] {
                eval buf_cstr[cand2, rdir];
            } elif[G_progdir != 0] {
                // compiled on its own: the program's root, not this module
                eval buf_cstr[cand2, G_progdir];
            } else {
                eval buf_cstr[cand2, dir_of[qword[G_modpaths]]];
            };
            eval buf_cstr[cand2, relpath];
            if[cstr_eq[buf_cstr_copy[cand2], buf_cstr_copy[cand1]] == 0] {
                op set[found] = try_module[buf_cstr_copy[cand2], tried, modname];
            };
        };
        if[found == 0] {
            op set[found] = try_module[relpath, tried, modname];
        };
    };
    mut expr[li] = 0;
    limit[][found == 0 && li < G_nlib][li += 1] {
        expr[cl] = buf_new[128];
        eval buf_cstr[cl, qword[G_libdirs + li * 8]];
        eval buf_byte[cl, 47];
        eval buf_cstr[cl, relpath];
        op set[found] = try_module[buf_cstr_copy[cl], tried, modname];
    };
    if[found == 0] {
        // a library dependency's module: its interface stands in for its
        // source, which the dependent never compiles (book 24.5)
        expr[lb] = umap_by_canon[modname];
        if[lb != 0] {
            op set[found] = load_iface[lb];
        };
    };
    if[found == 0] {
        if[cstr_eq[relname, "std/io"] == 1 || cstr_eq[relname, "io"] == 1] {
            // the builtin io namespace (until std/io is ordinary code)
            op set[qword[u + NE]] = 0;
            return;
        };
        expr[m] = buf_new[256];
        eval buf_cstr[m, "Module not found: "];
        eval buf_cstr[m, relname];
        eval buf_cstr[m, " (tried: "];
        eval buf_mem[m, buf_data[tried], buf_len[tried]];
        eval buf_cstr[m, ")"];
        eval diag_report[PH_DRIVER, "D039", buf_cstr_copy[m], qword[u + NSRC], qword[u + NPOS]];
        return;
    };
    eval check_import_cycle[u, found - 1];
    op set[qword[u + NE]] = found;
}

// a module's canonical name from its use path a/b/c: a.b.c, the prefix of
// its sigIL symbols (book 28.2.5)
declare func[module_path_name(rel[ptr])] return[ptr] {
    expr[b] = buf_new[32];
    mut expr[i] = 0;
    limit[][deref[rel + i] != 0][i += 1] {
        if[deref[rel + i] == 47] {
            eval buf_byte[b, 46];
        } else {
            eval buf_byte[b, deref[rel + i]];
        };
    };
    return buf_cstr_copy[b];
}

// try_module(path, tried, name) -> module id + 1, loading the file on first
// use; 0 when there is no such file (the path is added to tried). name is
// the module's canonical name, or 0 for its file name
declare func[try_module(path[ptr], tried[ptr], modname[ptr])] return[int] {
    if[unit_mode[] != 0] {
        return try_unit_module[path, tried];
    };
    // one module per file, however the path reached it
    expr[key] = path_abs[path];
    mut expr[i] = 0;
    limit[][i < G_nmods][i += 1] {
        expr[mk] = qword[G_modkeys + i * 8];
        if[mk != 0 && cstr_eq[mk, key] == 1] {
            return i + 1;
        };
    };
    // a library dependency already built this file: its module comes from
    // the library's interface and object, never from its source (book 24.5)
    expr[le] = umap_by_libpath[key];
    if[le != 0] {
        return load_iface[le];
    };
    expr[src] = read_file[path];
    if[src == 0] {
        if[buf_len[tried] > 0] {
            eval buf_cstr[tried, ", "];
        };
        eval buf_cstr[tried, path];
        return 0;
    };
    expr[sid] = diag_add_source[path, buf_data[src], buf_len[src]];
    expr[toks] = lex_source[sid, buf_data[src], buf_len[src]];
    expr[prog] = parse_program[toks, lex_count[], sid, 0];
    eval check_no_build[prog];
    eval project_apply_mode[prog, path];
    eval fe_note_input[path];
    mut expr[mname] = modname;
    if[mname == 0] {
        op set[mname] = module_name_of[path];
    };
    expr[mid] = sema_add_module[prog, mname];
    if[G_nmods < 1024] {
        op set[qword[G_modpaths + mid * 8]] = path;
        eval types_set_modpath[mid, path];
        op set[qword[G_modkeys + mid * 8]] = key;
        op set[G_nmods] = mid + 1;
    };
    eval load_module_uses[mid, prog, path];
    return mid + 1;
}

// load a module's imports, then place it in the import order after them
// (book 18.6). The bootstrap compiler accepts import cycles: all modules
// are loaded before sema runs its declaration/use/layout/resolve passes.
declare func[load_module_uses(mid[int], prog[ptr], path[ptr])] return[void] {
    op set[qword[G_modstate + mid * 8]] = 1;
    op set[qword[G_stack + G_nstack * 8]] = mid;
    op set[G_nstack] += 1;
    eval load_uses[prog, path];
    op set[G_nstack] -= 1;
    op set[qword[G_modstate + mid * 8]] = 2;
    eval topo_add[mid];
}

declare func[topo_add(mid[int])] return[void] {
    if[G_ntopo < 1024] {
        op set[qword[G_topo + G_ntopo * 8]] = mid;
        op set[G_ntopo] += 1;
    };
}

// A back-edge to a module whose imports are still loading is an ordinary
// import-graph cycle. The bootstrap compiler has no SCC scheduler; it keeps
// the DFS postorder and lets the global semantic passes visit every module.
declare func[check_import_cycle(u[ptr], mid[int])] return[void] {
    return;
}

// a module's file, for messages
declare func[module_label(mid[int])] return[ptr] {
    expr[p] = qword[G_modpaths + mid * 8];
    if[p == 0] {
        return "?";
    };
    return p;
}

// separate compilation (book 18.12): the module behind a source path is
// read from its interface, which the module map names
declare func[try_unit_module(path[ptr], tried[ptr])] return[int] {
    if[path_exists[path] == 0] {
        if[buf_len[tried] > 0] {
            eval buf_cstr[tried, ", "];
        };
        eval buf_cstr[tried, path];
        return 0;
    };
    expr[e] = umap_by_path[path_abs[path]];
    if[e == 0] {
        eval diag_report[PH_DRIVER, "D041", cat2["No module interface for ", path], 0 - 1, 0];
        return 0;
    };
    return load_iface[e];
}

// an interface's use[a::b as x]: the module a.b
declare func[load_iface_use(u[ptr])] return[void] {
    expr[b] = buf_new[64];
    mut expr[c] = qword[u + NA];
    limit[][c != 0][] {
        if[buf_len[b] > 0] {
            eval buf_byte[b, 46];
        };
        eval buf_mem[b, qword[c + NA], qword[c + NB]];
        op set[c] = qword[c + NNEXT];
    };
    expr[e] = umap_by_canon[buf_cstr_copy[b]];
    if[e == 0] {
        eval diag_report[PH_DRIVER, "D039", cat2["Module interface not found: ", buf_cstr_copy[b]], qword[u + NSRC], qword[u + NPOS]];
        return;
    };
    expr[found] = load_iface[e];
    if[found != 0] {
        eval check_import_cycle[u, found - 1];
    };
    op set[qword[u + NE]] = found;
}

// load_iface(map entry) -> module id + 1: the interface, parsed once
declare func[load_iface(e[ptr])] return[int] {
    expr[key] = qword[e + 8];
    mut expr[i] = 0;
    limit[][i < G_nmods][i += 1] {
        expr[mk] = qword[G_modkeys + i * 8];
        if[mk != 0 && cstr_eq[mk, key] == 1] {
            return i + 1;
        };
    };
    expr[ip] = qword[e + 16];
    expr[src] = read_file[ip];
    if[src == 0] {
        eval diag_report[PH_DRIVER, "D041", cat2["Failed to load the module interface ", ip], 0 - 1, 0];
        return 0;
    };
    expr[sid] = diag_add_source[ip, buf_data[src], buf_len[src]];
    expr[toks] = lex_source[sid, buf_data[src], buf_len[src]];
    expr[prog] = parse_program[toks, lex_count[], sid, 0];
    op set[qword[prog + NF]] = 1;
    expr[mid] = sema_add_module[prog, qword[e]];
    eval sema_set_module_ext[mid, 1];
    if[qword[e + 24] != 0] {
        // from a library dependency's manifest: its object is linked, not
        // compiled again (book 24.5)
        eval unit_set_lib[mid, qword[e], qword[e + 24], ip];
    };
    if[G_nmods < 1024] {
        op set[qword[G_modpaths + mid * 8]] = ip;
        eval types_set_modpath[mid, ip];
        op set[qword[G_modkeys + mid * 8]] = key;
        op set[G_nmods] = mid + 1;
    };
    eval load_module_uses[mid, prog, ip];
    return mid + 1;
}

// ── the loaded program, for unit.sig ────────────────────────────────────

declare func[main_mod_count()] return[int] {
    return G_nmods;
}

declare func[main_mod_path(m[int])] return[ptr] {
    return qword[G_modpaths + m * 8];
}

declare func[main_mod_is_header(m[int])] return[int] {
    return qword[G_modhdr + m * 8];
}

declare func[main_topo_at(i[int])] return[int] {
    return qword[G_topo + i * 8];
}

declare func[main_ntopo()] return[int] {
    return G_ntopo;
}

declare func[main_libdirs()] return[ptr] {
    return G_libdirs;
}

declare func[main_nlib()] return[int] {
    return G_nlib;
}

declare func[starts_with(s[ptr], w[ptr])] return[int] {
    expr[n] = cstr_len[w];
    if[cstr_len[s] < n] {
        return 0;
    };
    return mem_eq[s, n, w, n];
}

declare func[parse_uint(s[ptr])] return[int] {
    mut expr[v] = 0;
    mut expr[i] = 0;
    limit[][deref[s + i] >= 48 && deref[s + i] <= 57][i += 1] {
        op set[v] = v * 10 + deref[s + i] - 48;
    };
    return v;
}

// --unit (1), --unit-root (2), --unit-cache (3), --unit-key (4),
// --unit-map (5); 0 for any other argument
declare func[unit_option(a[ptr])] return[int] {
    if[cstr_eq[a, "--unit"] == 1] { return 1; };
    if[cstr_eq[a, "--unit-root"] == 1] { return 2; };
    if[cstr_eq[a, "--unit-cache"] == 1] { return 3; };
    if[cstr_eq[a, "--unit-key"] == 1] { return 4; };
    if[cstr_eq[a, "--unit-map"] == 1] { return 5; };
    if[cstr_eq[a, "--unit-progdir"] == 1] { return 6; };
    return 0;
}

// a zork handler (book 23.9): the runtime's panic path calls
// __sigma_zork_entry[msg, len, code], which hands the handler an Error.
// Error is a built-in store unless the program declares its own.
declare func[add_zork_glue(prog[ptr])] return[void] {
    mut expr[h] = 0;
    mut expr[has_error] = 0;
    mut expr[last] = 0;
    mut expr[it] = qword[prog + NA];
    limit[][it != 0][] {
        if[qword[it] == N_STORE && (qword[it + NFLAGS] & F_ZORK) != 0 && h == 0] {
            op set[h] = it;
        };
        if[qword[it + NB] == 5 && (qword[it] == N_STORE || qword[it] == N_ERRSET || qword[it] == N_TYPEDEF) && mem_eq[qword[it + NA], 5, "Error", 5] == 1] {
            op set[has_error] = 1;
        };
        op set[last] = it;
        op set[it] = qword[it + NNEXT];
    };
    if[h == 0] {
        return;
    };
    expr[b] = buf_new[1024];
    if[has_error == 0] {
        eval buf_cstr[b, "store Error {\n    code_value: i64;\n    text: str;\n"];
        eval buf_cstr[b, "    op message[self: Error] return[str] {\n        return self.text;\n    }\n"];
        eval buf_cstr[b, "    op code[self: Error] return[i64] {\n        return self.code_value;\n    }\n}\n"];
    };
    eval buf_cstr[b, "func __sigma_zork_entry[m: rawptr, l: i64, c: i64] {\n    expr zh = "];
    eval buf_mem[b, qword[h + NA], qword[h + NB]];
    eval buf_cstr[b, "[];\n    op zh.handle[Error[code_value = c, text = __sigma_mkstr[m, l]]];\n    halt;\n}\n"];
    // the root's source id: a node's source is also its module (NSRC)
    expr[sid] = qword[prog + NSRC];
    expr[toks] = lex_source[sid, buf_data[b], buf_len[b]];
    expr[glue] = parse_program[toks, lex_count[], sid, 0];
    if[last == 0] {
        op set[qword[prog + NA]] = qword[glue + NA];
    } else {
        op set[qword[last + NNEXT]] = qword[glue + NA];
    };
}

expr[G_hdrnames] = 0;   // use header: headers given preprocessed (--header)
expr[G_hdrpaths] = 0;   // and where it put each result
expr[G_nhdr] = 0;

// use header "x.h" (book 26.4.3): the preprocessed header becomes a module
// of foreign declarations named after its stem (or the alias); a brace
// list also imports those names flat
declare func[load_header_use(u[ptr])] return[void] {
    eval fe_note_nocache[];
    expr[name] = qword[u + NF];
    mut expr[hpath] = 0;
    mut expr[i] = 0;
    limit[][i < G_nhdr][i += 1] {
        if[cstr_eq[qword[G_hdrnames + i * 8], name] == 1] {
            op set[hpath] = qword[G_hdrpaths + i * 8];
        };
    };
    expr[key] = buf_new[64];
    eval buf_cstr[key, "<header "];
    eval buf_cstr[key, name];
    eval buf_cstr[key, ">"];
    expr[keyc] = buf_cstr_copy[key];
    mut expr[mid] = 0 - 1;
    op set[i] = 0;
    limit[][i < G_nmods][i += 1] {
        if[cstr_eq[qword[G_modpaths + i * 8], keyc] == 1] {
            op set[mid] = i;
        };
    };
    if[mid < 0] {
        mut expr[src] = 0;
        if[hpath == 0] {
            op set[hpath] = drv_header[name, diag_source_path[qword[u + NSRC]]];
        };
        if[hpath != 0] {
            op set[src] = read_file[hpath];
        };
        if[src == 0 || buf_len[src] == 0] {
            expr[m] = buf_new[96];
            eval buf_cstr[m, "C header not found or failed to preprocess: "];
            eval buf_cstr[m, name];
            eval diag_report[PH_DRIVER, "D040", buf_cstr_copy[m], qword[u + NSRC], qword[u + NPOS]];
            return;
        };
        eval cdecls_set_origin[name, diag_source_path[qword[u + NSRC]]];
        mut expr[text] = cdecls_translate[buf_data[src], buf_len[src], qword[u + NSRC], qword[u + NPOS], 0];
        expr[thk] = cdecls_thunks[];
        if[thk != 0 && drv_thunk[name, diag_source_path[qword[u + NSRC]], cdecls_pre[], thk, 0] == 0] {
            // the C the header defines does not compile: import only its
            // declarations
            expr[wb] = buf_new[96];
            eval buf_cstr[wb, "C the header defines or expands could not be compiled: "];
            eval buf_cstr[wb, name];
            eval diag_report[PH_WARNING, "W034", buf_cstr_copy[wb], qword[u + NSRC], qword[u + NPOS]];
            eval cdecls_set_nonative[1];
            op set[text] = cdecls_translate[buf_data[src], buf_len[src], qword[u + NSRC], qword[u + NPOS], 0];
            eval cdecls_set_nonative[0];
        };
        expr[sid] = diag_add_source[keyc, buf_data[text], buf_len[text]];
        expr[toks] = lex_source[sid, buf_data[text], buf_len[text]];
        expr[prog] = parse_program[toks, lex_count[], sid, 0];
        op set[mid] = sema_add_module[prog, qword[qword[u + NA] + NA]];
        if[G_nmods < 1024] {
            op set[qword[G_modpaths + mid * 8]] = keyc;
            op set[G_nmods] = mid + 1;
        };
        op set[qword[G_modstate + mid * 8]] = 2;
        op set[qword[G_modhdr + mid * 8]] = 1;
        eval sema_set_module_ext[mid, 2];
        eval topo_add[mid];
    };
    op set[qword[u + NE]] = mid + 1;
    if[qword[u + ND] != 0 && qword[u + NC] != 0] {
        // use header "m.h" as m { f }: m::f and f both (book 26.4.3)
        expr[u2] = fe_alloc[NODE_SIZE];
        eval fe_copy[u2, u, NODE_SIZE];
        op set[qword[u2 + ND]] = 0;
        op set[qword[u + NC]] = 0;
        op set[qword[u2 + NNEXT]] = qword[u + NNEXT];
        op set[qword[u + NNEXT]] = u2;
    };
}

expr[G_icdecls] = 0;    // the internc blocks' preprocessed C (add_icdecl)
expr[G_nicdecl] = 0;

expr[G_icnames] = 0;

// the functions the internc blocks define (non-static), as "\nname\n" for
// each: sigcc compiles them, so a header that declares one declares a native
// function
declare func[main_internc_names()] return[ptr] {
    if[G_icnames != 0] {
        return G_icnames;
    };
    op set[G_icnames] = buf_new[64];
    mut expr[i] = 0;
    limit[][i < G_nicdecl][i += 1] {
        expr[src] = read_file[qword[G_icdecls + i * 8]];
        if[src != 0] {
            expr[p] = buf_data[src];
            expr[n] = buf_len[src];
            mut expr[k] = 0;
            limit[][k < n][] {
                mut expr[e] = k;
                limit[][e < n && deref[p + e] != 10][e += 1] { };
                if[e - k > 5 && mem_eq[p + k, 5, "func ", 5] == 1] {
                    // func NAME TYPE flags: native when it has a body here
                    mut expr[w] = k + 5;
                    limit[][w < e && deref[p + w] != 32][w += 1] { };
                    expr[nm] = k + 5;
                    expr[nl] = w - nm;
                    mut expr[def] = 0;
                    mut expr[st] = 0;
                    mut expr[q] = w;
                    limit[][q < e][q += 1] {
                        if[deref[p + q] == 32] {
                            if[q + 4 <= e && mem_eq[p + q + 1, 3, "def", 3] == 1 && (q + 4 == e || deref[p + q + 4] == 32)] {
                                op set[def] = 1;
                            };
                            if[q + 7 <= e && mem_eq[p + q + 1, 6, "static", 6] == 1 && (q + 7 == e || deref[p + q + 7] == 32)] {
                                op set[st] = 1;
                            };
                        };
                    };
                    if[def == 1 && st == 0] {
                        eval buf_byte[G_icnames, 10];
                        eval buf_mem[G_icnames, p + nm, nl];
                        eval buf_byte[G_icnames, 10];
                    };
                };
                op set[k] = e + 1;
            };
        };
    };
    return G_icnames;
}

// the declarations of the functions the internc blocks define, in the root
// module (with its source id: NSRC is also the module)
declare func[add_internc_decls(prog[ptr])] return[void] {
    mut expr[i] = 0;
    limit[][i < G_nicdecl][i += 1] {
        eval fe_note_nocache[];
        expr[src] = read_file[qword[G_icdecls + i * 8]];
        if[src == 0] {
            eval diag_report[PH_DRIVER, "D040", "internc: the preprocessed C block is missing", qword[prog + NSRC], 0];
            return;
        };
        expr[text] = cdecls_translate[buf_data[src], buf_len[src], qword[prog + NSRC], 0, 1];
        expr[sid] = qword[prog + NSRC];
        expr[toks] = lex_source[sid, buf_data[text], buf_len[text]];
        expr[decls] = parse_program[toks, lex_count[], sid, 0];
        mut expr[last] = qword[prog + NA];
        if[last == 0] {
            op set[qword[prog + NA]] = qword[decls + NA];
        } else {
            limit[][qword[last + NNEXT] != 0][] {
                op set[last] = qword[last + NNEXT];
            };
            op set[qword[last + NNEXT]] = qword[decls + NA];
        };
    };
}
