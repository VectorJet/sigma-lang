/*
 * compiler/driver/driver.sig — sigc, the compiler driver (book 24.3-24.9,
 * 28.1 phase 7, 32.5).
 *
 *   sigc prog.sig [more.sig ...] [-t amd64|arm64|rv64] [-o exe] [-O0|-O1|-O2]
 *        [-g] [-S] [-L dir] [--root dir] [--keep] [-Z ...] [-C ...]
 *   sigc --build [build.sig | dir] [target ...] [-j N] [--force] [--plan]
 *
 * The frontend turns Sigma into sigIL in-process; this module runs the
 * backend tools as child processes: build/sigil turns sigIL into assembly
 * and an ELF object via the selected target assembler, then sigld links the
 * executable (static by default, dynamic with --dynamic). `use
 * header` files go through the target's C preprocessor and internc blocks
 * through sigcc (sigma/sigcc, the in-tree C compiler). Intermediate files go next to the
 * output and are removed unless --keep. -S (or -o x.sigil) stops at sigIL.
 *
 * Without -t / -O, the module's SIGMA.toml supplies [sigma] target and
 * [build] optimize (book 24.12, 30.2).
 *
 * --build evaluates the build file (project.sig) into a plan and executes
 * it: dependencies first, the independent targets of a level in parallel
 * (up to -j), each one a child `sigc` compile. A target whose inputs (the
 * plan record, the tools, its dependencies' keys and every file its last
 * compile read) hash (SHA-256) as before is skipped (book 24.5); each
 * binary records its provenance in a .sigma.provenance section. The cache
 * is .sigma-cache/ next to the build file.
 *
 * Tools are found next to this executable (<root>/build/sigc): build/sigil,
 * runtime, sigma/lib/, build/sigcc; SIGIL and SIGCC override.
 */

use[
    CTX_NO_ANSWER,
    OPT_CONTRACT_OFF,
    OPT_LIBRARY,
    OPT_NO_BOUNDS,
    PH_CODEGEN,
    PH_DRIVER,
    Q_LINK_IMAGE_BYTES,
    SYS_ACCESS,
    SYS_CLOCK_GETTIME,
    SYS_CLOSE,
    SYS_DUP2,
    SYS_EXECVE,
    SYS_FORK,
    SYS_GETPID,
    SYS_GETPPID,
    SYS_IOCTL,
    SYS_NANOSLEEP,
    SYS_OPEN,
    SYS_PRCTL,
    SYS_READ,
    SYS_READLINK,
    SYS_RENAME,
    SYS_UNLINK,
    SYS_WAIT4,
    SYS_WRITE,
    from defs
];
use[N_RAWBLOCK from syntax];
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
    err_cstr,
    fd_write_all,
    fe_alloc,
    fe_cstr_of,
    fe_exit,
    fe_keep_begin,
    fe_keep_end,
    fe_perm_begin,
    fe_perm_end,
    fe_region_release,
    fe_region_released,
    fe_region_set,
    fe_syscall,
    mem_eq,
    mem_find,
    opt_clear,
    opt_on,
    opt_set,
    path_exists,
    range_is,
    read_file,
    rt_set_styled,
    write_file,
    from rt
];
use[node_a, node_b, node_kind, node_next, node_src from node];
use[zork_source_len, zork_source_path, zork_source_text from sigma::zork::sources];
use[zork_actual, zork_expected, zork_reason, zork_symbol, zork_what from sigma::zork::context];
use[zork_detach, zork_report from sigma::zork::zork];
use[zork_ingest from sigma::zork::ingest];
use[ctx_ask from sigma::compiler::infrastructure::context::ask];
use[gen_set_target from sigma::compiler::core::hooks];
use[
    fe_note_input,
    module_toml,
    opt_flag,
    path_abs,
    path_dir,
    toml_flag,
    toml_get,
    toml_sid,
    toml_str,
    toml_target,
    triple_target,
    from sigma::compiler::driver::toml
];
use[host_target from sigma::compiler::core::hooks];
use[zork_prose_default from sigma::zork::prose];
use[
    cat2,
    cat3,
    dir_or_dot,
    ends_with,
    fhash_save,
    file_sha,
    int_text,
    line_end,
    mkdir_parents,
    read_text,
    sha_buf,
    stat_id,
    vec_at,
    vec_len,
    vec_new,
    vec_push,
    write_text,
    from util
];
use[unit_add_deplib, unit_lib_objs from sigma::compiler::core::hooks];
use[add_icdecl from sigma::compiler::core::hooks];
use[rawblock_raw, rawblock_raw_len from sigma::compiler::features::asm::ast];

const M32: i64 = 4294967295;

// ── small vectors: [items, count, capacity] ─────────────────────────────

// ── the process environment ─────────────────────────────────────────────

mut G_envp: i64        = 0;
mut G_self: i64        = 0;    // this executable
mut G_root: cstr       = null; // the tree it belongs to (with '/')
mut G_preset_self: i64 = 0;    // drv_preset_self: a program that links the frontend
mut G_preset_root: i64 = 0;    // drv_preset_root: sig names its tree itself

// a program that links the frontend (the nit runner) is not sigc: it names
// the sigc whose tree (std, sigil) its compiles use, before fe_main runs
export func drv_preset_self[path: cstr] {
    set G_preset_self = cstr_addr[path_abs[path]];
}

// sig (cli/sig.sig) knows its tree: a checkout's, or the one it unpacked
export func drv_preset_root[path: cstr] {
    set G_preset_root = cstr_addr[path];
}

export func drv_init[argc: i64, argv: i64] {
    @unsafe {
        drv_style_init[argc, argv];
        expr b = fe_alloc[4096];
        expr n = fe_syscall[SYS_READLINK, cat2["/proc/self/exe", ""], b, 4095, 0, 0];
        if[G_preset_self != 0] {
            set G_self = G_preset_self;
        } elif[n > 0] {
            set G_self = b;
        } else {
            // no /proc: argv[0], found on PATH when it has no '/'
            expr a0 = deref[bitcast[argv, rawptr], i64];
            expr w  = drv_which[cstr_at[a0]];
            if[w != 0] {
                set G_self = cstr_addr[path_abs[cstr_at[w]]];
            } else {
                set G_self = cstr_addr[path_abs[cstr_at[a0]]];
            };
        };
        /*
         * Development / relocatable toolchain layout:
         *   <root>/build/sigc -> <root>/
         * A distro-style install puts the public entry point in <prefix>/bin
         * and the private toolchain in <prefix>/lib/sigma:
         *   <prefix>/bin/sigc -> <prefix>/lib/sigma/
         */
        expr d     = path_dir[G_self];
        set G_root = path_dir[fe_cstr_of[cstr_addr[d], cstr_len[d] -% 1]];
        if[G_preset_root != 0] {
            set G_root = cstr_at[G_preset_root];
        } elif[path_exists[cstr_addr[cat2[G_root, "build/sigil"]]] != 1] {
            expr installed = cat2[G_root, "lib/sigma/"];
            if[path_exists[cstr_addr[cat2[installed, "build/sigil"]]] == 1] {
                set G_root = installed;
            };
        };
    };
}

// the standard library root: <root>/sigma/lib (SIGMA_LIB overrides)
export func drv_libdir[] return[cstr] {
    expr t: cstr = drv_tool["SIGMA_LIB", "sigma/lib/"];
    expr n       = cstr_len[t];
    if[n > 1 && byte_at[cstr_addr[t], n -% 1] == '/' as i64] {
        return cstr_at[fe_cstr_of[cstr_addr[t], n -% 1]];
    };
    return t;
}

// ── the terminal ────────────────────────────────────────────────────────

// is fd a terminal? (TCGETS)
export func drv_tty[fd: i64] return[i64] {
    @unsafe {
        mut t: array[u8, 64];
        return (fe_syscall[SYS_IOCTL, cstr_at[fd], 21505, bitcast[addr[t[0]], i64], 0, 0] == 0) as i64;
    };
}

// plain output asked for: SIGMA_PLAIN set, or TERM=dumb
export func drv_plain[] return[i64] {
    expr term = drv_getenv["TERM"];
    return (drv_getenv["SIGMA_PLAIN"] != 0 || (term != 0 && cstr_eq[term, "dumb"] == 1)) as i64;
}

// should fd get bold / dim text? FORCE_COLOR (not 0) says yes, NO_COLOR
// (not empty) or plain output no, else whether it is a terminal
func drv_styled[fd: i64] return[i64] {
    expr force = drv_getenv["FORCE_COLOR"];
    if[force != 0] {
        return (cstr_eq[force, "0"] == 0) as i64;
    };
    expr no: cstr = cstr_at[drv_getenv["NO_COLOR"]];
    if[(no != null && cstr_len[no] > 0) || drv_plain[] == 1] {
        return 0;
    };
    return drv_tty[fd];
}

// the environment, and which of stdout / stderr are styled; before
// anything prints (help runs before drv_init)
export func drv_style_init[argc: i64, argv: i64] {
    set G_envp = argv +% (argc +% 1) *% 8;
    rt_set_styled[(drv_styled[1] << 1) | (drv_styled[2] << 2)];
}

// does the terminal take UTF-8? The locale says: the first of LC_ALL,
// LC_CTYPE and LANG that is set names its charset (en_US.UTF-8, C.utf8)
export func drv_utf8[] return[i64] {
    mut v: i64 = drv_getenv["LC_ALL"];
    if[v == 0 || cstr_len[cstr_at[v]] == 0] {
        set v = drv_getenv["LC_CTYPE"];
    };
    if[v == 0 || cstr_len[cstr_at[v]] == 0] {
        set v = drv_getenv["LANG"];
    };
    if[v == 0] {
        return 0;
    };
    @unsafe {
        expr n     = cstr_len[cstr_at[v]];
        mut i: i64 = 0;
        limit[i +% 4 <= n][i +%= 1] {
            expr c0 = byte_at[v, i] | 32;
            expr c1 = byte_of[v +% i +% 1] | 32;
            expr c2 = byte_of[v +% i +% 2] | 32;
            if[c0 == 117 && c1 == 116 && c2 == 102] {
                // utf8 or utf-8
                expr c3 = deref[bitcast[v +% i +% 3, rawptr], u8] as i64;
                if[c3 == 56 || (c3 == 45 && i +% 5 <= n && byte_of[v +% i +% 4] == '8' as i64)] {
                    return 1;
                };
            };
        };
    };
    return 0;
}

export func drv_getenv[name_text: cstr] return[i64] {
    @unsafe {
        expr n     = cstr_len[name_text];
        mut e: i64 = G_envp;
        limit[deref[bitcast[e, rawptr], i64] != 0] {
            expr s = deref[bitcast[e, rawptr], i64];
            if[mem_eq[s, n, name_text, n] == 1 && byte_at[s, n] == '=' as i64] {
                return s +% n +% 1;
            };
            set e = e +% 8;
        };
        return 0;
    };
}

export func drv_tool[env_text: cstr, rel_text: cstr] return[cstr] {
    expr v = drv_getenv[env_text];
    if[v != 0 && byte_of[v] != 0] {
        return cstr_at[v];
    };
    return cat2[G_root, rel_text];
}

/*
 * sig (sigma/sig, the single-binary toolchain) links sigil and sigcc into
 * its image, named <root>/build/sigil and so on whether or not those files
 * exist. drv_spawn's child calls G_inproc[argv, env] before it execs:
 * for a tool of the image it runs the tool's main there and exits, so the
 * run is still a process of its own, without the exec. sigc leaves it off.
 */
func drv_no_inproc[argv: i64, env: i64] {}

mut G_inproc: func[i64, i64] return[void] = drv_no_inproc;
mut G_inproc_on: i64                      = 0;

export func drv_set_inproc[f: func[i64, i64] return[void]] {
    set G_inproc    = f;
    set G_inproc_on = 1;
}

// a program name -> its path (PATH lookup when it has no '/'), or 0
export func drv_which[name_text: cstr] return[i64] {
    expr name  = cstr_addr[name_text];
    mut i: i64 = 0;
    limit[byte_at[name, i] != 0][i +%= 1] {
        if[byte_at[name, i] == '/' as i64] {
            return name;
        };
    };
    expr pth = drv_getenv["PATH"];
    if[pth == 0] {
        return 0;
    };
    mut s: i64 = 0;
    set i      = 0;
    limit {
        expr c = byte_at[pth, i];
        if[c == 58 || c == 0] {
            if[i > s] {
                expr cand = buf_new[128];
                buf_mem[cand, pth +% s, i -% s];
                buf_byte[cand, 47];
                buf_cstr[cand, name_text];
                expr cp: cstr = cstr_at[buf_cstr_copy[cand]];
                if[fe_syscall[SYS_ACCESS, cp, 1, 0, 0, 0] == 0] {
                    return cstr_addr[cp];
                };
            };
            set s = i +% 1;
        };
        if[c == 0] {
            return 0;
        };
        set i += 1;
    };
    return 0;
}

// spawn(argv, outp, errtoo) -> the child's pid, or -1. The child's stdout
// (and stderr with errtoo) goes to outp when it is not 0.
// one more environment entry ("NAME=value") for the next spawn, or 0
mut G_spawn_env: i64 = 0;

// the parent's environment with G_spawn_env added
export func drv_envp[] return[i64] {
    @unsafe {
        if[G_spawn_env == 0] {
            return G_envp;
        };
        mut n: i64 = 0;
        if[G_envp != 0] {
            limit[deref[bitcast[G_envp +% n *% 8, rawptr], i64] != 0][n +%= 1] {};
        };
        expr e     = fe_alloc[(n +% 2) *% 8];
        mut i: i64 = 0;
        limit[i < n][i +%= 1] {
            set deref[bitcast[e +% i *% 8, rawptr], i64] = deref[bitcast[G_envp +% i *% 8, rawptr], i64];
        };
        set deref[bitcast[e +% n *% 8, rawptr], i64]        = G_spawn_env;
        set deref[bitcast[e +% (n +% 1) *% 8, rawptr], i64] = 0;
        return e;
    };
}

export func drv_spawn[av: i64, outp: i64, errtoo: i64] return[i64] {
    @unsafe {
        expr n     = vec_len[av];
        expr arr   = fe_alloc[(n +% 1) *% 8];
        mut i: i64 = 0;
        limit[i < n][i +%= 1] {
            set deref[bitcast[arr +% i *% 8, rawptr], i64] = vec_at[av, i];
        };
        expr exe: cstr = cstr_at[drv_which[cstr_at[deref[bitcast[arr, rawptr], i64]]]];
        if[exe == null] {
            err_cstr["sigc: cannot find "];
            err_cstr[cstr_at[deref[bitcast[arr, rawptr], i64]]];
            err_cstr["\n"];
            return 0 -% 1;
        };
        expr parent = fe_syscall[SYS_GETPID, cstr_at[0], 0, 0, 0, 0]; // getpid: the child's parent-to-be
        expr pid    = fe_syscall[SYS_FORK, cstr_at[0], 0, 0, 0, 0];
        if[pid == 0] {
            // a tool sigc runs dies with it: killed sigc (a timeout's
            // SIGKILL) must not leave --unit workers or sigil running
            fe_syscall[SYS_PRCTL, cstr_at[1], 9, 0, 0, 0]; // prctl(PR_SET_PDEATHSIG, SIGKILL)
            if[fe_syscall[SYS_GETPPID, cstr_at[0], 0, 0, 0, 0] != parent] {
                fe_exit[137]; // sigc was gone before that took effect
            };
            if[outp != 0] {
                expr fd: cstr = cstr_at[rt_open_out[outp]];
                // output that cannot go where asked must not leak to stdout
                if[cstr_addr[fd] < 0] {
                    fe_exit[126];
                };
                fe_syscall[SYS_DUP2, fd, 1, 0, 0, 0];
                if[errtoo == 1] {
                    fe_syscall[SYS_DUP2, fd, 2, 0, 0, 0];
                };
            };
            drv_oom_leaf[];
            G_inproc[arr, G_spawn_env];
            fe_syscall[SYS_EXECVE, exe, arr, drv_envp[], 0, 0];
            err_cstr["sigc: cannot run "];
            err_cstr[exe];
            err_cstr["\n"];
            fe_exit[127];
        };
        return pid;
    };
}

/*
 * in a child about to exec, under a CI memory limit (SIGMA_MEMCG): the OOM
 * killer's choice before its parent (oom_score_adj). The children are what is
 * retried when killed (a compile, a run, sigil); the processes that wait on
 * them (sigc test, a gate's script, a unit scheduler) must outlive them.
 */
export func drv_oom_leaf[] {
    if[drv_getenv["SIGMA_MEMCG"] == 0] {
        return;
    };
    // one step (250) above its parent's, at most 1000: the deeper a process,
    // the sooner it goes (a compile before the sigc test waiting on it)
    expr n     = drv_small_read[cstr_addr["/proc/self/oom_score_adj"]];
    mut v: i64 = drv_mbuf_num[0, n];
    if[v < 0] {
        set v = 0;
    };
    set v +%= 250;
    if[v > 1000] {
        set v = 1000;
    };
    expr fd = fe_syscall[SYS_OPEN, "/proc/self/oom_score_adj", 1, 0, 0, 0];
    if[fd >= 0] {
        expr t: cstr = cstr_at[int_text[v]];
        fe_syscall[SYS_WRITE, cstr_at[fd], cstr_addr[t], cstr_len[t], 0, 0];
        fe_syscall[SYS_CLOSE, cstr_at[fd], 0, 0, 0, 0];
    };
}

export func rt_open_out[path: i64] return[i64] {
    return fe_syscall[SYS_OPEN, cstr_at[path], 577, 420, 0, 0];
}

mut G_wstatus: i64 = 0;

// wait for pid (-1: any child) -> the pid reaped; its exit status in G_wstatus
export func drv_wait[pid: i64] return[i64] {
    @unsafe {
        expr st = fe_alloc[8];
        expr r  = fe_syscall[SYS_WAIT4, cstr_at[pid], st, 0, 0, 0];
        expr w  = deref[bitcast[st, rawptr], i64] & M32;
        if[(w & 127) == 0] {
            set G_wstatus = (w >> 8) & 255;
        } else {
            set G_wstatus = 128 +% (w & 127);
        };
        return r;
    };
}

// as drv_wait for any child, without blocking -> 0 while none has exited
export func drv_poll[] return[i64] {
    @unsafe {
        expr st = fe_alloc[8];
        expr r  = fe_syscall[SYS_WAIT4, cstr_at[0 -% 1], st, 1, 0, 0]; // WNOHANG
        if[r <= 0] {
            return r;
        };
        expr w = deref[bitcast[st, rawptr], i64] & M32;
        if[(w & 127) == 0] {
            set G_wstatus = (w >> 8) & 255;
        } else {
            set G_wstatus = 128 +% (w & 127);
        };
        return r;
    };
}

export func drv_run[av: i64, outp_text: cstr, errtoo: i64] return[i64] {
    expr outp      = cstr_addr[outp_text];
    mut tries: i64 = 0;
    limit {
        expr k0  = drv_oom_kills[];
        expr pid = drv_spawn[av, outp, errtoo];
        if[pid < 0] {
            return 127;
        };
        drv_wait[pid];
        // a failure while the group's OOM killer took something (this tool's
        // own child, say sigcc's preprocessor) is a lost run too
        if[G_wstatus != 0 && G_wstatus != 137 && k0 >= 0 && drv_oom_kills[] > k0 && tries < 4] {
            set G_wstatus = 137;
        };
        if[G_wstatus != 137] {
            return G_wstatus;
        };
        // SIGKILL (the OOM killer, under a memory limit shared with other
        // jobs): again after a pause; still lost, this compile is lost the
        // same way, so the caller (sigc test, a gate) sees 137 and can retry
        if[tries >= 4 || drv_getenv["SIGMA_MEMCG"] == 0] {
            fe_exit[137];
        };
        set tries +%= 1;
        drv_backoff[tries];
    };
    return G_wstatus;
}

// a pause of tries * 400 ms, jittered by the pid so that jobs part
export func drv_backoff[tries: i64] {
    @unsafe {
        expr ts                                  = fe_alloc[16];
        expr ms                                  = tries *% 400 +% fe_syscall[SYS_GETPID, cstr_at[0], 0, 0, 0, 0] % 300;
        set deref[bitcast[ts, rawptr], i64]      = ms / 1000;
        set deref[bitcast[ts +% 8, rawptr], i64] = (ms % 1000) *% 1000000;
        fe_syscall[SYS_NANOSLEEP, cstr_at[ts], 0, 0, 0, 0];
    };
}

mut G_nzork: i64 = 0;

/*
 * run a toolchain C program (sigil, sigcc) that reports through Zork's C side
 * (sigma/zork/c): its reports go to a file named in SIGMA_ZORK_REPORTS, and
 * when replay is 1 they are printed through this process's Zork
 * (zork_ingest), like the compiler's own. Returns its exit status.
 */
export func drv_run_tool[av: i64, outp_text: cstr, errtoo: i64, replay: i64] return[i64] {
    mut stem: i64 = G_outbase;
    if[stem == 0] {
        set stem = cstr_addr["sigc"];
    };
    expr path = cstr_addr[cat3[cstr_at[stem], ".zork", cstr_at[int_text[G_nzork]]]];
    set G_nzork += 1;
    drv_unlink[path];
    set G_spawn_env = cstr_addr[cat2["SIGMA_ZORK_REPORTS=", cstr_at[path]]];
    expr r          = drv_run[av, outp_text, errtoo];
    set G_spawn_env = 0;
    if[replay == 1] {
        zork_ingest[path];
    };
    drv_unlink[path];
    return r;
}

/*
 * A header import has one expected sigcc failure: an include that cannot be
 * opened. The driver reports that as D040 after seeing an empty declarations
 * file. Other sigcc failures (notably C087 from a static assertion in the
 * header) must remain visible. Capture the structured report so only the
 * missing-include diagnostic is consumed here.
 */
export func drv_run_header[av: i64, outp_text: cstr, errtoo: i64] return[i64] {
    mut stem: i64 = G_outbase;
    if[stem == 0] {
        set stem = cstr_addr["sigc"];
    };
    expr path = cstr_addr[cat3[cstr_at[stem], ".zork", cstr_at[int_text[G_nzork]]]];
    set G_nzork += 1;
    drv_unlink[path];
    set G_spawn_env  = cstr_addr[cat2["SIGMA_ZORK_REPORTS=", cstr_at[path]]];
    expr r           = drv_run[av, outp_text, errtoo];
    set G_spawn_env  = 0;
    expr reports     = read_file[path];
    mut missing: i64 = 0;
    if[reports != 0 && mem_find[buf_data[reports], buf_len[reports], "cannot open file", 16] >= 0] {
        set missing = 1;
    };
    if[missing == 0] {
        zork_ingest[path];
    };
    drv_unlink[path];
    return r;
}

mut G_nquery: i64 = 0;

// a toolchain-context question for sigil (tool 0) or sigcc (tool 1) about
// the target (infrastructure/context/ask): the tool answers from its own
// tables with `--ctx-query`. The number it prints, or CTX_NO_ANSWER.
export func drv_ctx_query_int[tool: i64, name_text: cstr] return[i64] {
    expr name: cstr = name_text;
    mut stem: i64   = G_outbase;
    // no output file (-o /dev/null, a fmt worker): a scratch name in /tmp
    if[stem == 0 || (cstr_len[cstr_at[stem]] >= 5 && mem_eq[stem, 5, "/dev/", 5] == 1)] {
        set stem = cstr_addr[cat2["/tmp/sigc-ctx.", cstr_at[int_text[fe_syscall[SYS_GETPID, cstr_at[0], 0, 0, 0, 0]]]]];
    };
    expr outp = cstr_addr[cat3[cstr_at[stem], ".q", cstr_at[int_text[G_nquery]]]];
    set G_nquery += 1;
    expr av = vec_new[];
    if[tool == 0] {
        vec_push[av, drv_tool["SIGIL", "build/sigil"]];
        vec_push[av, "-t"];
        vec_push[av, drv_sigil_target[]];
        vec_push[av, "--ctx-query"];
        vec_push[av, name];
    } else {
        vec_push[av, drv_tool["SIGCC", "build/sigcc"]];
        vec_push[av, cat2["--sigil-target=", cstr_at[G_tname]]];
        vec_push[av, cat2["--ctx-query=", name_text]];
    };
    // the answer depends only on the tool, the target and the question:
    // remembered across processes (every unit of a build would ask)
    expr kb = buf_new[256];
    buf_cstr[kb, stat_id[vec_at[av, 0]]];
    mut ki: i64 = 1;
    limit[ki < vec_len[av]][ki +%= 1] {
        buf_cstr[kb, cstr_at[vec_at[av, ki]]];
        buf_byte[kb, 10];
    };
    expr memo  = cstr_addr[cat2[".sigma-cache/ctxq/", cstr_at[sha_buf[kb]]]];
    expr known = read_text[memo];
    if[known != 0 && byte_of[known] >= '0' as i64 && byte_of[known] <= '9' as i64] {
        mut kv: i64 = 0;
        mut kj: i64 = 0;
        limit[byte_at[known, kj] >= '0' as i64 && byte_at[known, kj] <= '9' as i64][kj +%= 1] {
            set kv = kv *% 10 +% (byte_at[known, kj] -% 48);
        };
        return kv;
    };
    mut r: i64 = CTX_NO_ANSWER;
    if[drv_run_tool[av, cstr_at[outp], 0, 1] == 0] {
        expr b = read_file[outp];
        if[b != 0 && buf_len[b] > 0] {
            expr p     = buf_data[b];
            mut v: i64 = 0;
            mut i: i64 = 0;
            limit[i < buf_len[b] && byte_at[p, i] >= '0' as i64 && byte_at[p, i] <= '9' as i64][i +%= 1] {
                set v = v *% 10 +% (byte_at[p, i] -% 48);
            };
            if[i > 0] {
                set r = v;
            };
        };
    };
    drv_unlink[outp];
    if[r != CTX_NO_ANSWER && r >= 0] {
        expr tmp = cstr_addr[cat3[
            cstr_at[memo],
            ".",
            cstr_at[int_text[fe_syscall[SYS_GETPID, cstr_at[0], 0, 0, 0, 0]]],
        ]];
        mkdir_parents[tmp];
        if[write_text[tmp, cstr_at[int_text[r]]] >= 0] {
            fe_syscall[SYS_RENAME, cstr_at[tmp], memo, 0, 0, 0];
        };
    };
    return r;
}

// a question for sigld about the previous link of this output (book A.10,
// Q_LINK_*): `sigld --ctx-query NAME [ARG] -o OUT`, or CTX_NO_ANSWER
export func drv_ctx_query_link[name_text: cstr, arg: i64] return[i64] {
    expr name: cstr = name_text;
    expr sld: cstr  = cstr_at[drv_sigld[]];
    mut out: cstr   = cstr_at[G_outbase];
    if[G_link_out != 0] {
        set out = cstr_at[G_link_out];
    };
    if[sld == null || out == null || drv_link_ctx_off[] == 1] {
        return CTX_NO_ANSWER;
    };
    expr outp = cstr_addr[cat3[out, ".q", cstr_at[int_text[G_nquery]]]];
    set G_nquery += 1;
    expr av = vec_new[];
    vec_push[av, sld];
    vec_push[av, "--ctx-query"];
    vec_push[av, name];
    if[arg != 0] {
        vec_push[av, cstr_at[arg]];
    };
    vec_push[av, "-o"];
    vec_push[av, out];
    mut r: i64 = CTX_NO_ANSWER;
    if[drv_run[av, cstr_at[outp], 0] == 0] {
        expr b = read_file[outp];
        if[b != 0 && buf_len[b] > 0] {
            expr p     = buf_data[b];
            mut v: i64 = 0;
            mut i: i64 = 0;
            limit[i < buf_len[b] && byte_at[p, i] >= '0' as i64 && byte_at[p, i] <= '9' as i64][i +%= 1] {
                set v = v *% 10 +% (byte_at[p, i] -% 48);
            };
            if[i > 0] {
                set r = v;
            };
        };
    };
    drv_unlink[outp];
    return r;
}

mut G_small_opt: i64 = 0; // --small-image, forwarded by the build
mut G_link_out: i64  = 0; // --link-output PATH, given to module compiles

export func drv_small_opt[] return[i64] {
    return G_small_opt;
}

// link context off: SIGMA_LINK_CTX=0, or a link that failed with it on
mut G_linkctx_off: i64 = 0;

export func drv_link_ctx_off[] return[i64] {
    if[G_linkctx_off == 1] {
        return 1;
    };
    expr v = drv_getenv["SIGMA_LINK_CTX"];
    if[v != 0 && cstr_eq[v, "0"] == 1] {
        return 1;
    };
    return 0;
}

export func drv_set_link_ctx_off[] {
    set G_linkctx_off = 1;
}

/*
 * does this build address data with one arm64 `adr` (±1 MiB) instead of
 * adrp + add? Only with SIGMA_SMALL_IMAGE=1, and then when the previous
 * link of the output spanned at most 512 KiB, half of adr's reach, or when
 * there is no previous link yet (a program that outgrows adr's reach fails
 * that link and unit_program builds it again without the option). Off by
 * default: it saves one instruction per address but splits every module's
 * cache key in two, and each program past 512 KiB paid a failed link and a
 * full rebuild. Asked whenever it matters (the answer is not kept: book 22.5)
 */
export func drv_small_image[] return[i64] {
    expr on = drv_getenv["SIGMA_SMALL_IMAGE"];
    if[on == 0 || cstr_eq[on, "1"] == 0] {
        return 0;
    };
    if[cstr_eq[cstr_addr[drv_sigil_target[]], "arm64"] == 1 && drv_link_ctx_off[] == 0] {
        expr v = ctx_ask[Q_LINK_IMAGE_BYTES, 0, 0, 0];
        if[v <= 524288] {
            return 1;
        };
    };
    return 0;
}

// ── files ───────────────────────────────────────────────────────────────

export func drv_unlink[p: i64] {
    fe_syscall[SYS_UNLINK, cstr_at[p], 0, 0, 0, 0];
}

export func drv_append[p: i64, b: i64] return[i64] {
    expr fd = fe_syscall[SYS_OPEN, cstr_at[p], 1089, 420, 0, 0];
    if[fd < 0] {
        return 0 -% 1;
    };
    expr r = fd_write_all[fd, buf_data[b], buf_len[b]];
    fe_syscall[SYS_CLOSE, cstr_at[fd], 0, 0, 0, 0];
    return r;
}

// ── SHA-256 (book 24.5: a cryptographic hash keys the build cache) ──────

// ── options ─────────────────────────────────────────────────────────────

mut G_tname: i64     = 0; // amd64 / arm64 / rv64
mut G_have_t: i64    = 0;
mut G_opt: i64       = 0; // -O0 / -O1 / -O2, or 0 for sigil's default
mut G_dbg: i64       = 0;
mut G_avx2: i64      = 0; // simd = Avx2 (24.19): sigil --avx2 on amd64
mut G_keep: i64      = 0;
mut G_emit: i64      = 0; // -S: stop at sigIL
mut G_rtnone: i64    = 0; // --runtime none
mut G_free: i64      = 0; // --freestanding
mut G_entry: i64     = 0; // --entry SYM
mut G_forcelink: i64 = 0; // --link (link[] in a build file)
mut G_libs: i64      = 0; // -l NAME
mut G_libc: i64      = 0; // --libc
mut G_dynamic: i64   = 0; // --dynamic: link shared libraries through sigld
mut G_pie: i64       = 0; // --pie: a static position-independent executable
mut G_linker: i64    = 0; // --linker: 0 sigld, falling back to cc; 1 sigld only; 2 cc
mut G_nolibc: i64    = 0; // --no-libc: never link the C library (a --pie relocates itself)
mut G_shared: i64    = 0; // --shared: a shared library (general-dynamic TLS)
mut G_picshared: i64 = 0; // --pic-shared: objects for a shared library, not linked here (libsig.so)
mut G_linkdirs: i64  = 0; // -L DIR (also used by the frontend module search)
mut G_rpaths: i64    = 0; // --rpath DIR (DT_RUNPATH)
mut G_dyninterp: i64 = 0; // --dynamic-linker PATH
mut G_script: i64    = 0; // --script PATH
mut G_secs: i64      = 0; // --section NAME=ADDR
mut G_filecfg: i64   = 0; // --file-cfg rules (vec of GLOB<tab>key=val@site), or 0
mut G_filerule: i64  = 0; // --file-rule settings for the file being compiled, or 0
mut G_prov: i64      = 0; // --provenance TEXT
mut G_kindf: i64     = 0; // --kind-file PATH: "exe" or "lib"
mut G_jobs: i64      = 0; // -j N
mut G_bt: i64        = 0; // --build-target: a target of a build file
mut G_force: i64     = 0; // --force
mut G_showplan: i64  = 0; // --plan
mut G_verbose: i64   = 0; // -v: report each module's cache hit or miss (book 18.12.2)
mut G_outbase: i64   = 0; // the output path the intermediate files are named after
mut G_tmps: i64      = 0; // files removed at the end (unless --keep)
mut G_hdrtmps: i64   = 0; // preprocessed headers: always removed
mut G_icsigils: i64  = 0; // internc blocks' sigIL
mut G_nhdr_pp: i64   = 0;

export func drv_defaults[] {
    set G_tname    = cstr_addr["amd64"];
    set G_libs     = vec_new[];
    set G_linkdirs = vec_new[];
    set G_rpaths   = vec_new[];
    set G_secs     = vec_new[];
    set G_tmps     = vec_new[];
    set G_hdrtmps  = vec_new[];
    set G_icsigils = vec_new[];
}

// Apply a compiler option after the CLI has recognized and parsed it.
// Argument syntax belongs to compiler/cli; the state it configures belongs here.
export func drv_set_option[key_text: cstr, value: i64] {
    expr key = cstr_addr[key_text];
    if[cstr_eq[key, "opt"] == 1] { set G_opt = value; };
    if[cstr_eq[key, "debug"] == 1] { set G_dbg = 1; };
    if[cstr_eq[key, "emit"] == 1] { set G_emit = 1; };
    if[cstr_eq[key, "keep"] == 1] { set G_keep = 1; };
    if[cstr_eq[key, "freestanding"] == 1] { set G_free = 1; };
    if[cstr_eq[key, "link"] == 1] { set G_forcelink = 1; };
    if[cstr_eq[key, "libc"] == 1] { set G_libc = 1; };
    if[cstr_eq[key, "dynamic"] == 1] { set G_dynamic = 1; };
    if[cstr_eq[key, "pie"] == 1] { set G_pie = 1; };
    if[cstr_eq[key, "no-libc"] == 1] { set G_nolibc = 1; };
    if[cstr_eq[key, "linker"] == 1] { set G_linker = value; };
    if[cstr_eq[key, "pic-shared"] == 1] { set G_picshared = 1; };
    if[cstr_eq[key, "shared"] == 1] {
        // a library (no main is expected) that is still linked
        set G_shared    = 1;
        set G_dynamic   = 1;
        set G_forcelink = 1;
        opt_set[OPT_LIBRARY];
    };
    // a module compile of a build that chose one-adr addressing (unit_program)
    if[cstr_eq[key, "small-image"] == 1] { set G_small_opt = 1; };
    if[cstr_eq[key, "build-target"] == 1] { set G_bt = 1; };
    if[cstr_eq[key, "force"] == 1] { set G_force = 1; };
    if[cstr_eq[key, "plan"] == 1] { set G_showplan = 1; };
    if[cstr_eq[key, "verbose"] == 1] { set G_verbose = 1; };
    if[cstr_eq[key, "target"] == 1] {
        expr tg = triple_target[value];
        if[tg == 0] {
            err_cstr["sigc: unknown target "];
            err_cstr[cstr_at[value]];
            err_cstr[" (amd64, arm64 or rv64)\n"];
            fe_exit[2];
        };
        set G_tname  = tg;
        set G_have_t = 1;
    };
    if[cstr_eq[key, "runtime"] == 1 && cstr_eq[value, "none"] == 1] {
        set G_rtnone = 1;
    };
    if[cstr_eq[key, "entry"] == 1] { set G_entry = value; };
    if[cstr_eq[key, "library-name"] == 1] { vec_push[G_libs, cstr_at[value]]; };
    if[cstr_eq[key, "rpath"] == 1] { vec_push[G_rpaths, cstr_at[value]]; };
    if[cstr_eq[key, "dynamic-linker"] == 1] { set G_dyninterp = value; };
    // a module compile's program output: the link the linker context describes
    if[cstr_eq[key, "link-output"] == 1] { set G_link_out = value; };
    if[cstr_eq[key, "script"] == 1] {
        set G_script = value;
        fe_note_input[value];
    };
    if[cstr_eq[key, "section"] == 1] { vec_push[G_secs, cstr_at[value]]; };
    // per-file build settings (book 24.19): GLOB<tab>key=val@site from a
    // build.sig files[...] rule; --file-rule key=val@site for this file
    if[cstr_eq[key, "file-cfg"] == 1] {
        if[G_filecfg == 0] { set G_filecfg = vec_new[]; };
        vec_push[G_filecfg, cstr_at[value]];
    };
    if[cstr_eq[key, "file-rule"] == 1] {
        if[G_filerule == 0] { set G_filerule = vec_new[]; };
        vec_push[G_filerule, cstr_at[value]];
    };
    if[cstr_eq[key, "lib-manifest"] == 1] { unit_add_deplib[value]; };
    if[cstr_eq[key, "provenance"] == 1] { set G_prov = value; };
    if[cstr_eq[key, "kind-file"] == 1] { set G_kindf = value; };
    if[cstr_eq[key, "jobs"] == 1] { set G_jobs = value; };
}

// -L is both a frontend module search directory and a linker search path.
export func drv_link_dir[dir: i64] {
    vec_push[G_linkdirs, cstr_at[dir]];
}

// SIGMA.toml's target and optimization level, unless given (book 24.12)
export func drv_config[path: i64] {
    @unsafe {
        // [zork] prose = true: explanations as paragraphs (book 23.12.1)
        zork_prose_default[toml_flag[module_toml[path], "zork.prose"]];
        if[G_have_t == 0] {
            // no -t: the machine this compiler runs on, so `sigc x.sig` emits a
            // binary for the host rather than x86-64 run under emulation
            set G_tname = cstr_addr[host_target[]];
        };
        if[G_have_t == 0 || G_opt == 0] {
            expr t = module_toml[path];
            if[t != 0] {
                expr tg = toml_target[t];
                if[tg != 0 && G_have_t == 0] {
                    set G_tname = tg;
                };
                expr o = toml_str[t, "build.optimize"];
                if[o != 0] {
                    expr fl = opt_flag[o];
                    if[fl == 0] {
                        zork_reason["toml-value"];
                        zork_what["SIGMA.toml"];
                        zork_symbol["build.optimize", cstr_len["build.optimize"]];
                        zork_expected["\"O0\", \"O1\", \"O2\" or \"Os\""];
                        zork_actual[cat3["\"", cstr_at[o], "\""]];
                        zork_report[
                            PH_DRIVER,
                            "D047",
                            "Invalid SIGMA.toml: build.optimize is \"O0\", \"O1\", \"O2\" or \"Os\"",
                            toml_sid[t],
                            deref[bitcast[toml_get[t, "build.optimize"] +% 32, rawptr], i64],
                        ];
                    } elif[G_opt == 0] {
                        set G_opt = fl;
                    };
                };
            };
        };
        gen_set_target[G_tname];
    };
}

// sigld (sigma/sigld, book A.10) when it has been built, else 0: programs
// without the C library link with it; SIGLD overrides the path, and SIGLD=""
// is ignored like the other tool variables
export func drv_sigld[] return[i64] {
    expr p = cstr_addr[drv_tool["SIGLD", "build/sigld"]];
    // sig's own sigld (drv_tool named it: SIGLD unset or "") has no file
    expr env = drv_getenv["SIGLD"];
    if[path_exists[p] == 1 || (G_inproc_on == 1 && (env == 0 || byte_of[env] == 0))] {
        return p;
    };
    return 0;
}

/*
 * the linker for this link (book A.10): sigld, the path to run, or 0 for
 * the target's gcc driver (its ld). sigld is the default; when it has not
 * been built, or cannot find the C runtime the link needs, the link falls
 * back to the target gcc with a note. --linker=cc (or SIGLD=none, as
 * building sigld itself does) always uses gcc; --linker=sigld never falls
 * back: -1 after D046.
 */
export func drv_require_sigld[outbase: i64, libc: i64] return[i64] {
    expr env = drv_getenv["SIGLD"];
    if[G_linker == 2 || (env != 0 && cstr_eq[env, "none"] == 1)] {
        return 0;
    };
    expr sld     = drv_sigld[];
    mut why: i64 = 0;
    if[sld == 0] {
        set why = cstr_addr["sigld has not been built (make build/sigld; SIGLD names another build of it)"];
    } elif[libc == 1 && drv_sigld_runtime_available[outbase] == 0] {
        set why = cstr_addr["sigld cannot find the C library this link needs (the target gcc's crt files, libc and libgcc)"];
    };
    if[why == 0] {
        return sld;
    };
    if[G_linker == 1] {
        zork_reason["linker"];
        zork_report[PH_DRIVER, "D046", cat2["--linker=sigld: ", cstr_at[why]], 0 -% 1, 0];
        return 0 -% 1;
    };
    if[G_linker_noted == 0] {
        set G_linker_noted = 1;
        err_cstr["sigc: note: linking with the target gcc: "];
        err_cstr[cstr_at[why]];
        err_cstr["\n"];
    };
    return 0;
}

mut G_linker_noted: i64 = 0;

// whether the selected CRT mode has a C library usable by sigld
export func drv_sigld_runtime_available[outbase: i64] return[i64] {
    if[G_dynamic == 1] {
        if[drv_gcc_file["libc.so", outbase] != 0] {
            return 1;
        };
        return 0;
    };
    if[drv_gcc_file["libc.a", outbase] != 0] {
        return 1;
    };
    return 0;
}

// the path the target's gcc gives for -print-file-name=NAME (a C runtime
// object or a static library), or 0 when it knows none
export func drv_gcc_file[name_text: cstr, outbase: i64] return[i64] {
    expr tf = cstr_addr[cat2[cstr_at[outbase], ".gccfile"]];
    expr av = vec_new[];
    vec_push[av, drv_cc[]];
    vec_push[av, cat2["-print-file-name=", name_text]];
    expr rc = drv_run[av, cstr_at[tf], 0];
    expr b  = read_file[tf];
    drv_unlink[tf];
    if[rc != 0 || b == 0] {
        return 0;
    };
    mut n: i64 = buf_len[b];
    expr d     = buf_data[b];
    limit[n > 0 && byte_at[d, n -% 1] <= ' ' as i64][n -%= 1] {};
    if[n == 0 || byte_of[d] != '/' as i64] {
        return 0; // a bare name: gcc does not have it
    };
    expr c = buf_new[n +% 1];
    buf_mem[c, d, n];
    buf_byte[c, 0];
    return buf_data[c];
}

/*
 * link objects into outbase with sigld: the --script, --section and entry
 * settings of this compile carry over (ldv holds "-Wl,-e,SYM" flags). With
 * libc, the target gcc supplies the appropriate static or dynamic CRT and
 * libraries. -1 when the selected C runtime is unavailable (the caller
 * links with gcc instead).
 */
export func drv_sigld_link[sld: i64, objs: i64, outbase: i64, ldv: i64, libc: i64, quiet: i64] return[i64] {
    expr lv = vec_new[];
    vec_push[lv, cstr_at[sld]];
    expr crt = vec_new[];
    if[libc == 1] {
        // crt[0..2]: startup objects; crt[3..4]: end objects;
        // crt[5..6]: the C library and libgcc. A shared library has no
        // crt1.o: its slots 0 and 1 both name crti.o, linked once.
        expr names = vec_new[];
        if[G_shared == 1] {
            vec_push[names, "crti.o"];
            vec_push[names, "crti.o"];
            vec_push[names, "crtbeginS.o"];
            vec_push[names, "crtendS.o"];
        } elif[G_pie == 1] {
            vec_push[names, "rcrt1.o"];
            vec_push[names, "crti.o"];
            vec_push[names, "crtbeginS.o"];
            vec_push[names, "crtendS.o"];
        } else {
            vec_push[names, "crt1.o"];
            vec_push[names, "crti.o"];
            // static too: sigld writes .eh_frame_hdr (sigld/ld/ehhdr), so the
            // unwinder finds the FDEs through PT_GNU_EH_FRAME and nothing
            // registers .eh_frame at start-up as crtbeginT.o does
            vec_push[names, "crtbegin.o"];
            vec_push[names, "crtend.o"];
        };
        vec_push[names, "crtn.o"];
        if[G_dynamic == 1] {
            vec_push[names, "libc.so"];
        } else {
            vec_push[names, "libc.a"];
        };
        vec_push[names, "libgcc.a"];
        mut k: i64 = 0;
        limit[k < vec_len[names]][k +%= 1] {
            expr p: cstr = cstr_at[drv_gcc_file[cstr_at[vec_at[names, k]], outbase]];
            if[p == null] {
                return 0 -% 1;
            };
            vec_push[crt, p];
        };
        vec_push[lv, cstr_at[vec_at[crt, 0]]];
        if[G_shared == 0] {
            vec_push[lv, cstr_at[vec_at[crt, 1]]];
        };
        vec_push[lv, cstr_at[vec_at[crt, 2]]];
    };
    if[G_shared == 1] {
        vec_push[lv, "-shared"];
        vec_push[lv, cat2["--soname=", drv_basename[outbase]]];
    } elif[G_pie == 1] {
        vec_push[lv, "-static-pie"];
    };
    mut i: i64 = 0;
    limit[i < vec_len[objs]][i +%= 1] {
        vec_push[lv, cstr_at[vec_at[objs, i]]];
        // a library package's .so (libsig.so with --dynamic): found at run
        // time relative to the program ($ORIGIN), so the two move together
        if[drv_is_so[vec_at[objs, i]] == 1] {
            vec_push[lv, "-rpath"];
            vec_push[lv, drv_origin_path[outbase, vec_at[objs, i]]];
        };
    };
    if[libc == 1] {
        if[G_dynamic == 1] {
            vec_push[lv, "-dynamic"];
        };
        set i = 0;
        limit[i < vec_len[G_linkdirs]][i +%= 1] {
            vec_push[lv, "-L"];
            vec_push[lv, cstr_at[vec_at[G_linkdirs, i]]];
        };
        vec_push[lv, cat2["-L", path_dir[vec_at[crt, 5]]]];
        vec_push[lv, cat2["-L", path_dir[vec_at[crt, 6]]]];
        if[G_dynamic == 1] {
            set i = 0;
            limit[i < vec_len[G_rpaths]][i +%= 1] {
                vec_push[lv, "-rpath"];
                vec_push[lv, cstr_at[vec_at[G_rpaths, i]]];
            };
            if[G_dyninterp != 0] {
                vec_push[lv, "--dynamic-linker"];
                vec_push[lv, cstr_at[G_dyninterp]];
            };
        };
        set i = 0;
        limit[i < vec_len[G_libs]][i +%= 1] {
            vec_push[lv, cat2["-l", cstr_at[vec_at[G_libs, i]]]];
        };
        vec_push[lv, "-lm"];
        vec_push[lv, "-lgcc"];
        vec_push[lv, "-lgcc_eh"];
        vec_push[lv, "-lc"];
        vec_push[lv, cstr_at[vec_at[crt, 3]]];
        vec_push[lv, cstr_at[vec_at[crt, 4]]];
    };
    vec_push[lv, "-o"];
    vec_push[lv, cstr_at[outbase]];
    if[G_script != 0] {
        vec_push[lv, "-T"];
        vec_push[lv, cstr_at[G_script]];
    };
    set i = 0;
    limit[i < vec_len[G_secs]][i +%= 1] {
        vec_push[lv, cat2["--section-start=", cstr_at[vec_at[G_secs, i]]]];
    };
    set i = 0;
    limit[i < vec_len[ldv]][i +%= 1] {
        expr a = vec_at[ldv, i];
        if[cstr_len[cstr_at[a]] > 7 && mem_eq[a, 7, "-Wl,-e,", 7] == 1] {
            vec_push[lv, "-e"];
            vec_push[lv, cstr_at[a +% 7]];
        };
    };
    // the same link again (every argument, every input's contents, the
    // linker) over an output that is as it left it: nothing to do
    expr lrec = drv_link_record[outbase];
    expr lkey = drv_link_key[lv];
    expr lold = read_text[lrec];
    if[lold != 0 && cstr_eq[lold, drv_link_seal[lkey, outbase]] == 1] {
        return 0;
    };
    mut lrc: i64 = 0;
    if[quiet == 1] {
        // a link that relies on the link context's prediction: if it
        // fails the build tries again without it, which reports errors
        set lrc = drv_run[lv, "/dev/null", 1];
    } else {
        // sigld reports through Zork's record format (sigma/sigld/ld/util.sig):
        // replay them so a link error is grouped and counted like any other
        set lrc = drv_run_tool[lv, cstr_at[0], 0, 1];
    };
    if[lrc == 0] {
        mkdir_parents[lrec];
        write_text[lrec, drv_link_seal[lkey, outbase]];
        // the objects' hashes, learned by the key, for the next link
        fhash_save[];
    } else {
        drv_unlink[lrec];
    };
    return lrc;
}

// .sigma-cache/link/<sha of the output's absolute path>: the key of the
// link that last wrote that output, and the output's stat identity after it
func drv_link_record[outbase: i64] return[i64] {
    expr b = buf_new[128];
    buf_cstr[b, path_abs[cstr_at[outbase]]];
    return cstr_addr[cat2[".sigma-cache/link/", cstr_at[sha_buf[b]]]];
}

// whether path is an object in a module cache (.../.sigma-cache/.../mod/...)
func drv_in_mod_cache[p: i64] return[i64] {
    expr n     = cstr_len[cstr_at[p]];
    mut i: i64 = 0;
    mut c: i64 = 0;
    limit[i +% 13 <= n][i +%= 1] {
        if[c == 0 && mem_eq[p +% i, 13, "/.sigma-cache", 13] == 1] {
            set c = 1;
        };
        if[c == 1 && i +% 5 <= n && mem_eq[p +% i, 5, "/mod/", 5] == 1] {
            // except an uncached object (NAME.KEY-nc.o, a module that asks
            // @ctx[]): it is rewritten under the same name on every build
            if[n > 5 && mem_eq[p +% n -% 5, 5, "-nc.o", 5] == 1] {
                return 0;
            };
            return 1;
        };
    };
    return 0;
}

// the record's text: the link's key with the output's stat identity, hashed
// (one line, as read_text reads it back)
func drv_link_seal[lkey: i64, outbase: i64] return[cstr] {
    expr b = buf_new[160];
    buf_cstr[b, cstr_at[lkey]];
    buf_cstr[b, stat_id[outbase]];
    return cstr_at[sha_buf[b]];
}

// a link's identity: its argument vector, and the contents of every argument
// that names a file (objects, crt files, libraries, the script, sigld itself)
func drv_link_key[lv: i64] return[i64] {
    expr b     = buf_new[4096];
    mut i: i64 = 0;
    limit[i < vec_len[lv]][i +%= 1] {
        expr a = vec_at[lv, i];
        buf_cstr[b, cstr_at[a]];
        buf_byte[b, 10];
        // (not the output's: the link rewrites it)
        // (nor a module cache's: named by its key, never rewritten, and
        // touched on every use, so a stat memo would miss)
        if[byte_of[a] != '-' as i64 && (i == 0 || cstr_eq[vec_at[lv, i -% 1], "-o"] == 0) && drv_in_mod_cache[a] == 0] {
            expr h: cstr = cstr_at[file_sha[a]];
            if[h != null] {
                buf_cstr[b, h];
                buf_byte[b, 10];
            };
        };
    };
    return sha_buf[b];
}

/*
 * the target's C toolchain (the assembler, linker and preprocessor): the
 * target's GNU triple, else its musl one (Alpine, musl-cross), else, for
 * the host's own target only, the host's cc (a native toolchain without
 * triple names); never the host cc for a foreign target (wrong machine)
 */
mut G_cc: i64        = 0;
mut G_cc_target: i64 = 0;

func drv_cc_pick[gnu: cstr, musl: cstr, alpine: cstr] return[cstr] {
    if[drv_which[gnu] != 0] {
        return gnu;
    };
    if[drv_which[musl] != 0] {
        return musl;
    };
    if[drv_which[alpine] != 0] {
        return alpine;
    };
    if[cstr_eq[G_tname, host_target[]] == 1 && drv_which["cc"] != 0] {
        return "cc";
    };
    return gnu;
}

export func drv_cc[] return[cstr] {
    if[G_cc != 0 && G_cc_target == G_tname] {
        return cstr_at[G_cc];
    };
    mut cc: cstr = null;
    if[cstr_eq[G_tname, "arm64"] == 1] {
        set cc = drv_cc_pick["aarch64-linux-gnu-gcc", "aarch64-linux-musl-gcc", "aarch64-alpine-linux-musl-gcc"];
    } elif[cstr_eq[G_tname, "rv64"] == 1] {
        set cc = drv_cc_pick["riscv64-linux-gnu-gcc", "riscv64-linux-musl-gcc", "riscv64-alpine-linux-musl-gcc"];
    } elif[cstr_eq[G_tname, "arm32"] == 1] {
        set cc = drv_cc_pick[
            "arm-linux-gnueabihf-gcc",
            "arm-linux-musleabihf-gcc",
            "armv7-alpine-linux-musleabihf-gcc",
        ];
    } else {
        set cc = drv_cc_pick["x86_64-linux-gnu-gcc", "x86_64-linux-musl-gcc", "x86_64-alpine-linux-musl-gcc"];
    };
    set G_cc        = cstr_addr[cc];
    set G_cc_target = G_tname;
    return cc;
}

// the target's objcopy (boot images): the GNU triple, else the musl one,
// else llvm-objcopy (every target), else the host's own objcopy
export func drv_objcopy[arch: i64] return[cstr] {
    mut gnu: cstr  = "x86_64-linux-gnu-objcopy";
    mut musl: cstr = "x86_64-linux-musl-objcopy";
    if[cstr_eq[arch, "arm64"] == 1] {
        set gnu  = "aarch64-linux-gnu-objcopy";
        set musl = "aarch64-linux-musl-objcopy";
    } elif[cstr_eq[arch, "rv64"] == 1] {
        set gnu  = "riscv64-linux-gnu-objcopy";
        set musl = "riscv64-linux-musl-objcopy";
    };
    if[drv_which[gnu] != 0] {
        return gnu;
    };
    if[drv_which[musl] != 0] {
        return musl;
    };
    if[drv_which["llvm-objcopy"] != 0] {
        return "llvm-objcopy";
    };
    if[drv_which["objcopy"] != 0] {
        return "objcopy";
    };
    return gnu;
}

export func drv_sigil_target[] return[cstr] {
    if[cstr_eq[G_tname, "arm64"] == 1] {
        return "arm64";
    };
    if[cstr_eq[G_tname, "rv64"] == 1] {
        return "rv64";
    };
    if[cstr_eq[G_tname, "arm32"] == 1] {
        return "arm32";
    };
    return "amd64_sysv";
}

export func drv_emit[] return[i64] {
    return G_emit;
}

export func drv_set_emit[] {
    set G_emit = 1;
}

export func drv_set_outbase[p: i64] {
    set G_outbase = p;
}

// ── C: use header and internc (book 26.4) ───────────────────────────────

// use header "x.h" (book 26.4.3): sigcc parses the header for the target and
// dumps its declarations (--emit-decls) -> the .decls path; the caller
// reports D040 when it is empty
export func drv_header[name: i64, importer: i64] return[i64] {
    expr stem = cat2[cstr_at[G_outbase], ".hdr"];
    expr cf   = cat3[stem, cstr_at[int_text[G_nhdr_pp]], ".c"];
    expr inf  = cat3[stem, cstr_at[int_text[G_nhdr_pp]], ".decls"];
    set G_nhdr_pp += 1;
    write_text[cstr_addr[cf], cat3["#include \"", cstr_at[name], "\"\n"]];
    vec_push[G_hdrtmps, cf];
    vec_push[G_hdrtmps, inf];
    expr av = vec_new[];
    vec_push[av, drv_tool["SIGCC", "build/sigcc"]];
    vec_push[av, "--emit-decls"];
    vec_push[av, cat2["--sigil-target=", cstr_at[G_tname]]];
    vec_push[av, cat2["-I", dir_or_dot[importer]]];
    vec_push[av, "-o"];
    vec_push[av, inf];
    vec_push[av, cf];
    // A missing include is D040; a real C error in the header remains C087.
    if[drv_run_header[av, cstr_at[0], 0] != 0] {
        write_text[cstr_addr[inf], ""];
    };
    return cstr_addr[inf];
}

mut G_nthunk: i64 = 0;

// C compiled for a header module (book 26.4.3): body follows #include of
// the header. decls = 1: sigcc dumps its declarations -> the .decls path;
// decls = 0: sigcc compiles it to sigIL, which is linked in. 0 on failure.
export func drv_thunk[name: i64, importer: i64, pre_text: cstr, body: i64, decls: i64] return[i64] {
    expr pre: cstr = pre_text;
    expr stem      = cat3[cstr_at[G_outbase], ".th", cstr_at[int_text[G_nthunk]]];
    expr cf        = cat2[stem, ".c"];
    mut outf: cstr = cat2[stem, ".sigil"];
    if[decls == 1] {
        set outf = cat2[stem, ".decls"];
    };
    expr sp = cat3["thunk", cstr_at[int_text[G_nthunk]], "."];
    set G_nthunk += 1;
    write_text[cstr_addr[cf], cat3[pre, cat3["#include \"", cstr_at[name], "\"\n"], cstr_at[body]]];
    vec_push[G_hdrtmps, cf];
    expr av = vec_new[];
    vec_push[av, drv_tool["SIGCC", "build/sigcc"]];
    if[decls == 1] {
        vec_push[av, "--emit-decls"];
        vec_push[G_hdrtmps, outf];
    } else {
        vec_push[G_tmps, outf];
    };
    vec_push[av, cat2["--sigil-target=", cstr_at[G_tname]]];
    if[decls == 0] {
        vec_push[av, cat2["--sigil-prefix=", sp]];
    };
    vec_push[av, cat2["-I", dir_or_dot[importer]]];
    vec_push[av, "-o"];
    vec_push[av, outf];
    vec_push[av, cf];
    if[drv_run[av, "/dev/null", 1] != 0] {
        return 0;
    };
    if[decls == 0] {
        vec_push[G_icsigils, outf];
    };
    return cstr_addr[outf];
}

// `#line L "file.sig"` for the source byte at, then spaces up to its column,
// so sigcc's reports (and __LINE__) name the Sigma file's line and column
func drv_line_marker[b: i64, src: i64, at: i64] {
    expr text       = zork_source_text[src];
    expr path: cstr = cstr_at[zork_source_path[src]];
    if[text == 0 || path == null || at < text || at > text +% zork_source_len[src]] {
        return;
    };
    mut line: i64 = 1;
    mut ls: i64   = text;
    mut p: i64    = text;
    limit[p < at][p +%= 1] {
        if[byte_of[p] == '\n' as i64] {
            set line +%= 1;
            set ls = p +% 1;
        };
    };
    buf_cstr[b, "#line "];
    buf_int[b, line];
    buf_cstr[b, " \""];
    buf_cstr[b, path];
    buf_cstr[b, "\"\n"];
    mut q: i64 = ls;
    limit[q < at][q +%= 1] {
        if[byte_of[q] == '\t' as i64] {
            buf_byte[b, 9];
        } else {
            buf_byte[b, 32];
        };
    };
}

// internc { C } (book 26.4.1): each block compiled by sigcc into more
// sigIL; its definitions, preprocessed, become declarations on the Sigma
// side (add_icdecl). 0, or 3 when a C compile fails.
export func drv_internc[prog: i64, src: i64] return[i64] {
    mut i: i64  = 0;
    mut it: i64 = node_a[prog];
    limit[it != 0] {
        if[node_kind[it] == N_RAWBLOCK && range_is[node_a[node_a[it]], node_b[node_a[it]], "internc"] == 1] {
            expr stem = cat3[cstr_at[G_outbase], ".ic", cstr_at[int_text[i]]];
            expr cf   = cat2[stem, ".c"];
            expr cb   = buf_new[rawblock_raw_len[it] +% 128];
            // the C is reported where it is written: its .sig line and column
            drv_line_marker[cb, node_src[it], rawblock_raw[it]];
            buf_mem[cb, rawblock_raw[it], rawblock_raw_len[it]];
            buf_byte[cb, 10];
            if[write_file[cf, cb] != 0] {
                zork_reason["internc-write"];
                zork_what[cf];
                zork_report[
                    PH_CODEGEN,
                    "C041",
                    "Failed to open the output file for writing",
                    0 -% 1,
                    0,
                ];
                return 3;
            };
            expr sf  = cat2[stem, ".sigil"];
            expr inf = cat2[stem, ".decls"];
            vec_push[G_tmps, cf];
            vec_push[G_tmps, sf];
            vec_push[G_tmps, inf];
            expr av = vec_new[];
            vec_push[av, drv_tool["SIGCC", "build/sigcc"]];
            vec_push[av, cat2["--sigil-target=", cstr_at[G_tname]]];
            vec_push[av, cat3["--sigil-prefix=ic", cstr_at[int_text[i]], "."]];
            vec_push[av, cat2["-I", dir_or_dot[src]]];
            vec_push[av, "-S"];
            vec_push[av, "-o"];
            vec_push[av, sf];
            vec_push[av, cf];
            if[drv_run_tool[av, cstr_at[0], 0, 1] != 0] {
                return 3;
            };
            expr pv = vec_new[];
            vec_push[pv, drv_tool["SIGCC", "build/sigcc"]];
            vec_push[pv, "--emit-decls"];
            vec_push[pv, cat2["--sigil-target=", cstr_at[G_tname]]];
            vec_push[pv, cat2["-I", dir_or_dot[src]]];
            vec_push[pv, "-o"];
            vec_push[pv, inf];
            vec_push[pv, cf];
            if[drv_run_tool[pv, cstr_at[0], 0, 1] != 0] {
                return 3;
            };
            add_icdecl[cstr_addr[inf]];
            vec_push[G_icsigils, sf];
            set i += 1;
        };
        set it = node_next[it];
    };
    return 0;
}

// ── sigIL -> assembly -> binary ─────────────────────────────────────────

// a line of the sigIL that begins with w and contains c (or c = 0)
export func sig_has_line[b: i64, w_text: cstr, c_text: cstr] return[i64] {
    expr w: cstr = w_text;
    expr c: cstr = c_text;
    expr p       = buf_data[b];
    expr n       = buf_len[b];
    expr wl      = cstr_len[w];
    mut i: i64   = 0;
    limit[i < n] {
        mut j: i64 = line_end[p, n, i];
        if[j -% i >= wl && mem_eq[p +% i, wl, w, wl] == 1] {
            if[c == null] {
                return 1;
            };
            expr cl    = cstr_len[c];
            mut k: i64 = i;
            limit[k +% cl <= j][k +%= 1] {
                if[mem_eq[p +% k, cl, c, cl] == 1] {
                    return 1;
                };
            };
        };
        set i = j +% 1;
    };
    return 0;
}

// idempotent; main calls it once more on the way out, so an error return
// (a diagnostic, a failed sigcc) leaves no .hdr/.ic/.th temp files behind
export func drv_cleanup[] {
    if[G_hdrtmps == 0] {
        return; // drv_defaults never ran (a subcommand without a compile)
    };
    mut i: i64 = 0;
    limit[i < vec_len[G_hdrtmps]][i +%= 1] {
        drv_unlink[vec_at[G_hdrtmps, i]];
    };
    if[G_keep == 0] {
        set i = 0;
        limit[i < vec_len[G_tmps]][i +%= 1] {
            drv_unlink[vec_at[G_tmps, i]];
        };
    };
}

export func drv_kind[k_text: cstr] {
    if[G_kindf != 0] {
        write_text[G_kindf, k_text];
    };
}

// the program's sigIL in out -> the binary G_outbase (book 28.1 phase 7);
// 0, 3 when sigil fails, 4 when the link fails
// a copy of C string p in the current region (0 stays 0)
func own_cstr[p: i64] return[i64] {
    if[p == 0] {
        return 0;
    };
    return cstr_addr[cat2[cstr_at[p], ""]];
}

// a copy of a vector of C strings, the strings too (0 stays 0)
func own_vec[v: i64] return[i64] {
    if[v == 0] {
        return 0;
    };
    expr c     = vec_new[];
    mut i: i64 = 0;
    limit[i < vec_len[v]][i +%= 1] {
        vec_push[c, cstr_at[own_cstr[vec_at[v, i]]]];
    };
    return c;
}

/*
 * before the compile region goes (rt: fe_region_release): the driver state
 * sigil, the link and the cleanup read, copied to the process region, and
 * Zork's held reports printed and its compile-time tables dropped. 1 when
 * a compile region was current (the caller copies its own and releases),
 * else 0 and nothing is done.
 */
func drv_release_compile[] return[i64] {
    if[fe_region_set[0] != 1] {
        return 0;
    };
    set G_outbase   = own_cstr[G_outbase];
    set G_entry     = own_cstr[G_entry];
    set G_dyninterp = own_cstr[G_dyninterp];
    set G_script    = own_cstr[G_script];
    set G_prov      = own_cstr[G_prov];
    set G_opt       = own_cstr[G_opt];
    set G_libs      = own_vec[G_libs];
    set G_linkdirs  = own_vec[G_linkdirs];
    set G_rpaths    = own_vec[G_rpaths];
    set G_secs      = own_vec[G_secs];
    set G_tmps      = own_vec[G_tmps];
    set G_hdrtmps   = own_vec[G_hdrtmps];
    set G_icsigils  = own_vec[G_icsigils];
    zork_detach[];
    return 1;
}

export func drv_finish[out: i64] return[i64] {
    expr sigf = cat2[cstr_at[G_outbase], ".sigil"];
    if[opt_on[OPT_LIBRARY] == 1 && G_forcelink == 0 && G_entry == 0 && sig_has_line[out, "pub func ", "@main("] == 0] {
        // a library target (book 24.5): checked; its sigIL is the artifact
        mut art: cstr = sigf;
        if[ends_with[G_outbase, ".sigil"] == 1] {
            set art = cstr_at[G_outbase];
        };
        if[write_file[art, out] != 0] {
            zork_reason["output-write"];
            zork_what[art];
            zork_report[PH_CODEGEN, "C041", "Failed to open the output file for writing", 0 -% 1, 0];
            return 1;
        };
        // the backend checks it too (its assembly is not kept)
        expr lv = vec_new[];
        vec_push[lv, drv_tool["SIGIL", "build/sigil"]];
        vec_push[lv, "-t"];
        vec_push[lv, drv_sigil_target[]];
        vec_push[lv, art];
        if[drv_run_tool[lv, "/dev/null", 0, 1] != 0] {
            drv_cleanup[];
            return 3;
        };
        drv_kind["lib"];
        drv_cleanup[];
        return 0;
    };
    if[write_file[sigf, out] != 0] {
        zork_reason["output-write"];
        zork_what[sigf];
        zork_report[PH_CODEGEN, "C041", "Failed to open the output file for writing", 0 -% 1, 0];
        return 1;
    };
    expr asmf = cat2[cstr_at[G_outbase], ".s"];
    vec_push[G_tmps, sigf];
    if[G_dbg == 1] {
        vec_push[G_tmps, asmf];
    };
    // raw @asm op bodies (book 15.8) travel as `# sigma-asm:` lines
    expr extra = buf_new[256];
    expr p     = buf_data[out];
    expr n     = buf_len[out];
    mut i: i64 = 0;
    limit[i < n] {
        mut j: i64 = line_end[p, n, i];
        if[j -% i >= 13 && mem_eq[p +% i, 13, "# sigma-asm: ", 13] == 1] {
            buf_mem[extra, p +% i +% 13, j -% i -% 13];
            buf_byte[extra, 10];
        };
        set i = j +% 1;
    };
    mut libc: i64 = G_libc;
    if[G_dynamic == 1] {
        set libc = 1;
    };
    if[n > 19 && mem_eq[p, 19, "# sigma-link: libc\n", 19] == 1] {
        set libc = 1;
    };
    if[vec_len[G_libs] > 0] {
        set libc = 1;
    };
    mut sv = vec_new[];
    vec_push[sv, drv_tool["SIGIL", "build/sigil"]];
    vec_push[sv, "-t"];
    vec_push[sv, drv_sigil_target[]];
    if[G_opt != 0] {
        vec_push[sv, cstr_at[G_opt]];
    };
    if[G_dbg == 1] {
        vec_push[sv, "-g"];
    };
    if[drv_avx2_flag[] != 0] {
        vec_push[sv, cstr_at[drv_avx2_flag[]]];
    };
    if[drv_pic_flag[] != 0] {
        vec_push[sv, cstr_at[drv_pic_flag[]]];
    };
    if[G_pie == 1 && G_nolibc == 0] {
        set libc = 1; // glibc's rcrt1.o starts a static PIE
    };
    mut objf = cat2[cstr_at[G_outbase], ".o"];
    vec_push[G_tmps, objf];
    // sigil's built-in assembler writes the object, including the
    // DWARF line table and .eh_frame of -g builds; the assembly text
    // is kept for -g only
    vec_push[sv, "--object"];
    if[G_dbg == 1] {
        vec_push[sv, "--assembly-output"];
        vec_push[sv, asmf];
    };
    mut extraf: cstr = null;
    if[G_prov != 0] {
        buf_cstr[extra, "\t.section .sigma.provenance,"];
        buf_byte[extra, 34];
        buf_byte[extra, 34];
        buf_cstr[extra, ",%progbits\n\t.ascii "];
        buf_byte[extra, 34];
        buf_cstr[extra, cstr_at[G_prov]];
        buf_cstr[extra, "\\n"];
        buf_byte[extra, 34];
        buf_byte[extra, 10];
    };
    if[buf_len[extra] > 0] {
        set extraf = cat2[cstr_at[G_outbase], ".extra.s"];
        if[write_file[extraf, extra] != 0] {
            zork_reason["output-write"];
            zork_what[extraf];
            zork_report[PH_CODEGEN, "C041", "Failed to open the output file for writing", 0 -% 1, 0];
            drv_cleanup[];
            return 1;
        };
        vec_push[G_tmps, extraf];
        vec_push[sv, "--append-assembly"];
        vec_push[sv, extraf];
    };
    vec_push[sv, "-o"];
    vec_push[sv, objf];
    mut ldv = vec_new[];
    if[libc == 1] {
        // foreign "C" calls (book 26.8): the C library's startup calls main
    } elif[G_free == 1 && G_entry == 0] {
        // freestanding (book 24.7): no _start unless the target names an entry
        if[sig_has_line[out, "pub func ", "@main("] == 1] {
            vec_push[ldv, "-Wl,-e,main"];
        } else {
            vec_push[ldv, "-Wl,-e,0"];
        };
    } else {
        vec_push[sv, "-e"];
        if[G_entry != 0] {
            vec_push[sv, cstr_at[G_entry]];
        } else {
            vec_push[sv, "main"];
        };
    };
    if[G_rtnone == 0] {
        vec_push[sv, drv_tool["SIGMA_RUNTIME", "runtime/sigma_rt.sigil"]];
        // std's threads: the C library's when it is linked, else cloned
        if[libc == 1] {
            vec_push[sv, drv_tool["SIGMA_RUNTIME_LIBC", "runtime/thread_libc.sigil"]];
        } else {
            vec_push[sv, drv_tool["SIGMA_RUNTIME_RAW", "runtime/thread_raw.sigil"]];
        };
    };
    vec_push[sv, sigf];
    set i = 0;
    limit[i < vec_len[G_icsigils]][i +%= 1] {
        vec_push[sv, cstr_at[vec_at[G_icsigils, i]]];
    };
    // the modules' library objects, while the module tables are there
    mut lobjs = vec_new[];
    unit_lib_objs[lobjs];
    // the compile's memory goes back before sigil and the link run: what
    // they need is copied out first (drv_release_compile)
    if[drv_release_compile[] == 1] {
        set sv    = own_vec[sv];
        set ldv   = own_vec[ldv];
        set lobjs = own_vec[lobjs];
        set objf  = cstr_at[own_cstr[cstr_addr[objf]]];
        fe_region_release[];
        if[drv_getenv["SIGMA_MEMSTAT"] != 0] {
            err_cstr["memstat released "];
            err_cstr[cstr_at[int_text[fe_region_released[] / 1024]]];
            err_cstr[" KB before sigil\n"];
        };
    };
    if[drv_run_tool[sv, "/dev/null", 0, 1] != 0] {
        drv_cleanup[];
        return 3;
    };
    // sigld (sigma/sigld) links: sigil makes the object, sigld the
    // executable; only SIGLD=none (building sigld) uses the target gcc
    expr sld = drv_require_sigld[G_outbase, libc];
    if[sld < 0] {
        drv_cleanup[];
        return 4;
    };
    if[sld != 0] {
        expr objs = vec_new[];
        vec_push[objs, objf];
        set i = 0;
        limit[i < vec_len[lobjs]][i +%= 1] {
            vec_push[objs, cstr_at[vec_at[lobjs, i]]];
        };
        if[drv_sigld_link[sld, objs, G_outbase, ldv, libc, 0] != 0] {
            drv_cleanup[];
            return 4;
        };
        drv_kind[drv_link_kind[]];
        drv_cleanup[];
        return 0;
    };
    expr cv = vec_new[];
    vec_push[cv, drv_cc[]];
    if[G_dynamic == 0] {
        vec_push[cv, "-static"];
        // a plain static program: Alpine's gcc makes -static a static PIE,
        // which the runtime relocates, but this way nothing needs to
        vec_push[cv, "-no-pie"];
    };
    if[libc == 0] {
        vec_push[cv, "-nostdlib"];
    };
    vec_push[cv, objf];
    set i = 0;
    limit[i < vec_len[lobjs]][i +%= 1] {
        vec_push[cv, cstr_at[vec_at[lobjs, i]]];
    };
    set i = 0;
    limit[i < vec_len[G_linkdirs]][i +%= 1] {
        vec_push[cv, "-L"];
        vec_push[cv, cstr_at[vec_at[G_linkdirs, i]]];
    };
    vec_push[cv, "-o"];
    vec_push[cv, cstr_at[G_outbase]];
    if[G_script != 0] {
        vec_push[cv, cat2["-Wl,-T,", cstr_at[G_script]]];
    };
    set i = 0;
    limit[i < vec_len[G_secs]][i +%= 1] {
        vec_push[cv, cat2["-Wl,--section-start=", cstr_at[vec_at[G_secs, i]]]];
    };
    if[G_dynamic == 1] {
        set i = 0;
        limit[i < vec_len[G_rpaths]][i +%= 1] {
            vec_push[cv, cat2["-Wl,-rpath,", cstr_at[vec_at[G_rpaths, i]]]];
        };
        if[G_dyninterp != 0] {
            vec_push[cv, cat2["-Wl,--dynamic-linker=", cstr_at[G_dyninterp]]];
        };
    };
    set i = 0;
    limit[i < vec_len[ldv]][i +%= 1] {
        vec_push[cv, cstr_at[vec_at[ldv, i]]];
    };
    set i = 0;
    limit[i < vec_len[G_libs]][i +%= 1] {
        vec_push[cv, cat2["-l", cstr_at[vec_at[G_libs, i]]]];
    };
    if[libc == 1] {
        vec_push[cv, "-lm"];
    };
    if[drv_run[cv, cstr_at[0], 0] != 0] {
        drv_cleanup[];
        return 4;
    };
    drv_kind["exe"];
    drv_cleanup[];
    return 0;
}

// ── separate compilation: one module's object, the program's link ───────
// (book 18.12; the order of drv_finish, split at the object files)

export func drv_target_name[] return[cstr] {
    return cstr_at[G_tname];
}

// the optimization level in force (-O, or SIGMA.toml's), or ""
export func drv_opt_flag[] return[cstr] {
    if[G_opt == 0] {
        return "";
    };
    return cstr_at[G_opt];
}

export func drv_force[] return[i64] {
    return G_force;
}

// -j N: how many of the program's modules compile at once (book 28.3.1)
export func drv_jobs[] return[i64] {
    return G_jobs;
}

// the exit status of the last child reaped
export func drv_wstatus[] return[i64] {
    return G_wstatus;
}

// --entry SYM: the program's entry, so it needs no main
export func drv_entry[] return[i64] {
    return G_entry;
}

// --link: the target calls link[], so it is a program even without main
export func drv_forcelink[] return[i64] {
    return G_forcelink;
}

export func drv_verbose[] return[i64] {
    return G_verbose;
}

// the toolchain root (with '/'): a checkout, or <prefix>/lib/sigma/
export func drv_root[] return[cstr] {
    return G_root;
}

export func drv_self[] return[cstr] {
    return cstr_at[G_self];
}

// every SIGIL_*=value in the environment into a key buffer (but the
// link-only SIGIL_HOST_MACHINE and SIGIL_CRT_*)
func drv_env_sigil[b: i64] {
    @unsafe {
        mut e: i64 = G_envp;
        limit[e != 0 && deref[bitcast[e, rawptr], i64] != 0][e +%= 8] {
            expr s = deref[bitcast[e, rawptr], i64];
            if[mem_eq[s, 6, "SIGIL_", 6] == 1 && mem_eq[s, 19, "SIGIL_HOST_MACHINE=", 19] == 0 && mem_eq[s, 10, "SIGIL_CRT_", 10] == 0] {
                buf_cstr[b, cstr_at[s]];
                buf_byte[b, 10];
            };
        };
    };
}

// the compiler, the backend and the runtime, for the module keys
// the tools' identity, once per process (every module key asks for it)
mut G_tools_id: i64 = 0;

export func drv_tools_id[] return[cstr] {
    if[G_tools_id == 0] {
        expr k         = fe_keep_begin[];
        set G_tools_id = cstr_addr[drv_tools_id_of[]];
        fe_keep_end[k];
    };
    return cstr_at[G_tools_id];
}

func drv_tools_id_of[] return[cstr] {
    expr ti = buf_new[256];
    buf_cstr[ti, stat_id[G_self]];
    buf_cstr[ti, stat_id[cstr_addr[drv_tool["SIGIL", "build/sigil"]]]];
    buf_cstr[ti, stat_id[cstr_addr[drv_tool["SIGMA_RUNTIME", "runtime/sigma_rt.sigil"]]]];
    buf_cstr[ti, stat_id[cstr_addr[drv_tool["SIGMA_RUNTIME_LIBC", "runtime/thread_libc.sigil"]]]];
    buf_cstr[ti, stat_id[cstr_addr[drv_tool["SIGMA_RUNTIME_RAW", "runtime/thread_raw.sigil"]]]];
    buf_cstr[ti, stat_id[cstr_addr[drv_tool["SIGLD", "build/sigld"]]]];
    /*
     * the environment sigil reads: a module compiled under one value is not
     * another's. Every SIGIL_* (SIGIL_SKIP, SIGIL_EG_OFF, SIGIL_EG_MUTATE,
     * ...), not a list kept by hand, so a new knob can never serve stale
     * objects; only SIGIL_HOST_MACHINE and SIGIL_CRT_* (the link's, set by
     * the task runner) are left out. In environment order: a reordering
     * costs a rebuild, never a wrong object.
     */
    drv_env_sigil[ti];
    return cstr_at[sha_buf[ti]];
}

// does the root link the C library? (its own foreign calls, -l, --libc)
export func drv_wants_libc[out: i64] return[i64] {
    if[G_nolibc == 1] {
        // --no-libc: sigil's _start, and __sigma_tls_init relocates a PIE
        return 0;
    };
    if[G_dynamic == 1 || G_libc == 1 || G_pie == 1 || vec_len[G_libs] > 0] {
        return 1;
    };
    if[buf_len[out] > 19 && mem_eq[buf_data[out], 19, "# sigma-link: libc\n", 19] == 1] {
        return 1;
    };
    return 0;
}

// the last component of a path
func drv_basename[p: i64] return[cstr] {
    expr n     = cstr_len[cstr_at[p]];
    mut i: i64 = n;
    limit[i > 0 && byte_at[p, i -% 1] != '/' as i64][i -%= 1] {};
    return cstr_at[fe_cstr_of[p +% i, n -% i]];
}

// "$ORIGIN/REL": REL the way from the directory of out to that of so
// (both made absolute); "$ORIGIN" itself when they are one directory
func drv_origin_path[out: i64, so: i64] return[cstr] {
    expr a: cstr = path_dir[cstr_addr[path_abs[cstr_at[out]]]];
    expr b: cstr = path_dir[cstr_addr[path_abs[cstr_at[so]]]];
    expr pa      = cstr_addr[a];
    expr pb      = cstr_addr[b];
    // the common leading directories
    mut k: i64 = 0;
    mut i: i64 = 0;
    limit[byte_at[pa, i] != 0 && byte_at[pa, i] == byte_at[pb, i]][i +%= 1] {
        if[byte_at[pa, i] == '/' as i64] {
            set k = i +% 1;
        };
    };
    if[byte_at[pa, i] == 0 && byte_at[pb, i] == 0] {
        set k = i;
    };
    expr r = buf_new[256];
    buf_cstr[r, "$ORIGIN"];
    // up once per directory of out below the common part
    mut j: i64 = k;
    limit[byte_at[pa, j] != 0][j +%= 1] {
        if[byte_at[pa, j] == '/' as i64] {
            buf_cstr[r, "/.."];
        };
    };
    // then down to so's directory
    if[byte_at[pb, k] != 0] {
        buf_byte[r, '/' as i64];
        mut e: i64 = cstr_len[b];
        if[e > k && byte_at[pb, e -% 1] == '/' as i64] {
            set e -%= 1;
        };
        buf_mem[r, pb +% k, e -% k];
    };
    return cstr_at[buf_cstr_copy[r]];
}

// a shared library's path: x.so or x.so.VERSION (a package's libN.so.V)
func drv_is_so[p: i64] return[i64] {
    expr n     = cstr_len[cstr_at[p]];
    mut i: i64 = 0;
    limit[i +% 3 <= n][i +%= 1] {
        if[byte_at[p, i] == '.' as i64 && byte_at[p, i +% 1] == 's' as i64 && byte_at[p, i +% 2] == 'o' as i64
            && (i +% 3 == n || byte_at[p, i +% 3] == '.' as i64)] {
            return 1;
        };
    };
    return 0;
}

// sigil's code model: --pic=shared for --shared, --pic for --pie, else 0
export func drv_pic_flag[] return[i64] {
    if[G_shared == 1 || G_picshared == 1] {
        return cstr_addr["--pic=shared"];
    };
    if[G_pie == 1] {
        return cstr_addr["--pic"];
    };
    return 0;
}

// the kind of file the link writes
export func drv_link_kind[] return[cstr] {
    if[G_shared == 1] {
        return "shared";
    };
    return "exe";
}

export func drv_dynamic_mode[] return[i64] {
    return G_dynamic;
}

export func drv_link_dirs[] return[i64] {
    return G_linkdirs;
}

export func drv_rpaths[] return[i64] {
    return G_rpaths;
}

export func drv_dynamic_interp[] return[i64] {
    return G_dyninterp;
}

/*
 * ── --build: executing the plan (book 24.3-24.9) ────────────────────────
 * target: [name, level, fields (vec of [key, value, value2]), record text,
 *   deps (vec of target), pid, status, kind, selected, steps (vec, for a
 *   command target)]
 */

// ── command steps (book 24.6.1) ─────────────────────────────────────────

// shared state: reads of G_self from other modules
export func gget_G_self[] return[cstr] {
    return cstr_at[G_self];
}

// shared state: reads of G_wstatus from other modules
export func gget_G_wstatus[] return[i64] {
    return G_wstatus;
}

// shared state: reads of G_opt from other modules
export func gget_G_opt[] return[cstr] {
    return cstr_at[G_opt];
}

// --avx2 for sigil when the file asked for simd = Avx2 and the target is
// amd64 (other targets have no wider vectors to give), else 0
export func drv_avx2_flag[] return[i64] {
    if[G_avx2 == 1 && starts_with_amd64[cstr_addr[drv_sigil_target[]]] == 1] {
        return cstr_addr["--avx2"];
    };
    return 0;
}

func starts_with_amd64[t: i64] return[i64] {
    return mem_eq[t, 5, "amd64", 5];
}

// shared state: reads of G_dbg from other modules
export func gget_G_dbg[] return[i64] {
    return G_dbg;
}

// shared state: reads of G_rtnone from other modules
export func gget_G_rtnone[] return[i64] {
    return G_rtnone;
}

// shared state: reads of G_free from other modules
export func gget_G_free[] return[i64] {
    return G_free;
}

// shared state: reads of G_entry from other modules
export func gget_G_entry[] return[i64] {
    return G_entry;
}

// shared state: reads of G_libs from other modules
export func gget_G_libs[] return[i64] {
    return G_libs;
}

// shared state: reads of G_script from other modules
export func gget_G_script[] return[i64] {
    return G_script;
}

// shared state: reads of G_secs from other modules
export func gget_G_secs[] return[i64] {
    return G_secs;
}

// shared state: reads of G_prov from other modules
export func gget_G_prov[] return[i64] {
    return G_prov;
}

// shared state: reads of G_jobs from other modules
export func gget_G_jobs[] return[i64] {
    return G_jobs;
}

// shared state: reads of G_bt from other modules
export func gget_G_bt[] return[i64] {
    return G_bt;
}

// shared state: reads of G_force from other modules
export func gget_G_force[] return[i64] {
    return G_force;
}

// shared state: reads of G_showplan from other modules
export func gget_G_showplan[] return[i64] {
    return G_showplan;
}

// shared state: reads of G_icsigils from other modules
export func gget_G_icsigils[] return[i64] {
    return G_icsigils;
}

/*
 * ---- per-file build configuration (book 24.19) ----
 *
 * A file's settings come from the build.sig files[...] rules that match it
 * (the parent passes them as --file-rule key=val@site) and from its own
 * @build[key = value, ...] line. -O on the command line is only the default.
 * Two sources that set one key to different values are D052.
 */

export func drv_filecfg[] return[i64] {
    return G_filecfg;
}

func fc_is_word[c: i64] return[i64] {
    if[(c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95] {
        return 1;
    };
    return 0;
}

// the settings schema, read from the library's std/build.sig (book 24.19):
// each `store[enum] Name { V; ... }` is the setting `name` with the values
// V...; a vec of [key, values vec], or 0 before the first use
mut G_fcschema: i64 = 0;

// a module's interface from the installed libsig (its manifest's line for
// canon; the path relative to the manifest), or 0
func drv_libsig_iface[canon: cstr] return[i64] {
    expr mp: cstr = drv_tool["SIGMA_LIBSIG", cat3["libsig/", drv_target_name[], "/libsig.manifest"]];
    expr m        = read_file[cstr_addr[mp]];
    if[m == 0] {
        return 0;
    };
    expr dir: cstr = path_dir[cstr_addr[mp]];
    expr p         = buf_data[m];
    expr n         = buf_len[m];
    expr cn        = cstr_len[canon];
    mut i: i64     = 0;
    limit[i < n] {
        mut e: i64 = i;
        limit[e < n && byte_at[p, e] != '\n' as i64][e +%= 1] {};
        if[e -% i > cn && mem_eq[p +% i, cn, canon, cn] == 1 && byte_at[p, i +% cn] == '\t' as i64] {
            // canon TAB source TAB interface TAB object
            mut t2: i64 = i +% cn +% 1;
            limit[t2 < e && byte_at[p, t2] != '\t' as i64][t2 +%= 1] {};
            mut t3: i64 = t2 +% 1;
            limit[t3 < e && byte_at[p, t3] != '\t' as i64][t3 +%= 1] {};
            expr rel = fe_cstr_of[p +% t2 +% 1, t3 -% t2 -% 1];
            if[byte_of[rel] == '/' as i64] {
                return read_file[rel];
            };
            return read_file[cstr_addr[cat2[dir, cstr_at[rel]]]];
        };
        set i = e +% 1;
    };
    return 0;
}

func fc_schema[] return[i64] {
    @unsafe {
        if[G_fcschema != 0] {
            return G_fcschema;
        };
        set G_fcschema = vec_new[];
        mut f: i64     = read_file[cstr_addr[cat2[drv_libdir[], "/std/build.sig"]]];
        if[f == 0] {
            // an installed toolchain ships no std source: std.build's
            // interface in libsig keeps the same store[enum] blocks
            set f = drv_libsig_iface["std.build"];
        };
        if[f == 0] {
            return G_fcschema;
        };
        expr p       = buf_data[f];
        expr n       = buf_len[f];
        mut i: i64   = 0;
        mut cur: i64 = 0;
        limit[i < n] {
            mut e: i64 = i;
            limit[e < n && byte_at[p, e] != '\n' as i64][e +%= 1] {};
            mut b: i64 = i;
            limit[b < e && (byte_at[p, b] == ' ' as i64 || byte_at[p, b] == '\t' as i64)][b +%= 1] {};
            if[cur == 0 && e -% b > 12 && mem_eq[p +% b, 12, "store[enum] ", 12] == 1] {
                mut k: i64 = b +% 12;
                expr k0    = k;
                limit[k < e && fc_is_word[byte_at[p, k]] == 1][k +%= 1] {};
                expr key   = fe_cstr_of[p +% k0, k -% k0];
                mut q: i64 = 0;
                limit[byte_at[key, q] != 0][q +%= 1] {
                    expr c = deref[bitcast[key +% q, rawptr], u8] as i64;
                    if[c >= 65 && c <= 90] {
                        set deref[bitcast[key +% q, rawptr], u8] = (c +% 32) as u8;
                    };
                };
                set cur                                   = fe_alloc[16];
                set deref[bitcast[cur, rawptr], i64]      = key;
                set deref[bitcast[cur +% 8, rawptr], i64] = vec_new[];
                vec_push[G_fcschema, cstr_at[cur]];
            } elif[cur != 0 && b < e && byte_at[p, b] == '}' as i64] {
                set cur = 0;
            } elif[cur != 0 && b < e && fc_is_word[byte_at[p, b]] == 1] {
                mut k2: i64 = b;
                limit[k2 < e && fc_is_word[byte_at[p, k2]] == 1][k2 +%= 1] {};
                if[k2 < e && byte_at[p, k2] == ';' as i64] {
                    vec_push[deref[bitcast[cur +% 8, rawptr], i64], cstr_at[fe_cstr_of[p +% b, k2 -% b]]];
                };
            };
            set i = e +% 1;
        };
        return G_fcschema;
    };
}

// "opt = O0 | O1 | O2; ..." for a diagnostic
func fc_schema_text[] return[cstr] {
    @unsafe {
        expr b     = buf_new[128];
        expr sc    = fc_schema[];
        mut i: i64 = 0;
        limit[i < vec_len[sc]][i +%= 1] {
            expr e = vec_at[sc, i];
            if[i > 0] {
                buf_cstr[b, "; "];
            };
            buf_cstr[b, cstr_at[deref[bitcast[e, rawptr], i64]]];
            buf_cstr[b, " = "];
            expr vs    = deref[bitcast[e +% 8, rawptr], i64];
            mut j: i64 = 0;
            limit[j < vec_len[vs]][j +%= 1] {
                if[j > 0] {
                    buf_cstr[b, " | "];
                };
                buf_cstr[b, cstr_at[vec_at[vs, j]]];
            };
        };
        if[vec_len[sc] == 0] {
            buf_cstr[b, "none (std/build.sig was not found)"];
        };
        return cstr_at[buf_cstr_copy[b]];
    };
}

// does std::build define this setting and value?
func fc_valid[key: i64, val: i64] return[i64] {
    @unsafe {
        expr sc    = fc_schema[];
        mut i: i64 = 0;
        limit[i < vec_len[sc]][i +%= 1] {
            expr e = vec_at[sc, i];
            if[cstr_eq[deref[bitcast[e, rawptr], i64], cstr_at[key]] == 1] {
                expr vs    = deref[bitcast[e +% 8, rawptr], i64];
                mut j: i64 = 0;
                limit[j < vec_len[vs]][j +%= 1] {
                    if[cstr_eq[vec_at[vs, j], cstr_at[val]] == 1] {
                        return 1;
                    };
                };
                return 0;
            };
        };
        return 0;
    };
}

// merge one setting into the table (vec of [key, val, site]); 1 on conflict
func fc_put[tab: i64, key: i64, val: i64, site: i64, sid: i64, pos: i64] return[i64] {
    @unsafe {
        if[fc_valid[key, val] == 0] {
            zork_reason["unknown-setting"];
            zork_symbol[cstr_at[key], cstr_len[cstr_at[key]]];
            zork_actual[cstr_at[val]];
            zork_report[
                PH_DRIVER,
                "D052",
                cat3[
                    cat3["Unknown per-file build setting '", cstr_at[key], "="],
                    cstr_at[val],
                    cat3["' (", cstr_at[site], cat2["); std::build defines ", fc_schema_text[]]],
                ],
                sid,
                pos,
            ];
            return 1;
        };
        mut i: i64 = 0;
        limit[i < vec_len[tab]][i +%= 1] {
            expr e = vec_at[tab, i];
            if[cstr_eq[deref[bitcast[e, rawptr], i64], cstr_at[key]] == 1] {
                expr ov: cstr = cstr_at[deref[bitcast[e +% 8, rawptr], i64]];
                if[cstr_eq[cstr_addr[ov], cstr_at[val]] == 1] {
                    return 0;
                };
                expr m1 = cat3["Conflicting per-file build setting '", cstr_at[key], "': "];
                expr m2 = cat3[
                    ov,
                    " (",
                    cat3[cstr_at[deref[bitcast[e +% 16, rawptr], i64]], ") and ", cstr_at[val]],
                ];
                zork_reason["conflict"];
                zork_symbol[cstr_at[key], cstr_len[cstr_at[key]]];
                zork_report[
                    PH_DRIVER,
                    "D052",
                    cat3[m1, m2, cat3[" (", cstr_at[site], ")"]],
                    sid,
                    pos,
                ];
                return 1;
            };
        };
        expr ne                                   = fe_alloc[24];
        set deref[bitcast[ne, rawptr], i64]       = key;
        set deref[bitcast[ne +% 8, rawptr], i64]  = val;
        set deref[bitcast[ne +% 16, rawptr], i64] = site;
        vec_push[tab, cstr_at[ne]];
        return 0;
    };
}

// the @build[...] line of a source: its offset, or -1
// a byte offset as a source position (line << 24 | column)
func fc_pos[p: i64, off: i64] return[i64] {
    mut line: i64 = 1;
    mut ls: i64   = 0;
    mut q: i64    = 0;
    limit[q < off][q +%= 1] {
        if[byte_at[p, q] == '\n' as i64] {
            set line += 1;
            set ls = q +% 1;
        };
    };
    return (line << 24) | (off -% ls +% 1);
}

func fc_find_attr[p: i64, n: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < n] {
        mut j: i64 = i;
        limit[j < n && (byte_at[p, j] == ' ' as i64 || byte_at[p, j] == '\t' as i64)][j +%= 1] {};
        if[j +% 7 <= n && mem_eq[p +% j, 7, "@build[", 7] == 1] {
            return j;
        };
        limit[i < n && byte_at[p, i] != '\n' as i64][i +%= 1] {};
        set i += 1;
    };
    return 0 -% 1;
}

// apply the file's settings: 0, or the number of D052s reported
export func drv_file_cfg[path: i64, p: i64, n: i64, sid: i64] return[i64] {
    @unsafe {
        expr tab     = vec_new[];
        mut bad: i64 = 0;
        // the build.sig rules first: key=val@site
        if[G_filerule != 0] {
            mut r: i64 = 0;
            limit[r < vec_len[G_filerule]][r +%= 1] {
                expr rs     = vec_at[G_filerule, r];
                expr rl     = cstr_len[cstr_at[rs]];
                mut eq: i64 = 0;
                limit[eq < rl && byte_at[rs, eq] != '=' as i64][eq +%= 1] {};
                mut at: i64 = eq;
                limit[at < rl && byte_at[rs, at] != '@' as i64][at +%= 1] {};
                if[eq < rl && at < rl] {
                    set bad += fc_put[
                        tab,
                        fe_cstr_of[
                            rs,
                            eq,
                        ],
                        fe_cstr_of[
                            rs +% eq +% 1,
                            at -% eq -% 1,
                        ],
                        fe_cstr_of[rs +% at +% 1, rl -% at -% 1],
                        sid,
                        0 -% 1,
                    ];
                };
            };
        };
        // then the file's own @build[key = value, ...]
        expr a0 = fc_find_attr[p, n];
        if[a0 >= 0] {
            mut line: i64 = 1;
            mut q: i64    = 0;
            limit[q < a0][q +%= 1] {
                if[byte_at[p, q] == '\n' as i64] { set line += 1; };
            };
            expr site  = cstr_addr[cat3[cstr_at[path], ":", cstr_at[int_text[line]]]];
            mut i: i64 = a0 +% 7;
            limit[i < n] {
                limit[i < n && (byte_at[
                    p,
                    i,
                ] == 32 || byte_at[
                    p,
                    i,
                ] == '\t' as i64 || byte_at[p, i] == '\n' as i64 || byte_at[p, i] == ',' as i64)][i +%= 1] {};
                if[i >= n || byte_at[p, i] == ']' as i64] {
                    break;
                };
                expr k0 = i;
                limit[i < n && fc_is_word[byte_at[p, i]] == 1][i +%= 1] {};
                expr key = fe_cstr_of[p +% k0, i -% k0];
                limit[i < n && byte_at[p, i] == ' ' as i64][i +%= 1] {};
                if[i >= n || byte_at[p, i] != '=' as i64 || i == k0] {
                    zork_reason["malformed"];
                    zork_report[
                        PH_DRIVER,
                        "D052",
                        "Malformed @build[...]: write @build[key = value, ...]",
                        sid,
                        fc_pos[p, a0],
                    ];
                    return bad +% 1;
                };
                set i += 1;
                limit[i < n && byte_at[p, i] == ' ' as i64][i +%= 1] {};
                if[i < n && byte_at[p, i] == '"' as i64] {
                    set i += 1;
                };
                expr v0 = i;
                limit[i < n && fc_is_word[byte_at[p, i]] == 1][i +%= 1] {};
                expr val = fe_cstr_of[p +% v0, i -% v0];
                if[i < n && byte_at[p, i] == '"' as i64] {
                    set i += 1;
                };
                set bad += fc_put[tab, key, val, site, sid, fc_pos[p, k0]];
            };
        };
        if[bad != 0] {
            return bad;
        };
        mut j: i64 = 0;
        limit[j < vec_len[tab]][j +%= 1] {
            expr e   = vec_at[tab, j];
            expr key = deref[bitcast[e, rawptr], i64];
            expr val = deref[bitcast[e +% 8, rawptr], i64];
            if[cstr_eq[key, "opt"] == 1] {
                set G_opt = cstr_addr[cat2["-", cstr_at[val]]];
            } elif[cstr_eq[key, "debug"] == 1] {
                set G_dbg = cstr_eq[val, "On"];
            } elif[cstr_eq[key, "bounds"] == 1] {
                if[cstr_eq[val, "Unchecked"] == 1] {
                    opt_set[OPT_NO_BOUNDS];
                } else {
                    opt_clear[OPT_NO_BOUNDS];
                };
            } elif[cstr_eq[key, "contracts"] == 1] {
                if[cstr_eq[val, "Off"] == 1] {
                    opt_set[OPT_CONTRACT_OFF];
                } else {
                    opt_clear[OPT_CONTRACT_OFF];
                };
            } elif[cstr_eq[key, "simd"] == 1] {
                set G_avx2 = cstr_eq[val, "Avx2"];
            };
        };
        return 0;
    };
}

// does path match the glob? '*' any run without '/', '**' any run, '?' one byte
export func drv_glob_match[g: i64, gi: i64, s: i64, si: i64] return[i64] {
    expr gc = byte_at[g, gi];
    expr sc = byte_at[s, si];
    if[gc == 0] {
        if[sc == 0] { return 1; };
        return 0;
    };
    if[gc == 42] {
        if[byte_at[g, gi +% 1] == '*' as i64] {
            mut k: i64 = si;
            limit[][k +%= 1] {
                if[drv_glob_match[g, gi +% 2, s, k] == 1] { return 1; };
                if[byte_at[s, k] == 0] { return 0; };
            };
        };
        mut k2: i64 = si;
        limit[][k2 +%= 1] {
            if[drv_glob_match[g, gi +% 1, s, k2] == 1] { return 1; };
            if[byte_at[s, k2] == 0 || byte_at[s, k2] == '/' as i64] { return 0; };
        };
    };
    if[sc == 0] {
        return 0;
    };
    if[gc == 63 || gc == sc] {
        return drv_glob_match[g, gi +% 1, s, si +% 1];
    };
    return 0;
}

/*
 * ── memory room (job admission) ─────────────────────────────────────────
 *
 * The schedulers (driver/unit, sigc test) start another child only when
 * the memory left can hold one: the enclosing memory cgroup's limit less
 * what its processes hold (rss and swap; page cache is given back), else
 * MemAvailable. A container of 64 MB then runs one large compile at a time
 * and several small ones, instead of starting all of them and losing them
 * to the OOM killer.
 */
mut G_mbuf: i64  = 0; // a page for the small files read here
mut G_mcg: i64   = 0; // the memory cgroup's directory, "" when none
mut G_mcgv1: i64 = 0; // 1 for a v1 hierarchy

// the file at path (at most 4095 bytes) into G_mbuf -> its length, or -1
func drv_small_read[path: i64] return[i64] {
    @unsafe {
        if[G_mbuf == 0] {
            expr k     = fe_keep_begin[];
            set G_mbuf = fe_alloc[4096];
            fe_keep_end[k];
        };
        expr fd = fe_syscall[SYS_OPEN, cstr_at[path], 0, 0, 0, 0];
        if[fd < 0] {
            return 0 -% 1;
        };
        mut n: i64 = 0;
        limit[n < 4095] {
            expr r = fe_syscall[SYS_READ, cstr_at[fd], G_mbuf +% n, 4095 -% n, 0, 0];
            if[r <= 0] {
                break;
            };
            set n +%= r;
        };
        fe_syscall[SYS_CLOSE, cstr_at[fd], 0, 0, 0, 0];
        set deref[bitcast[G_mbuf +% n, rawptr], u8] = 0;
        return n;
    };
}

// the decimal number at G_mbuf + i (-1 when there is none: "max")
func drv_mbuf_num[i: i64, n: i64] return[i64] {
    mut j: i64 = i;
    limit[j < n && (byte_at[G_mbuf, j] == 32 || byte_at[G_mbuf, j] == 9)][j +%= 1] {};
    if[j >= n || byte_at[G_mbuf, j] < 48 || byte_at[G_mbuf, j] > 57] {
        return 0 -% 1;
    };
    mut v: i64 = 0;
    limit[j < n && byte_at[G_mbuf, j] >= 48 && byte_at[G_mbuf, j] <= 57][j +%= 1] {
        set v = v *% 10 +% byte_at[G_mbuf, j] -% 48;
    };
    return v;
}

// the number after the line key (e.g. "total_rss ") in G_mbuf, or -1
func drv_mbuf_key[key_text: cstr, n: i64] return[i64] {
    expr kl    = cstr_len[key_text];
    mut i: i64 = 0;
    limit[i < n] {
        if[(i == 0 || byte_at[G_mbuf, i -% 1] == 10) && mem_eq[G_mbuf +% i, kl, key_text, kl] == 1] {
            return drv_mbuf_num[i +% kl, n];
        };
        set i +%= 1;
    };
    return 0 -% 1;
}

// find the memory cgroup directory once (v2: /sys/fs/cgroup/<path>; v1: the
// memory hierarchy's mount point + <path>)
func drv_mcg_find[] {
    set G_mcg = cstr_addr[""];
    expr n    = drv_small_read[cstr_addr["/proc/self/cgroup"]];
    if[n <= 0] {
        return;
    };
    // the lines are copied out: the mounts are read into the same page
    expr cg      = fe_cstr_of[G_mbuf, n];
    mut i: i64   = 0;
    mut v1: i64  = 0;
    mut rel: i64 = 0;
    limit[i < n] {
        mut e: i64 = i;
        limit[e < n && byte_at[cg, e] != 10][e +%= 1] {};
        // "N:controllers:/path"
        mut c1: i64 = i;
        limit[c1 < e && byte_at[cg, c1] != 58][c1 +%= 1] {};
        mut c2: i64 = c1 +% 1;
        limit[c2 < e && byte_at[cg, c2] != 58][c2 +%= 1] {};
        if[c2 < e] {
            expr cl = fe_cstr_of[cg +% c1 +% 1, c2 -% c1 -% 1];
            if[mem_find[cl, cstr_len[cstr_at[cl]], "memory", 6] >= 0] {
                set v1  = 1;
                set rel = fe_cstr_of[cg +% c2 +% 1, e -% c2 -% 1];
            } elif[c2 == c1 +% 1 && v1 == 0] {
                set rel = fe_cstr_of[cg +% c2 +% 1, e -% c2 -% 1];
            };
        };
        set i = e +% 1;
    };
    if[rel == 0] {
        return;
    };
    if[v1 == 0] {
        set G_mcg = cstr_addr[cat2["/sys/fs/cgroup", cstr_at[rel]]];
        return;
    };
    // v1: the mount point of the hierarchy with the memory controller
    expr mn = read_file[cstr_addr["/proc/mounts"]];
    if[mn == 0] {
        return;
    };
    expr p     = buf_data[mn];
    expr m     = buf_len[mn];
    mut a: i64 = 0;
    limit[a < m] {
        mut e: i64 = a;
        limit[e < m && byte_at[p, e] != 10][e +%= 1] {};
        expr ln = fe_cstr_of[p +% a, e -% a];
        expr ll = e -% a;
        if[mem_find[ln, ll, " cgroup ", 8] >= 0 && mem_find[ln, ll, "memory", 6] >= 0] {
            mut s1: i64 = 0;
            limit[s1 < ll && byte_at[ln, s1] != 32][s1 +%= 1] {};
            mut s2: i64 = s1 +% 1;
            limit[s2 < ll && byte_at[ln, s2] != 32][s2 +%= 1] {};
            expr mp     = fe_cstr_of[ln +% s1 +% 1, s2 -% s1 -% 1];
            set G_mcgv1 = 1;
            if[cstr_eq[rel, "/"] == 1] {
                set G_mcg = mp;
            } else {
                set G_mcg = cstr_addr[cat2[cstr_at[mp], cstr_at[rel]]];
            };
            return;
        };
        set a = e +% 1;
    };
}

// MB that one more child may use: the cgroup's room, else MemAvailable
export func drv_mem_room_mb[] return[i64] {
    if[G_mcg == 0] {
        expr k = fe_keep_begin[];
        drv_mcg_find[];
        fe_keep_end[k];
    };
    if[byte_of[G_mcg] != 0] {
        if[G_mcgv1 == 1] {
            mut n: i64    = drv_small_read[cstr_addr[cat2[cstr_at[G_mcg], "/memory.limit_in_bytes"]]];
            expr lim      = drv_mbuf_num[0, n];
            set n         = drv_small_read[cstr_addr[cat2[cstr_at[G_mcg], "/memory.stat"]]];
            mut used: i64 = drv_mbuf_key["total_rss ", n];
            expr sw       = drv_mbuf_key["total_swap ", n];
            if[used < 0] {
                set used = drv_mbuf_key["rss ", n];
            };
            if[sw > 0] {
                set used +%= sw;
            };
            // a v1 limit of "no limit" is a huge number
            if[lim > 0 && lim < 1099511627776 && used >= 0] {
                return (lim -% used) / 1048576;
            };
        } else {
            mut n: i64 = drv_small_read[cstr_addr[cat2[cstr_at[G_mcg], "/memory.max"]]];
            expr lim   = drv_mbuf_num[0, n];
            if[lim > 0] {
                set n       = drv_small_read[cstr_addr[cat2[cstr_at[G_mcg], "/memory.stat"]]];
                expr anon   = drv_mbuf_key["anon ", n];
                set n       = drv_small_read[cstr_addr[cat2[cstr_at[G_mcg], "/memory.swap.current"]]];
                mut sw: i64 = drv_mbuf_num[0, n];
                if[sw < 0] {
                    set sw = 0;
                };
                if[anon >= 0] {
                    return (lim -% anon -% sw) / 1048576;
                };
            };
        };
    };
    expr n = drv_small_read[cstr_addr["/proc/meminfo"]];
    expr v = drv_mbuf_key["MemAvailable:", n];
    if[v < 0] {
        return 1048576;
    };
    return v / 1024;
}

// the OOM kills of the CI's memory group so far (SIGMA_MEMCG), or -1
export func drv_oom_kills[] return[i64] {
    expr cg = drv_getenv["SIGMA_MEMCG"];
    if[cg == 0 || cstr_len[cstr_at[cg]] < 4] {
        return 0 -% 1;
    };
    mut n: i64 = 0;
    if[byte_at[cg, 1] == '1' as i64] {
        set n = drv_small_read[cstr_addr[cat2[cstr_at[cg +% 3], "/memory.oom_control"]]];
    } else {
        set n = drv_small_read[cstr_addr[cat2[cstr_at[cg +% 3], "/memory.events"]]];
    };
    if[n <= 0] {
        return 0 -% 1;
    };
    return drv_mbuf_key["oom_kill ", n];
}

// a scheduler with running children may start one more: room for one
// (SIGMA_JOB_MB, default 24 MB) is left
export func drv_mem_admit[running: i64] return[i64] {
    if[running == 0] {
        return 1;
    };
    mut need: i64 = 28;
    expr e        = drv_getenv["SIGMA_JOB_MB"];
    if[e != 0] {
        set need   = 0;
        mut i: i64 = 0;
        limit[byte_at[e, i] >= 48 && byte_at[e, i] <= 57][i +%= 1] {
            set need = need *% 10 +% byte_at[e, i] -% 48;
        };
    };
    // each start reserves its share for a second: a child shows in the
    // group's numbers only once it has grown, and a burst of starts before
    // that would all see the same room
    expr now      = drv_now_ms[];
    mut held: i64 = 0;
    mut i: i64    = 0;
    limit[i < 16][i +%= 1] {
        @unsafe {
            if[G_admits != 0 && now -% deref[bitcast[G_admits +% i *% 8, rawptr], i64] < 1000] {
                set held +%= need;
            };
        };
    };
    if[drv_mem_room_mb[] -% held >= need] {
        @unsafe {
            if[G_admits == 0] {
                expr k       = fe_keep_begin[];
                set G_admits = fe_alloc[16 *% 8];
                fe_keep_end[k];
            };
            set deref[bitcast[G_admits +% G_nadmit % 16 *% 8, rawptr], i64] = now;
        };
        set G_nadmit +%= 1;
        return 1;
    };
    return 0;
}

mut G_admits: i64 = 0; // the times (ms) of the last 16 starts
mut G_nadmit: i64 = 0;

// a monotonic clock in milliseconds
func drv_now_ms[] return[i64] {
    @unsafe {
        expr ts = fe_alloc[16];
        fe_syscall[SYS_CLOCK_GETTIME, cstr_at[1], ts, 0, 0, 0];
        return deref[bitcast[ts, rawptr], i64] *% 1000 +% deref[bitcast[ts +% 8, rawptr], i64] / 1000000;
    };
}
