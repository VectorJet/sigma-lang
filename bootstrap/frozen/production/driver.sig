// compiler/production/driver.sig — sigc, the compiler driver (book 24.3-24.9,
// 28.1 phase 7, 32.5).
//
//   sigc prog.sig [more.sig ...] [-t amd64|arm64|rv64] [-o exe] [-O0|-O1|-O2]
//        [-g] [-S] [-L dir] [--root dir] [--keep] [-Z ...] [-C ...]
//   sigc --build [build.sig | dir] [target ...] [-j N] [--force] [--plan]
//
// The frontend turns Sigma into sigIL in-process; this module runs the
// rest of the pipeline as child processes: build/sigil turns the sigIL
// (plus runtime/sigma_rt.sigil) into assembly with its own _start
// (-e main, no libc), and the target's cross toolchain links a static
// binary; a program calling foreign C functions links libc instead. `use
// header` files go through the target's C preprocessor and internc blocks
// through sigcc (sigma/sigcc, the in-tree C compiler). Intermediate files go next to the
// output and are removed unless --keep. -S (or -o x.sigil) stops at sigIL.
//
// Without -t / -O, the module's SIGMA.toml supplies [sigma] target and
// [build] optimize (book 24.12, 30.2).
//
// --build evaluates the build file (project.sig) into a plan and executes
// it: dependencies first, the independent targets of a level in parallel
// (up to -j), each one a child `sigc` compile. A target whose inputs (the
// plan record, the tools, its dependencies' keys and every file its last
// compile read) hash (SHA-256) as before is skipped (book 24.5); each
// binary records its provenance in a .sigma.provenance section. The cache
// is .sigma-cache/ next to the build file.
//
// Tools are found next to this executable (<root>/build/sigc): build/sigil,
// runtime, sigma/lib/, build/sigcc; SIGIL and SIGCC override.

declare op[driver_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text
};

const[int][SYS_FORK] = 57;
const[int][SYS_EXECVE] = 59;
const[int][SYS_WAIT4] = 61;
const[int][SYS_DUP2] = 33;
const[int][SYS_ACCESS] = 21;
const[int][SYS_READLINK] = 89;
const[int][SYS_UNLINK] = 87;
const[int][SYS_RENAME] = 82;
const[int][SYS_MKDIR] = 83;
const[int][SYS_CHDIR] = 80;
const[int][SYS_STAT] = 4;
const[int][M32] = 4294967295;

// ── small vectors: [items, count, capacity] ─────────────────────────────

declare func[vec_new()] return[ptr] {
    expr[v] = fe_alloc[24];
    op set[qword[v]] = fe_alloc[64];
    op set[qword[v + 16]] = 8;
    return v;
}

declare func[vec_push(v[ptr], x[ptr])] return[void] {
    expr[n] = qword[v + 8];
    if[n == qword[v + 16]] {
        op set[qword[v]] = fe_grow[qword[v], n * 8];
        op set[qword[v + 16]] = n * 2;
    };
    op set[qword[qword[v] + n * 8]] = x;
    op set[qword[v + 8]] = n + 1;
}

declare func[vec_len(v[ptr])] return[int] {
    return qword[v + 8];
}

declare func[vec_at(v[ptr], i[int])] return[ptr] {
    return qword[qword[v] + i * 8];
}

// a C string built from parts
declare func[cat2(a[ptr], b[ptr])] return[ptr] {
    expr[x] = buf_new[64];
    eval buf_cstr[x, a];
    eval buf_cstr[x, b];
    return buf_cstr_copy[x];
}

declare func[cat3(a[ptr], b[ptr], c[ptr])] return[ptr] {
    return cat2[cat2[a, b], c];
}

declare func[int_text(v[int])] return[ptr] {
    expr[x] = buf_new[24];
    eval buf_int[x, v];
    return buf_cstr_copy[x];
}

declare func[ends_with(s[ptr], w[ptr])] return[int] {
    expr[n] = cstr_len[s];
    expr[m] = cstr_len[w];
    if[n < m] {
        return 0;
    };
    return mem_eq[s + n - m, m, w, m];
}

// ── the process environment ─────────────────────────────────────────────

expr[G_envp] = 0;
expr[G_self] = 0;       // this executable
expr[G_root] = 0;       // the tree it belongs to (with '/')

declare func[drv_init(argc[int], argv[ptr])] return[void] {
    op set[G_envp] = argv + (argc + 1) * 8;
    expr[b] = fe_alloc[4096];
    expr[n] = fe_syscall[SYS_READLINK, cat2["/proc/self/exe", ""], b, 4095, 0, 0];
    if[n > 0] {
        op set[G_self] = b;
    } else {
        op set[G_self] = path_abs[qword[argv]];
    };
    // <root>/build/sigc -> <root>/
    expr[d] = path_dir[G_self];
    op set[G_root] = path_dir[fe_cstr_of[d, cstr_len[d] - 1]];
}

// the standard library root: <root>/sigma/lib (SIGMA_LIB overrides)
declare func[drv_libdir()] return[ptr] {
    expr[t] = drv_tool["SIGMA_LIB", "sigma/lib/"];
    expr[n] = cstr_len[t];
    if[n > 1 && deref[t + n - 1] == 47] {
        return fe_cstr_of[t, n - 1];
    };
    return t;
}

declare func[drv_getenv(name[ptr])] return[ptr] {
    expr[n] = cstr_len[name];
    mut expr[e] = G_envp;
    limit[][qword[e] != 0][] {
        expr[s] = qword[e];
        if[mem_eq[s, n, name, n] == 1 && deref[s + n] == 61] {
            return s + n + 1;
        };
        op set[e] = e + 8;
    };
    return 0;
}

declare func[drv_tool(env[ptr], rel[ptr])] return[ptr] {
    expr[v] = drv_getenv[env];
    if[v != 0 && deref[v] != 0] {
        return v;
    };
    return cat2[G_root, rel];
}

// a program name -> its path (PATH lookup when it has no '/'), or 0
declare func[drv_which(name[ptr])] return[ptr] {
    mut expr[i] = 0;
    limit[][deref[name + i] != 0][i += 1] {
        if[deref[name + i] == 47] {
            return name;
        };
    };
    expr[pth] = drv_getenv["PATH"];
    if[pth == 0] {
        return 0;
    };
    mut expr[s] = 0;
    op set[i] = 0;
    limit[][][] {
        expr[c] = deref[pth + i];
        if[c == 58 || c == 0] {
            if[i > s] {
                expr[cand] = buf_new[128];
                eval buf_mem[cand, pth + s, i - s];
                eval buf_byte[cand, 47];
                eval buf_cstr[cand, name];
                expr[cp] = buf_cstr_copy[cand];
                if[fe_syscall[SYS_ACCESS, cp, 1, 0, 0, 0] == 0] {
                    return cp;
                };
            };
            op set[s] = i + 1;
        };
        if[c == 0] {
            return 0;
        };
        op set[i] += 1;
    };
    return 0;
}

// spawn(argv, outp, errtoo) -> the child's pid, or -1. The child's stdout
// (and stderr with errtoo) goes to outp when it is not 0.
declare func[drv_spawn(av[ptr], outp[ptr], errtoo[int])] return[int] {
    expr[n] = vec_len[av];
    expr[arr] = fe_alloc[(n + 1) * 8];
    mut expr[i] = 0;
    limit[][i < n][i += 1] {
        op set[qword[arr + i * 8]] = vec_at[av, i];
    };
    expr[exe] = drv_which[qword[arr]];
    if[exe == 0] {
        eval err_cstr["sigc: cannot find "];
        eval err_cstr[qword[arr]];
        eval err_cstr["\n"];
        return 0 - 1;
    };
    expr[pid] = fe_syscall[SYS_FORK, 0, 0, 0, 0, 0];
    if[pid == 0] {
        if[outp != 0] {
            expr[fd] = rt_open_out[outp];
            if[fd >= 0] {
                eval fe_syscall[SYS_DUP2, fd, 1, 0, 0, 0];
                if[errtoo == 1] {
                    eval fe_syscall[SYS_DUP2, fd, 2, 0, 0, 0];
                };
            };
        };
        eval fe_syscall[SYS_EXECVE, exe, arr, G_envp, 0, 0];
        eval err_cstr["sigc: cannot run "];
        eval err_cstr[exe];
        eval err_cstr["\n"];
        eval fe_exit[127];
    };
    return pid;
}

declare func[rt_open_out(path[ptr])] return[int] {
    return fe_syscall[2, path, 577, 420, 0, 0];
}

expr[G_wstatus] = 0;

// wait for pid (-1: any child) -> the pid reaped; its exit status in G_wstatus
declare func[drv_wait(pid[int])] return[int] {
    expr[st] = fe_alloc[8];
    expr[r] = fe_syscall[SYS_WAIT4, pid, st, 0, 0, 0];
    expr[w] = qword[st] & M32;
    if[(w & 127) == 0] {
        op set[G_wstatus] = (w >> 8) & 255;
    } else {
        op set[G_wstatus] = 128 + (w & 127);
    };
    return r;
}

declare func[drv_run(av[ptr], outp[ptr], errtoo[int])] return[int] {
    expr[pid] = drv_spawn[av, outp, errtoo];
    if[pid < 0] {
        return 127;
    };
    eval drv_wait[pid];
    return G_wstatus;
}

// ── files ───────────────────────────────────────────────────────────────

declare func[drv_unlink(p[ptr])] return[void] {
    eval fe_syscall[SYS_UNLINK, p, 0, 0, 0, 0];
}

declare func[drv_append(p[ptr], b[ptr])] return[int] {
    expr[fd] = fe_syscall[2, p, 1089, 420, 0, 0];
    if[fd < 0] {
        return 0 - 1;
    };
    expr[r] = fd_write_all[fd, buf_data[b], buf_len[b]];
    eval fe_syscall[3, fd, 0, 0, 0, 0];
    return r;
}

declare func[write_text(p[ptr], s[ptr])] return[int] {
    expr[b] = buf_new[64];
    eval buf_cstr[b, s];
    return write_file[p, b];
}

// a file's contents as a C string, without a trailing newline; 0 if missing
declare func[read_text(p[ptr])] return[ptr] {
    expr[b] = read_file[p];
    if[b == 0] {
        return 0;
    };
    mut expr[n] = buf_len[b];
    limit[][n > 0 && deref[buf_data[b] + n - 1] == 10][n -= 1] { };
    return fe_cstr_of[buf_data[b], n];
}

// mkdir -p for the directory part of path
declare func[mkdir_parents(path[ptr])] return[void] {
    expr[n] = cstr_len[path];
    mut expr[i] = 1;
    limit[][i < n][i += 1] {
        if[deref[path + i] == 47] {
            eval fe_syscall[SYS_MKDIR, fe_cstr_of[path, i], 493, 0, 0, 0];
        };
    };
}

// a path shown relative to the working directory when it is inside it
declare func[rel_path(p[ptr])] return[ptr] {
    expr[c] = cat2[proj_cwd[], "/"];
    expr[n] = cstr_len[c];
    if[cstr_len[p] > n && mem_eq[p, n, c, n] == 1] {
        return p + n;
    };
    return p;
}

// "size mtime" of a file, for the tools' identity
declare func[stat_id(p[ptr])] return[ptr] {
    expr[st] = fe_alloc[160];
    expr[b] = buf_new[64];
    eval buf_cstr[b, p];
    if[fe_syscall[SYS_STAT, p, st, 0, 0, 0] == 0] {
        eval buf_byte[b, 32];
        eval buf_int[b, qword[st + 48]];
        eval buf_byte[b, 32];
        eval buf_int[b, qword[st + 88]];
        eval buf_byte[b, 32];
        eval buf_int[b, qword[st + 96]];
    };
    eval buf_byte[b, 10];
    return buf_cstr_copy[b];
}

// ── SHA-256 (book 24.5: a cryptographic hash keys the build cache) ──────

expr[G_shak] = 0;

declare func[sha_load(dst[ptr], text[ptr])] return[void] {
    mut expr[i] = 0;
    mut expr[k] = 0;
    mut expr[v] = 0;
    mut expr[seen] = 0;
    limit[][][] {
        expr[c] = deref[text + i];
        if[c >= 48 && c <= 57] {
            op set[v] = v * 10 + c - 48;
            op set[seen] = 1;
        } else {
            if[seen == 1] {
                op set[qword[dst + k * 8]] = v;
                op set[k] += 1;
            };
            op set[v] = 0;
            op set[seen] = 0;
            if[c == 0] {
                return;
            };
        };
        op set[i] += 1;
    };
}

declare func[rotr(x[int], n[int])] return[int] {
    return ((x >> n) | (x << (32 - n))) & M32;
}

declare func[sha256_hex(p[ptr], n[int])] return[ptr] {
    if[G_shak == 0] {
        op set[G_shak] = fe_alloc[64 * 8];
        eval sha_load[G_shak, "1116352408 1899447441 3049323471 3921009573 961987163 1508970993 2453635748 2870763221 3624381080 310598401 607225278 1426881987 1925078388 2162078206 2614888103 3248222580 3835390401 4022224774 264347078 604807628 770255983 1249150122 1555081692 1996064986 2554220882 2821834349 2952996808 3210313671 3336571891 3584528711 113926993 338241895 666307205 773529912 1294757372 1396182291 1695183700 1986661051 2177026350 2456956037 2730485921 2820302411 3259730800 3345764771 3516065817 3600352804 4094571909 275423344 430227734 506948616 659060556 883997877 958139571 1322822218 1537002063 1747873779 1955562222 2024104815 2227730452 2361852424 2428436474 2756734187 3204031479 3329325298"];
    };
    expr[hh] = fe_alloc[8 * 8];
    eval sha_load[hh, "1779033703 3144134277 1013904242 2773480762 1359893119 2600822924 528734635 1541459225"];
    expr[total] = ((n + 9 + 63) / 64) * 64;
    expr[m] = fe_alloc[total];
    eval fe_copy[m, p, n];
    op set[deref[m + n]] = 128;
    expr[bits] = n * 8;
    mut expr[j] = 0;
    limit[][j < 8][j += 1] {
        op set[deref[m + total - 1 - j]] = (bits >> (j * 8)) & 255;
    };
    expr[w] = fe_alloc[64 * 8];
    mut expr[blk] = 0;
    limit[][blk < total][blk += 64] {
        mut expr[i] = 0;
        limit[][i < 16][i += 1] {
            expr[q] = m + blk + i * 4;
            op set[qword[w + i * 8]] = (deref[q] << 24) | (deref[q + 1] << 16) | (deref[q + 2] << 8) | deref[q + 3];
        };
        limit[][i < 64][i += 1] {
            expr[w15] = qword[w + (i - 15) * 8];
            expr[w2] = qword[w + (i - 2) * 8];
            expr[s0] = rotr[w15, 7] ^ rotr[w15, 18] ^ (w15 >> 3);
            expr[s1] = rotr[w2, 17] ^ rotr[w2, 19] ^ (w2 >> 10);
            op set[qword[w + i * 8]] = (qword[w + (i - 16) * 8] + s0 + qword[w + (i - 7) * 8] + s1) & M32;
        };
        mut expr[va] = qword[hh];
        mut expr[vb] = qword[hh + 8];
        mut expr[vc] = qword[hh + 16];
        mut expr[vd] = qword[hh + 24];
        mut expr[ve] = qword[hh + 32];
        mut expr[vf] = qword[hh + 40];
        mut expr[vg] = qword[hh + 48];
        mut expr[vh] = qword[hh + 56];
        op set[i] = 0;
        limit[][i < 64][i += 1] {
            expr[bs1] = rotr[ve, 6] ^ rotr[ve, 11] ^ rotr[ve, 25];
            expr[chv] = (ve & vf) ^ ((ve ^ M32) & vg);
            expr[t1] = (vh + bs1 + chv + qword[G_shak + i * 8] + qword[w + i * 8]) & M32;
            expr[bs0] = rotr[va, 2] ^ rotr[va, 13] ^ rotr[va, 22];
            expr[maj] = (va & vb) ^ (va & vc) ^ (vb & vc);
            expr[t2] = (bs0 + maj) & M32;
            op set[vh] = vg;
            op set[vg] = vf;
            op set[vf] = ve;
            op set[ve] = (vd + t1) & M32;
            op set[vd] = vc;
            op set[vc] = vb;
            op set[vb] = va;
            op set[va] = (t1 + t2) & M32;
        };
        op set[qword[hh]] = (qword[hh] + va) & M32;
        op set[qword[hh + 8]] = (qword[hh + 8] + vb) & M32;
        op set[qword[hh + 16]] = (qword[hh + 16] + vc) & M32;
        op set[qword[hh + 24]] = (qword[hh + 24] + vd) & M32;
        op set[qword[hh + 32]] = (qword[hh + 32] + ve) & M32;
        op set[qword[hh + 40]] = (qword[hh + 40] + vf) & M32;
        op set[qword[hh + 48]] = (qword[hh + 48] + vg) & M32;
        op set[qword[hh + 56]] = (qword[hh + 56] + vh) & M32;
    };
    expr[out] = buf_new[72];
    op set[j] = 0;
    limit[][j < 8][j += 1] {
        expr[x] = qword[hh + j * 8];
        mut expr[sh] = 28;
        limit[][sh >= 0][sh -= 4] {
            expr[dg] = (x >> sh) & 15;
            if[dg < 10] {
                eval buf_byte[out, 48 + dg];
            } else {
                eval buf_byte[out, 87 + dg];
            };
        };
    };
    return buf_cstr_copy[out];
}

declare func[sha_buf(b[ptr])] return[ptr] {
    return sha256_hex[buf_data[b], buf_len[b]];
}

// ── options ─────────────────────────────────────────────────────────────

expr[G_tname] = 0;      // amd64 / arm64 / rv64
expr[G_have_t] = 0;
expr[G_opt] = 0;        // -O0 / -O1 / -O2, or 0 for sigil's default
expr[G_dbg] = 0;
expr[G_keep] = 0;
expr[G_emit] = 0;       // -S: stop at sigIL
expr[G_rtnone] = 0;     // --runtime none
expr[G_free] = 0;       // --freestanding
expr[G_entry] = 0;      // --entry SYM
expr[G_forcelink] = 0;  // --link (link[] in a build file)
expr[G_libs] = 0;       // -l NAME
expr[G_libc] = 0;       // --libc
expr[G_script] = 0;     // --script PATH
expr[G_secs] = 0;       // --section NAME=ADDR
expr[G_prov] = 0;       // --provenance TEXT
expr[G_kindf] = 0;      // --kind-file PATH: "exe" or "lib"
expr[G_jobs] = 0;       // -j N
expr[G_bt] = 0;         // --build-target: a target of a build file
expr[G_force] = 0;      // --force
expr[G_showplan] = 0;   // --plan
expr[G_verbose] = 0;    // -v: report each module's cache hit or miss (book 18.12.2)
expr[G_outbase] = 0;    // the output path the intermediate files are named after
expr[G_tmps] = 0;       // files removed at the end (unless --keep)
expr[G_hdrtmps] = 0;    // preprocessed headers: always removed
expr[G_icsigils] = 0;   // internc blocks' sigIL
expr[G_nhdr_pp] = 0;

declare func[drv_defaults()] return[void] {
    op set[G_tname] = "amd64";
    op set[G_libs] = vec_new[];
    op set[G_secs] = vec_new[];
    op set[G_tmps] = vec_new[];
    op set[G_hdrtmps] = vec_new[];
    op set[G_icsigils] = vec_new[];
}

// a driver option at argv[k] -> how many words it took (0: not one)
declare func[drv_option(argv[ptr], k[int], argc[int])] return[int] {
    expr[a] = qword[argv + k * 8];
    mut expr[v] = 0;
    if[k + 1 < argc] {
        op set[v] = qword[argv + (k + 1) * 8];
    };
    if[cstr_eq[a, "-O0"] == 1 || cstr_eq[a, "-O1"] == 1 || cstr_eq[a, "-O2"] == 1] {
        op set[G_opt] = a;
        return 1;
    };
    if[cstr_eq[a, "-g"] == 1] { op set[G_dbg] = 1; return 1; };
    if[cstr_eq[a, "-S"] == 1] { op set[G_emit] = 1; return 1; };
    if[cstr_eq[a, "--keep"] == 1] { op set[G_keep] = 1; return 1; };
    if[cstr_eq[a, "--freestanding"] == 1] { op set[G_free] = 1; return 1; };
    if[cstr_eq[a, "--link"] == 1] { op set[G_forcelink] = 1; return 1; };
    if[cstr_eq[a, "--libc"] == 1] { op set[G_libc] = 1; return 1; };
    if[cstr_eq[a, "--build-target"] == 1] { op set[G_bt] = 1; return 1; };
    if[cstr_eq[a, "--force"] == 1] { op set[G_force] = 1; return 1; };
    if[cstr_eq[a, "--plan"] == 1] { op set[G_showplan] = 1; return 1; };
    if[cstr_eq[a, "-v"] == 1] { op set[G_verbose] = 1; return 1; };
    if[v == 0] {
        return 0;
    };
    if[cstr_eq[a, "-t"] == 1 || cstr_eq[a, "--target"] == 1] {
        expr[tg] = triple_target[v];
        if[tg == 0] {
            eval err_cstr["sigc: unknown target "];
            eval err_cstr[v];
            eval err_cstr[" (amd64, arm64 or rv64)\n"];
            eval fe_exit[2];
        };
        op set[G_tname] = tg;
        op set[G_have_t] = 1;
        return 2;
    };
    if[cstr_eq[a, "--runtime"] == 1] {
        if[cstr_eq[v, "none"] == 1] {
            op set[G_rtnone] = 1;
        };
        return 2;
    };
    if[cstr_eq[a, "--entry"] == 1] { op set[G_entry] = v; return 2; };
    if[cstr_eq[a, "-l"] == 1] { eval vec_push[G_libs, v]; return 2; };
    if[cstr_eq[a, "--script"] == 1] {
        op set[G_script] = v;
        eval fe_note_input[v];
        return 2;
    };
    if[cstr_eq[a, "--section"] == 1] { eval vec_push[G_secs, v]; return 2; };
    if[cstr_eq[a, "--lib"] == 1] { eval unit_add_deplib[v]; return 2; };
    if[cstr_eq[a, "--provenance"] == 1] { op set[G_prov] = v; return 2; };
    if[cstr_eq[a, "--kind-file"] == 1] { op set[G_kindf] = v; return 2; };
    if[cstr_eq[a, "-j"] == 1] {
        mut expr[jn] = 0;
        mut expr[i] = 0;
        limit[][deref[v + i] >= 48 && deref[v + i] <= 57][i += 1] {
            op set[jn] = jn * 10 + deref[v + i] - 48;
        };
        op set[G_jobs] = jn;
        return 2;
    };
    return 0;
}

// SIGMA.toml's target and optimization level, unless given (book 24.12)
declare func[drv_config(path[ptr])] return[void] {
    if[G_have_t == 0] {
        // no -t: the machine this compiler runs on, so `sigc x.sig` emits a
        // binary for the host rather than x86-64 run under emulation
        op set[G_tname] = host_target[];
    };
    if[G_have_t == 0 || G_opt == 0] {
        expr[t] = module_toml[path];
        if[t != 0] {
            expr[tg] = toml_target[t];
            if[tg != 0 && G_have_t == 0] {
                op set[G_tname] = tg;
            };
            expr[o] = toml_str[t, "build.optimize"];
            if[o != 0] {
                expr[fl] = opt_flag[o];
                if[fl == 0] {
                    eval diag_report[PH_DRIVER, "D047", "Invalid SIGMA.toml: build.optimize is \"O0\", \"O1\", \"O2\" or \"Os\"", toml_sid[t], qword[toml_get[t, "build.optimize"] + 32]];
                } elif[G_opt == 0] {
                    op set[G_opt] = fl;
                };
            };
        };
    };
    eval gen_set_target[G_tname];
}

// the target's C toolchain (the assembler, linker and preprocessor): the
// GNU triple, else the musl one, else the host's own cc
declare func[drv_cc_pick(gnu[ptr], musl[ptr], alpine[ptr])] return[ptr] {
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

// the target's objcopy: GNU triple, musl triple, llvm-objcopy, objcopy
declare func[drv_objcopy(arch[ptr])] return[ptr] {
    mut expr[gnu] = "x86_64-linux-gnu-objcopy";
    mut expr[musl] = "x86_64-linux-musl-objcopy";
    if[cstr_eq[arch, "arm64"] == 1] {
        op set[gnu] = "aarch64-linux-gnu-objcopy";
        op set[musl] = "aarch64-linux-musl-objcopy";
    } elif[cstr_eq[arch, "rv64"] == 1] {
        op set[gnu] = "riscv64-linux-gnu-objcopy";
        op set[musl] = "riscv64-linux-musl-objcopy";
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

declare func[drv_cc()] return[ptr] {
    if[cstr_eq[G_tname, "arm64"] == 1] {
        return drv_cc_pick["aarch64-linux-gnu-gcc", "aarch64-linux-musl-gcc", "aarch64-alpine-linux-musl-gcc"];
    };
    if[cstr_eq[G_tname, "rv64"] == 1] {
        return drv_cc_pick["riscv64-linux-gnu-gcc", "riscv64-linux-musl-gcc", "riscv64-alpine-linux-musl-gcc"];
    };
    return drv_cc_pick["x86_64-linux-gnu-gcc", "x86_64-linux-musl-gcc", "x86_64-alpine-linux-musl-gcc"];
}

declare func[drv_sigil_target()] return[ptr] {
    if[cstr_eq[G_tname, "arm64"] == 1] {
        return "arm64";
    };
    if[cstr_eq[G_tname, "rv64"] == 1] {
        return "rv64";
    };
    return "amd64_sysv";
}

declare func[drv_emit()] return[int] {
    return G_emit;
}

declare func[drv_set_emit()] return[void] {
    op set[G_emit] = 1;
}

declare func[drv_set_outbase(p[ptr])] return[void] {
    op set[G_outbase] = p;
}

// ── C: use header and internc (book 26.4) ───────────────────────────────

// use header "x.h" (book 26.4.3): sigcc parses the header for the target and
// dumps its declarations (--emit-decls) -> the .decls path; the caller
// reports D040 when it is empty
declare func[drv_header(name[ptr], importer[ptr])] return[ptr] {
    expr[stem] = cat2[G_outbase, ".hdr"];
    expr[cf] = cat3[stem, int_text[G_nhdr_pp], ".c"];
    expr[inf] = cat3[stem, int_text[G_nhdr_pp], ".decls"];
    op set[G_nhdr_pp] += 1;
    eval write_text[cf, cat3["#include \"", name, "\"\n"]];
    eval vec_push[G_hdrtmps, cf];
    eval vec_push[G_hdrtmps, inf];
    expr[av] = vec_new[];
    eval vec_push[av, drv_tool["SIGCC", "build/sigcc"]];
    eval vec_push[av, "--emit-decls"];
    eval vec_push[av, cat2["--sigil-target=", G_tname]];
    eval vec_push[av, cat2["-I", dir_or_dot[importer]]];
    eval vec_push[av, "-o"];
    eval vec_push[av, inf];
    eval vec_push[av, cf];
    if[drv_run[av, "/dev/null", 1] != 0] {
        eval write_text[inf, ""];
    };
    return inf;
}

expr[G_nthunk] = 0;

// C compiled for a header module (book 26.4.3): body follows #include of
// the header. decls = 1: sigcc dumps its declarations -> the .decls path;
// decls = 0: sigcc compiles it to sigIL, which is linked in. 0 on failure.
declare func[drv_thunk(name[ptr], importer[ptr], pre[ptr], body[ptr], decls[int])] return[ptr] {
    expr[stem] = cat3[G_outbase, ".th", int_text[G_nthunk]];
    expr[cf] = cat2[stem, ".c"];
    mut expr[outf] = cat2[stem, ".sigil"];
    if[decls == 1] {
        op set[outf] = cat2[stem, ".decls"];
    };
    expr[sp] = cat3["thunk", int_text[G_nthunk], "."];
    op set[G_nthunk] += 1;
    eval write_text[cf, cat3[pre, cat3["#include \"", name, "\"\n"], body]];
    eval vec_push[G_hdrtmps, cf];
    expr[av] = vec_new[];
    eval vec_push[av, drv_tool["SIGCC", "build/sigcc"]];
    if[decls == 1] {
        eval vec_push[av, "--emit-decls"];
        eval vec_push[G_hdrtmps, outf];
    } else {
        eval vec_push[G_tmps, outf];
    };
    eval vec_push[av, cat2["--sigil-target=", G_tname]];
    if[decls == 0] {
        eval vec_push[av, cat2["--sigil-prefix=", sp]];
    };
    eval vec_push[av, cat2["-I", dir_or_dot[importer]]];
    eval vec_push[av, "-o"];
    eval vec_push[av, outf];
    eval vec_push[av, cf];
    if[drv_run[av, "/dev/null", 1] != 0] {
        return 0;
    };
    if[decls == 0] {
        eval vec_push[G_icsigils, outf];
    };
    return outf;
}

declare func[dir_or_dot(p[ptr])] return[ptr] {
    expr[d] = path_dir[p];
    if[deref[d] == 0] {
        return ".";
    };
    return d;
}

// internc { C } (book 26.4.1): each block compiled by sigcc into more
// sigIL; its definitions, preprocessed, become declarations on the Sigma
// side (add_icdecl). 0, or 3 when a C compile fails.
declare func[drv_internc(prog[ptr], src[ptr])] return[int] {
    mut expr[i] = 0;
    mut expr[it] = qword[prog + NA];
    limit[][it != 0][] {
        if[qword[it] == N_RAWBLOCK && range_is[qword[qword[it + NA] + NA], qword[qword[it + NA] + NB], "internc"] == 1] {
            expr[stem] = cat3[G_outbase, ".ic", int_text[i]];
            expr[cf] = cat2[stem, ".c"];
            expr[cb] = buf_new[qword[it + NC] + 2];
            eval buf_mem[cb, qword[it + NB], qword[it + NC]];
            eval buf_byte[cb, 10];
            if[write_file[cf, cb] != 0] {
                eval diag_report[PH_CODEGEN, "C041", "Failed to open the output file for writing", 0 - 1, 0];
                return 3;
            };
            expr[sf] = cat2[stem, ".sigil"];
            expr[inf] = cat2[stem, ".decls"];
            eval vec_push[G_tmps, cf];
            eval vec_push[G_tmps, sf];
            eval vec_push[G_tmps, inf];
            expr[av] = vec_new[];
            eval vec_push[av, drv_tool["SIGCC", "build/sigcc"]];
            eval vec_push[av, cat2["--sigil-target=", G_tname]];
            eval vec_push[av, cat3["--sigil-prefix=ic", int_text[i], "."]];
            eval vec_push[av, cat2["-I", dir_or_dot[src]]];
            eval vec_push[av, "-S"];
            eval vec_push[av, "-o"];
            eval vec_push[av, sf];
            eval vec_push[av, cf];
            if[drv_run[av, 0, 0] != 0] {
                return 3;
            };
            expr[pv] = vec_new[];
            eval vec_push[pv, drv_tool["SIGCC", "build/sigcc"]];
            eval vec_push[pv, "--emit-decls"];
            eval vec_push[pv, cat2["--sigil-target=", G_tname]];
            eval vec_push[pv, cat2["-I", dir_or_dot[src]]];
            eval vec_push[pv, "-o"];
            eval vec_push[pv, inf];
            eval vec_push[pv, cf];
            if[drv_run[pv, 0, 0] != 0] {
                return 3;
            };
            eval add_icdecl[inf];
            eval vec_push[G_icsigils, sf];
            op set[i] += 1;
        };
        op set[it] = qword[it + NNEXT];
    };
    return 0;
}

// ── sigIL -> assembly -> binary ─────────────────────────────────────────

// a line of the sigIL that begins with w and contains c (or c = 0)
declare func[sig_has_line(b[ptr], w[ptr], c[ptr])] return[int] {
    expr[p] = buf_data[b];
    expr[n] = buf_len[b];
    expr[wl] = cstr_len[w];
    mut expr[i] = 0;
    limit[][i < n][] {
        mut expr[j] = i;
        limit[][j < n && deref[p + j] != 10][j += 1] { };
        if[j - i >= wl && mem_eq[p + i, wl, w, wl] == 1] {
            if[c == 0] {
                return 1;
            };
            expr[cl] = cstr_len[c];
            mut expr[k] = i;
            limit[][k + cl <= j][k += 1] {
                if[mem_eq[p + k, cl, c, cl] == 1] {
                    return 1;
                };
            };
        };
        op set[i] = j + 1;
    };
    return 0;
}

declare func[drv_cleanup()] return[void] {
    mut expr[i] = 0;
    limit[][i < vec_len[G_hdrtmps]][i += 1] {
        eval drv_unlink[vec_at[G_hdrtmps, i]];
    };
    if[G_keep == 0] {
        op set[i] = 0;
        limit[][i < vec_len[G_tmps]][i += 1] {
            eval drv_unlink[vec_at[G_tmps, i]];
        };
    };
}

declare func[drv_kind(k[ptr])] return[void] {
    if[G_kindf != 0] {
        eval write_text[G_kindf, k];
    };
}

// the program's sigIL in out -> the binary G_outbase (book 28.1 phase 7);
// 0, 3 when sigil fails, 4 when the link fails
declare func[drv_finish(out[ptr])] return[int] {
    expr[sigf] = cat2[G_outbase, ".sigil"];
    if[opt_on[OPT_LIBRARY] == 1 && G_forcelink == 0 && G_entry == 0 && sig_has_line[out, "pub func ", "@main("] == 0] {
        // a library target (book 24.5): checked; its sigIL is the artifact
        mut expr[art] = sigf;
        if[ends_with[G_outbase, ".sigil"] == 1] {
            op set[art] = G_outbase;
        };
        if[write_file[art, out] != 0] {
            eval diag_report[PH_CODEGEN, "C041", "Failed to open the output file for writing", 0 - 1, 0];
            return 1;
        };
        // the backend checks it too (its assembly is not kept)
        expr[lv] = vec_new[];
        eval vec_push[lv, drv_tool["SIGIL", "build/sigil"]];
        eval vec_push[lv, "-t"];
        eval vec_push[lv, drv_sigil_target[]];
        eval vec_push[lv, art];
        if[drv_run[lv, "/dev/null", 0] != 0] {
            eval drv_cleanup[];
            return 3;
        };
        eval drv_kind["lib"];
        eval drv_cleanup[];
        return 0;
    };
    if[write_file[sigf, out] != 0] {
        eval diag_report[PH_CODEGEN, "C041", "Failed to open the output file for writing", 0 - 1, 0];
        return 1;
    };
    expr[asmf] = cat2[G_outbase, ".s"];
    eval vec_push[G_tmps, sigf];
    eval vec_push[G_tmps, asmf];
    // raw @asm op bodies (book 15.8) travel as `# sigma-asm:` lines
    expr[extra] = buf_new[256];
    expr[p] = buf_data[out];
    expr[n] = buf_len[out];
    mut expr[i] = 0;
    limit[][i < n][] {
        mut expr[j] = i;
        limit[][j < n && deref[p + j] != 10][j += 1] { };
        if[j - i >= 13 && mem_eq[p + i, 13, "# sigma-asm: ", 13] == 1] {
            eval buf_mem[extra, p + i + 13, j - i - 13];
            eval buf_byte[extra, 10];
        };
        op set[i] = j + 1;
    };
    mut expr[libc] = G_libc;
    if[n > 19 && mem_eq[p, 19, "# sigma-link: libc\n", 19] == 1] {
        op set[libc] = 1;
    };
    if[vec_len[G_libs] > 0] {
        op set[libc] = 1;
    };
    expr[sv] = vec_new[];
    eval vec_push[sv, drv_tool["SIGIL", "build/sigil"]];
    eval vec_push[sv, "-t"];
    eval vec_push[sv, drv_sigil_target[]];
    if[G_opt != 0] {
        eval vec_push[sv, G_opt];
    };
    if[G_dbg == 1] {
        eval vec_push[sv, "-g"];
    };
    expr[ldv] = vec_new[];
    if[libc == 1] {
        // foreign "C" calls (book 26.8): the C library's startup calls main
    } elif[G_free == 1 && G_entry == 0] {
        // freestanding (book 24.7): no _start unless the target names an entry
        if[sig_has_line[out, "pub func ", "@main("] == 1] {
            eval vec_push[ldv, "-Wl,-e,main"];
        } else {
            eval vec_push[ldv, "-Wl,-e,0"];
        };
    } else {
        eval vec_push[sv, "-e"];
        if[G_entry != 0] {
            eval vec_push[sv, G_entry];
        } else {
            eval vec_push[sv, "main"];
        };
    };
    if[G_rtnone == 0] {
        eval vec_push[sv, drv_tool["SIGMA_RUNTIME", "runtime/sigma_rt.sigil"]];
    };
    eval vec_push[sv, sigf];
    op set[i] = 0;
    limit[][i < vec_len[G_icsigils]][i += 1] {
        eval vec_push[sv, vec_at[G_icsigils, i]];
    };
    if[drv_run[sv, asmf, 0] != 0] {
        eval drv_cleanup[];
        return 3;
    };
    if[G_prov != 0] {
        eval buf_cstr[extra, "\t.section .sigma.provenance,"];
        eval buf_byte[extra, 34];
        eval buf_byte[extra, 34];
        eval buf_cstr[extra, ",%progbits\n\t.ascii "];
        eval buf_byte[extra, 34];
        eval buf_cstr[extra, G_prov];
        eval buf_cstr[extra, "\\n"];
        eval buf_byte[extra, 34];
        eval buf_byte[extra, 10];
    };
    if[buf_len[extra] > 0 && drv_append[asmf, extra] != 0] {
        eval diag_report[PH_CODEGEN, "C041", "Failed to open the output file for writing", 0 - 1, 0];
        eval drv_cleanup[];
        return 1;
    };
    expr[cv] = vec_new[];
    eval vec_push[cv, drv_cc[]];
    eval vec_push[cv, "-static"];
    eval vec_push[cv, "-no-pie"]; // Alpine's gcc makes -static static-pie
    if[libc == 0] {
        eval vec_push[cv, "-nostdlib"];
    };
    eval vec_push[cv, asmf];
    eval vec_push[cv, "-o"];
    eval vec_push[cv, G_outbase];
    if[G_script != 0] {
        eval vec_push[cv, cat2["-Wl,-T,", G_script]];
    };
    op set[i] = 0;
    limit[][i < vec_len[G_secs]][i += 1] {
        eval vec_push[cv, cat2["-Wl,--section-start=", vec_at[G_secs, i]]];
    };
    op set[i] = 0;
    limit[][i < vec_len[ldv]][i += 1] {
        eval vec_push[cv, vec_at[ldv, i]];
    };
    op set[i] = 0;
    limit[][i < vec_len[G_libs]][i += 1] {
        eval vec_push[cv, cat2["-l", vec_at[G_libs, i]]];
    };
    if[libc == 1] {
        eval vec_push[cv, "-lm"];
    };
    if[drv_run[cv, 0, 0] != 0] {
        eval drv_cleanup[];
        return 4;
    };
    eval drv_kind["exe"];
    eval drv_cleanup[];
    return 0;
}

// ── separate compilation: one module's object, the program's link ───────
// (book 18.12; the order of drv_finish, split at the object files)

declare func[drv_target_name()] return[ptr] {
    return G_tname;
}

// the optimization level in force (-O, or SIGMA.toml's), or ""
declare func[drv_opt_flag()] return[ptr] {
    if[G_opt == 0] {
        return "";
    };
    return G_opt;
}

declare func[drv_force()] return[int] {
    return G_force;
}

// -j N: how many of the program's modules compile at once (book 28.3.1)
declare func[drv_jobs()] return[int] {
    return G_jobs;
}

// the exit status of the last child reaped
declare func[drv_wstatus()] return[int] {
    return G_wstatus;
}

// --build-target: this compile is one target of a build file (book 24.5)
declare func[drv_build_target()] return[int] {
    return G_bt;
}

// --entry SYM: the program's entry, so it needs no main
declare func[drv_entry()] return[ptr] {
    return G_entry;
}

// --link: the target calls link[], so it is a program even without main
declare func[drv_forcelink()] return[int] {
    return G_forcelink;
}

declare func[drv_verbose()] return[int] {
    return G_verbose;
}

declare func[drv_self()] return[ptr] {
    return G_self;
}

// the compiler, the backend and the runtime, for the module keys
declare func[drv_tools_id()] return[ptr] {
    expr[ti] = buf_new[256];
    eval buf_cstr[ti, stat_id[G_self]];
    eval buf_cstr[ti, stat_id[drv_tool["SIGIL", "build/sigil"]]];
    eval buf_cstr[ti, stat_id[drv_tool["SIGMA_RUNTIME", "runtime/sigma_rt.sigil"]]];
    return sha_buf[ti];
}

// does the root link the C library? (its own foreign calls, -l, --libc)
declare func[drv_wants_libc(out[ptr])] return[int] {
    if[G_libc == 1 || vec_len[G_libs] > 0] {
        return 1;
    };
    if[buf_len[out] > 19 && mem_eq[buf_data[out], 19, "# sigma-link: libc\n", 19] == 1] {
        return 1;
    };
    return 0;
}

// unit_assemble(sigIL, its file, base, root?) -> 0 or a failure code:
// base.s from the module's sigIL (the root's with the entry, the runtime
// and internc's sigIL) plus its raw @asm, then base.o
declare func[unit_assemble(out[ptr], sigf[ptr], fbase[ptr], isroot[int])] return[int] {
    expr[asmf] = cat2[fbase, ".s"];
    expr[extra] = buf_new[256];
    expr[p] = buf_data[out];
    expr[n] = buf_len[out];
    mut expr[i] = 0;
    limit[][i < n][] {
        mut expr[j] = i;
        limit[][j < n && deref[p + j] != 10][j += 1] { };
        if[j - i >= 13 && mem_eq[p + i, 13, "# sigma-asm: ", 13] == 1] {
            eval buf_mem[extra, p + i + 13, j - i - 13];
            eval buf_byte[extra, 10];
        };
        op set[i] = j + 1;
    };
    expr[sv] = vec_new[];
    eval vec_push[sv, drv_tool["SIGIL", "build/sigil"]];
    eval vec_push[sv, "-t"];
    eval vec_push[sv, drv_sigil_target[]];
    if[G_opt != 0] {
        eval vec_push[sv, G_opt];
    };
    if[G_dbg == 1] {
        eval vec_push[sv, "-g"];
    };
    if[isroot == 1] {
        if[drv_wants_libc[out] == 1] {
            // the C library's startup calls main
        } elif[G_free == 1 && G_entry == 0] {
            // freestanding: the link names the entry
        } else {
            eval vec_push[sv, "-e"];
            if[G_entry != 0] {
                eval vec_push[sv, G_entry];
            } else {
                eval vec_push[sv, "main"];
            };
        };
        if[G_rtnone == 0] {
            eval vec_push[sv, drv_tool["SIGMA_RUNTIME", "runtime/sigma_rt.sigil"]];
        };
    };
    eval vec_push[sv, sigf];
    if[isroot == 1] {
        op set[i] = 0;
        limit[][i < vec_len[G_icsigils]][i += 1] {
            eval vec_push[sv, vec_at[G_icsigils, i]];
        };
    };
    if[isroot == 1 && G_prov != 0] {
        eval buf_cstr[extra, "\t.section .sigma.provenance,"];
        eval buf_byte[extra, 34];
        eval buf_byte[extra, 34];
        eval buf_cstr[extra, ",%progbits\n\t.ascii "];
        eval buf_byte[extra, 34];
        eval buf_cstr[extra, G_prov];
        eval buf_cstr[extra, "\\n"];
        eval buf_byte[extra, 34];
        eval buf_byte[extra, 10];
    };
    expr[objf] = cat2[fbase, ".o"];
    expr[tmpo] = cat3[objf, ".tmp", int_text[fe_syscall[39, 0, 0, 0, 0, 0]]];
    // sigil's built-in assembler writes the object, -g DWARF/CFI included
    eval vec_push[sv, "--object"];
    eval vec_push[sv, "-o"];
    eval vec_push[sv, tmpo];
    if[buf_len[extra] > 0] {
        expr[extraf] = cat2[fbase, ".extra.s"];
        if[write_file[extraf, extra] != 0] {
            eval diag_report[PH_CODEGEN, "C041", "Failed to write appended assembly", 0 - 1, 0];
            return 1;
        };
        eval vec_push[sv, "--append-assembly"];
        eval vec_push[sv, extraf];
    };
    if[drv_run[sv, 0, 0] != 0] {
        return 3;
    };
    if[fe_syscall[SYS_RENAME, tmpo, objf, 0, 0, 0] != 0] {
        return 4;
    };
    return 0;
}

// unit_link(objects, the root's sigIL, output, libc?) -> 0 or 4
declare func[unit_link(objs[ptr], rsig[ptr], outbase[ptr], libc0[int])] return[int] {
    mut expr[libc] = libc0;
    if[rsig != 0 && drv_wants_libc[rsig] == 1] {
        op set[libc] = 1;
    };
    expr[cv] = vec_new[];
    eval vec_push[cv, drv_cc[]];
    eval vec_push[cv, "-static"];
    eval vec_push[cv, "-no-pie"]; // Alpine's gcc makes -static static-pie
    if[libc == 0] {
        eval vec_push[cv, "-nostdlib"];
    };
    mut expr[i] = 0;
    limit[][i < vec_len[objs]][i += 1] {
        eval vec_push[cv, vec_at[objs, i]];
    };
    eval vec_push[cv, "-o"];
    eval vec_push[cv, outbase];
    if[G_script != 0] {
        eval vec_push[cv, cat2["-Wl,-T,", G_script]];
    };
    op set[i] = 0;
    limit[][i < vec_len[G_secs]][i += 1] {
        eval vec_push[cv, cat2["-Wl,--section-start=", vec_at[G_secs, i]]];
    };
    if[libc == 0 && G_free == 1 && G_entry == 0] {
        if[rsig != 0 && sig_has_line[rsig, "pub func ", "@main("] == 1] {
            eval vec_push[cv, "-Wl,-e,main"];
        } else {
            eval vec_push[cv, "-Wl,-e,0"];
        };
    };
    op set[i] = 0;
    limit[][i < vec_len[G_libs]][i += 1] {
        eval vec_push[cv, cat2["-l", vec_at[G_libs, i]]];
    };
    if[libc == 1] {
        eval vec_push[cv, "-lm"];
    };
    if[drv_run[cv, 0, 0] != 0] {
        return 4;
    };
    eval drv_kind["exe"];
    return 0;
}

// ── --build: executing the plan (book 24.3-24.9) ────────────────────────
// target: [name, level, fields (vec of [key, value, value2]), record text,
//   deps (vec of target), pid, status, kind, selected, steps (vec, for a
//   command target)]

const[int][BT_SIZE] = 88;

// a command target's step (book 24.6.1)
const[int][ST_INDEX] = 0;
const[int][ST_ARGV] = 8;      // vec of C strings
const[int][ST_INS] = 16;      // input paths
const[int][ST_OUTS] = 24;     // output paths
const[int][ST_WAITS] = 32;    // the earlier steps writing its inputs
const[int][ST_PID] = 40;
const[int][ST_STATE] = 48;    // 0 waiting, 1 running, 2 done, 3 failed
const[int][ST_TARGET] = 56;
const[int][ST_KEY] = 64;
const[int][ST_TOOLS] = 72;    // the targets named in its command
const[int][ST_SIZE] = 80;

expr[G_bts] = 0;        // the plan's targets, dependencies first
expr[G_toolsid] = 0;

declare func[bt_find(name[ptr])] return[ptr] {
    mut expr[i] = 0;
    limit[][i < vec_len[G_bts]][i += 1] {
        expr[t] = vec_at[G_bts, i];
        if[cstr_eq[qword[t], name] == 1] {
            return t;
        };
    };
    return 0;
}

declare func[bt_field(t[ptr], key[ptr])] return[ptr] {
    expr[fs] = qword[t + 16];
    mut expr[i] = 0;
    limit[][i < vec_len[fs]][i += 1] {
        expr[f] = vec_at[fs, i];
        if[cstr_eq[qword[f], key] == 1] {
            return qword[f + 8];
        };
    };
    return 0;
}

// the plan text -> G_bts
declare func[plan_load(b[ptr])] return[void] {
    op set[G_bts] = vec_new[];
    expr[p] = buf_data[b];
    expr[n] = buf_len[b];
    mut expr[cur] = 0;
    mut expr[rec] = 0;
    mut expr[i] = 0;
    limit[][i < n][] {
        mut expr[j] = i;
        limit[][j < n && deref[p + j] != 10][j += 1] { };
        // up to three tab-separated fields
        expr[f] = fe_alloc[24];
        mut expr[s] = i;
        mut expr[fi] = 0;
        mut expr[k] = i;
        limit[][k <= j][k += 1] {
            if[k == j || (deref[p + k] == 9 && fi < 2)] {
                op set[qword[f + fi * 8]] = fe_cstr_of[p + s, k - s];
                op set[fi] += 1;
                op set[s] = k + 1;
            };
        };
        expr[key] = qword[f];
        if[cstr_eq[key, "target"] == 1] {
            op set[cur] = fe_alloc[BT_SIZE];
            op set[qword[cur]] = qword[f + 8];
            mut expr[lv] = 0;
            expr[ls] = qword[f + 16];
            mut expr[q] = 0;
            limit[][deref[ls + q] != 0][q += 1] {
                op set[lv] = lv * 10 + deref[ls + q] - 48;
            };
            op set[qword[cur + 8]] = lv;
            op set[qword[cur + 16]] = vec_new[];
            op set[qword[cur + 32]] = vec_new[];
            op set[rec] = buf_new[256];
            eval vec_push[G_bts, cur];
        } elif[cstr_eq[key, "end"] == 1 && cur != 0] {
            op set[qword[cur + 24]] = buf_cstr_copy[rec];
        } elif[cur != 0 && cstr_eq[key, "plan"] == 0] {
            eval vec_push[qword[cur + 16], f];
            eval buf_mem[rec, p + i, j - i];
            eval buf_byte[rec, 10];
        };
        op set[i] = j + 1;
    };
    // dependencies by name -> records (they precede their dependents)
    op set[i] = 0;
    limit[][i < vec_len[G_bts]][i += 1] {
        expr[t] = vec_at[G_bts, i];
        expr[fs] = qword[t + 16];
        mut expr[m] = 0;
        limit[][m < vec_len[fs]][m += 1] {
            expr[fd] = vec_at[fs, m];
            if[cstr_eq[qword[fd], "dep"] == 1] {
                eval vec_push[qword[t + 32], bt_find[qword[fd + 8]]];
            };
        };
        eval bt_steps_load[t];
    };
}

// a command target's step records from its plan fields, each waiting for
// the earlier steps that write its inputs
declare func[bt_steps_load(t[ptr])] return[void] {
    expr[steps] = vec_new[];
    op set[qword[t + 72]] = steps;
    expr[fs] = qword[t + 16];
    mut expr[cur] = 0;
    mut expr[i] = 0;
    limit[][i < vec_len[fs]][i += 1] {
        expr[f] = vec_at[fs, i];
        expr[key] = qword[f];
        expr[val] = qword[f + 8];
        if[cstr_eq[key, "step"] == 1] {
            op set[cur] = fe_alloc[ST_SIZE];
            op set[qword[cur + ST_INDEX]] = vec_len[steps];
            op set[qword[cur + ST_ARGV]] = vec_new[];
            op set[qword[cur + ST_INS]] = vec_new[];
            op set[qword[cur + ST_OUTS]] = vec_new[];
            op set[qword[cur + ST_WAITS]] = vec_new[];
            op set[qword[cur + ST_TOOLS]] = vec_new[];
            op set[qword[cur + ST_TARGET]] = t;
            eval vec_push[steps, cur];
        } elif[cur != 0 && cstr_eq[key, "arg"] == 1] {
            eval vec_push[qword[cur + ST_ARGV], val];
        } elif[cur != 0 && cstr_eq[key, "input"] == 1] {
            eval vec_push[qword[cur + ST_INS], val];
        } elif[cur != 0 && cstr_eq[key, "output"] == 1] {
            eval vec_push[qword[cur + ST_OUTS], val];
        } elif[cur != 0 && cstr_eq[key, "tool"] == 1] {
            eval vec_push[qword[cur + ST_TOOLS], val];
        };
    };
    op set[i] = 0;
    limit[][i < vec_len[steps]][i += 1] {
        expr[s] = vec_at[steps, i];
        expr[ins] = qword[s + ST_INS];
        mut expr[k] = 0;
        limit[][k < vec_len[ins]][k += 1] {
            mut expr[j] = 0;
            limit[][j < i][j += 1] {
                expr[e] = vec_at[steps, j];
                if[vec_has_str[qword[e + ST_OUTS], vec_at[ins, k]] == 1] {
                    eval vec_push[qword[s + ST_WAITS], e];
                };
            };
        };
    };
}

declare func[vec_has_str(v[ptr], s[ptr])] return[int] {
    mut expr[i] = 0;
    limit[][i < vec_len[v]][i += 1] {
        if[cstr_eq[vec_at[v, i], s] == 1] {
            return 1;
        };
    };
    return 0;
}

declare func[bt_select(t[ptr])] return[void] {
    if[qword[t + 64] == 1] {
        return;
    };
    op set[qword[t + 64]] = 1;
    mut expr[i] = 0;
    limit[][i < vec_len[qword[t + 32]]][i += 1] {
        eval bt_select[vec_at[qword[t + 32], i]];
    };
}

declare func[cache_path(t[ptr], ext[ptr])] return[ptr] {
    return cat3[".sigma-cache/", qword[t], ext];
}

// the target's cache key, or 0 when it cannot be cached (book 24.5)
declare func[bt_key(t[ptr])] return[ptr] {
    expr[b] = buf_new[1024];
    eval buf_cstr[b, qword[t + 24]];
    eval buf_cstr[b, "tools "];
    eval buf_cstr[b, G_toolsid];
    eval buf_byte[b, 10];
    expr[ds] = qword[t + 32];
    mut expr[i] = 0;
    limit[][i < vec_len[ds]][i += 1] {
        expr[d] = vec_at[ds, i];
        expr[dk] = read_text[cache_path[d, ".key"]];
        eval buf_cstr[b, "dep "];
        eval buf_cstr[b, qword[d]];
        eval buf_byte[b, 32];
        if[dk == 0] {
            return 0;
        };
        eval buf_cstr[b, dk];
        eval buf_byte[b, 10];
    };
    expr[df] = read_file[cache_path[t, ".deps"]];
    if[df != 0] {
        expr[p] = buf_data[df];
        expr[n] = buf_len[df];
        op set[i] = 0;
        limit[][i < n][] {
            mut expr[j] = i;
            limit[][j < n && deref[p + j] != 10][j += 1] { };
            expr[fp] = fe_cstr_of[p + i, j - i];
            if[cstr_eq[fp, "!nocache"] == 1] {
                return 0;
            };
            if[j > i] {
                eval buf_cstr[b, "file "];
                eval buf_cstr[b, fp];
                eval buf_byte[b, 32];
                expr[fb] = read_file[fp];
                if[fb == 0] {
                    eval buf_cstr[b, "missing"];
                } else {
                    eval buf_cstr[b, sha_buf[fb]];
                };
                eval buf_byte[b, 10];
            };
            op set[i] = j + 1;
        };
    };
    return sha_buf[b];
}

declare func[triple_of(a[ptr])] return[ptr] {
    if[cstr_eq[a, "arm64"] == 1] { return "aarch64-linux-gnu"; };
    if[cstr_eq[a, "rv64"] == 1] { return "riscv64-linux-gnu"; };
    return "x86_64-linux-gnu";
}

// the child compile of one target
declare func[bt_argv(t[ptr])] return[ptr] {
    expr[av] = vec_new[];
    eval vec_push[av, G_self];
    expr[fs] = qword[t + 16];
    mut expr[i] = 0;
    limit[][i < vec_len[fs]][i += 1] {
        expr[f] = vec_at[fs, i];
        if[cstr_eq[qword[f], "src"] == 1] {
            eval vec_push[av, qword[f + 8]];
        };
    };
    expr[arch] = bt_field[t, "arch"];
    eval vec_push[av, "-t"];
    eval vec_push[av, arch];
    eval vec_push[av, "-o"];
    eval vec_push[av, bt_field[t, "out"]];
    expr[md] = bt_field[t, "mode"];
    mut expr[fl] = "-O0";
    mut expr[dbg] = 1;
    if[cstr_eq[md, "release"] == 1] {
        op set[fl] = "-O2";
        op set[dbg] = 0;
    } elif[cstr_eq[md, "size"] == 1] {
        // sigil has no size level yet; -O1 is its smallest output
        op set[fl] = "-O1";
        op set[dbg] = 0;
    } elif[cstr_eq[md, "profile"] == 1] {
        op set[fl] = "-O2";
    };
    eval vec_push[av, fl];
    if[dbg == 1] {
        eval vec_push[av, "-g"];
    };
    eval vec_push[av, "--build-target"];
    if[drv_jobs[] > 0] {
        // the target's own modules compile with the same bound (book 28.3.1)
        eval vec_push[av, "-j"];
        eval vec_push[av, int_text[drv_jobs[]]];
    };
    eval vec_push[av, "--deps"];
    eval vec_push[av, cache_path[t, ".deps.new"]];
    eval vec_push[av, "--kind-file"];
    eval vec_push[av, cache_path[t, ".kind"]];
    expr[pv] = buf_new[128];
    eval buf_cstr[pv, "sigc build "];
    eval buf_cstr[pv, qword[t]];
    eval buf_cstr[pv, "; target "];
    eval buf_cstr[pv, triple_of[arch]];
    eval buf_cstr[pv, "; mode "];
    eval buf_cstr[pv, md];
    eval buf_cstr[pv, " ("];
    eval buf_cstr[pv, fl];
    if[dbg == 1] {
        eval buf_cstr[pv, " -g"];
    };
    eval buf_cstr[pv, "); tools "];
    eval buf_mem[pv, G_toolsid, 12];
    eval vec_push[av, "--provenance"];
    eval vec_push[av, buf_cstr_copy[pv]];
    op set[i] = 0;
    limit[][i < vec_len[fs]][i += 1] {
        expr[f] = vec_at[fs, i];
        expr[key] = qword[f];
        expr[val] = qword[f + 8];
        if[cstr_eq[key, "runtime"] == 1 && cstr_eq[val, "none"] == 1] {
            eval vec_push[av, "--runtime"];
            eval vec_push[av, "none"];
        } elif[cstr_eq[key, "freestanding"] == 1 && cstr_eq[val, "1"] == 1] {
            eval vec_push[av, "--freestanding"];
        } elif[cstr_eq[key, "entry"] == 1] {
            eval vec_push[av, "--entry"];
            eval vec_push[av, val];
        } elif[cstr_eq[key, "link"] == 1] {
            eval vec_push[av, "--link"];
        } elif[cstr_eq[key, "lib"] == 1] {
            eval vec_push[av, "-l"];
            eval vec_push[av, val];
        } elif[cstr_eq[key, "libc"] == 1] {
            eval vec_push[av, "--libc"];
        } elif[cstr_eq[key, "script"] == 1] {
            eval vec_push[av, "--script"];
            eval vec_push[av, val];
        } elif[cstr_eq[key, "section"] == 1] {
            eval vec_push[av, "--section"];
            eval vec_push[av, cat3[val, "=", qword[f + 16]]];
        } elif[cstr_eq[key, "incdir"] == 1] {
            eval vec_push[av, "-L"];
            eval vec_push[av, val];
        };
    };
    // a library dependency: its manifest (book 24.5)
    op set[G_blseen] = vec_new[];
    expr[ds] = qword[t + 32];
    op set[i] = 0;
    limit[][i < vec_len[ds]][i += 1] {
        eval bt_lib_argv[vec_at[ds, i], av];
    };
    return av;
}

// a library dependency, its manifest and its own library dependencies':
// its modules are read from their interfaces and linked from their
// objects, never compiled again, and their source directories stay
// resolvable (book 24.5)
expr[G_blseen] = 0;   // the manifests added so far

declare func[bt_lib_argv(d[ptr], av[ptr])] return[void] {
    expr[dk] = read_text[cache_path[d, ".kind"]];
    if[dk == 0 || cstr_eq[dk, "lib"] == 0] {
        return;
    };
    mut expr[k] = 0;
    limit[][k < vec_len[G_blseen]][k += 1] {
        if[vec_at[G_blseen, k] == d] {
            return;
        };
    };
    eval vec_push[G_blseen, d];
    expr[out] = bt_field[d, "out"];
    mut expr[mp] = cat2[out, ".lib"];
    if[ends_with[out, ".lib"] == 1] {
        op set[mp] = out;
    };
    eval vec_push[av, "--lib"];
    eval vec_push[av, mp];
    expr[dfs] = qword[d + 16];
    mut expr[m] = 0;
    limit[][m < vec_len[dfs]][m += 1] {
        expr[f] = vec_at[dfs, m];
        if[cstr_eq[qword[f], "src"] == 1] {
            eval vec_push[av, "-L"];
            eval vec_push[av, path_dir[qword[f + 8]]];
        } elif[cstr_eq[qword[f], "incdir"] == 1] {
            eval vec_push[av, "-L"];
            eval vec_push[av, qword[f + 8]];
        };
    };
    expr[dd] = qword[d + 32];
    op set[m] = 0;
    limit[][m < vec_len[dd]][m += 1] {
        eval bt_lib_argv[vec_at[dd, m], av];
    };
}

declare func[say(s[ptr])] return[void] {
    expr[b] = buf_new[128];
    eval buf_cstr[b, s];
    eval out_buf[1, b];
}

// a boot image (book 24.7): each part's loadable bytes, padded to a
// 512-byte sector, in order
declare func[bt_image(t[ptr])] return[int] {
    expr[img] = bt_field[t, "image"];
    expr[arch] = bt_field[t, "arch"];
    expr[objcopy] = drv_objcopy[arch];
    expr[all] = buf_new[4096];
    expr[fs] = qword[t + 16];
    mut expr[i] = 0;
    limit[][i < vec_len[fs]][i += 1] {
        expr[f] = vec_at[fs, i];
        if[cstr_eq[qword[f], "part"] == 1] {
            expr[pt] = bt_find[qword[f + 8]];
            expr[pk] = read_text[cache_path[pt, ".kind"]];
            if[pk == 0 || cstr_eq[pk, "exe"] == 0] {
                eval err_cstr["sigc: image part "];
                eval err_cstr[qword[pt]];
                eval err_cstr[" is not a linked program\n"];
                return 4;
            };
            expr[po] = bt_field[pt, "out"];
            expr[pb] = cat2[po, ".bin"];
            expr[av] = vec_new[];
            eval vec_push[av, objcopy];
            eval vec_push[av, "-O"];
            eval vec_push[av, "binary"];
            eval vec_push[av, po];
            eval vec_push[av, pb];
            if[drv_run[av, 0, 0] != 0] {
                return 4;
            };
            expr[bin] = read_file[pb];
            eval drv_unlink[pb];
            if[bin == 0] {
                return 4;
            };
            eval buf_mem[all, buf_data[bin], buf_len[bin]];
            limit[][buf_len[all] % 512 != 0][] {
                eval buf_byte[all, 0];
            };
        };
    };
    eval mkdir_parents[img];
    if[write_file[img, all] != 0] {
        return 4;
    };
    eval write_text[cache_path[t, ".kind"], "image"];
    eval say[cat3["  ", qword[t], cat3[": image ", rel_path[img], "\n"]]];
    return 0;
}

// a finished child: its log, then its result
declare func[bt_done(t[ptr], status[int])] return[int] {
    expr[log] = read_file[cache_path[t, ".log"]];
    if[log != 0] {
        eval out_buf[1, log];
    };
    if[status != 0] {
        expr[m] = buf_new[96];
        eval buf_cstr[m, "Build target '"];
        eval buf_cstr[m, qword[t]];
        eval buf_cstr[m, "' failed (exit "];
        eval buf_int[m, status];
        eval buf_cstr[m, ")"];
        eval diag_report[PH_DRIVER, "D048", buf_cstr_copy[m], 0 - 1, 0];
        return 1;
    };
    eval fe_syscall[SYS_RENAME, cache_path[t, ".deps.new"], cache_path[t, ".deps"], 0, 0, 0];
    expr[kind] = read_text[cache_path[t, ".kind"]];
    expr[b] = buf_new[128];
    eval buf_cstr[b, "  "];
    eval buf_cstr[b, qword[t]];
    expr[out] = bt_field[t, "out"];
    if[kind != 0 && cstr_eq[kind, "lib"] == 1] {
        // a library's artifact is its manifest (book 24.5)
        eval buf_cstr[b, ": library "];
        mut expr[art] = cat2[out, ".lib"];
        if[ends_with[out, ".lib"] == 1] {
            op set[art] = out;
        };
        eval buf_cstr[b, rel_path[art]];
    } else {
        eval buf_cstr[b, ": program "];
        eval buf_cstr[b, rel_path[out]];
    };
    eval buf_cstr[b, " ("];
    eval buf_cstr[b, triple_of[bt_field[t, "arch"]]];
    eval buf_cstr[b, ", "];
    eval buf_cstr[b, bt_field[t, "mode"]];
    eval buf_cstr[b, ")\n"];
    eval out_buf[1, b];
    expr[k] = bt_key[t];
    if[k != 0] {
        eval write_text[cache_path[t, ".key"], k];
    };
    return 0;
}

expr[G_running] = 0;    // children in flight: vec of targets
expr[G_srunning] = 0;   // and of steps

declare func[running_count()] return[int] {
    return vec_len[G_running] + vec_len[G_srunning];
}

// the entry of v whose pid (at +40) is pid, removed from v; 0 if none
declare func[take_pid(v[ptr], pid[int])] return[ptr] {
    mut expr[i] = 0;
    limit[][i < vec_len[v]][i += 1] {
        expr[x] = vec_at[v, i];
        if[qword[x + 40] == pid] {
            expr[last] = vec_len[v] - 1;
            op set[qword[qword[v] + i * 8]] = vec_at[v, last];
            op set[qword[v + 8]] = last;
            return x;
        };
    };
    return 0;
}

// reap one child (a target's compile or a step) -> 1 when it failed
declare func[bt_reap()] return[int] {
    expr[pid] = drv_wait[0 - 1];
    expr[t] = take_pid[G_running, pid];
    if[t != 0] {
        return bt_done[t, G_wstatus];
    };
    expr[s] = take_pid[G_srunning, pid];
    if[s != 0] {
        return st_done[s, G_wstatus];
    };
    return 0;
}

// ── command steps (book 24.6.1) ─────────────────────────────────────────

declare func[st_cache(s[ptr], ext[ptr])] return[ptr] {
    expr[b] = buf_new[96];
    eval buf_cstr[b, ".sigma-cache/step/"];
    eval buf_cstr[b, qword[qword[s + ST_TARGET]]];
    eval buf_byte[b, 47];
    eval buf_int[b, qword[s + ST_INDEX]];
    eval buf_cstr[b, ext];
    return buf_cstr_copy[b];
}

// the command line, for messages
declare func[st_line(s[ptr])] return[ptr] {
    expr[b] = buf_new[256];
    expr[av] = qword[s + ST_ARGV];
    mut expr[i] = 0;
    limit[][i < vec_len[av]][i += 1] {
        if[i > 0] {
            eval buf_byte[b, 32];
        };
        eval buf_cstr[b, rel_path[vec_at[av, i]]];
    };
    return buf_cstr_copy[b];
}

declare func[st_fail(code[ptr], s[ptr], what[ptr])] return[int] {
    expr[m] = buf_new[256];
    eval buf_cstr[m, "Build step of '"];
    eval buf_cstr[m, qword[qword[s + ST_TARGET]]];
    eval buf_cstr[m, "' "];
    eval buf_cstr[m, what];
    eval diag_report[PH_DRIVER, code, buf_cstr_copy[m], 0 - 1, 0];
    op set[qword[s + ST_STATE]] = 3;
    return 1;
}

// a file's contents hashed into b ("missing" when it cannot be read)
declare func[hash_file_into(b[ptr], p[ptr])] return[void] {
    expr[fb] = read_file[p];
    if[fb == 0] {
        eval buf_cstr[b, "missing"];
    } else {
        eval buf_cstr[b, sha_buf[fb]];
    };
    eval buf_byte[b, 10];
}

// start a step whose inputs are ready -> 1 when it failed. A step whose
// key (command, program, inputs, outputs) is unchanged and whose outputs
// all exist is done at once.
declare func[st_start(s[ptr])] return[int] {
    expr[av] = qword[s + ST_ARGV];
    expr[tools] = qword[s + ST_TOOLS];
    mut expr[i] = 0;
    limit[][i < vec_len[tools]][i += 1] {
        expr[tt] = bt_find[vec_at[tools, i]];
        expr[tk] = read_text[cache_path[tt, ".kind"]];
        if[tk == 0 || cstr_eq[tk, "exe"] == 0] {
            return st_fail["D048", s, cat3["cannot run '", vec_at[tools, i], "': it is not a linked program"]];
        };
    };
    expr[exe] = drv_which[vec_at[av, 0]];
    if[exe == 0 || path_exists[exe] == 0] {
        return st_fail["D048", s, cat3["cannot find the program '", vec_at[av, 0], "'"]];
    };
    expr[ins] = qword[s + ST_INS];
    expr[outs] = qword[s + ST_OUTS];
    expr[b] = buf_new[1024];
    eval buf_cstr[b, "step\n"];
    op set[i] = 0;
    limit[][i < vec_len[av]][i += 1] {
        eval buf_cstr[b, "arg "];
        eval buf_cstr[b, vec_at[av, i]];
        eval buf_byte[b, 10];
    };
    eval buf_cstr[b, "program "];
    eval hash_file_into[b, exe];
    op set[i] = 0;
    limit[][i < vec_len[ins]][i += 1] {
        expr[ip] = vec_at[ins, i];
        if[path_exists[ip] == 0] {
            return st_fail["D039", s, cat3["is missing its input ", rel_path[ip], ""]];
        };
        eval buf_cstr[b, "input "];
        eval buf_cstr[b, ip];
        eval buf_byte[b, 32];
        eval hash_file_into[b, ip];
    };
    mut expr[have] = 1;
    op set[i] = 0;
    limit[][i < vec_len[outs]][i += 1] {
        eval buf_cstr[b, "output "];
        eval buf_cstr[b, vec_at[outs, i]];
        eval buf_byte[b, 10];
        if[path_exists[vec_at[outs, i]] == 0] {
            op set[have] = 0;
        };
    };
    expr[k] = sha_buf[b];
    op set[qword[s + ST_KEY]] = k;
    expr[kp] = st_cache[s, ".key"];
    expr[old] = read_text[kp];
    if[G_force == 0 && have == 1 && old != 0 && cstr_eq[old, k] == 1] {
        op set[qword[s + ST_STATE]] = 2;
        return 0;
    };
    eval mkdir_parents[kp];
    eval drv_unlink[kp];
    op set[i] = 0;
    limit[][i < vec_len[outs]][i += 1] {
        eval mkdir_parents[vec_at[outs, i]];
    };
    eval say[cat3["  ", qword[qword[s + ST_TARGET]], cat3[": ", st_line[s], "\n"]]];
    expr[pid] = drv_spawn[av, st_cache[s, ".log"], 1];
    if[pid < 0] {
        return st_fail["D048", s, "could not start"];
    };
    op set[qword[s + ST_PID]] = pid;
    op set[qword[s + ST_STATE]] = 1;
    // the steps that ran, for the target's summary
    expr[owner] = qword[s + ST_TARGET];
    op set[qword[owner + 48]] = qword[owner + 48] + 1;
    eval vec_push[G_srunning, s];
    return 0;
}

// a finished step: its output, then its result -> 1 when it failed
declare func[st_done(s[ptr], status[int])] return[int] {
    expr[log] = read_file[st_cache[s, ".log"]];
    if[log != 0] {
        eval out_buf[1, log];
    };
    if[status != 0] {
        return st_fail["D048", s, cat3["failed (exit ", int_text[status], cat2["): ", st_line[s]]]];
    };
    expr[outs] = qword[s + ST_OUTS];
    mut expr[i] = 0;
    limit[][i < vec_len[outs]][i += 1] {
        if[path_exists[vec_at[outs, i]] == 0] {
            return st_fail["D050", s, cat3["did not write its output ", rel_path[vec_at[outs, i]], cat2[": ", st_line[s]]]];
        };
    };
    eval write_text[st_cache[s, ".key"], qword[s + ST_KEY]];
    op set[qword[s + ST_STATE]] = 2;
    return 0;
}

// 1 when every step s waits for is done, -1 when one of them failed
declare func[st_ready(s[ptr])] return[int] {
    expr[ws] = qword[s + ST_WAITS];
    mut expr[i] = 0;
    limit[][i < vec_len[ws]][i += 1] {
        expr[st] = qword[vec_at[ws, i] + ST_STATE];
        if[st == 3] {
            return 0 - 1;
        };
        if[st != 2] {
            return 0;
        };
    };
    return 1;
}

// run the steps of a level's command targets, up to jobs children at a time
// (counting the targets' compiles still running) -> 1 on any failure
declare func[steps_run(cts[ptr], jobs[int])] return[int] {
    mut expr[fail] = 0;
    limit[][][] {
        mut expr[progress] = 0;
        mut expr[i] = 0;
        limit[][i < vec_len[cts] && fail == 0][i += 1] {
            expr[steps] = qword[vec_at[cts, i] + 72];
            mut expr[j] = 0;
            limit[][j < vec_len[steps] && fail == 0 && running_count[] < jobs][j += 1] {
                expr[s] = vec_at[steps, j];
                if[qword[s + ST_STATE] == 0 && st_ready[s] == 1] {
                    op set[progress] = 1;
                    op set[fail] = fail | st_start[s];
                };
            };
        };
        if[running_count[] == 0] {
            if[progress == 0 || fail != 0] {
                break;
            };
        } elif[progress == 0 || running_count[] >= jobs || fail != 0] {
            op set[fail] = fail | bt_reap[];
        };
    };
    // a command target is done when all its steps are: its key combines theirs
    op set[i] = 0;
    limit[][i < vec_len[cts]][i += 1] {
        expr[t] = vec_at[cts, i];
        expr[steps2] = qword[t + 72];
        expr[kb] = buf_new[256];
        mut expr[ok] = 1;
        mut expr[j2] = 0;
        limit[][j2 < vec_len[steps2]][j2 += 1] {
            expr[s2] = vec_at[steps2, j2];
            if[qword[s2 + ST_STATE] != 2] {
                op set[ok] = 0;
            } else {
                eval buf_cstr[kb, qword[s2 + ST_KEY]];
                eval buf_byte[kb, 10];
            };
        };
        if[ok == 1] {
            eval write_text[cache_path[t, ".key"], sha_buf[kb]];
            eval write_text[cache_path[t, ".kind"], "command"];
            if[qword[t + 48] == 0] {
                eval say[cat3["  ", qword[t], ": up to date\n"]];
            };
        } else {
            op set[fail] = 1;
        };
    };
    return fail;
}

// the host's architecture: a child `uname -m` (under qemu-user this
// process would see the emulated one)
declare func[host_arch()] return[ptr] {
    expr[av] = vec_new[];
    eval vec_push[av, "uname"];
    eval vec_push[av, "-m"];
    eval fe_syscall[SYS_MKDIR, cat2[".sigma-cache", ""], 493, 0, 0, 0];
    expr[f] = ".sigma-cache/host";
    if[drv_run[av, f, 0] == 0] {
        expr[h] = read_text[f];
        if[h != 0] {
            if[cstr_eq[h, "arm64"] == 1] {
                return "aarch64";
            };
            if[cstr_eq[h, "x86_64"] == 1 || cstr_eq[h, "aarch64"] == 1 || cstr_eq[h, "riscv64"] == 1] {
                return h;
            };
        };
    };
    return "x86_64";
}

// the sigc target name for this machine (amd64, arm64 or rv64)
declare func[host_target()] return[ptr] {
    expr[h] = host_arch[];
    if[cstr_eq[h, "aarch64"] == 1] {
        return "arm64";
    };
    if[cstr_eq[h, "riscv64"] == 1] {
        return "rv64";
    };
    return "amd64";
}

declare func[cpu_count()] return[int] {
    expr[mask] = fe_alloc[128];
    expr[r] = fe_syscall[204, 0, 128, mask, 0, 0];
    if[r <= 0] {
        return 4;
    };
    mut expr[n] = 0;
    mut expr[i] = 0;
    limit[][i < r][i += 1] {
        mut expr[x] = deref[mask + i];
        limit[][x != 0][] {
            op set[n] += x & 1;
            op set[x] = x >> 1;
        };
    };
    if[n < 1] {
        return 1;
    };
    return n;
}

// sigc --build [file | dir]: change to the build file's directory -> the
// file's name there, or 0 (reported)
declare func[drv_build_file(arg[ptr])] return[ptr] {
    mut expr[bf] = arg;
    if[bf == 0] {
        op set[bf] = "build.sig";
    } elif[dir_exists[bf] == 1] {
        op set[bf] = cat2[bf, "/build.sig"];
    };
    expr[full] = path_abs[bf];
    if[path_exists[full] == 0] {
        eval err_cstr["sigc --build: no build file "];
        eval err_cstr[bf];
        eval err_cstr["\n"];
        return 0;
    };
    expr[dir] = path_dir[full];
    eval fe_syscall[SYS_CHDIR, dir, 0, 0, 0, 0];
    eval proj_reset_cwd[];
    eval fe_syscall[SYS_MKDIR, cat2[".sigma-cache", ""], 493, 0, 0, 0];
    return full + cstr_len[dir];
}

declare func[drv_host()] return[ptr] {
    return host_arch[];
}

// execute the plan G_plan for the targets named in want (all when empty)
declare func[drv_build_run(plan[ptr], want[ptr], bname[ptr])] return[int] {
    if[G_showplan == 1] {
        eval out_buf[1, plan];
        return 0;
    };
    eval write_file[".sigma-cache/plan", plan];
    eval plan_load[plan];
    mut expr[i] = 0;
    if[vec_len[want] == 0] {
        limit[][i < vec_len[G_bts]][i += 1] {
            op set[qword[vec_at[G_bts, i] + 64]] = 1;
        };
    } else {
        limit[][i < vec_len[want]][i += 1] {
            expr[t] = bt_find[vec_at[want, i]];
            if[t == 0] {
                eval err_cstr["sigc --build: no target "];
                eval err_cstr[vec_at[want, i]];
                eval err_cstr[" in "];
                eval err_cstr[bname];
                eval err_cstr["\n"];
                return 2;
            };
            eval bt_select[t];
        };
    };
    mut expr[jobs] = G_jobs;
    if[jobs < 1] {
        op set[jobs] = cpu_count[];
    };
    eval say[cat3["[build] ", bname, "\n"]];
    op set[G_running] = vec_new[];
    op set[G_srunning] = vec_new[];
    mut expr[maxl] = 0;
    op set[i] = 0;
    limit[][i < vec_len[G_bts]][i += 1] {
        if[qword[vec_at[G_bts, i] + 8] > maxl] {
            op set[maxl] = qword[vec_at[G_bts, i] + 8];
        };
    };
    mut expr[fail] = 0;
    mut expr[lv] = 1;
    limit[][lv <= maxl && fail == 0][lv += 1] {
        // the tools' identity, again at each level: a step of an earlier
        // level may have rebuilt the compiler itself (build.sig's sigc)
        op set[G_toolsid] = drv_tools_id[];
        // the level's command targets run their steps once its compiles
        // are started (book 24.6.1)
        expr[cts] = vec_new[];
        op set[i] = 0;
        limit[][i < vec_len[G_bts]][i += 1] {
            expr[t] = vec_at[G_bts, i];
            if[qword[t + 8] == lv && qword[t + 64] == 1 && vec_len[qword[t + 72]] > 0] {
                eval vec_push[cts, t];
            } elif[qword[t + 8] == lv && qword[t + 64] == 1] {
                expr[k] = bt_key[t];
                expr[old] = read_text[cache_path[t, ".key"]];
                if[G_force == 0 && k != 0 && old != 0 && cstr_eq[k, old] == 1 && path_exists[cache_path[t, ".kind"]] == 1] {
                    eval say[cat3["  ", qword[t], ": up to date\n"]];
                } else {
                    eval drv_unlink[cache_path[t, ".key"]];
                    if[bt_field[t, "image"] != 0] {
                        if[bt_image[t] != 0] {
                            eval diag_report[PH_DRIVER, "D048", cat3["Build target '", qword[t], "' failed"], 0 - 1, 0];
                            op set[fail] = 1;
                        } else {
                            expr[ik] = bt_key[t];
                            if[ik != 0] {
                                eval write_text[cache_path[t, ".key"], ik];
                            };
                        };
                    } else {
                        limit[][running_count[] >= jobs][] {
                            op set[fail] = fail | bt_reap[];
                        };
                        eval mkdir_parents[bt_field[t, "out"]];
                        expr[pid] = drv_spawn[bt_argv[t], cache_path[t, ".log"], 1];
                        if[pid < 0] {
                            op set[fail] = 1;
                        } else {
                            op set[qword[t + 40]] = pid;
                            eval vec_push[G_running, t];
                        };
                    };
                };
            };
        };
        if[vec_len[cts] > 0 && fail == 0] {
            op set[fail] = fail | steps_run[cts, jobs];
        };
        limit[][running_count[] > 0][] {
            op set[fail] = fail | bt_reap[];
        };
    };
    if[fail != 0] {
        return 1;
    };
    return 0;
}
