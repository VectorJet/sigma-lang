// compiler/production/tester.sig — the `sigc test` mode runs the frontend
// test programs themselves (book 22.7).
//
//   sigc test [dir] [names...] -j N --keep --targets t
//
// Each test sits in exactly one .sig file and states its expectations in
// comments at the top:
//
//   // expect-exit: 42         the process exit code (default 0)
//   // expect-out: hello       one line of expected stdout
//   // expect-out-raw: a\nb    stdout given with escapes, exact
//   // expect-error: S009      compilation must fail with this code
//   // targets: amd64          only these targets (repeatable targets in
//                              one line, comma separated)
//   // flags: -Z contract-off  extra sigc options
//   // expect-warn: W031       the compile output must contain this code
//   // stdin: text             a line of the program's input
//   // args: a b c             command-line arguments for the program,
//                              separated by blanks (no quoting)
//
// The runner compiles every (file, target) pair of the tests dir, runs
// the result under qemu with its stdin, and compares bytes, up to -j
// jobs at once (with -j 1 the serial order of the tool-runner this mode
// replaces). Artifacts land in build/test, wiped at startup unless
// --keep: per job an .exe, .cout, .cerr, .out, .rerr and .in file, plus
// a .res verdict the parent reports. The exit status is 1 when any job
// failed, otherwise 0.

declare op[tester_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text
};

// ── process state ───────────────────────────────────────────────────────

expr[G_tenvp] = 0;      // this process's environment (execve's third arg)
expr[G_copt] = 0;       // the -O level forwarded to every compile
expr[G_jp] = 0;         // per job: the test path and its target
expr[G_jt] = 0;
expr[G_jpid] = 0;       // per job: the running child's pid, 0 when reaped

// ── one test file's expectations (tst_parse fills them; one file at a
//    time per process) ───────────────────────────────────────────────────
expr[G_texit] = 0;      // expect-exit
expr[G_traw] = 0;       // an expect-out-raw line won the stdout
expr[G_tsraw] = 0;      // the out-raw bytes
expr[G_tslines] = 0;    // the expect-out line texts
expr[G_terro] = 0;      // expect-error's code, or 0 for none
expr[G_tflg] = 0;       // the flags' words
expr[G_tflgdone] = 0;   // a flags line seen (the first one wins)
expr[G_ttgts] = 0;      // the targets' names
expr[G_ttgtt] = 0;      // a targets line seen
expr[G_twrns] = 0;      // the expect-warn codes, in order
expr[G_tstin] = 0;      // the stdin: bytes
expr[G_targs] = 0;      // the args: words, as C strings

declare func[tst_usage()] return[int] {
    eval err_cstr["usage: sigc test [dir] [names...] [-j N] [--keep] [--targets amd64,arm64,rv64] [-O0|-O1|-O2]\n"];
    return 2;
}

// <root>/ of this tree: this executable is <root>/build/sigc
declare func[tst_root()] return[ptr] {
    expr[d] = path_dir[drv_self[]];
    return path_dir[fe_cstr_of[d, cstr_len[d] - 1]];
}

declare func[tst_blank(c[int])] return[int] {
    if[c == 32 || (c >= 9 && c <= 13)] {
        return 1;
    };
    return 0;
}

// python int(): the leading blanks and sign, then the digits
declare func[tst_int(s[ptr])] return[int] {
    mut expr[i] = 0;
    limit[][tst_blank[deref[s + i]] == 1][i += 1] { };
    mut expr[sgn] = 1;
    if[deref[s + i] == 45] {
        op set[sgn] = 0 - 1;
        op set[i] += 1;
    } elif[deref[s + i] == 43] {
        op set[i] += 1;
    };
    mut expr[v] = 0;
    limit[][deref[s + i] >= 48 && deref[s + i] <= 57][i += 1] {
        op set[v] = v * 10 + deref[s + i] - 48;
    };
    return sgn * v;
}

// a hex digit's value, negative when there is none
declare func[tst_hex(c[int])] return[int] {
    if[c >= 48 && c <= 57] {
        return c - 48;
    };
    if[c >= 97 && c <= 102] {
        return c - 87;
    };
    if[c >= 65 && c <= 70] {
        return c - 55;
    };
    return 0 - 1;
}

declare func[tst_hexchar(v[int])] return[int] {
    if[v < 10] {
        return v + 48;
    };
    return v + 87;
}

declare func[tst_hexpair(b[ptr], c[int])] return[void] {
    eval buf_cstr[b, "\\x"];
    eval buf_byte[b, tst_hexchar[c / 16]];
    eval buf_byte[b, tst_hexchar[c - c / 16 * 16]];
}

// the utf-8 bytes of one codepoint: ascii direct, the rest encoded
declare func[tst_emc(b[ptr], cp[int])] return[void] {
    if[cp < 128] {
        eval buf_byte[b, cp];
        return;
    };
    if[cp < 2048] {
        eval buf_byte[b, 192 + cp / 64];
        eval buf_byte[b, 128 + cp - cp / 64 * 64];
        return;
    };
    eval buf_byte[b, 224 + cp / 4096];
    eval buf_byte[b, 128 + cp / 64 - cp / 4096 * 64];
    eval buf_byte[b, 128 + cp - cp / 64 * 64];
}

// one comma piece of s, trimmed, none empty; appends to v
declare func[tst_split_commas(s[ptr], v[ptr])] return[void] {
    expr[len] = cstr_len[s];
    mut expr[i] = 0;
    limit[][i < len][i += 1] {
        mut expr[j] = i;
        limit[][j < len && deref[s + j] != 44][j += 1] { };
        mut expr[a] = i;
        limit[][a < j && tst_blank[deref[s + a]] == 1][a += 1] { };
        mut expr[b] = j;
        limit[][b > a && tst_blank[deref[s + b - 1]] == 1][b -= 1] { };
        if[b > a] {
            eval vec_push[v, fe_cstr_of[s + a, b - a]];
        };
        op set[i] = j;
    };
}

// whitespace-separated words of p-start..len; appends to v
declare func[tst_words(p[ptr], start[int], len[int], v[ptr])] return[void] {
    mut expr[i] = start;
    mut expr[st] = 0;
    limit[][i < len][i += 1] {
        if[tst_blank[deref[p + i]] == 0] {
            op set[st] = i;
            limit[][i < len && tst_blank[deref[p + i]] == 0][i += 1] { };
            eval vec_push[v, fe_cstr_of[p + st, i - st]];
            op set[i] -= 1;    // the loop's own step skips the blank
        };
    };
}

// python `n in t`: one of names' texts appears in s
declare func[tst_filter(names[ptr], s[ptr])] return[int] {
    expr[nn] = vec_len[names];
    if[nn == 0] {
        return 1;
    };
    mut expr[i] = 0;
    limit[][i < nn][i += 1] {
        if[contains[s, vec_at[names, i]] == 1] {
            return 1;
        };
    };
    return 0;
}

// s is one of v's texts
declare func[tst_inlist(s[ptr], v[ptr])] return[int] {
    mut expr[i] = 0;
    limit[][i < vec_len[v]][i += 1] {
        if[cstr_eq[s, vec_at[v, i]] == 1] {
            return 1;
        };
    };
    return 0;
}

// a path's bare name without .sig
declare func[tst_base(p[ptr])] return[ptr] {
    expr[n] = cstr_len[p];
    mut expr[s] = n;
    limit[][s > 0 && deref[p + s - 1] != 47][s -= 1] { };
    mut expr[e] = n - 4;
    if[e < s] {
        op set[e] = s;
    };
    return fe_cstr_of[p + s, e - s];
}

// a path's bare name with the .sig, as the tool prints FAIL lines
declare func[tst_fname(p[ptr])] return[ptr] {
    expr[n] = cstr_len[p];
    mut expr[s] = n;
    limit[][s > 0 && deref[p + s - 1] != 47][s -= 1] { };
    return fe_cstr_of[p + s, n - s];
}

// dir + / + name (dir taken with or without its trailing slash)
declare func[tst_join(dir[ptr], name[ptr])] return[ptr] {
    expr[n] = cstr_len[dir];
    if[n > 0 && deref[dir + n - 1] == 47] {
        return cat2[dir, name];
    };
    return cat3[dir, "/", name];
}

// a file's bytes as a buffer, empty when the file is missing
declare func[tst_file(path[ptr])] return[ptr] {
    expr[b] = read_file[path];
    if[b == 0] {
        return buf_new[16];
    };
    return b;
}

// byte-exact buffers
declare func[tst_beq(a[ptr], b[ptr])] return[int] {
    return mem_eq[buf_data[a], buf_len[a], buf_data[b], buf_len[b]];
}

// ── reading a test's annotations ────────────────────────────────────────

// the keyword s at p+i; klen bytes, within this line
declare func[tst_key(p[ptr], i[int], len[int], s[ptr], klen[int])] return[int] {
    if[i + klen > len] {
        return 0;
    };
    return mem_eq[p + i, klen, s, klen];
}

// python's \s? after a keyword's colon: the value starts after one blank
declare func[tst_val(p[ptr], i[int], klen[int])] return[int] {
    mut expr[v] = i + klen;
    if[tst_blank[deref[p + v]] == 1] {
        op set[v] += 1;
    };
    return v;
}

// the escapes of `expect-out-raw:` — python decodes the line's own bytes
// via unicode_escape: escapes give their codepoint, lone non-ascii bytes
// come out as latin-1 ones; the result is the utf-8 of that text
declare func[tst_unescape(p[ptr], len[int], b[ptr])] return[void] {
    mut expr[i] = 0;
    limit[][i < len][i += 1] {
        expr[c] = deref[p + i];
        if[c != 92] {
            eval tst_emc[b, c];
        } else {
            op set[i] += 1;
            if[i >= len] {
                eval buf_byte[b, 92];    // a trailing lone backslash
                return;
            };
            expr[k] = deref[p + i];
            if[k == 97] {
                eval buf_byte[b, 7];     // \a
            } elif[k == 98] {
                eval buf_byte[b, 8];     // \b
            } elif[k == 102] {
                eval buf_byte[b, 12];    // \f
            } elif[k == 110] {
                eval buf_byte[b, 10];    // \n
            } elif[k == 114] {
                eval buf_byte[b, 13];    // \r
            } elif[k == 116] {
                eval buf_byte[b, 9];     // \t
            } elif[k == 118] {
                eval buf_byte[b, 11];    // \v
            } elif[k == 39] {
                eval buf_byte[b, 39];    // \'
            } elif[k == 34] {
                eval buf_byte[b, 34];    // \"
            } elif[k == 92] {
                eval buf_byte[b, 92];    // \\
            } elif[k == 120] {
                // \xHH: exactly two hex digits (a bad source would have
                // hung the tool this mode replaces; ours keeps the bytes)
                if[i + 2 < len && tst_hex[deref[p + i + 1]] >= 0 && tst_hex[deref[p + i + 2]] >= 0] {
                    expr[hv] = tst_hex[deref[p + i + 1]] * 16 + tst_hex[deref[p + i + 2]];
                    eval tst_emc[b, hv];
                    op set[i] += 2;
                } else {
                    eval buf_byte[b, 92];
                    eval buf_byte[b, 120];
                };
            } elif[k >= 48 && k <= 55] {
                // octal: up to three digits, none past o377
                mut expr[v] = k - 48;
                mut expr[dn] = 0;
                limit[][dn < 2 && i + 1 < len && deref[p + i + 1] >= 48 && deref[p + i + 1] <= 55 && v * 8 + deref[p + i + 1] - 48 <= 255][dn += 1] {
                    op set[v] = v * 8 + deref[p + i + 1] - 48;
                    op set[i] += 1;
                };
                eval tst_emc[b, v];
            } else {
                eval buf_byte[b, 92];    // an unknown escape keeps the backslash
                eval tst_emc[b, k];
            };
        };
    };
}

// one source line's annotations. A `stdin:` prefix matches as-is at the
// very start of the line; the rest needs blanks, `//`, blanks, a key:
//   expect-(exit|out|out-raw|error):, with one optional blank after the
//   colon and the rest of the line as the value
declare func[tst_line(p[ptr], len[int])] return[void] {
    if[len >= 10 && mem_eq[p, 10, "// stdin: ", 10] == 1] {
        eval buf_mem[G_tstin, p + 10, len - 10];
        eval buf_byte[G_tstin, 10];
        return;
    };
    if[len >= 9 && mem_eq[p, 9, "// args: ", 9] == 1] {
        // blank-separated words, each kept as a C string
        mut expr[ai] = 9;
        limit[][ai < len][] {
            limit[][ai < len && tst_blank[deref[p + ai]] == 1][ai += 1] { };
            expr[aw] = ai;
            limit[][ai < len && tst_blank[deref[p + ai]] == 0][ai += 1] { };
            if[ai > aw] {
                eval vec_push[G_targs, fe_cstr_of[p + aw, ai - aw]];
            };
        };
        return;
    };
    mut expr[i] = 0;
    limit[][i < len && tst_blank[deref[p + i]] == 1][i += 1] { };
    if[i + 1 >= len || deref[p + i] != 47 || deref[p + i + 1] != 47] {
        return;
    };
    op set[i] += 2;
    limit[][i < len && tst_blank[deref[p + i]] == 1][i += 1] { };
    if[tst_key[p, i, len, "expect-out-raw:", 15] == 1] {
        op set[G_traw] = 1;
        op set[G_tsraw] = buf_new[32];
        expr[vs] = tst_val[p, i, 15];
        eval tst_unescape[p + vs, len - vs, G_tsraw];
    } elif[tst_key[p, i, len, "expect-exit:", 12] == 1] {
        op set[G_texit] = tst_int[p + i + 12];
    } elif[tst_key[p, i, len, "expect-out:", 11] == 1] {
        expr[vs] = tst_val[p, i, 11];
        eval vec_push[G_tslines, fe_cstr_of[p + vs, len - vs]];
    } elif[tst_key[p, i, len, "expect-error:", 13] == 1] {
        expr[vs] = tst_val[p, i, 13];
        mut expr[a] = vs;
        limit[][a < len && tst_blank[deref[p + a]] == 1][a += 1] { };
        mut expr[b] = len;
        limit[][b > a && tst_blank[deref[p + b - 1]] == 1][b -= 1] { };
        if[b > a] {
            op set[G_terro] = fe_cstr_of[p + a, b - a];
        };
    } elif[tst_key[p, i, len, "expect-warn:", 12] == 1] {
        // skip the blanks, then take the first non-blank word
        mut expr[a] = i + 12;
        limit[][a < len && tst_blank[deref[p + a]] == 1][a += 1] { };
        mut expr[b] = a;
        limit[][b < len && tst_blank[deref[p + b]] == 0][b += 1] { };
        if[b > a] {
            eval vec_push[G_twrns, fe_cstr_of[p + a, b - a]];
        };
    } elif[tst_key[p, i, len, "flags:", 6] == 1] {
        if[G_tflgdone == 0] {
            op set[G_tflgdone] = 1;
            mut expr[a] = i + 6;
            limit[][a < len && tst_blank[deref[p + a]] == 1][a += 1] { };
            eval tst_words[p, a, len, G_tflg];
        };
    } elif[tst_key[p, i, len, "targets:", 8] == 1] {
        if[G_ttgtt == 0] {
            op set[G_ttgtt] = 1;
            op set[G_ttgts] = vec_new[];
            mut expr[a] = i + 8;
            limit[][a < len && tst_blank[deref[p + a]] == 1][a += 1] { };
            eval tst_split_commas[fe_cstr_of[p + a, len - a], G_ttgts];
        };
    };
}

// tst_parse(path) -> 0, or -1 when the file is gone: the per-file state,
// reset, then every line of the file
declare func[tst_parse(path[ptr])] return[int] {
    op set[G_texit] = 0;
    op set[G_traw] = 0;
    op set[G_tsraw] = 0;
    op set[G_tslines] = vec_new[];
    op set[G_terro] = 0;
    op set[G_tflg] = vec_new[];
    op set[G_tflgdone] = 0;
    op set[G_ttgts] = 0;
    op set[G_ttgtt] = 0;
    op set[G_twrns] = vec_new[];
    op set[G_tstin] = buf_new[16];
    op set[G_targs] = vec_new[];
    expr[src] = read_file[path];
    if[src == 0] {
        return 0 - 1;
    };
    expr[d] = buf_data[src];
    mut expr[n] = buf_len[src];
    if[n > 0 && deref[d + n - 1] == 10] {
        op set[n] -= 1;    // an unterminated last line reads the same
    };
    mut expr[i] = 0;
    limit[][i < n][i += 1] {
        mut expr[j] = i;
        limit[][j < n && deref[d + j] != 10][j += 1] { };
        mut expr[e] = j;
        if[e > i && deref[d + e - 1] == 13] {
            op set[e] -= 1;    // (the repo's files end in plain newlines)
        };
        eval tst_line[d + i, e - i];
        op set[i] = j;
    };
    return 0;
}

// the expected stdout bytes, or 0 for none: python joins the `expect-out`
// lines with newlines and ends in one; an out-raw wins over any of them
declare func[tst_expect_out()] return[ptr] {
    if[G_traw == 1] {
        return G_tsraw;
    };
    if[vec_len[G_tslines] == 0] {
        return 0;
    };
    expr[b] = buf_new[64];
    mut expr[i] = 0;
    limit[][i < vec_len[G_tslines]][i += 1] {
        expr[s] = vec_at[G_tslines, i];
        eval buf_mem[b, s, cstr_len[s]];
        eval buf_byte[b, 10];
    };
    return b;
}

// ── messages, with the old tool-runner's wording ────────────────────────

// the joined first maxn lines of a stripped text, with " | " between
declare func[tst_first_lines(b[ptr], p[ptr], n[int], maxn[int])] return[void] {
    mut expr[a] = 0;
    limit[][a < n && tst_blank[deref[p + a]] == 1][a += 1] { };
    mut expr[e] = n;
    limit[][e > a && tst_blank[deref[p + e - 1]] == 1][e -= 1] { };
    mut expr[sep] = 0;
    mut expr[k] = 0;
    mut expr[i] = a;
    limit[][k < maxn && i <= e][] {
        mut expr[j] = i;
        limit[][j < e && deref[p + j] != 10 && deref[p + j] != 13][j += 1] { };
        mut expr[je] = j + 1;
        if[j < e && deref[p + j] == 13 && j + 1 < e && deref[p + j + 1] == 10] {
            op set[je] = j + 2;
        };
        if[sep == 1] {
            eval buf_cstr[b, " | "];
        };
        eval buf_mem[b, p + i, j - i];
        op set[sep] = 1;
        op set[k] += 1;
        op set[i] = je;
    };
}

// python repr() of a byte range: ascii text as itself (the quote, the
// slash, and the named escapes), the controls as \xHH; a non-ascii byte
// shows as its own value, not utf-8's two
declare func[tst_repr(b[ptr], p[ptr], n[int])] return[void] {
    eval buf_byte[b, 39];
    mut expr[i] = 0;
    limit[][i < n][i += 1] {
        expr[c] = deref[p + i];
        if[c == 10] {
            eval buf_cstr[b, "\\n"];
        } elif[c == 9] {
            eval buf_cstr[b, "\\t"];
        } elif[c == 13] {
            eval buf_cstr[b, "\\r"];
        } elif[c == 92] {
            eval buf_cstr[b, "\\\\"];
        } elif[c == 39] {
            eval buf_cstr[b, "\\'"];
        } elif[c >= 32 && c < 127] {
            eval buf_byte[b, c];
        } else {
            eval tst_hexpair[b, c];
        };
    };
    eval buf_byte[b, 39];
}

// ── the runner ──────────────────────────────────────────────────────────

// amd64 -> qemu-x86_64 and so on; 0 for an unknown target
declare func[tst_qname(tgt[ptr])] return[ptr] {
    if[cstr_eq[tgt, "amd64"] == 1] {
        return "qemu-x86_64";
    };
    if[cstr_eq[tgt, "arm64"] == 1] {
        return "qemu-aarch64";
    };
    if[cstr_eq[tgt, "rv64"] == 1] {
        return "qemu-riscv64";
    };
    return 0;
}

// fork, redirect the grandchild's streams, close the other descriptors,
// arm the run timeout, then exec. The child never comes back; -1 when
// the fork fails. workdir chdirs the child before the exec (0 keeps
// this process's own directory, as the frontend mode always did) — the
// steps engine runs every step inside its case's scratch copy.
declare func[tst_spawn(workdir[ptr], inf[ptr], outf[ptr], errf[ptr], av[ptr], alrm[int])] return[int] {
    expr[n] = vec_len[av];
    expr[arr] = fe_alloc[(n + 1) * 8];
    mut expr[i] = 0;
    limit[][i < n][i += 1] {
        op set[qword[arr + i * 8]] = vec_at[av, i];
    };
    op set[qword[arr + n * 8]] = 0;
    expr[pid] = fe_syscall[57, 0, 0, 0, 0, 0];   // fork
    if[pid == 0] {
        if[inf != 0] {
            expr[fd] = fe_syscall[2, inf, 0, 0, 0, 0];
            if[fd >= 0] {
                eval fe_syscall[33, fd, 0, 0, 0, 0];   // dup2 -> 0
                eval fe_syscall[3, fd, 0, 0, 0, 0];
            } else {
                eval fe_exit[127];
            };
        };
        if[outf != 0] {
            expr[fd] = fe_syscall[2, outf, 577, 420, 0, 0];   // O_WRONLY|CREAT|TRUNC
            if[fd >= 0] {
                eval fe_syscall[33, fd, 1, 0, 0, 0];
                eval fe_syscall[3, fd, 0, 0, 0, 0];
            };
        };
        if[errf != 0] {
            expr[fd] = fe_syscall[2, errf, 577, 420, 0, 0];
            if[fd >= 0] {
                eval fe_syscall[33, fd, 2, 0, 0, 0];
                eval fe_syscall[3, fd, 0, 0, 0, 0];
            };
        };
        // close_fds: like the tool runner, everything past the standard streams
        mut expr[k] = 3;
        limit[][k < 1024][k += 1] {
            eval fe_syscall[3, k, 0, 0, 0, 0];
        };
        if[workdir != 0] {
            // the stream files are the parent's cwd's paths, so after them
            eval fe_syscall[80, workdir, 0, 0, 0, 0];   // chdir
        };
        if[alrm > 0] {
            eval fe_syscall[37, 60, 0, 0, 0, 0];   // alarm: the run's minute
        };
        expr[exe] = drv_which[qword[arr]];
        if[exe == 0] {
            eval err_cstr["sigc: cannot find "];
            eval err_cstr[qword[arr]];
            eval err_cstr["\n"];
            eval fe_exit[127];
        };
        eval fe_syscall[59, exe, arr, G_tenvp, 0, 0];   // execve
        eval err_cstr["sigc: cannot run "];
        eval err_cstr[exe];
        eval err_cstr["\n"];
        eval fe_exit[127];
    };
    return pid;
}

// the verdict line's prefix of one job: FAIL name [target]:
declare func[tst_verdict(b[ptr], idx[int])] return[void] {
    expr[path] = qword[G_jp + idx * 8];
    expr[tgt] = qword[G_jt + idx * 8];
    eval buf_cstr[b, "FAIL "];
    eval buf_cstr[b, tst_fname[path]];
    eval buf_cstr[b, " ["];
    eval buf_cstr[b, tgt];
    eval buf_cstr[b, "]: "];
}

// the job's verdict file: the whole FAIL line, or empty when it passed
declare func[tst_write_verdict(resp[ptr], msg[ptr], idx[int])] return[void] {
    expr[rb] = buf_new[192];
    if[buf_len[msg] > 0] {
        eval tst_verdict[rb, idx];
        eval buf_mem[rb, buf_data[msg], buf_len[msg]];
    };
    eval write_file[resp, rb];
}

// this child's one job: the compile, then the run and its comparisons.
// Every failure lands in the message buffer, whose emptiness means pass
declare func[tst_run_job(idx[int])] return[void] {
    expr[path] = qword[G_jp + idx * 8];
    expr[tgt] = qword[G_jt + idx * 8];
    expr[stem] = cat3["build/test/j", int_text[idx], "."];
    expr[exep] = cat2[stem, "exe"];
    expr[iop] = cat2[stem, "in"];
    expr[outp] = cat2[stem, "out"];
    expr[rsp] = cat2[stem, "rerr"];
    expr[cpp] = cat2[stem, "cout"];
    expr[cep] = cat2[stem, "cerr"];
    expr[resp] = cat2[stem, "res"];
    expr[msg] = buf_new[192];

    // the annotations
    if[tst_parse[path] == 0 - 1] {
        eval buf_cstr[msg, "cannot read the test file"];
        eval tst_write_verdict[resp, msg, idx];
        return;
    };

    // the compile: sigc path -t tgt -o exe, then -O, then the flags line
    expr[cv] = vec_new[];
    eval vec_push[cv, drv_self[]];
    eval vec_push[cv, path];
    eval vec_push[cv, "-t"];
    eval vec_push[cv, tgt];
    eval vec_push[cv, "-o"];
    eval vec_push[cv, exep];
    if[G_copt != 0] {
        eval vec_push[cv, G_copt];
    };
    mut expr[fi] = 0;
    limit[][fi < vec_len[G_tflg]][fi += 1] {
        eval vec_push[cv, vec_at[G_tflg, fi]];
    };
    // the compile's stdout is caught like the tool's, and never looked at
    // one compile per target at a time: the module cache receives
    // non-atomic writes (the .s in unit_assemble, .sigma-cache/host) and
    // the tool-runner ran serially, so mirror that. Targets have separate
    // cache dirs, so different targets still compile in parallel
    expr[clp] = cat3["build/test/clk.", tgt, ""];
    eval tst_lock_take[clp];
    expr[cpid] = tst_spawn[0, 0, cpp, cep, cv, 0];
    mut expr[cfail] = 0;
    mut expr[crc] = 0;
    mut expr[ce] = 0;
    if[cpid < 0] {
        eval buf_cstr[msg, "the compile did not start"];
        op set[cfail] = 1;
    } else {
        eval drv_wait[cpid];
        op set[crc] = drv_wstatus[];
        op set[ce] = tst_file[cep];
    };
    eval tst_lock_put[clp];
    if[cfail == 1] {
        eval tst_write_verdict[resp, msg, idx];
        return;
    };

    // the warning codes come first, every one of them
    mut expr[wi] = 0;
    limit[][wi < vec_len[G_twrns] && buf_len[msg] == 0][wi += 1] {
        expr[w] = vec_at[G_twrns, wi];
        if[contains[buf_data[ce], cat3["[", w, "]"]] == 0] {
            eval buf_cstr[msg, "expected warning "];
            eval buf_cstr[msg, w];
            eval buf_cstr[msg, ", got: "];
            eval tst_first_lines[msg, buf_data[ce], buf_len[ce], 2];
        };
    };

    // an expected error: done=1 skips the run entirely, like python's
    // early return
    mut expr[done] = 0;
    if[buf_len[msg] == 0 && G_terro != 0] {
        if[crc == 0] {
            eval buf_cstr[msg, "compiled, but "];
            eval buf_cstr[msg, G_terro];
            eval buf_cstr[msg, " was expected"];
        } elif[contains[buf_data[ce], cat3["[", G_terro, "]"]] == 0] {
            eval buf_cstr[msg, "expected "];
            eval buf_cstr[msg, G_terro];
            eval buf_cstr[msg, ", got: "];
            eval tst_first_lines[msg, buf_data[ce], buf_len[ce], 2];
        } else {
            op set[done] = 1;
        };
    };

    // a clean compile was expected yet failed
    if[buf_len[msg] == 0 && done == 0 && crc != 0] {
        eval buf_cstr[msg, "compile failed: "];
        eval tst_first_lines[msg, buf_data[ce], buf_len[ce], 3];
    };

    // the run: the program under qemu with its stdin, out and rerr files
    if[buf_len[msg] == 0 && done == 0] {
        expr[qn] = tst_qname[tgt];
        if[qn == 0] {
            eval buf_cstr[msg, "unknown target "];
            eval buf_cstr[msg, tgt];
        } else {
            expr[exe2] = drv_which[qn];
            if[exe2 == 0] {
                eval buf_cstr[msg, "cannot run "];
                eval buf_cstr[msg, qn];
            } else {
                eval write_file[iop, G_tstin];
                expr[rv] = vec_new[];
                eval vec_push[rv, exe2];
                eval vec_push[rv, exep];
                mut expr[aj] = 0;
                limit[][aj < vec_len[G_targs]][aj += 1] {
                    eval vec_push[rv, vec_at[G_targs, aj]];
                };
                // one run at a time, like the old tool-runner: a test's
                // own temporary state must never meet itself across the
                // concurrent target jobs
                expr[rlp] = cat2["build/test/runlock", ""];
                eval tst_lock_take[rlp];
                expr[rpid] = tst_spawn[0, iop, outp, rsp, rv, 1];
                if[rpid < 0] {
                    eval buf_cstr[msg, "the run did not start"];
                } else {
                    eval drv_wait[rpid];
                    expr[rc] = drv_wstatus[];
                    if[rc != G_texit] {
                        expr[reb] = tst_file[rsp];
                        mut expr[rn] = buf_len[reb];
                        if[rn > 120] {
                            op set[rn] = 120;
                        };
                        eval buf_cstr[msg, "exit "];
                        eval buf_int[msg, rc];
                        eval buf_cstr[msg, ", expected "];
                        eval buf_int[msg, G_texit];
                        eval buf_cstr[msg, " (stderr: "];
                        eval tst_repr[msg, buf_data[reb], rn];
                        eval buf_cstr[msg, ")"];
                    } else {
                        // the exact stdout
                        expr[ob] = tst_expect_out[];
                        if[ob != 0] {
                            expr[gb] = tst_file[outp];
                            if[tst_beq[gb, ob] == 0] {
                                // both reprs, curbed like the tool's text
                                mut expr[gn] = buf_len[gb];
                                if[gn > 4096] {
                                    op set[gn] = 4096;
                                };
                                mut expr[en] = buf_len[ob];
                                if[en > 4096] {
                                    op set[en] = 4096;
                                };
                                eval buf_cstr[msg, "stdout "];
                                eval tst_repr[msg, buf_data[gb], gn];
                                eval buf_cstr[msg, ", expected "];
                                eval tst_repr[msg, buf_data[ob], en];
                            };
                        };
                    };
                };
                eval tst_lock_put[rlp];   // both the fail and the normal way
            };
        };
    };
    eval tst_write_verdict[resp, msg, idx];
}

// ── the tests dir ───────────────────────────────────────────────────────

// one dirent's name may go: a file, not a dotfile, ending in .sig
declare func[tst_dirname_ok(nm[ptr])] return[int] {
    expr[n] = cstr_len[nm];
    if[n < 5 || deref[nm] == 46] {
        return 0;
    };
    if[mem_eq[nm + n - 4, 4, ".sig", 4] == 1] {
        return 1;
    };
    return 0;
}

// the .sig files of dir, name by name (nothing recursive), appended to v
declare func[tst_scan(dir[ptr], v[ptr])] return[void] {
    expr[fd] = fe_syscall[2, dir, 65536, 0, 0, 0];   // O_DIRECTORY
    if[fd < 0] {
        return;
    };
    expr[b] = fe_alloc[32768];
    mut expr[n] = fe_syscall[217, fd, b, 32768, 0, 0];   // getdents64
    limit[][n > 0][] {
        mut expr[off] = 0;
        limit[][off < n][] {
            expr[rl] = deref[b + off + 16] + deref[b + off + 17] * 256;
            if[rl < 1] {
                op set[off] = n;    // (the layout never lets this happen)
            } else {
                if[tst_dirent_test[b + off] == 1] {
                    eval vec_push[v, tst_join[dir, b + off + 19]];
                };
                op set[off] += rl;
            };
        };
        op set[n] = fe_syscall[217, fd, b, 32768, 0, 0];
    };
    eval fe_syscall[3, fd, 0, 0, 0, 0];
}

// a dirent holds a file this scan may read: a regular one, whose name
// is a proper .sig test name
declare func[tst_dirent_test(dp[ptr])] return[int] {
    expr[typ] = deref[dp + 18];
    if[typ == 8 || typ == 0] {
        return tst_dirname_ok[dp + 19];
    };
    return 0;
}

// the tests dir's files, sorted by name
declare func[tst_scan_sorted(dir[ptr])] return[ptr] {
    expr[v] = vec_new[];
    eval tst_scan[dir, v];
    expr[n] = vec_len[v];
    expr[arr] = fe_alloc[(n + 1) * 8];
    mut expr[i] = 0;
    limit[][i < n][i += 1] {
        op set[qword[arr + i * 8]] = vec_at[v, i];
    };
    mut expr[a] = 0;
    limit[][a < n][a += 1] {
        mut expr[mn] = a;
        mut expr[j] = a + 1;
        limit[][j < n][j += 1] {
            if[tst_strcmp[qword[arr + j * 8], qword[arr + mn * 8]] == 0 - 1] {
                op set[mn] = j;
            };
        };
        expr[t] = qword[arr + a * 8];
        op set[qword[arr + a * 8]] = qword[arr + mn * 8];
        op set[qword[arr + mn * 8]] = t;
    };
    return arr;
}

declare func[tst_strcmp(a[ptr], b[ptr])] return[int] {
    mut expr[i] = 0;
    limit[][][i += 1] {
        expr[x] = deref[a + i];
        if[x != deref[b + i]] {
            if[x < deref[b + i]] {
                return 0 - 1;
            };
            return 1;
        };
        if[x == 0] {
            return 0;
        };
    };
    return 0;
}

// python's tempfile made a fresh dir; this wipes build/test's own
declare func[tst_rmtree(dir[ptr])] return[void] {
    expr[fd] = fe_syscall[2, dir, 65536, 0, 0, 0];
    if[fd < 0] {
        return;
    };
    expr[b] = fe_alloc[32768];
    mut expr[n] = fe_syscall[217, fd, b, 32768, 0, 0];
    limit[][n > 0][] {
        mut expr[off] = 0;
        limit[][off < n][] {
            expr[rl] = deref[b + off + 16] + deref[b + off + 17] * 256;
            if[rl < 1] {
                op set[off] = n;
            } else {
                expr[nm] = b + off + 19;
                // "." and ".." only: everything else goes, the dot ones
                // too (a case's .sigma-cache hides in its copy)
                if[tstp_dotskip[nm] == 0] {
                    expr[fp] = tst_join[dir, nm];
                    if[deref[b + off + 18] == 4] {
                        eval tst_rmtree[fp];
                        eval fe_syscall[84, fp, 0, 0, 0, 0];   // rmdir
                    } else {
                        eval drv_unlink[fp];
                    };
                };
                op set[off] += rl;
            };
        };
        op set[n] = fe_syscall[217, fd, b, 32768, 0, 0];
    };
    eval fe_syscall[3, fd, 0, 0, 0, 0];
}

// nm is "." or ".." (the dirent walks' only skips; every other
// dot-named file goes through, like python's shutil.rmtree/copytree)
declare func[tstp_dotskip(nm[ptr])] return[int] {
    if[deref[nm] != 46] {
        return 0;
    };
    if[deref[nm + 1] == 0] {
        return 1;    // "."
    };
    if[deref[nm + 1] == 46 && deref[nm + 2] == 0] {
        return 1;    // ".."
    };
    return 0;
}

// one run at a time, like the tool-runner's serial phase: a test may write
// to a fixed path under /tmp (std_fs does), so concurrent target jobs of
// the same test must never run their binaries at the same time; and one
// compile per target dir at a time: unit_assemble writes the cached .s in
// place and host_arch writes .sigma-cache/host, so like the tool-runner.
// The lock is a mkdir; the tester starts with a fresh build/test, so its
// parent exists. If it is still held after 60 s, run anyway.
declare func[tst_lock_take(d[ptr])] return[void] {
    mut expr[ok] = 0;
    mut expr[i] = 0;
    limit[][ok == 0 && i < 3000][i += 1] {
        if[fe_syscall[83, d, 511, 0, 0, 0] == 0] {
            op set[ok] = 1;
        } else {
            eval tst_nap[];
        };
    };
}

declare func[tst_lock_put(d[ptr])] return[void] {
    eval fe_syscall[84, d, 0, 0, 0, 0];                      // rmdir
}

// 20 ms, enough for the lock spin without ever mattering on ci
declare func[tst_nap()] return[void] {
    expr[sp] = fe_alloc[16];
    op set[qword[sp]] = 0;
    op set[qword[sp + 8]] = 20000000;
    eval fe_syscall[35, sp, 0, 0, 0, 0];                     // nanosleep
}

// ── the mode ────────────────────────────────────────────────────────────

// sigc test [dir] [names...] [-j N] [--keep] [--targets t] [-O0|-O1|-O2]
declare func[tst_mode(targc[int], targv[ptr])] return[int] {
    op set[G_tenvp] = targv + (targc + 1) * 8;
    expr[names] = vec_new[];
    expr[tl] = vec_new[];
    mut expr[jn] = 0;
    mut expr[keep] = 0;
    mut expr[dira] = 0;
    mut expr[k] = 2;
    limit[][k < targc][k += 1] {
        expr[a] = qword[targv + k * 8];
        if[cstr_eq[a, "-j"] == 1] {
            op set[k] += 1;
            if[k >= targc] {
                return tst_usage[];
            };
            op set[jn] = tst_int[qword[targv + k * 8]];
        } elif[cstr_eq[a, "--keep"] == 1] {
            op set[keep] = 1;
        } elif[cstr_eq[a, "--targets"] == 1] {
            op set[k] += 1;
            if[k >= targc] {
                return tst_usage[];
            };
            eval tst_split_commas[qword[targv + k * 8], tl];
        } elif[cstr_eq[a, "-O0"] == 1 || cstr_eq[a, "-O1"] == 1 || cstr_eq[a, "-O2"] == 1] {
            op set[G_copt] = a;
        } elif[deref[a] == 45 && deref[a + 1] != 0] {
            eval err_cstr["sigc test: unknown option "];
            eval err_cstr[a];
            eval err_cstr[" (see the usage below)\n"];
            return tst_usage[];
        } elif[dira == 0 && dir_exists[a] == 1] {
            op set[dira] = a;
        } else {
            eval vec_push[names, a];
        };
    };
    if[jn < 1] {
        op set[jn] = cpu_count[];
    };
    if[jn < 1] {
        op set[jn] = 1;
    };

    // the tests dir: the one given, else this tree's tests/integration/frontend;
    // a relative dir becomes absolute under the root, like the tool's
    // glob (its paths are absolute, so its compile diags read the same)
    mut expr[tdir] = cat2[tst_root[], "tests/integration/frontend"];
    if[dira != 0] {
        if[deref[dira] == 47] {
            op set[tdir] = dira;
        } else {
            op set[tdir] = tst_join[tst_root[], dira];
        };
    };
    // the targets: the ones given, else every one
    if[vec_len[tl] == 0] {
        eval tst_split_commas["amd64,arm64,rv64", tl];
    };
    // a clean build/test unless --keep; the artifacts live there
    if[keep == 0 && dir_exists["build/test"] == 1] {
        eval tst_rmtree["build/test"];
    };
    eval mkdir_parents["build/test/.jobs"];

    // each test's own target list, so the job count is known up front
    expr[tarr] = tst_scan_sorted[tdir];
    expr[nts] = tst_count[tarr];
    expr[tavs] = fe_alloc[(nts + 1) * 8];   // per test: allowed vec or 0
    mut expr[total] = 0;
    mut expr[ti] = 0;
    limit[][ti < nts][ti += 1] {
        expr[tp] = qword[tarr + ti * 8];
        mut expr[av] = 0;
        if[tst_filter[names, tp] == 1] {
            expr[ok] = tst_parse[tp];
            if[ok == 0 - 1] {
                // the file vanished since the scan: a job will say so
                expr[pv] = vec_new[];
                eval vec_push[pv, vec_at[tl, 0]];
                op set[av] = pv;
            } elif[G_ttgtt == 0 || vec_len[G_ttgts] == 0] {
                op set[av] = tl;
            } else {
                // the pinned ones, kept in the given order
                expr[pv] = vec_new[];
                mut expr[zi] = 0;
                limit[][zi < vec_len[tl]][zi += 1] {
                    if[tst_inlist[vec_at[tl, zi], G_ttgts] == 1] {
                        eval vec_push[pv, vec_at[tl, zi]];
                    };
                };
                op set[av] = pv;
            };
            op set[total] += vec_len[av];
        };
        op set[qword[tavs + ti * 8]] = av;
    };

    // the jobs: one per (test, target)
    op set[G_jp] = fe_alloc[(total + 1) * 8];
    op set[G_jt] = fe_alloc[(total + 1) * 8];
    op set[G_jpid] = fe_alloc[(total + 1) * 8];
    mut expr[jj] = 0;
    op set[ti] = 0;
    limit[][ti < nts][ti += 1] {
        expr[av] = qword[tavs + ti * 8];
        if[av != 0] {
            mut expr[ki] = 0;
            limit[][ki < vec_len[av]][ki += 1] {
                op set[qword[G_jp + jj * 8]] = qword[tarr + ti * 8];
                op set[qword[G_jt + jj * 8]] = vec_at[av, ki];
                op set[jj] += 1;
            };
        };
    };

    // the children: up to jn at once, each verdict on its reap
    mut expr[np] = 0;
    mut expr[nx] = 0;
    mut expr[nfail] = 0;
    limit[][nx < jj || np > 0][] {
        limit[][nx < jj && np < jn][] {
            // each job serves its own verdict: a kept run must never read
            // one from some earlier run
            eval drv_unlink[cat3["build/test/j", int_text[nx], ".res"]];
            expr[pid] = fe_syscall[57, 0, 0, 0, 0, 0];
            if[pid == 0] {
                eval tst_run_job[nx];
                eval fe_exit[0];
            };
            if[pid > 0] {
                op set[qword[G_jpid + nx * 8]] = pid;
                op set[np] += 1;
            } else {
                // the job could not even start: it fails in place
                expr[fb] = buf_new[192];
                eval tst_verdict[fb, nx];
                eval buf_cstr[fb, "the test runner could not start the job"];
                eval buf_byte[fb, 10];
                eval out_buf[1, fb];
                op set[nfail] += 1;
            };
            op set[nx] += 1;
        };
        if[np > 0] {
            expr[wpid] = drv_wait[0 - 1];
            op set[np] -= 1;
            // which job it was
            mut expr[jf] = 0 - 1;
            mut expr[q] = 0;
            limit[][q < jj && jf < 0][q += 1] {
                if[qword[G_jpid + q * 8] == wpid] {
                    op set[jf] = q;
                    op set[qword[G_jpid + q * 8]] = 0;
                };
            };
            if[jf >= 0] {
                expr[rb] = read_file[cat3["build/test/j", int_text[jf], ".res"]];
                if[rb != 0 && buf_len[rb] > 0] {
                    // its own FAIL line, newline served
                    op set[nfail] += 1;
                    expr[ob] = buf_new[buf_len[rb] + 2];
                    eval buf_mem[ob, buf_data[rb], buf_len[rb]];
                    eval buf_byte[ob, 10];
                    eval out_buf[1, ob];
                };
                if[(rb == 0 || buf_len[rb] == 0) && drv_wstatus[] != 0] {
                    // the child died before any verdict could be written
                    op set[nfail] += 1;
                    expr[fb] = buf_new[192];
                    eval tst_verdict[fb, jf];
                    eval buf_cstr[fb, "the test child died without a verdict"];
                    eval buf_byte[fb, 10];
                    eval out_buf[1, fb];
                };
            };
        };
    };

    // the tally, then the status
    expr[sb] = buf_new[64];
    eval buf_cstr[sb, "frontend tests: "];
    eval buf_int[sb, total - nfail];
    eval buf_byte[sb, 47];
    eval buf_int[sb, total];
    eval buf_cstr[sb, " passed\n"];
    eval out_buf[1, sb];
    if[nfail > 0] {
        return 1;
    };
    return 0;
}

// the tests dir's file count, one per non-empty name in the sorted array
declare func[tst_count(arr[ptr])] return[int] {
    mut expr[n] = 0;
    limit[][qword[arr + n * 8] != 0][n += 1] { };
    return n;
}

// ═══════════════════════════════════════════════════════════════════════════
// The project layer's cases (tests/integration/project, book 24.3-24.9): a directory
// per case, each holding a `test.txt` step list. `sigc test tests/integration/project`
// runs them here (tstp_pick sends a tests dir of cases this way), serially
// case by case and step by step, the standalone Python tool this section
// replaces. Each case's whole directory copies to build/test/<name> (the
// tool used a fresh <tmp>/<name>), and
// every step runs inside its copy — the tool passed cwd=work. The wording
// ("ok <name>", the FAIL messages, the tally) follows the tool's.
//
// -j N and --keep parse like the frontend mode's (--keep leaves the
// scratch tree behind): the steps engine runs serially.

// the one case this process runs at a time
expr[G_pwork] = 0;      // the case's scratch copy, absolute
expr[G_pstem] = 0;      // its captured-streams file-name stem, absolute
expr[G_plast] = 0;      // the last sigc step's stdout, then its stderr

// which mode a `sigc test` is: the frontend's .sig programs (tst_mode)
// unless the dir arg names a case (a test.txt inside) or a dir of case
// dirs; no dir arg is the frontend's own suite
declare func[tstp_pick(targc[int], targv[ptr])] return[int] {
    mut expr[dira] = 0;
    mut expr[k] = 2;
    limit[][k < targc && dira == 0][k += 1] {
        expr[a] = qword[targv + k * 8];
        if[cstr_eq[a, "-j"] == 1 || cstr_eq[a, "--targets"] == 1] {
            op set[k] += 1;    // their value is not a dir
        } elif[deref[a] == 45] {
        } elif[dir_exists[a] == 1] {
            op set[dira] = a;
        };
    };
    if[dira == 0] {
        return 0;
    };
    mut expr[tdir] = dira;
    if[deref[tdir] != 47] {
        op set[tdir] = tst_join[tst_root[], tdir];
    };
    if[path_exists[tst_join[tdir, "test.txt"]] == 1] {
        return 1;
    };
    return tstp_hascases[tdir];
}

// a dirent entry names a child directory (or its type is unknown)
declare func[tstp_dirent_dir(dp[ptr])] return[int] {
    expr[typ] = deref[dp + 18];
    if[typ == 4 || typ == 0] {
        return 1;
    };
    return 0;
}

// tdir itself hosts cases: some child directory holds its own test.txt
declare func[tstp_hascases(tdir[ptr])] return[int] {
    expr[fd] = fe_syscall[2, tdir, 65536, 0, 0, 0];   // O_DIRECTORY
    if[fd < 0] {
        return 0;
    };
    expr[b] = fe_alloc[32768];
    mut expr[y] = 0;
    mut expr[n] = fe_syscall[217, fd, b, 32768, 0, 0];
    limit[][n > 0 && y == 0][] {
        mut expr[off] = 0;
        limit[][off < n && y == 0][] {
            expr[rl] = deref[b + off + 16] + deref[b + off + 17] * 256;
            if[rl < 1] {
                op set[off] = n;    // (the layout never lets this happen)
            } else {
                expr[nm] = b + off + 19;
                if[deref[nm] != 46 && tstp_dirent_dir[b + off] == 1
                   && path_exists[tst_join[tdir, tst_join[nm, "test.txt"]]] == 1] {
                    op set[y] = 1;
                };
                op set[off] += rl;
            };
        };
        op set[n] = fe_syscall[217, fd, b, 32768, 0, 0];
    };
    eval fe_syscall[3, fd, 0, 0, 0, 0];
    return y;
}

// the case dirs of tdir: child directories holding a test.txt
declare func[tstp_scan_cases(tdir[ptr], v[ptr])] return[void] {
    expr[fd] = fe_syscall[2, tdir, 65536, 0, 0, 0];
    if[fd < 0] {
        return;
    };
    expr[b] = fe_alloc[32768];
    mut expr[n] = fe_syscall[217, fd, b, 32768, 0, 0];
    limit[][n > 0][] {
        mut expr[off] = 0;
        limit[][off < n][] {
            expr[rl] = deref[b + off + 16] + deref[b + off + 17] * 256;
            if[rl < 1] {
                op set[off] = n;
            } else {
                expr[nm] = b + off + 19;
                if[deref[nm] != 46 && tstp_dirent_dir[b + off] == 1
                   && path_exists[tst_join[tdir, tst_join[nm, "test.txt"]]] == 1] {
                    eval vec_push[v, tst_join[tdir, nm]];
                };
                op set[off] += rl;
            };
        };
        op set[n] = fe_syscall[217, fd, b, 32768, 0, 0];
    };
    eval fe_syscall[3, fd, 0, 0, 0, 0];
}

// the cases sorted by name, like python's sorted() (an array of paths)
declare func[tstp_cases_sorted(tdir[ptr])] return[ptr] {
    expr[v] = vec_new[];
    eval tstp_scan_cases[tdir, v];
    expr[n] = vec_len[v];
    expr[arr] = fe_alloc[(n + 1) * 8];
    mut expr[i] = 0;
    limit[][i < n][i += 1] {
        op set[qword[arr + i * 8]] = vec_at[v, i];
    };
    mut expr[a] = 0;
    limit[][a < n][a += 1] {
        mut expr[mn] = a;
        mut expr[j] = a + 1;
        limit[][j < n][j += 1] {
            if[tst_strcmp[qword[arr + j * 8], qword[arr + mn * 8]] == 0 - 1] {
                op set[mn] = j;
            };
        };
        expr[t] = qword[arr + a * 8];
        op set[qword[arr + a * 8]] = qword[arr + mn * 8];
        op set[qword[arr + mn * 8]] = t;
    };
    return arr;
}

// a case's directory copied whole: subdirectories and their files
declare func[tstp_copy(src[ptr], dst[ptr])] return[void] {
    expr[fd] = fe_syscall[2, src, 65536, 0, 0, 0];
    if[fd < 0] {
        return;
    };
    eval fe_syscall[83, dst, 493, 0, 0, 0];    // mkdir: EEXIST is fine
    expr[b] = fe_alloc[32768];
    mut expr[n] = fe_syscall[217, fd, b, 32768, 0, 0];
    limit[][n > 0][] {
        mut expr[off] = 0;
        limit[][off < n][] {
            expr[rl] = deref[b + off + 16] + deref[b + off + 17] * 256;
            if[rl < 1] {
                op set[off] = n;
            } else {
                expr[nm] = b + off + 19;
                // "." and ".." only: python's copytree copies the dot
                // files and dirs too
                if[tstp_dotskip[nm] == 0] {
                    expr[fp] = tst_join[src, nm];
                    expr[tp] = tst_join[dst, nm];
                    if[tstp_dirent_dir[b + off] == 1] {
                        eval tstp_copy[fp, tp];
                    } else {
                        expr[c] = read_file[fp];
                        if[c != 0] {
                            eval write_file[tp, c];
                        };
                    };
                };
                op set[off] += rl;
            };
        };
        op set[n] = fe_syscall[217, fd, b, 32768, 0, 0];
    };
    eval fe_syscall[3, fd, 0, 0, 0, 0];
}

// ── step messages ────────────────────────────────────────────────────────

// a message's head: "test.txt:<line no>: <the line>: "
declare func[tstp_head(b[ptr], no[int], p[ptr], n[int])] return[void] {
    eval buf_cstr[b, "test.txt:"];
    eval buf_int[b, no];
    eval buf_cstr[b, ": "];
    eval buf_mem[b, p, n];
    eval buf_cstr[b, ": "];
}

// the endings of the sigc steps' failures: "\n" plus the last output
declare func[tstp_tail(b[ptr])] return[void] {
    eval buf_cstr[b, "\n"];
    eval buf_mem[b, buf_data[G_plast], buf_len[G_plast]];
}

// the last step's streams, captured: stdout, then stderr (python did
// `r.stdout + r.stderr`, so the output checks read them like that)
declare func[tstp_got(oup[ptr], eup[ptr])] return[void] {
    op set[G_plast] = buf_new[48];
    expr[a] = read_file[oup];
    if[a != 0 && buf_len[a] > 0] {
        eval buf_mem[G_plast, buf_data[a], buf_len[a]];
    };
    expr[e] = read_file[eup];
    if[e != 0 && buf_len[e] > 0] {
        eval buf_mem[G_plast, buf_data[e], buf_len[e]];
    };
}

// w's bytes in a byte range — contains() takes C strings, ours has none
declare func[tstp_has(p[ptr], n[int], w[ptr])] return[int] {
    expr[m] = cstr_len[w];
    mut expr[i] = 0;
    limit[][i + m <= n][i += 1] {
        if[mem_eq[p + i, m, w, m] == 1] {
            return 1;
        };
    };
    return 0;
}

// blank- and token-ends inside a byte range
declare func[tstp_skipb(p[ptr], i[int], e[int])] return[int] {
    mut expr[j] = i;
    limit[][j < e && tst_blank[deref[p + j]] == 1][j += 1] { };
    return j;
}

declare func[tstp_tokend(p[ptr], i[int], e[int])] return[int] {
    mut expr[j] = i;
    limit[][j < e && tst_blank[deref[p + j]] == 0][j += 1] { };
    return j;
}

// a C string of the bytes [i, e)
declare func[tstp_range(p[ptr], i[int], e[int])] return[ptr] {
    return fe_cstr_of[p + i, e - i];
}

// a byte range after unicode_escape (run's OUT, write's text)
declare func[tstp_unescaped(p[ptr], i[int], e[int])] return[ptr] {
    expr[b] = buf_new[32];
    eval tst_unescape[p + i, e - i, b];
    return b;
}

// the host's own arch name, for a `run PATH host` step (book 24.4):
// host_arch spawns a child `uname -m` (this process's own uname would be
// qemu's, the emulated one) and its text maps onto the targets
declare func[tstp_machine()] return[ptr] {
    expr[h] = host_arch[];
    if[cstr_eq[h, "x86_64"] == 1] {
        return "amd64";
    };
    if[cstr_eq[h, "aarch64"] == 1] {
        return "arm64";
    };
    if[cstr_eq[h, "riscv64"] == 1] {
        return "rv64";
    };
    return "amd64";
}

// int(s, 16) for a step's own address text: an optional 0x, then hex
declare func[tstp_hexstr(s[ptr])] return[int] {
    expr[n] = cstr_len[s];
    mut expr[i] = 0;
    if[n > 1 && deref[s] == 48 && (deref[s + 1] == 120 || deref[s + 1] == 88)] {
        op set[i] = 2;
    };
    mut expr[v] = 0;
    limit[][i < n][i += 1] {
        expr[h] = tst_hex[deref[s + i]];
        if[h < 0] {
            op set[i] = n;    // (the text ended)
        } else {
            op set[v] = v * 16 + h;
        };
    };
    return v;
}

// ── the steps ────────────────────────────────────────────────────────────

// build, build-fail, sigc and sigc-fail: a sigc invocation with the
// step's args, streams caught, and the tool's exit and output check
// (isbuild: an --build; wantfail: an expected error's code leads)
declare func[tstp_sbuild(msg[ptr], d[ptr], rs[int], re[int], isbuild[int], wantfail[int])] return[ptr] {
    mut expr[code] = 0;
    mut expr[gs] = rs;
    if[wantfail == 1] {
        expr[ce] = tstp_tokend[d, rs, re];
        if[ce == rs] {
            eval buf_cstr[msg, "the step wants an exit code"];
            return msg;
        };
        op set[code] = tstp_range[d, rs, ce];
        op set[gs] = tstp_skipb[d, ce, re];
    };
    expr[av] = vec_new[];
    eval vec_push[av, drv_self[]];
    if[isbuild == 1] {
        eval vec_push[av, "--build"];
    };
    eval tst_words[d, gs, re, av];
    expr[pid] = tst_spawn[G_pwork, 0, cat2[G_pstem, "cout"], cat2[G_pstem, "cerr"], av, 1];
    if[pid < 0] {
        eval buf_cstr[msg, "the compile did not start"];
        return msg;
    };
    eval drv_wait[pid];
    expr[rc] = drv_wstatus[];
    eval tstp_got[cat2[G_pstem, "cout"], cat2[G_pstem, "cerr"]];
    if[wantfail == 0 && rc != 0] {
        eval buf_cstr[msg, "failed (exit "];
        eval buf_int[msg, rc];
        eval buf_cstr[msg, ")"];
        eval tstp_tail[msg];
        return msg;
    };
    if[wantfail == 1 && rc == 0] {
        eval buf_cstr[msg, "succeeded, expected "];
        eval buf_cstr[msg, code];
        eval tstp_tail[msg];
        return msg;
    };
    if[wantfail == 1 && tstp_has[buf_data[G_plast], buf_len[G_plast], code] == 0] {
        eval buf_cstr[msg, "no "];
        eval buf_cstr[msg, code];
        eval buf_cstr[msg, " in the output"];
        eval tstp_tail[msg];
        return msg;
    };
    return 0;
}

// run PATH TARGET EXIT [OUT]: PATH (an artifact relative to the copy)
// under the target's qemu, EXIT expected, and any OUT its stdout
declare func[tstp_srun(msg[ptr], d[ptr], rs[int], re[int])] return[ptr] {
    expr[pe] = tstp_tokend[d, rs, re];
    expr[t2] = tstp_skipb[d, pe, re];
    expr[t2e] = tstp_tokend[d, t2, re];
    expr[t3] = tstp_skipb[d, t2e, re];
    expr[t3e] = tstp_tokend[d, t3, re];
    expr[t4] = tstp_skipb[d, t3e, re];
    if[t2e == t2 || t3e == t3] {
        eval buf_cstr[msg, "the step wants a path a target and an exit"];
        return msg;
    };
    mut expr[tgt] = tstp_range[d, t2, t2e];
    if[cstr_eq[tgt, "host"] == 1] {
        op set[tgt] = tstp_machine[];    // a target's default arch is the host's
    };
    expr[qn] = tst_qname[tgt];
    if[qn == 0] {
        eval buf_cstr[msg, "unknown target "];
        eval buf_cstr[msg, tgt];
        return msg;
    };
    expr[av] = vec_new[];
    eval vec_push[av, qn];
    eval vec_push[av, tst_join[G_pwork, tstp_range[d, rs, pe]]];
    expr[pid] = tst_spawn[G_pwork, 0, cat2[G_pstem, "rout"], cat2[G_pstem, "rerr"], av, 1];
    if[pid < 0] {
        eval buf_cstr[msg, "the run did not start"];
        return msg;
    };
    eval drv_wait[pid];
    expr[rc] = drv_wstatus[];
    if[rc != tst_int[tstp_range[d, t3, t3e]]] {
        eval buf_cstr[msg, "exit "];
        eval buf_int[msg, rc];
        return msg;
    };
    if[t4 < re] {
        expr[ob] = tstp_unescaped[d, t4, re];
        expr[gb] = tst_file[cat2[G_pstem, "rout"]];
        if[tst_beq[gb, ob] == 0] {
            eval buf_cstr[msg, "stdout "];
            eval tst_repr[msg, buf_data[gb], buf_len[gb]];
            return msg;
        };
    };
    return 0;
}

// section PATH NAME ADDR: readelf -SW shows the section starting there
declare func[tstp_ssect(msg[ptr], d[ptr], rs[int], re[int])] return[ptr] {
    expr[pe] = tstp_tokend[d, rs, re];
    expr[t2] = tstp_skipb[d, pe, re];
    expr[t2e] = tstp_tokend[d, t2, re];
    expr[t3] = tstp_skipb[d, t2e, re];
    expr[t3e] = tstp_tokend[d, t3, re];
    if[t2e == t2 || t3e == t3] {
        eval buf_cstr[msg, "the step wants a path a name and an address"];
        return msg;
    };
    expr[av] = vec_new[];
    eval vec_push[av, "readelf"];
    eval vec_push[av, "-SW"];
    eval vec_push[av, tst_join[G_pwork, tstp_range[d, rs, pe]]];
    expr[pid] = tst_spawn[G_pwork, 0, cat2[G_pstem, "sout"], cat2[G_pstem, "serr"], av, 0];
    if[pid < 0] {
        eval buf_cstr[msg, "readelf did not start"];
        return msg;
    };
    eval drv_wait[pid];
    expr[b] = tst_file[cat2[G_pstem, "sout"]];
    if[tstp_sec[b, tstp_range[d, t2, t2e], tstp_hexstr[tstp_range[d, t3, t3e]], msg] == 0] {
        return msg;
    };
    return 0;
}

// readelf's section line ("  [ N] .name  TYPE  address ..."): the hex
// digits after the name and its type are the start address, python's
// regex `\]\s+name\s+\S+\s+([0-9a-f]+)` did. 1 when it matches addr0;
// otherwise msg gains the tool's wording.
declare func[tstp_sec(b[ptr], nm[ptr], addr0[int], msg[ptr])] return[int] {
    expr[n] = buf_len[b];
    expr[p] = buf_data[b];
    expr[ml] = cstr_len[nm];
    mut expr[i] = 0;
    limit[][i < n][i += 1] {
        if[deref[p + i] == 93] {                        // ]
            expr[s] = tstp_skipb[p, i + 1, n];
            if[s + ml < n && mem_eq[p + s, ml, nm, ml] == 1
               && tst_blank[deref[p + s + ml]] == 1] {
                expr[t] = tstp_skipb[p, s + ml, n];
                expr[te] = tstp_tokend[p, t, n];
                if[te > t] {                            // the type, then the address
                    expr[h] = tstp_skipb[p, te, n];
                    mut expr[he] = h;
                    limit[][he < n && tst_hex[deref[p + he]] >= 0][he += 1] { };
                    if[he > h] {
                        if[tstp_hexvals[p, h, he] != addr0] {
                            eval buf_mem[msg, p + h, he - h];   // the tool's wording
                            return 0;
                        };
                        return 1;
                    };
                };
            };
        };
    };
    eval buf_cstr[msg, "no such section"];
    return 0;
}

declare func[tstp_hexvals(p[ptr], s[int], e[int])] return[int] {
    mut expr[v] = 0;
    mut expr[i] = s;
    limit[][i < e][i += 1] {
        op set[v] = v * 16 + tst_hex[deref[p + i]];
    };
    return v;
}

// symbol-count PATH NAME N: nm shows NAME defined exactly N times
declare func[tstp_scnt(msg[ptr], d[ptr], rs[int], re[int])] return[ptr] {
    expr[pe] = tstp_tokend[d, rs, re];
    expr[t2] = tstp_skipb[d, pe, re];
    expr[t2e] = tstp_tokend[d, t2, re];
    expr[t3] = tstp_skipb[d, t2e, re];
    expr[t3e] = tstp_tokend[d, t3, re];
    if[t2e == t2 || t3e == t3] {
        eval buf_cstr[msg, "the step wants a path a name and a count"];
        return msg;
    };
    expr[av] = vec_new[];
    eval vec_push[av, "nm"];
    eval vec_push[av, tst_join[G_pwork, tstp_range[d, rs, pe]]];
    expr[pid] = tst_spawn[G_pwork, 0, cat2[G_pstem, "nmout"], cat2[G_pstem, "nmerr"], av, 0];
    if[pid < 0] {
        eval buf_cstr[msg, "nm did not start"];
        return msg;
    };
    eval drv_wait[pid];
    expr[b] = tst_file[cat2[G_pstem, "nmout"]];
    if[tstp_nmcnt[b, tstp_range[d, t2, t2e]] != tst_int[tstp_range[d, t3, t3e]]] {
        eval buf_cstr[msg, "defined "];
        eval buf_int[msg, tstp_nmcnt[b, tstp_range[d, t2, t2e]]];
        eval buf_cstr[msg, " times"];
        return msg;
    };
    return 0;
}

// nm's defines of a name: the tool counted the lines of exactly three
// tokens whose last is the name and whose middle token is not U
declare func[tstp_nmcnt(b[ptr], nm[ptr])] return[int] {
    expr[n] = buf_len[b];
    expr[p] = buf_data[b];
    expr[ml] = cstr_len[nm];
    mut expr[i] = 0;
    mut expr[got] = 0;
    limit[][i < n][] {
        mut expr[j] = i;
        limit[][j < n && deref[p + j] != 10][j += 1] { };
        // the one line [i, j)
        expr[t1] = tstp_skipb[p, i, j];
        expr[t1e] = tstp_tokend[p, t1, j];
        expr[t2] = tstp_skipb[p, t1e, j];
        expr[t2e] = tstp_tokend[p, t2, j];
        expr[t3] = tstp_skipb[p, t2e, j];
        expr[t3e] = tstp_tokend[p, t3, j];
        expr[t4] = tstp_skipb[p, t3e, j];
        expr[t4e] = tstp_tokend[p, t4, j];
        if[t3e > t3 && j > i && t4e == t4 && (t2e - t2 != 1 || deref[p + t2] != 85)
           && t3e - t3 == ml && mem_eq[p + t3, ml, nm, ml] == 1] {
            op set[got] += 1;
        };
        if[j < n] {
            op set[i] = j + 1;
        } else {
            op set[i] = j;
        };
    };
    return got;
}

// size-multiple PATH N: the file exists, size > 0 and a multiple of N
declare func[tstp_ssize(msg[ptr], d[ptr], rs[int], re[int])] return[ptr] {
    expr[pe] = tstp_tokend[d, rs, re];
    expr[t2] = tstp_skipb[d, pe, re];
    expr[t2e] = tstp_tokend[d, t2, re];
    if[pe == rs || t2e == t2] {
        eval buf_cstr[msg, "the step wants a path and a count"];
        return msg;
    };
    expr[st] = fe_alloc[160];
    if[fe_syscall[4, tst_join[G_pwork, tstp_range[d, rs, pe]], st, 0, 0, 0] != 0] {   // stat
        eval buf_cstr[msg, "size missing"];
        return msg;
    };
    expr[sz] = qword[st + 48];
    expr[n0] = tst_int[tstp_range[d, t2, t2e]];
    if[n0 <= 0 || sz == 0 || sz % n0 != 0] {
        eval buf_cstr[msg, "size "];
        eval buf_int[msg, sz];
        return msg;
    };
    return 0;
}

// one line of a test.txt: the tool's checks, its wording and its early
// stops, step by step. 0 pass; else the failure message
declare func[tstp_step(no[int], d[ptr], a[int], b[int])] return[ptr] {
    expr[msg] = buf_new[256];
    eval tstp_head[msg, no, d + a, b - a];
    expr[ope] = tstp_tokend[d, a, b];
    expr[ops] = tstp_range[d, a, ope];
    expr[rs] = tstp_skipb[d, ope, b];
    if[cstr_eq[ops, "build"] == 1] {
        return tstp_sbuild[msg, d, rs, b, 1, 0];
    } elif[cstr_eq[ops, "build-fail"] == 1] {
        return tstp_sbuild[msg, d, rs, b, 1, 1];
    } elif[cstr_eq[ops, "sigc"] == 1] {
        return tstp_sbuild[msg, d, rs, b, 0, 0];
    } elif[cstr_eq[ops, "sigc-fail"] == 1] {
        return tstp_sbuild[msg, d, rs, b, 0, 1];
    } elif[cstr_eq[ops, "run"] == 1] {
        return tstp_srun[msg, d, rs, b];
    } elif[cstr_eq[ops, "output"] == 1] {
        expr[w] = tstp_range[d, rs, b];
        if[tstp_has[buf_data[G_plast], buf_len[G_plast], w] == 0] {
            eval buf_cstr[msg, "not in the output"];
            eval tstp_tail[msg];
            return msg;
        };
    } elif[cstr_eq[ops, "no-output"] == 1] {
        expr[w] = tstp_range[d, rs, b];
        if[tstp_has[buf_data[G_plast], buf_len[G_plast], w] == 1] {
            eval buf_cstr[msg, "in the output"];
            eval tstp_tail[msg];
            return msg;
        };
    } elif[cstr_eq[ops, "section"] == 1] {
        return tstp_ssect[msg, d, rs, b];
    } elif[cstr_eq[ops, "symbol-count"] == 1] {
        return tstp_scnt[msg, d, rs, b];
    } elif[cstr_eq[ops, "size-multiple"] == 1] {
        return tstp_ssize[msg, d, rs, b];
    } elif[cstr_eq[ops, "exists"] == 1] {
        if[path_exists[tst_join[G_pwork, tstp_range[d, rs, b]]] == 0] {
            eval buf_cstr[msg, "missing"];
            return msg;
        };
    } elif[cstr_eq[ops, "missing"] == 1] {
        if[path_exists[tst_join[G_pwork, tstp_range[d, rs, b]]] == 1] {
            eval buf_cstr[msg, "exists"];
            return msg;
        };
    } elif[cstr_eq[ops, "touch"] == 1] {
        expr[ab] = buf_new[16];
        eval buf_cstr[ab, "// touched\n"];
        if[drv_append[tst_join[G_pwork, tstp_range[d, rs, b]], ab] < 0] {
            eval buf_cstr[msg, "the write did not go through"];
            return msg;
        };
    } elif[cstr_eq[ops, "write"] == 1] {
        expr[pe] = tstp_tokend[d, rs, b];
        if[pe == rs] {
            eval buf_cstr[msg, "the step wants a path"];
            return msg;
        };
        expr[ts] = tstp_skipb[d, pe, b];
        eval write_file[tst_join[G_pwork, tstp_range[d, rs, pe]], tstp_unescaped[d, ts, b]];
    } else {
        eval buf_cstr[msg, "unknown step"];
        return msg;
    };
    return 0;
}

// one case: its directory copied, then every step of its test.txt (read
// like the tool did, from the case itself). 0 pass; else the message
declare func[tstp_case(case[ptr], name[ptr])] return[ptr] {
    // the scratch: build/test/<name>, one case at a time
    expr[basedir] = tst_join[fe_getcwd[], "build/test"];
    op set[G_pwork] = tst_join[basedir, name];
    op set[G_pstem] = tst_join[basedir, cat3["p", name, "."]];
    eval tstp_copy[case, G_pwork];
    op set[G_plast] = buf_new[16];
    expr[txt] = read_file[tst_join[case, "test.txt"]];
    if[txt == 0] {
        expr[msg] = buf_new[32];
        eval buf_cstr[msg, "no test.txt"];
        return msg;
    };
    expr[dd] = buf_data[txt];
    mut expr[n] = buf_len[txt];
    if[n > 0 && deref[dd + n - 1] == 10] {
        op set[n] -= 1;    // an unterminated last line reads the same
    };
    mut expr[i] = 0;
    mut expr[no] = 0;
    mut expr[err] = 0;
    limit[][i < n][i += 1] {
        op set[no] += 1;    // every raw line counts, like python's enumerate
        mut expr[j] = i;
        limit[][j < n && deref[dd + j] != 10][j += 1] { };
        mut expr[e] = j;
        if[e > i && deref[dd + e - 1] == 13] {
            op set[e] -= 1;
        };
        // python's strip(), then the step
        expr[sa] = tstp_skipb[dd, i, e];
        mut expr[sb] = e;
        limit[][sb > sa && tst_blank[deref[dd + sb - 1]] == 1][sb -= 1] { };
        if[sa < sb && deref[dd + sa] != 35] {            // not a comment
            op set[err] = tstp_step[no, dd, sa, sb];
            if[err != 0] {
                return err;
            };
        };
        op set[i] = j;
    };
    return 0;
}

// python's `c in names`: a case name's exact membership
declare func[tstp_incl(names[ptr], nm[ptr])] return[int] {
    if[vec_len[names] == 0] {
        return 1;
    };
    mut expr[i] = 0;
    limit[][i < vec_len[names]][i += 1] {
        if[cstr_eq[vec_at[names, i], nm] == 1] {
            return 1;
        };
    };
    return 0;
}

// sigc test [dir] [names...] [-j N] [--keep] [--targets t] [-O0|-O1|-O2]:
// the project layer's mode
declare func[tstp_mode(targc[int], targv[ptr])] return[int] {
    op set[G_tenvp] = targv + (targc + 1) * 8;
    expr[names] = vec_new[];
    mut expr[keep] = 0;
    mut expr[dira] = 0;
    mut expr[k] = 2;
    limit[][k < targc][k += 1] {
        expr[a] = qword[targv + k * 8];
        if[cstr_eq[a, "-j"] == 1] {
            op set[k] += 1;
            if[k >= targc] {
                return tst_usage[];
            };
            // (the steps engine runs serially, but -j parses all the same)
        } elif[cstr_eq[a, "--keep"] == 1] {
            op set[keep] = 1;
        } elif[cstr_eq[a, "--targets"] == 1] {
            op set[k] += 1;    // accepted: the steps pick their own targets
        } elif[cstr_eq[a, "-O0"] == 1 || cstr_eq[a, "-O1"] == 1 || cstr_eq[a, "-O2"] == 1] {
            // accepted: the steps' own invocations set their options
        } elif[deref[a] == 45 && deref[a + 1] != 0] {
            eval err_cstr["sigc test: unknown option "];
            eval err_cstr[a];
            eval err_cstr[" (see the usage below)\n"];
            return tst_usage[];
        } elif[dira == 0 && dir_exists[a] == 1] {
            op set[dira] = a;
        } else {
            eval vec_push[names, a];
        };
    };

    // the tests dir: the one given, else this tree's tests/integration/project; a
    // relative dir is absolute under the root, like tst_mode's
    mut expr[tdir] = cat2[tst_root[], "tests/integration/project"];
    if[dira != 0] {
        if[deref[dira] == 47] {
            op set[tdir] = dira;
        } else {
            op set[tdir] = tst_join[tst_root[], dira];
        };
    };
    if[dir_exists[tdir] == 0 && path_exists[tst_join[tdir, "test.txt"]] == 0] {
        eval err_cstr["sigc test: cannot find "];
        eval err_cstr[tdir];
        eval err_cstr["\n"];
        return 1;
    };

    // the scratch tree: build/test wiped unless --keep, its own cases in
    expr[basedir] = tst_join[fe_getcwd[], "build/test"];
    if[keep == 0 && dir_exists[basedir] == 1] {
        eval tst_rmtree[basedir];
    };
    eval mkdir_parents[tst_join[basedir, ".cases"]];

    // the cases: the dir's own test.txt (an explicit single case dir),
    // else its child dirs holding one, sorted by name
    expr[cases] = vec_new[];
    if[path_exists[tst_join[tdir, "test.txt"]] == 1] {
        eval vec_push[cases, tdir];
    } else {
        expr[arr] = tstp_cases_sorted[tdir];
        mut expr[ai] = 0;
        limit[][ai < tst_count[arr]][ai += 1] {
            eval vec_push[cases, qword[arr + ai * 8]];
        };
    };
    // the names' own case dirs run too: a `tests/integration/project/minimal` arg is
    // a name to python (which then runs nothing for it), here it runs
    mut expr[ni] = 0;
    limit[][ni < vec_len[names]][ni += 1] {
        expr[nm] = vec_at[names, ni];
        mut expr[np] = nm;
        if[deref[np] != 47] {
            op set[np] = tst_join[tst_root[], np];
        };
        if[path_exists[tst_join[np, "test.txt"]] == 1] {
            eval vec_push[cases, np];
        };
    };

    // the cases run serially, case by case (python's running order)
    mut expr[total] = 0;
    mut expr[nfail] = 0;
    limit[][i < vec_len[cases]][i += 1] {
        expr[cp] = vec_at[cases, i];
        expr[cn] = tst_fname[cp];
        if[tstp_incl[names, cn] == 1] {
            op set[total] += 1;
            expr[msg] = tstp_case[cp, cn];
            if[msg == 0] {
                expr[ob] = buf_new[32];
                eval buf_cstr[ob, "ok   "];
                eval buf_cstr[ob, cn];
                eval buf_byte[ob, 10];
                eval out_buf[1, ob];
            } else {
                op set[nfail] += 1;
                expr[fb] = buf_new[buf_len[msg] + 128];
                eval buf_cstr[fb, "FAIL "];
                eval buf_cstr[fb, cn];
                eval buf_cstr[fb, ": "];
                eval buf_mem[fb, buf_data[msg], buf_len[msg]];
                eval buf_byte[fb, 10];
                eval out_buf[1, fb];
            };
        };
    };

    // the tally, then the status
    expr[sb2] = buf_new[64];
    eval buf_cstr[sb2, "build tests: "];
    eval buf_int[sb2, total - nfail];
    eval buf_byte[sb2, 47];
    eval buf_int[sb2, total];
    eval buf_cstr[sb2, " passed\n"];
    eval out_buf[1, sb2];
    if[nfail > 0] {
        return 1;
    };
    return 0;
}
