/*
 * compiler/cli/run.sig — `sigc run FILE [args...]`: build a program and run it
 * (docs/internals/sigscript-syntax.md §4).
 *
 * First slice: the program is compiled natively (the module cache keeps the
 * libraries' work) to $XDG_CACHE_HOME/sigma/run/<sha256 of its absolute
 * path>, then exec'd with argv[0] = FILE and the remaining arguments. The
 * interpreter and the background compile come later.
 *
 * The compile is skipped when nothing it read changed: it writes the
 * inputs it read (--deps) next to its output, and <out>.key holds the
 * SHA-256 of the tools' identity (sigc, sigil, the runtime, the SIGIL_*
 * environment) and each input's path and stat identity (inode, size, mtime and
 * ctime to the nanosecond: what make would compare). A matching key and an
 * existing output mean the output is current.
 */

use[SYS_EXECVE, SYS_GETPID, SYS_RENAME, SYS_STAT from defs];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_data,
    buf_int,
    buf_len,
    buf_new,
    cstr_addr,
    cstr_at,
    cstr_eq,
    cstr_len,
    err_cstr,
    fe_alloc,
    fe_cstr_of,
    fe_syscall,
    mem_eq,
    read_file,
    write_file,
    from rt
];
use[path_abs from sigma::compiler::driver::toml];
use[
    drv_envp,
    drv_getenv,
    drv_spawn,
    drv_tool,
    drv_tools_id,
    drv_wait,
    drv_wstatus,
    from sigma::compiler::driver::driver
];
use[line_end, mkdir_parents, sha256_hex, sha_buf, stat_text, vec_at, vec_len, vec_new, vec_push from util];
use[cli_argv_at from sigma::compiler::cli::args];
use[interp_init, interp_link, interp_load from sigma::compiler::interp::load];
use[interp_main from sigma::compiler::interp::run];
use[cli_usage from sigma::compiler::cli::help];

// where `sigc run` keeps the programs it builds
func run_dir[] return[cstr] {
    expr b       = buf_new[128];
    expr x: cstr = cstr_at[drv_getenv["XDG_CACHE_HOME"]];
    if[x != null && cstr_len[x] > 0] {
        buf_cstr[b, x];
    } else {
        expr h: cstr = cstr_at[drv_getenv["HOME"]];
        if[h == null || cstr_len[h] == 0] {
            buf_cstr[b, "/tmp"];
        } else {
            buf_cstr[b, h];
        };
        buf_cstr[b, "/.cache"];
    };
    buf_cstr[b, "/sigma/run/"];
    return cstr_at[buf_cstr_copy[b]];
}

// the key of out's last compile from the inputs it recorded (out.deps): 0
// when there is none or it cannot be reused (an input gone, !nocache)
func run_key[out: i64] return[i64] {
    expr t = read_file[cat_cs[out, ".deps"]];
    if[t == 0] {
        return 0;
    };
    expr b = buf_new[1024];
    buf_cstr[b, drv_tools_id[]];
    buf_byte[b, 10];
    expr p     = buf_data[t];
    expr n     = buf_len[t];
    mut i: i64 = 0;
    limit[i < n] {
        expr j = line_end[p, n, i];
        if[j > i] {
            expr f = fe_cstr_of[p +% i, j -% i];
            if[cstr_eq[f, "!nocache"] == 1] {
                return 0;
            };
            expr h: cstr = cstr_at[stat_ident[f]];
            if[h == null] {
                return 0;
            };
            buf_cstr[b, cstr_at[f]];
            buf_byte[b, 10];
            buf_cstr[b, h];
            buf_byte[b, 10];
        };
        set i = j +% 1;
    };
    return sha_buf[b];
}

// a file's identity, as make would see it: device, inode, size, and its
// modification and change times to the nanosecond (an edit moves ctime);
// 0 when it cannot be read. No content hash: every run checks every input
func stat_ident[f: i64] return[i64] {
    expr st = fe_alloc[160];
    if[fe_syscall[SYS_STAT, cstr_at[f], st, 0, 0, 0] != 0] {
        return 0;
    };
    return stat_text[st];
}

func cat_cs[a: i64, b_text: cstr] return[i64] {
    expr r = buf_new[160];
    buf_cstr[r, cstr_at[a]];
    buf_cstr[r, b_text];
    return buf_cstr_copy[r];
}

// out is current: it exists and its key file matches run_key
func run_current[out: i64] return[i64] {
    if[fe_syscall[SYS_STAT, cstr_at[out], fe_alloc[160], 0, 0, 0] != 0] {
        return 0;
    };
    expr k: cstr = cstr_at[run_key[out]];
    if[k == null] {
        return 0;
    };
    expr t = read_file[cat_cs[out, ".key"]];
    if[t == 0 || buf_len[t] != cstr_len[k] || mem_eq[buf_data[t], buf_len[t], k, cstr_len[k]] == 0] {
        return 0;
    };
    return 1;
}

// sigc run ... (argv[1] is "run")
export func run_cli[argc: i64, argv: i64] return[i64] {
    if[argc < 3] {
        return cli_usage["run", 2];
    };
    // --interp: run the program's sigIL in sigc (compiler/interp)
    mut interp: i64 = 0;
    mut fa: i64     = 2;
    if[cstr_len[cli_argv_at[argv, 2]] == 8 && mem_eq[cstr_addr[cli_argv_at[argv, 2]], 8, "--interp", 8] == 1] {
        set interp = 1;
        set fa     = 3;
        if[argc < 4] {
            return cli_usage["run", 2];
        };
    };
    // argv[0] is the file, then the program's own arguments
    expr rest  = vec_new[];
    mut k: i64 = fa;
    limit[k < argc][k +%= 1] {
        vec_push[rest, cli_argv_at[argv, k]];
    };
    return run_program[cli_argv_at[argv, fa], interp, rest];
}

// compile FILE (a program) and run it with the arguments in rest, whose first
// entry is the file itself (sigc run, and sigc build's build.sigs). interp:
// 1 runs it in the interpreter, 2 is a test build of it (sigc test FILE)
export func run_program[file: cstr, interp: i64, rest: i64] return[i64] {
    @unsafe {
        expr abs       = path_abs[file];
        expr key: cstr = cstr_at[sha256_hex[cstr_addr[abs], cstr_len[abs]]];
        expr ob        = buf_new[160];
        buf_cstr[ob, run_dir[]];
        buf_cstr[ob, key];
        if[interp == 1] {
            buf_cstr[ob, ".sigil"];
        } elif[interp == 2] {
            buf_cstr[ob, ".test"];
        };
        expr out = buf_cstr_copy[ob];
        mkdir_parents[out];
        // compile: this sigc, the file, -o out
        expr av = vec_new[];
        vec_push[av, "/proc/self/exe"];
        vec_push[av, file];
        if[interp == 1] {
            vec_push[av, "-S"];
        } elif[interp == 2] {
            vec_push[av, "--test"];
        };
        // into a file of its own, renamed over out when done: a run racing
        // this one never execs a half-written program
        expr tb = buf_new[180];
        buf_cstr[tb, cstr_at[out]];
        buf_cstr[tb, ".tmp"];
        buf_int[tb, fe_syscall[SYS_GETPID, cstr_at[0], 0, 0, 0, 0]];
        expr tmp: cstr = cstr_at[buf_cstr_copy[tb]];
        vec_push[av, "-o"];
        vec_push[av, tmp];
        vec_push[av, "--deps"];
        vec_push[av, cstr_at[cat_cs[out, ".deps"]]];
        vec_push[av, "--no-receipt"];
        if[run_current[out] == 0] {
            expr pid = drv_spawn[av, 0, 0];
            if[pid < 0] {
                return 2;
            };
            drv_wait[pid];
            expr st = drv_wstatus[];
            if[st != 0] {
                return st;
            };
            if[fe_syscall[SYS_RENAME, tmp, out, 0, 0, 0] != 0] {
                err_cstr["sigc run: cannot rename "];
                err_cstr[tmp];
                err_cstr["\n"];
                return 70;
            };
            // record the key for next time (none: always compile)
            expr k: cstr = cstr_at[run_key[out]];
            expr kb      = buf_new[80];
            if[k != null] {
                buf_cstr[kb, k];
            };
            write_file[cstr_at[cat_cs[out, ".key"]], kb];
        };
        // run: argv[0] is the file, then the script's own arguments
        expr n = vec_len[rest];
        // argv, its NULL, then the environment and its NULL: the layout the
        // kernel gives a process, which the runtime reads envp from
        expr envp   = drv_envp[];
        mut ne: i64 = 0;
        limit[deref[bitcast[envp +% ne *% 8, rawptr], i64] != 0][ne +%= 1] {};
        expr arr   = fe_alloc[(n +% ne +% 2) *% 8];
        mut i: i64 = 0;
        limit[i < n][i +%= 1] {
            set deref[bitcast[arr +% i *% 8, rawptr], i64] = vec_at[rest, i];
        };
        set deref[bitcast[arr +% n *% 8, rawptr], i64] = 0;
        mut j: i64                                     = 0;
        limit[j < ne][j +%= 1] {
            set deref[bitcast[arr +% (n +% 1 +% j) *% 8, rawptr], i64] = deref[bitcast[envp +% j *% 8, rawptr], i64];
        };
        set deref[bitcast[arr +% (n +% 1 +% ne) *% 8, rawptr], i64] = 0;
        if[interp == 1] {
            interp_init[];
            if[interp_load[out] != 0] {
                return 70;
            };
            if[interp_load[cstr_addr[drv_tool["SIGMA_RUNTIME", "runtime/sigma_rt.sigil"]]] != 0] {
                return 70;
            };
            interp_link[];
            return interp_main[n, arr];
        };
        fe_syscall[SYS_EXECVE, cstr_at[out], arr, drv_envp[], 0, 0];
        err_cstr["sigc run: cannot run "];
        err_cstr[cstr_at[out]];
        err_cstr["\n"];
        return 127;
    };
}
