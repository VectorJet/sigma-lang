/*
 * compiler/cli/repl.sig — `sigc repl` (and `sigc run` with no file): the
 * SigScript REPL (docs/internals/sigscript-syntax.md §3).
 *
 * The session is a .sigs file the REPL writes: its header, the statements
 * entered so far in order, then the declarations (one per name: a new
 * `func f` replaces the old one). Each input is added, the whole session is
 * compiled to sigIL, and the interpreter (compiler/interp) reloads it into
 * the same process and runs only the new input: it enters main at the first
 * instruction of the input's line. Earlier inputs never run again; their
 * bindings live in main's allocas, which the interpreter keeps at the same
 * addresses every step, and globals keep their memory across reloads.
 *
 * An input that is an expression is shown: it is first tried as
 * `__repl_io::print[EXPR, "\n"]`, and as a plain statement if that does not
 * compile. An input that does not compile is reported and dropped.
 *
 *   :help  :list (the session)  :reset  :quit (or end of input)
 */

use[SYS_GETPID, SYS_IOCTL, SYS_READ, SYS_RMDIR from defs];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_data,
    buf_len,
    buf_mem,
    buf_new,
    cstr_addr,
    cstr_at,
    cstr_len,
    fd_write_all,
    fe_alloc,
    fe_perm_begin,
    fe_perm_end,
    fe_syscall,
    mem_eq,
    range_is,
    read_file,
    rt_sys3,
    write_file,
    from rt
];
use[drv_envp, drv_getenv, drv_spawn, drv_tool, drv_wait, drv_wstatus, gget_G_self from sigma::compiler::driver::driver];
use[int_text, mkdir_parents, rmtree, vec_at, vec_len, vec_new, vec_push from util];

use[interp_init, interp_link, interp_load, interp_reload from sigma::compiler::interp::load];
use[interp_step from sigma::compiler::interp::interp];

mut G_rstmts: i64 = 0; // the statements so far (cstrs)
mut G_rdecls: i64 = 0; // the declarations so far (cstrs; "" when replaced)
mut G_rdir: i64   = 0; // where the session's files go
mut G_rsteps: i64 = 0; // steps run (0: the interpreter is not started)

mut G_tty: i64 = 0; // 1 when stdin is a terminal: prompts and banner shown

// a prompt or the banner: only for a person at a terminal
func prompt[s_text: cstr] {
    expr s = cstr_addr[s_text];
    if[G_tty == 1] {
        say[s];
    };
}

func say[s: i64] {
    fd_write_all[1, s, cstr_len[cstr_at[s]]];
}

func say_mem[p: i64, n: i64] {
    fd_write_all[1, p, n];
}

func ib1[p: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p, rawptr], u8] as i64;
    };
}

// ── reading input ───────────────────────────────────────────────────────

mut G_rbyte: i64 = 0;

// one line from stdin into b (without its newline); 0 at end of input
func read_line[b: i64] return[i64] {
    if[G_rbyte == 0] {
        fe_perm_begin[];
        set G_rbyte = fe_alloc[8];
        fe_perm_end[];
    };
    mut got: i64 = 0;
    limit {
        expr r = rt_sys3[SYS_READ, 0, G_rbyte, 1];
        if[r <= 0] {
            return got;
        };
        set got = 1;
        expr c  = ib1[G_rbyte];
        if[c == 10] {
            return 1;
        };
        buf_byte[b, c];
    };
    return got;
}

// how many brackets the text leaves open (strings and // comments skipped)
func open_depth[p: i64, n: i64] return[i64] {
    mut d: i64     = 0;
    mut i: i64     = 0;
    mut instr: i64 = 0;
    limit[i < n][i +%= 1] {
        expr c = ib1[p +% i];
        if[instr == 1] {
            if[c == 92] {
                set i += 1;
            } elif[c == 34] {
                set instr = 0;
            };
            continue;
        };
        if[c == 34] {
            set instr = 1;
        } elif[c == 47 && i +% 1 < n && ib1[p +% i +% 1] == 47] {
            limit[i < n && ib1[p +% i] != 10][i +%= 1] {};
        } elif[c == 40 || c == 91 || c == 123] {
            set d += 1;
        } elif[c == 41 || c == 93 || c == 125] {
            set d -= 1;
        };
    };
    return d;
}

// ── what an input is ────────────────────────────────────────────────────

func skip_ws[p: i64, n: i64, i0: i64] return[i64] {
    mut i: i64 = i0;
    limit[i < n && (ib1[p +% i] == 32 || ib1[p +% i] == 9 || ib1[p +% i] == 10)][i +%= 1] {};
    return i;
}

func word_end[p: i64, n: i64, i0: i64] return[i64] {
    mut i: i64 = i0;
    limit[i < n][i +%= 1] {
        expr c = ib1[p +% i];
        if[(c < 97 || c > 122) && (c < 65 || c > 90) && (c < 48 || c > 57) && c != 95 && c != 64 && c != 35] {
            return i;
        };
    };
    return i;
}

func is_word[p: i64, a: i64, e: i64, w: i64] return[i64] {
    return range_is[p +% a, e -% a, cstr_at[w]];
}

// a declaration: 0 for a statement, else the start of its name (or -1 for a
// declaration with no name to replace, such as use[...])
mut G_dname: i64 = 0;
mut G_dnlen: i64 = 0;

func classify[p: i64, n: i64] return[i64] {
    mut i: i64  = skip_ws[p, n, 0];
    set G_dname = 0;
    set G_dnlen = 0;
    limit {
        mut e: i64 = word_end[p, n, i];
        if[e == i] {
            return 0;
        };
        if[is_word[p, i, e, cstr_addr["export"]] == 1 || is_word[p, i, e, cstr_addr["public"]] == 1 || is_word[p, i, e, cstr_addr["private"]] == 1 || is_word[p, i, e, cstr_addr["pure"]] == 1 || is_word[p, i, e, cstr_addr["isolated"]] == 1 || is_word[p, i, e, cstr_addr["readonly"]] == 1] {
            set i = skip_ws[p, n, e];
            continue;
        };
        if[is_word[p, i, e, cstr_addr["effect"]] == 1 && ib1[p +% skip_ws[p, n, e]] == '[' as i64] {
            // effect[io] func f: past the clause
            limit[e < n && ib1[p +% e] != ']' as i64][e +%= 1] {};
            set i = skip_ws[p, n, e +% 1];
            continue;
        };
        if[is_word[p, i, e, cstr_addr["use"]] == 1 || is_word[p, i, e, cstr_addr["caps"]] == 1 || is_word[p, i, e, cstr_addr["defaults"]] == 1 || is_word[p, i, e, cstr_addr["foreign"]] == 1 || is_word[p, i, e, cstr_addr["#"]] == 1 || is_word[p, i, e, cstr_addr["@decl"]] == 1] {
            return 0 -% 1;
        };
        if[is_word[p, i, e, cstr_addr["func"]] == 1 || is_word[p, i, e, cstr_addr["store"]] == 1 || is_word[p, i, e, cstr_addr["const"]] == 1 || is_word[p, i, e, cstr_addr["type"]] == 1 || is_word[p, i, e, cstr_addr["errset"]] == 1 || is_word[p, i, e, cstr_addr["union"]] == 1 || is_word[p, i, e, cstr_addr["interface"]] == 1 || is_word[p, i, e, cstr_addr["effect"]] == 1 || is_word[p, i, e, cstr_addr["syntax"]] == 1] {
            expr a      = skip_ws[p, n, e];
            expr b      = word_end[p, n, a];
            set G_dname = p +% a;
            set G_dnlen = b -% a;
            return 1;
        };
        return 0;
    };
    return 0;
}

// an input to show: an expression, not a statement or a block
func is_expr_input[p: i64, n: i64] return[i64] {
    expr i = skip_ws[p, n, 0];
    expr e = word_end[p, n, i];
    if[i >= n || ib1[p +% i] == 123 || ib1[p +% i] == 64] {
        return 0;
    };
    expr kws = cstr_addr["expr mut set op if limit over match guard return resume halt break continue defer errdefer onerror"];
    // the first word against each keyword of the list
    mut k: i64 = 0;
    expr kn    = cstr_len[cstr_at[kws]];
    limit[k < kn] {
        mut ke: i64 = k;
        limit[ke < kn && ib1[kws +% ke] != 32][ke +%= 1] {};
        if[ke -% k == e -% i && mem_eq[kws +% k, ke -% k, cstr_at[p +% i], e -% i] == 1] {
            return 0;
        };
        set k = ke +% 1;
    };
    // a block-shaped input (ends with }) is a statement
    mut t: i64 = n;
    limit[t > 0 && (ib1[p +% t -% 1] == 32 || ib1[p +% t -% 1] == 10 || ib1[p +% t -% 1] == 59)][t -%= 1] {};
    if[t > 0 && ib1[p +% t -% 1] == 125] {
        return 0;
    };
    return 1;
}

// ── the session ─────────────────────────────────────────────────────────

func count_lines[p: i64, n: i64] return[i64] {
    mut c: i64 = 0;
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        if[ib1[p +% i] == 10] {
            set c += 1;
        };
    };
    return c;
}

mut G_rline: i64 = 0; // the line the extra statement starts on

// the session text with the extra statement (0: none) and the extra
// declaration replacing any of the same name (0: none)
func session_text[extra: i64, xdecl: i64, xname: i64, xnlen: i64] return[i64] {
    expr b = buf_new[4096];
    buf_cstr[b, "// the REPL's session (sigc repl)\nuse[std::io as __repl_io];\n"];
    mut i: i64 = 0;
    limit[i < vec_len[G_rstmts]][i +%= 1] {
        buf_cstr[b, cstr_at[vec_at[G_rstmts, i]]];
        buf_cstr[b, "\n"];
    };
    set G_rline = count_lines[buf_data[b], buf_len[b]] +% 1;
    if[extra != 0] {
        buf_cstr[b, cstr_at[extra]];
        buf_cstr[b, "\n"];
    };
    set i = 0;
    limit[i < vec_len[G_rdecls]][i +%= 1] {
        expr d: cstr = cstr_at[vec_at[G_rdecls, i]];
        if[xname != 0 && decl_named[cstr_addr[d], xname, xnlen] == 1] {
            continue;
        };
        buf_cstr[b, d];
        buf_cstr[b, "\n"];
    };
    if[xdecl != 0] {
        buf_cstr[b, cstr_at[xdecl]];
        buf_cstr[b, "\n"];
    };
    return b;
}

func decl_named[d: i64, name: i64, nlen: i64] return[i64] {
    expr n = cstr_len[cstr_at[d]];
    if[classify[d, n] != 1] {
        return 0;
    };
    if[G_dnlen == nlen && mem_eq[G_dname, nlen, cstr_at[name], nlen] == 1] {
        return 1;
    };
    return 0;
}

func cat2r[a: i64, b_text: cstr] return[i64] {
    expr o = buf_new[64];
    buf_cstr[o, cstr_at[a]];
    buf_cstr[o, b_text];
    return buf_cstr_copy[o];
}

// compile the session text to sigIL; 1 when it compiled (errors shown if
// show is 1)
func compile_session[b: i64, show: i64] return[i64] {
    expr src: cstr = cstr_at[cat2r[G_rdir, "session.sigs"]];
    expr il: cstr  = cstr_at[cat2r[G_rdir, "session.sigil"]];
    expr log       = cat2r[G_rdir, "session.log"];
    write_file[src, b];
    expr av = vec_new[];
    vec_push[av, gget_G_self[]];
    vec_push[av, src];
    vec_push[av, "-S"];
    vec_push[av, "-o"];
    vec_push[av, il];
    expr pid = drv_spawn[av, log, 1];
    if[pid < 0] {
        return 0;
    };
    drv_wait[pid];
    if[drv_wstatus[] == 0] {
        return 1;
    };
    if[show == 1] {
        expr lb = read_file[log];
        if[lb != 0] {
            err_mem_r[buf_data[lb], buf_len[lb]];
        };
    };
    return 0;
}

func err_mem_r[p: i64, n: i64] {
    fd_write_all[2, p, n];
}

// load the compiled session into the interpreter and run the new input
func run_step[argv: i64] return[i64] {
    expr il = cat2r[G_rdir, "session.sigil"];
    if[vec_len[G_rstmts] == 0] {
        // declarations only: no main yet, nothing to run
        return 0;
    };
    if[G_rsteps == 0] {
        interp_init[];
        if[interp_load[il] != 0] {
            return 1;
        };
        if[interp_load[cstr_addr[drv_tool["SIGMA_RUNTIME", "runtime/sigma_rt.sigil"]]] != 0] {
            return 1;
        };
        interp_link[];
        set G_rsteps = 1;
        interp_step[1, G_rline, 1, argv];
        return 0;
    };
    interp_reload[];
    if[interp_load[il] != 0] {
        return 1;
    };
    interp_link[];
    set G_rsteps += 1;
    interp_step[0, G_rline, 1, argv];
    return 0;
}

// one input: compile it into the session and run it; 1 when it was kept
func take_input[text: i64, argv: i64] return[i64] {
    expr n = cstr_len[cstr_at[text]];
    expr k = classify[text, n];
    if[k != 0] {
        // a declaration: kept when the session compiles with it
        mut name: i64 = 0;
        mut nlen: i64 = 0;
        if[k == 1] {
            set name = G_dname;
            set nlen = G_dnlen;
        };
        expr b = session_text[0, text, name, nlen];
        if[compile_session[b, 1] == 0] {
            return 0;
        };
        // drop what it replaces, then keep it
        expr keep  = vec_new[];
        mut i: i64 = 0;
        limit[i < vec_len[G_rdecls]][i +%= 1] {
            expr d: cstr = cstr_at[vec_at[G_rdecls, i]];
            if[name == 0 || decl_named[cstr_addr[d], name, nlen] == 0] {
                vec_push[keep, d];
            };
        };
        vec_push[keep, cstr_at[text]];
        set G_rdecls = keep;
        run_step[argv];
        return 1;
    };
    mut stmt: i64 = with_semi[text];
    mut ok: i64   = 0;
    if[is_expr_input[text, n] == 1] {
        // show it: print it, if it is something print takes
        mut t: i64 = n;
        limit[t > 0 && (ib1[text +% t -% 1] == 32 || ib1[text +% t -% 1] == 59)][t -%= 1] {};
        expr w = buf_new[n +% 64];
        buf_cstr[w, "__repl_io::print["];
        buf_mem[w, text, t];
        buf_cstr[w, ", \"\\n\"];"];
        expr shown = buf_cstr_copy[w];
        if[compile_session[session_text[shown, 0, 0, 0], 0] == 1] {
            set stmt = shown;
            set ok   = 1;
        };
    };
    if[ok == 0 && compile_session[session_text[stmt, 0, 0, 0], 1] == 0] {
        return 0;
    };
    vec_push[G_rstmts, cstr_at[stmt]];
    run_step[argv];
    return 1;
}

// text with a ; at its end when it has none (block statements take one too)
func with_semi[text: i64] return[i64] {
    expr n     = cstr_len[cstr_at[text]];
    mut t: i64 = n;
    limit[t > 0 && (ib1[text +% t -% 1] == 32 || ib1[text +% t -% 1] == 10)][t -%= 1] {};
    if[t > 0 && ib1[text +% t -% 1] == 59] {
        return text;
    };
    return cat2r[text, ";"];
}

func run_dir_r[] return[i64] {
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
    // one directory per REPL: two sessions never share files
    buf_cstr[b, "/sigma/repl/"];
    buf_cstr[b, cstr_at[int_text[fe_syscall[SYS_GETPID, cstr_at[0], 0, 0, 0, 0]]]];
    buf_cstr[b, "/"];
    return buf_cstr_copy[b];
}

// the session's directory goes when the REPL ends
func repl_cleanup[] {
    rmtree[G_rdir];
    fe_syscall[SYS_RMDIR, cstr_at[G_rdir], 0, 0, 0, 0];
}

// sigc repl (argv[1] is "repl"), or sigc run with no file
export func repl_cli[argc: i64, argv: i64] return[i64] {
    @unsafe {
        set G_rdir = run_dir_r[];
        mkdir_parents[cat2r[G_rdir, "x"]];
        set G_rstmts = vec_new[];
        set G_rdecls = vec_new[];
        set G_rsteps = 0;
        // the program's argv: "repl", then the environment, as a process has it
        expr envp   = drv_envp[];
        mut ne: i64 = 0;
        limit[deref[bitcast[envp +% ne *% 8, rawptr], i64] != 0][ne +%= 1] {};
        expr pa                             = fe_alloc[(ne +% 3) *% 8];
        set deref[bitcast[pa, rawptr], i64] = cstr_addr["repl"];
        mut j: i64                          = 0;
        limit[j < ne][j +%= 1] {
            set deref[bitcast[pa +% (2 +% j) *% 8, rawptr], i64] = deref[bitcast[envp +% j *% 8, rawptr], i64];
        };
        // TCGETS on stdin answers only for a terminal
        expr tio = fe_alloc[64];
        if[fe_syscall[SYS_IOCTL, cstr_at[0], 21505, tio, 0, 0] == 0] {
            set G_tty = 1;
        };
        prompt["SigScript REPL (sigc repl) — :help for commands, :quit or Ctrl-D to leave\n"];
        limit {
            prompt["sigs> "];
            expr b = buf_new[256];
            if[read_line[b] == 0] {
                prompt["\n"];
                repl_cleanup[];
                return 0;
            };
            limit[open_depth[buf_data[b], buf_len[b]] > 0] {
                prompt["....> "];
                buf_byte[b, 10];
                if[read_line[b] == 0] {
                    break;
                };
            };
            expr text = buf_cstr_copy[b];
            expr n    = cstr_len[cstr_at[text]];
            expr s0   = skip_ws[text, n, 0];
            if[s0 >= n] {
                continue;
            };
            if[ib1[text +% s0] == 58] {
                expr cmd = text +% s0;
                if[range_is[cmd, n -% s0, ":quit"] == 1 || range_is[cmd, n -% s0, ":q"] == 1] {
                    repl_cleanup[];
                    return 0;
                };
                if[range_is[cmd, n -% s0, ":list"] == 1] {
                    expr sb = session_text[0, 0, 0, 0];
                    say_mem[buf_data[sb], buf_len[sb]];
                    continue;
                };
                if[range_is[cmd, n -% s0, ":reset"] == 1] {
                    set G_rstmts = vec_new[];
                    set G_rdecls = vec_new[];
                    set G_rsteps = 0;
                    say[cstr_addr["session cleared\n"]];
                    continue;
                };
                say[cstr_addr[":list    the session so far\n:reset   start over\n:quit    leave (or Ctrl-D)\n"]];
                say[cstr_addr["A statement runs once; an expression is shown; a declaration (func, store, const, use ...) joins the session, replacing one of the same name.\n"]];
                continue;
            };
            take_input[text, pa];
        };
        return 0;
    };
}
