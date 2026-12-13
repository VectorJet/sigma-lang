/*
 * driver/progress — the live progress footer every long sigc command shows
 * (sigc build, a program's compile, sigc test, nit, fmt, make ci). One
 * renderer, in the compiler: std's tools and the repo's gate script only
 * send it events (see "events" below).
 *
 * While running, three lines on stderr, redrawn in place every 50 ms, so the
 * terminal never changes height until something has to be printed:
 *
 *     ⠹ sigc build · 18/24 modules · 0.34s
 *     [▰▰▰▰▰▰▰▰▰▰▰▰▰▰▱▱▱▱▱▱] 75% · sigIL → x86_64
 *       └─ core::mpn, std::mem::arena
 *
 * Line 1 is the command, the count and a ticking clock; line 2 the bar and
 * the current phase; line 3 the 1–3 units being worked on right now. Lines
 * persisted above it (a finished suite, a failure) stay in the scrollback;
 * at the end the block is erased and one receipt line is left:
 *
 *     ✓ built out/app (24 modules, 18.4 MB peak, 0.41s)
 *
 * One bar style everywhere (▰▱). Glyphs fall back to ASCII (# . + x +- ->) when the locale is not UTF-8,
 * TERM=dumb or SIGMA_ASCII is set. When stderr is not a terminal (or
 * SIGMA_PLAIN is set) nothing is redrawn: only the persisted lines and the
 * receipt are printed, on stdout, so logs hold no escape codes.
 *
 * Anything else the compiler writes to stdout or stderr first takes the
 * footer off the screen (core/rt fd_write_all), and a tool run under
 * `sigc progress` has its output read through a pipe and printed above the
 * footer, so diagnostics never land inside it.
 *
 * ── events ──────────────────────────────────────────────────────────────
 * A program run by `sigc progress CMD...` (and the tools sigc test, nit,
 * fmt and build run) finds the event pipe's fd in SIGMA_PROGRESS_FD and
 * writes lines of tab-separated fields:
 *
 *     begin  CMD NOUN TOTAL           a session: "sigc test" "suites" 15
 *     count  DONE TOTAL               units finished, of how many
 *     cases  DONE TOTAL               the finer count (test cases)
 *     phase  TEXT                     what is happening now
 *     start  NAME / stop NAME         a unit is being worked on / is not
 *     ok     TEXT                     persisted: "✓ TEXT"
 *     fail   TEXT                     persisted: "✗ TEXT"
 *     note   TEXT                     persisted as it is
 *     end    ok|fail TEXT             the receipt ("{bar}" is the full bar)
 *
 * The first program to read SIGMA_PROGRESS_FD claims it (sets it to "-"), so
 * the programs it runs in turn stay quiet; a sigc that finds the variable set
 * at all draws nothing of its own.
 */

use[
    SYS_CLOCK_GETTIME,
    SYS_CLOSE,
    SYS_DUP2,
    SYS_EXECVE,
    SYS_FORK,
    SYS_GETPID,
    SYS_GETPPID,
    SYS_GETRUSAGE,
    SYS_IOCTL,
    SYS_PIPE2,
    SYS_PPOLL,
    SYS_PRCTL,
    SYS_READ,
    SYS_WAIT4,
    SYS_WRITE,
    from defs
];
use[
    buf_byte,
    buf_clear,
    buf_cstr,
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
    fe_alloc,
    fe_cstr_of,
    fe_exit,
    fe_keep_begin,
    fe_keep_end,
    fe_syscall,
    rt_cursor_hidden,
    rt_footer,
    rt_footer_set,
    from rt
];
use[drv_envp, drv_getenv, drv_plain, drv_tty, drv_utf8, drv_which from sigma::compiler::driver::driver];
use[cat2, int_text, vec_at, vec_len, vec_new, vec_push from util];
use[cli_argv_at from sigma::compiler::cli::args];

// 0: off (another process draws, or nothing began); 1: live on a
// terminal; 2: plain (persisted lines and the receipt only, on stdout)
mut G_pr_mode: i64   = 0;
mut G_pr_set: i64    = 0; // pr_setup ran
mut G_pr_utf: i64    = 0;
mut G_pr_cols: i64   = 80;
mut G_pr_begun: i64  = 0;
mut G_pr_cmd: i64    = 0;
mut G_pr_noun: i64   = 0;
mut G_pr_phase: i64  = 0;
mut G_pr_done: i64   = 0;
mut G_pr_total: i64  = 0;
mut G_pr_cd: i64     = 0;
mut G_pr_ct: i64     = 0;
mut G_pr_t0: i64     = 0;
mut G_pr_last: i64   = 0;
mut G_pr_tick: i64   = 0;
mut G_pr_lines: i64  = 0; // the footer's lines on screen
mut G_pr_hidden: i64 = 0;

// the units being worked on: up to 8 names (cstr addresses), 0 = free
const PR_SLOTS: i64 = 8;
mut G_pr_act: i64   = 0;

// ── the clock ────────────────────────────────────────────────────────────

export func pr_now_ms[] return[i64] {
    @unsafe {
        mut ts: array[i64, 2];
        fe_syscall[SYS_CLOCK_GETTIME, cstr_at[1], bitcast[addr[ts[0]], i64], 0, 0, 0]; // CLOCK_MONOTONIC
        return ts[0] *% 1000 +% ts[1] / 1000000;
    };
}

// elapsed ms as "0.34s" (under 10 s), "12.3s" (under a minute), else m:ss
func pr_clock_into[b: i64, ms: i64] {
    if[ms < 10000] {
        buf_int[b, ms / 1000];
        buf_byte[b, '.' as i64];
        expr c = ms % 1000 / 10;
        if[c < 10] {
            buf_byte[b, '0' as i64];
        };
        buf_int[b, c];
        buf_byte[b, 's' as i64];
        return;
    };
    if[ms < 60000] {
        buf_int[b, ms / 1000];
        buf_byte[b, '.' as i64];
        buf_int[b, ms % 1000 / 100];
        buf_byte[b, 's' as i64];
        return;
    };
    expr s = ms / 1000;
    buf_int[b, s / 60];
    buf_byte[b, ':' as i64];
    if[s % 60 < 10] {
        buf_byte[b, '0' as i64];
    };
    buf_int[b, s % 60];
}

// ── setup ────────────────────────────────────────────────────────────────

// the terminal's width (TIOCGWINSZ on stderr), at least 20
func pr_width[] return[i64] {
    @unsafe {
        mut ws: array[u16, 4];
        set ws[1] = (0) as u16;
        if[fe_syscall[SYS_IOCTL, cstr_at[2], 21523, bitcast[addr[ws[0]], i64], 0, 0] == 0] {
            expr c = ws[1] as i64;
            if[c >= 20] {
                return c;
            };
        };
        return 80;
    };
}

// is there an outer renderer? SIGMA_PROGRESS_FD set at all (a number: the
// pipe; "-": claimed by a tool above this one)
export func pr_outer[] return[i64] {
    return (drv_getenv["SIGMA_PROGRESS_FD"] != 0) as i64;
}

// decide how this process shows progress (once): live on a terminal, plain,
// or not at all when an outer renderer exists
export func pr_setup[] {
    if[G_pr_set == 1] {
        return;
    };
    set G_pr_set  = 1;
    set G_pr_mode = 0;
    if[pr_outer[] == 1] {
        return;
    };
    expr asc     = drv_getenv["SIGMA_ASCII"];
    set G_pr_utf = drv_utf8[];
    if[asc != 0 && byte_of[asc] != 0] {
        set G_pr_utf = 0;
    };
    if[drv_tty[2] == 1 && drv_plain[] == 0] {
        set G_pr_mode = 1;
        set G_pr_cols = pr_width[];
    } else {
        set G_pr_mode = 2;
    };
}

export func pr_live[] return[i64] {
    return (G_pr_mode == 1 && G_pr_begun == 1) as i64;
}

export func pr_mode[] return[i64] {
    pr_setup[];
    return G_pr_mode;
}

// a session: cmd ("sigc build"), noun ("modules"), total units (style is
// kept for the event format; every bar is ▰▱)
export func pr_begin[cmd: cstr, noun: cstr, total: i64, style: i64] {
    pr_setup[];
    if[G_pr_mode == 0] {
        return;
    };
    set G_pr_cmd   = cstr_addr[cmd];
    set G_pr_noun  = cstr_addr[noun];
    set G_pr_total = total;
    set G_pr_done  = 0;
    set G_pr_cd    = 0;
    set G_pr_ct    = 0;
    set G_pr_phase = 0;
    set G_pr_t0    = pr_now_ms[];
    set G_pr_last  = 0;
    if[G_pr_act == 0] {
        set G_pr_act = fe_alloc[PR_SLOTS *% 8];
    };
    pr_act_clear[];
    set G_pr_begun = 1;
    if[G_pr_mode == 1 && G_pr_hidden == 0] {
        set G_pr_hidden = 1;
        rt_cursor_hidden[1];
        pr_raw["?25l"];
    };
}

export func pr_elapsed_ms[] return[i64] {
    return pr_now_ms[] -% G_pr_t0;
}

// ── state ────────────────────────────────────────────────────────────────

func pr_act_clear[] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < PR_SLOTS][i +%= 1] {
            set deref[bitcast[G_pr_act +% i *% 8, rawptr], i64] = 0;
        };
    };
}

export func pr_total[n: i64] {
    set G_pr_total = n;
}

export func pr_count[done: i64, total: i64] {
    set G_pr_done  = done;
    set G_pr_total = total;
    pr_draw[0];
}

export func pr_step[] {
    set G_pr_done +%= 1;
    pr_draw[0];
}

export func pr_cases[done: i64, total: i64] {
    set G_pr_cd = done;
    set G_pr_ct = total;
    pr_draw[0];
}

export func pr_phase[text_in: cstr] {
    set G_pr_phase = cstr_addr[text_in];
    pr_draw[1];
}

export func pr_start[name: cstr] {
    if[G_pr_begun == 0] {
        return;
    };
    @unsafe {
        mut i: i64 = 0;
        limit[i < PR_SLOTS][i +%= 1] {
            if[deref[bitcast[G_pr_act +% i *% 8, rawptr], i64] == 0] {
                set deref[bitcast[G_pr_act +% i *% 8, rawptr], i64] = cstr_addr[name];
                break;
            };
        };
    };
    pr_draw[0];
}

export func pr_stop[name: cstr] {
    if[G_pr_begun == 0] {
        return;
    };
    @unsafe {
        mut i: i64 = 0;
        limit[i < PR_SLOTS][i +%= 1] {
            expr a = deref[bitcast[G_pr_act +% i *% 8, rawptr], i64];
            if[a != 0 && cstr_eq[a, name] == 1] {
                set deref[bitcast[G_pr_act +% i *% 8, rawptr], i64] = 0;
                break;
            };
        };
    };
}

// ── text ─────────────────────────────────────────────────────────────────

// ESC [ tail into b
func pr_csi[b: i64, tail: cstr] {
    buf_byte[b, 27];
    buf_byte[b, '[' as i64];
    buf_cstr[b, tail];
}

// ESC [ s on stderr
func pr_raw[s: cstr] {
    expr b = buf_new[16];
    pr_csi[b, s];
    fe_syscall[SYS_WRITE, cstr_at[2], buf_data[b], buf_len[b], 0, 0];
}

// glyph g (UTF-8) or its ASCII stand-in
func pr_g[b: i64, g: cstr, a: cstr] {
    if[G_pr_utf == 1] {
        buf_cstr[b, g];
    } else {
        buf_cstr[b, a];
    };
}

// text into b; without UTF-8 the glyphs the tools send become ASCII
func pr_text[b: i64, p: i64, n: i64] {
    if[G_pr_utf == 1] {
        buf_mem[b, p, n];
        return;
    };
    mut i: i64 = 0;
    limit[i < n] {
        expr c = byte_at[p, i];
        if[c < 128] {
            buf_byte[b, c];
            set i +%= 1;
            continue;
        };
        // a multi-byte character: the known glyphs by their bytes
        mut k: i64 = 2;
        if[c >= 240] {
            set k = 4;
        } elif[c >= 224] {
            set k = 3;
        };
        expr c1 = byte_at[p, i +% 1];
        expr c2 = byte_at[p, i +% 2];
        if[c == 194 && c1 == 183] {
            buf_byte[b, '-' as i64]; // ·
        } elif[c == 226 && c1 == 134 && c2 == 146] {
            buf_cstr[b, "->"]; // →
        } elif[c == 226 && c1 == 156 && c2 == 147] {
            buf_byte[b, '+' as i64]; // ✓
        } elif[c == 226 && c1 == 156 && c2 == 151] {
            buf_byte[b, 'x' as i64]; // ✗
        } elif[c == 226 && c1 == 150 && (c2 == 176 || c2 == 136)] {
            buf_byte[b, '#' as i64]; // ▰ █
        } elif[c == 226 && c1 == 150 && (c2 == 177 || c2 == 145)] {
            buf_byte[b, '.' as i64]; // ▱ ░
        } elif[c == 226 && c1 == 148 && (c2 == 148 || c2 == 156)] {
            buf_byte[b, '+' as i64]; // └ ├
        } elif[c == 226 && c1 == 148 && c2 == 128] {
            buf_byte[b, '-' as i64]; // ─
        } elif[c == 226 && c1 == 128 && c2 == 166] {
            buf_cstr[b, "..."]; // …
        } else {
            buf_byte[b, '?' as i64];
        };
        set i +%= k;
    };
}

func pr_text_c[b: i64, s: i64] {
    if[s != 0] {
        pr_text[b, s, cstr_len[cstr_at[s]]];
    };
}

// line [from, end of b) cut to the terminal's width, by characters
func pr_fit[b: i64, at0: i64] {
    @unsafe {
        expr w       = G_pr_cols -% 1;
        expr p       = buf_data[b];
        expr n       = buf_len[b];
        mut vis: i64 = 0;
        mut i: i64   = at0;
        limit[i < n][i +%= 1] {
            if[(byte_at[p, i] & 192) != 128] {
                set vis +%= 1;
                if[vis > w] {
                    // cut at the start of this character
                    set deref[bitcast[b +% 8, rawptr], i64] = i;
                    return;
                };
            };
        };
    };
}

func pr_bar[b: i64, width: i64, done: i64, total: i64] {
    mut f: i64 = 0;
    if[total > 0] {
        set f = done *% width / total;
    };
    if[f > width] {
        set f = width;
    };
    mut i: i64 = 0;
    limit[i < width][i +%= 1] {
        if[i < f] {
            pr_g[b, "▰", "#"];
        } elif[i == f && f > 0 && G_pr_utf != 0] {
            // the head of a moving bar chews: Σ open, ≡ shut
            if[(G_pr_tick / 4) % 2 == 0] {
                buf_cstr[b, "Σ"];
            } else {
                buf_cstr[b, "≡"];
            };
        } else {
            pr_g[b, "▱", "."];
        };
    };
}

// a 3-cell block moving back and forth over width cells
func pr_bounce[b: i64, width: i64] {
    expr span   = width -% 3;
    mut at: i64 = (G_pr_tick / 2) % (span *% 2);
    if[at > span] {
        set at = span *% 2 -% at;
    };
    mut i: i64 = 0;
    limit[i < width][i +%= 1] {
        if[i >= at && i < at +% 3] {
            pr_g[b, "▰", "#"];
        } else {
            pr_g[b, "▱", "."];
        };
    };
}

// the spinner: "dots" from cli-spinners (⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏), | / - \ in ASCII
func pr_spin[b: i64] {
    expr k = G_pr_tick % 10;
    if[G_pr_utf == 0] {
        expr a = k % 4;
        if[a == 0] { buf_byte[b, '|' as i64]; };
        if[a == 1] { buf_byte[b, '/' as i64]; };
        if[a == 2] { buf_byte[b, '-' as i64]; };
        if[a == 3] { buf_byte[b, '\\' as i64]; };
        return;
    };
    if[k == 0] { buf_cstr[b, "⠋"]; };
    if[k == 1] { buf_cstr[b, "⠙"]; };
    if[k == 2] { buf_cstr[b, "⠹"]; };
    if[k == 3] { buf_cstr[b, "⠸"]; };
    if[k == 4] { buf_cstr[b, "⠼"]; };
    if[k == 5] { buf_cstr[b, "⠴"]; };
    if[k == 6] { buf_cstr[b, "⠦"]; };
    if[k == 7] { buf_cstr[b, "⠧"]; };
    if[k == 8] { buf_cstr[b, "⠇"]; };
    if[k == 9] { buf_cstr[b, "⠏"]; };
}

func pr_sep[b: i64] {
    pr_g[b, " · ", " - "];
}

// ── drawing ──────────────────────────────────────────────────────────────

mut G_pr_buf: i64 = 0;

// the three lines, in place; at most every 50 ms unless force
export func pr_draw[force: i64] {
    if[G_pr_mode != 1 || G_pr_begun == 0] {
        return;
    };
    expr now = pr_now_ms[];
    if[force == 0 && now -% G_pr_last < 50] {
        return;
    };
    set G_pr_last = now;
    set G_pr_tick +%= 1;
    if[G_pr_buf == 0] {
        expr k       = fe_keep_begin[];
        set G_pr_buf = buf_new[1024];
        fe_keep_end[k];
    };
    expr b = G_pr_buf;
    buf_clear[b];
    expr up = rt_footer[];
    if[up > 0] {
        // back to the footer's first line: the redraw overwrites it
        buf_byte[b, 27];
        buf_byte[b, '[' as i64];
        buf_int[b, up];
        buf_byte[b, 'A' as i64];
    };
    // line 1: the command, the count, the clock
    buf_byte[b, 13];
    mut l0: i64 = buf_len[b];
    pr_spin[b];
    buf_byte[b, ' ' as i64];
    pr_text_c[b, G_pr_cmd];
    if[G_pr_total > 0] {
        pr_sep[b];
        buf_int[b, G_pr_done];
        buf_byte[b, '/' as i64];
        buf_int[b, G_pr_total];
        buf_byte[b, ' ' as i64];
        pr_text_c[b, G_pr_noun];
    } elif[G_pr_done > 0] {
        // a count with no total yet (tests registered as they run)
        pr_sep[b];
        buf_int[b, G_pr_done];
        buf_byte[b, ' ' as i64];
        pr_text_c[b, G_pr_noun];
    };
    if[G_pr_ct > 0] {
        buf_cstr[b, " ("];
        buf_int[b, G_pr_cd];
        buf_byte[b, '/' as i64];
        buf_int[b, G_pr_ct];
        buf_cstr[b, " cases)"];
    } elif[G_pr_cd > 0] {
        // cases counted, their total not known yet
        buf_cstr[b, " ("];
        buf_int[b, G_pr_cd];
        buf_cstr[b, " cases)"];
    };
    pr_sep[b];
    pr_clock_into[b, now -% G_pr_t0];
    pr_fit[b, l0];
    pr_csi[b, "K\n"];
    // line 2: the bar, the percentage, the phase
    set l0     = buf_len[b];
    mut d: i64 = G_pr_done;
    mut t: i64 = G_pr_total;
    if[G_pr_ct > 0] {
        set d = G_pr_cd;
        set t = G_pr_ct;
    };
    buf_byte[b, '[' as i64];
    if[t > 0] {
        pr_bar[b, 20, d, t];
        buf_cstr[b, "] "];
        mut pct: i64 = d *% 100 / t;
        if[pct > 100] {
            set pct = 100;
        };
        buf_int[b, pct];
        buf_byte[b, '%' as i64];
    } else {
        // no total: a block of three bouncing across
        pr_bounce[b, 20];
        buf_byte[b, ']' as i64];
    };
    if[G_pr_phase != 0] {
        pr_sep[b];
        pr_text_c[b, G_pr_phase];
    };
    pr_fit[b, l0];
    pr_csi[b, "K\n"];
    // line 3: what is being worked on
    set l0 = buf_len[b];
    buf_cstr[b, "  "];
    pr_g[b, "└─ ", "+- "];
    mut shown: i64 = 0;
    @unsafe {
        mut i: i64 = 0;
        limit[i < PR_SLOTS][i +%= 1] {
            expr a = deref[bitcast[G_pr_act +% i *% 8, rawptr], i64];
            if[a != 0] {
                if[shown == 3] {
                    pr_g[b, ", …", ", ..."];
                    break;
                };
                if[shown > 0] {
                    buf_cstr[b, ", "];
                };
                pr_text_c[b, a];
                set shown +%= 1;
            };
        };
    };
    if[shown == 0] {
        pr_g[b, "…", "..."];
    };
    pr_fit[b, l0];
    pr_csi[b, "K\n"];
    fe_syscall[SYS_WRITE, cstr_at[2], buf_data[b], buf_len[b], 0, 0];
    rt_footer_set[3];
}

// take the footer off the screen (it comes back at the next draw)
export func pr_clear[] {
    if[rt_footer[] > 0] {
        expr b = buf_new[32];
        buf_byte[b, 27];
        buf_byte[b, '[' as i64];
        buf_int[b, rt_footer[]];
        buf_byte[b, 'A' as i64];
        pr_csi[b, "J"];
        fe_syscall[SYS_WRITE, cstr_at[2], buf_data[b], buf_len[b], 0, 0];
        rt_footer_set[0];
    };
}

// a persisted line: above the footer (live), or on stdout (plain).
// mark: 0 none, 1 ✓, 2 ✗
export func pr_persist[mark: i64, p: i64, n: i64] {
    if[G_pr_mode == 0] {
        return;
    };
    expr b = buf_new[n +% 32];
    if[mark == 1] {
        pr_g[b, "✓ ", "+ "];
    } elif[mark == 2] {
        pr_g[b, "✗ ", "x "];
    };
    pr_text[b, p, n];
    buf_byte[b, 10];
    if[G_pr_mode == 1] {
        pr_clear[];
        fe_syscall[SYS_WRITE, cstr_at[2], buf_data[b], buf_len[b], 0, 0];
        pr_draw[1];
    } else {
        fe_syscall[SYS_WRITE, cstr_at[1], buf_data[b], buf_len[b], 0, 0];
    };
}

export func pr_persist_c[mark: i64, s: cstr] {
    pr_persist[mark, cstr_addr[s], cstr_len[s]];
}

// peak resident memory of this process and its children, in KiB
export func pr_peak_kib[] return[i64] {
    @unsafe {
        mut ru: array[i64, 18];
        mut best: i64 = 0;
        if[fe_syscall[SYS_GETRUSAGE, cstr_at[0], bitcast[addr[ru[0]], i64], 0, 0, 0] == 0] {
            set best = ru[4]; // ru_maxrss
        };
        if[fe_syscall[SYS_GETRUSAGE, cstr_at[0 -% 1], bitcast[addr[ru[0]], i64], 0, 0, 0] == 0] {
            if[ru[4] > best] {
                set best = ru[4];
            };
        };
        return best;
    };
}

// "18.4 MB" for KiB k
export func pr_mb_into[b: i64, k: i64] {
    buf_int[b, k / 1024];
    buf_byte[b, '.' as i64];
    buf_int[b, k % 1024 *% 10 / 1024];
    buf_cstr[b, " MB"];
}

export func pr_clock_text[b: i64] {
    pr_clock_into[b, pr_elapsed_ms[]];
}

// the end: the footer erased, the receipt left (mark 1 ✓ / 2 ✗; "{bar}"
// in the text is the session's full bar)
export func pr_end[mark: i64, p: i64, n: i64] {
    if[G_pr_begun == 0 || G_pr_mode == 0] {
        set G_pr_begun = 0;
        return;
    };
    expr b     = buf_new[n +% 128];
    mut i: i64 = 0;
    limit[i < n] {
        if[i +% 5 <= n && byte_at[p, i] == '{' as i64 && byte_at[p, i +% 1] == 'b' as i64
            && byte_at[p, i +% 2] == 'a' as i64 && byte_at[p, i +% 3] == 'r' as i64
            && byte_at[p, i +% 4] == '}' as i64] {
            pr_bar[b, 16, 1, 1];
            set i +%= 5;
        } else {
            buf_byte[b, byte_at[p, i]];
            set i +%= 1;
        };
    };
    pr_persist_end[mark, b];
}

func pr_persist_end[mark: i64, b: i64] {
    if[G_pr_mode == 1] {
        pr_clear[];
    };
    set G_pr_begun = 0;
    // the receipt is printed whole (its glyphs were already chosen)
    expr o = buf_new[buf_len[b] +% 16];
    if[mark == 1] {
        pr_g[o, "✓ ", "+ "];
    } elif[mark == 2] {
        pr_g[o, "✗ ", "x "];
    };
    pr_text[o, buf_data[b], buf_len[b]];
    buf_byte[o, 10];
    mut fd: i64 = 1;
    if[G_pr_mode == 1] {
        set fd = 2;
    };
    fe_syscall[SYS_WRITE, cstr_at[fd], buf_data[o], buf_len[o], 0, 0];
    if[G_pr_hidden == 1] {
        set G_pr_hidden = 0;
        pr_raw["?25h"];
        rt_cursor_hidden[0];
    };
}

// the end without a receipt (a failure whose diagnostics already printed)
export func pr_abort[] {
    if[G_pr_mode == 1] {
        pr_clear[];
    };
    set G_pr_begun = 0;
    if[G_pr_hidden == 1] {
        set G_pr_hidden = 0;
        pr_raw["?25h"];
        rt_cursor_hidden[0];
    };
}

// ── waiting with the clock ticking ──────────────────────────────────────

// sleep up to ms, or until fd (when >= 0) is readable -> 1 when readable
export func pr_poll[fd: i64, ms: i64] return[i64] {
    @unsafe {
        mut ts: array[i64, 2];
        set ts[0] = ms / 1000;
        set ts[1] = ms % 1000 *% 1000000;
        mut pf: array[i64, 1];
        set pf[0] = 0;
        if[fd >= 0] {
            // struct pollfd { int fd; short events = POLLIN; short revents; }
            set pf[0] = (fd & 4294967295) | (1 << 32);
            expr r    = fe_syscall[SYS_PPOLL, cstr_at[bitcast[addr[pf[0]], i64]], 1, bitcast[addr[ts[0]], i64], 0, 8];
            return (r > 0) as i64;
        };
        fe_syscall[SYS_PPOLL, cstr_at[0], 0, bitcast[addr[ts[0]], i64], 0, 8];
        return 0;
    };
}

// ── sigc progress CMD...: a tool's events and output under the footer ────

// field k (from 0) of a tab-separated event line [p, p+n) -> its start in
// G_pr_fs, its length in G_pr_fn; 0 when there is no such field
mut G_pr_fs: i64 = 0;
mut G_pr_fn: i64 = 0;

func pr_field[p: i64, n: i64, k: i64] return[i64] {
    mut i: i64 = 0;
    mut f: i64 = 0;
    mut s: i64 = 0;
    limit[i <= n][i +%= 1] {
        if[i == n || byte_at[p, i] == 9] {
            if[f == k] {
                set G_pr_fs = p +% s;
                set G_pr_fn = i -% s;
                return 1;
            };
            set f +%= 1;
            set s = i +% 1;
        };
    };
    set G_pr_fs = p +% n;
    set G_pr_fn = 0;
    return 0;
}

// field k as a new cstr ("" when missing)
func pr_fcopy[p: i64, n: i64, k: i64] return[i64] {
    pr_field[p, n, k];
    return fe_cstr_of[G_pr_fs, G_pr_fn];
}

func pr_fint[p: i64, n: i64, k: i64] return[i64] {
    pr_field[p, n, k];
    mut v: i64 = 0;
    mut i: i64 = 0;
    limit[i < G_pr_fn][i +%= 1] {
        expr c = byte_at[G_pr_fs, i];
        if[c >= '0' as i64 && c <= '9' as i64] {
            set v = v *% 10 +% c -% 48;
        };
    };
    return v;
}

// the verb of an event line is field 0
func pr_verb[p: i64, n: i64, w: cstr] return[i64] {
    pr_field[p, n, 0];
    expr wl = cstr_len[w];
    if[G_pr_fn != wl] {
        return 0;
    };
    mut i: i64 = 0;
    limit[i < wl][i +%= 1] {
        if[byte_at[G_pr_fs, i] != byte_at[cstr_addr[w], i]] {
            return 0;
        };
    };
    return 1;
}

mut G_pr_ended: i64 = 0;

// one event line
func pr_event[p: i64, n: i64] {
    if[pr_verb[p, n, "begin"] == 1] {
        expr cmd  = pr_fcopy[p, n, 1];
        expr noun = pr_fcopy[p, n, 2];
        expr tot  = pr_fint[p, n, 3];
        expr st   = 1;
        // a session already running (the placeholder) keeps its clock
        expr t0  = G_pr_t0;
        expr was = G_pr_begun;
        pr_begin[cstr_at[cmd], cstr_at[noun], tot, st];
        if[was == 1] {
            set G_pr_t0 = t0;
        };
        set G_pr_ended = 0;
        pr_draw[1];
    } elif[pr_verb[p, n, "count"] == 1] {
        pr_count[pr_fint[p, n, 1], pr_fint[p, n, 2]];
    } elif[pr_verb[p, n, "cases"] == 1] {
        pr_cases[pr_fint[p, n, 1], pr_fint[p, n, 2]];
    } elif[pr_verb[p, n, "phase"] == 1] {
        pr_phase[cstr_at[pr_fcopy[p, n, 1]]];
    } elif[pr_verb[p, n, "start"] == 1] {
        pr_start[cstr_at[pr_fcopy[p, n, 1]]];
    } elif[pr_verb[p, n, "stop"] == 1] {
        pr_field[p, n, 1];
        pr_stop[cstr_at[fe_cstr_of[G_pr_fs, G_pr_fn]]];
        pr_draw[0];
    } elif[pr_verb[p, n, "ok"] == 1] {
        pr_field[p, n, 1];
        pr_persist[1, G_pr_fs, (p +% n) -% G_pr_fs];
    } elif[pr_verb[p, n, "fail"] == 1] {
        pr_field[p, n, 1];
        pr_persist[2, G_pr_fs, (p +% n) -% G_pr_fs];
    } elif[pr_verb[p, n, "note"] == 1] {
        pr_field[p, n, 1];
        pr_persist[0, G_pr_fs, (p +% n) -% G_pr_fs];
    } elif[pr_verb[p, n, "end"] == 1] {
        pr_field[p, n, 1];
        mut mark: i64 = 1;
        if[G_pr_fn > 0 && byte_at[G_pr_fs, 0] == 'f' as i64] {
            set mark = 2;
        };
        pr_field[p, n, 2];
        pr_end[mark, G_pr_fs, (p +% n) -% G_pr_fs];
        set G_pr_ended = 1;
    };
}

// a reader's partial line: buffer per fd (events, output)
mut G_pr_evb: i64  = 0;
mut G_pr_outb: i64 = 0;

// the complete lines of buf: events (which 0) or output (which 1); the rest
// stays for the next read (all of it when final)
func pr_lines[buf: i64, which: i64, final: i64] {
    @unsafe {
        expr p     = buf_data[buf];
        expr n     = buf_len[buf];
        mut s: i64 = 0;
        mut i: i64 = 0;
        limit[i < n][i +%= 1] {
            if[byte_at[p, i] == 10] {
                if[which == 0] {
                    pr_event[p +% s, i -% s];
                } else {
                    pr_out[p +% s, i -% s +% 1];
                };
                set s = i +% 1;
            };
        };
        if[final == 1 && s < n] {
            if[which == 1] {
                pr_out[p +% s, n -% s];
            };
            set s = n;
        };
        // keep the tail
        mut j: i64 = 0;
        limit[s +% j < n][j +%= 1] {
            set deref[bitcast[p +% j, rawptr], u8] = deref[bitcast[p +% s +% j, rawptr], u8];
        };
        set deref[bitcast[buf +% 8, rawptr], i64] = n -% s;
    };
}

// the tool's own output, above the footer
func pr_out[p: i64, n: i64] {
    pr_clear[];
    fe_syscall[SYS_WRITE, cstr_at[2], p, n, 0, 0];
}

// read what fd has into buf -> bytes read (0 at EOF, < 0 on error)
func pr_read[fd: i64, buf: i64] return[i64] {
    @unsafe {
        mut tmp: array[u8, 4096];
        expr r = fe_syscall[SYS_READ, cstr_at[fd], bitcast[addr[tmp[0]], i64], 4096, 0, 0];
        if[r > 0] {
            buf_mem[buf, bitcast[addr[tmp[0]], i64], r];
        };
        return r;
    };
}

// poll two fds (-1 = none) for up to ms -> bit 0: a readable, bit 1: b
func pr_poll2[a: i64, b: i64, ms: i64] return[i64] {
    @unsafe {
        mut ts: array[i64, 2];
        set ts[0] = ms / 1000;
        set ts[1] = ms % 1000 *% 1000000;
        mut pf: array[i64, 2];
        mut nf: i64 = 0;
        mut ia: i64 = 0 -% 1;
        mut ib: i64 = 0 -% 1;
        if[a >= 0] {
            set pf[nf] = (a & 4294967295) | (1 << 32);
            set ia     = nf;
            set nf +%= 1;
        };
        if[b >= 0] {
            set pf[nf] = (b & 4294967295) | (1 << 32);
            set ib     = nf;
            set nf +%= 1;
        };
        expr r = fe_syscall[SYS_PPOLL, cstr_at[bitcast[addr[pf[0]], i64]], nf, bitcast[addr[ts[0]], i64], 0, 8];
        if[r <= 0] {
            return 0;
        };
        mut out: i64 = 0;
        // revents (high 16 bits): POLLIN, POLLHUP, POLLERR all mean "read it"
        if[ia >= 0 && ((pf[ia] >> 48) & 65535) != 0] {
            set out = out | 1;
        };
        if[ib >= 0 && ((pf[ib] >> 48) & 65535) != 0] {
            set out = out | 2;
        };
        return out;
    };
}

// the environment with name=value in place of any name=... (a new array)
func pr_env_with[envp: i64, entry: cstr, nlen: i64] return[i64] {
    @unsafe {
        mut n: i64 = 0;
        if[envp != 0] {
            limit[deref[bitcast[envp +% n *% 8, rawptr], i64] != 0][n +%= 1] {};
        };
        expr e     = fe_alloc[(n +% 2) *% 8];
        mut k: i64 = 0;
        mut i: i64 = 0;
        limit[i < n][i +%= 1] {
            expr s        = deref[bitcast[envp +% i *% 8, rawptr], i64];
            mut same: i64 = 1;
            mut j: i64    = 0;
            limit[j < nlen][j +%= 1] {
                if[byte_at[s, j] != byte_at[cstr_addr[entry], j]] {
                    set same = 0;
                    break;
                };
            };
            if[same == 0] {
                set deref[bitcast[e +% k *% 8, rawptr], i64] = s;
                set k +%= 1;
            };
        };
        set deref[bitcast[e +% k *% 8, rawptr], i64]        = cstr_addr[entry];
        set deref[bitcast[e +% (k +% 1) *% 8, rawptr], i64] = 0;
        return e;
    };
}

/*
 * run av (a vector of cstr) with its progress events read from a pipe
 * (SIGMA_PROGRESS_FD) and, on a terminal, its output read through another
 * and printed above the footer; title names the footer until the tool's own
 * begin event -> its exit status. With an outer renderer it simply runs.
 */
export func pr_run[av: i64, title: cstr] return[i64] {
    pr_setup[];
    if[G_pr_mode == 0] {
        return pr_plain_run[av];
    };
    @unsafe {
        mut ep: array[i32, 2];
        mut opp: array[i32, 2];
        if[fe_syscall[SYS_PIPE2, cstr_at[bitcast[addr[ep[0]], i64]], 0, 0, 0, 0] != 0] {
            return pr_plain_run[av];
        };
        expr er      = ep[0] as i64;
        expr ew      = ep[1] as i64;
        mut orr: i64 = 0 -% 1;
        mut ow: i64  = 0 -% 1;
        if[G_pr_mode == 1 && fe_syscall[SYS_PIPE2, cstr_at[bitcast[addr[opp[0]], i64]], 0, 0, 0, 0] == 0] {
            set orr = opp[0] as i64;
            set ow  = opp[1] as i64;
        };
        expr envp = pr_env_with[drv_envp[], cstr_at[cstr_addr[cat2["SIGMA_PROGRESS_FD=", cstr_at[int_text[ew]]]]], 18];
        expr pid  = pr_spawn[av, envp, er, orr, ow];
        fe_syscall[SYS_CLOSE, cstr_at[ew], 0, 0, 0, 0];
        if[ow >= 0] {
            fe_syscall[SYS_CLOSE, cstr_at[ow], 0, 0, 0, 0];
        };
        if[pid < 0] {
            fe_syscall[SYS_CLOSE, cstr_at[er], 0, 0, 0, 0];
            if[orr >= 0] {
                fe_syscall[SYS_CLOSE, cstr_at[orr], 0, 0, 0, 0];
            };
            return 127;
        };
        set G_pr_evb   = buf_new[4096];
        set G_pr_outb  = buf_new[4096];
        set G_pr_ended = 0;
        pr_begin[title, "", 0, 1];
        pr_phase["starting"];
        mut rc: i64          = 0 -% 1;
        mut eopen: i64       = 1;
        mut oopen: i64       = (orr >= 0) as i64;
        mut quiet_after: i64 = 0;
        limit {
            mut a: i64 = 0 -% 1;
            mut b: i64 = 0 -% 1;
            if[eopen == 1] {
                set a = er;
            };
            if[oopen == 1] {
                set b = orr;
            };
            if[a < 0 && b < 0 && rc >= 0] {
                break;
            };
            expr r = pr_poll2[a, b, 50];
            if[(r & 1) != 0] {
                if[pr_read[er, G_pr_evb] <= 0] {
                    set eopen = 0;
                    pr_lines[G_pr_evb, 0, 1];
                } else {
                    pr_lines[G_pr_evb, 0, 0];
                };
            };
            if[(r & 2) != 0] {
                if[pr_read[orr, G_pr_outb] <= 0] {
                    set oopen = 0;
                    pr_lines[G_pr_outb, 1, 1];
                } else {
                    pr_lines[G_pr_outb, 1, 0];
                };
            };
            if[rc < 0] {
                expr st = pr_reap[pid];
                if[st >= 0] {
                    set rc = st;
                    // what is still in the pipes; a process the tool left
                    // behind may hold them open, so not for long
                    set quiet_after = pr_now_ms[] +% 300;
                };
            } elif[r == 0 || pr_now_ms[] > quiet_after +% 2000] {
                if[pr_now_ms[] >= quiet_after] {
                    break;
                };
            };
            pr_draw[0];
        };
        pr_lines[G_pr_evb, 0, 1];
        pr_lines[G_pr_outb, 1, 1];
        fe_syscall[SYS_CLOSE, cstr_at[er], 0, 0, 0, 0];
        if[orr >= 0] {
            fe_syscall[SYS_CLOSE, cstr_at[orr], 0, 0, 0, 0];
        };
        if[G_pr_ended == 0] {
            pr_abort[];
        };
        return rc;
    };
}

// the child's exit status when it has exited, else -1 (WNOHANG)
func pr_reap[pid: i64] return[i64] {
    @unsafe {
        mut st: array[i64, 1];
        set st[0] = 0;
        expr r    = fe_syscall[SYS_WAIT4, cstr_at[pid], bitcast[addr[st[0]], i64], 1, 0, 0];
        if[r != pid] {
            return 0 -% 1;
        };
        expr w = st[0] & 4294967295;
        if[(w & 127) == 0] {
            return (w >> 8) & 255;
        };
        return 128 +% (w & 127);
    };
}

func pr_plain_run[av: i64] return[i64] {
    @unsafe {
        expr pid = pr_spawn[av, drv_envp[], 0 -% 1, 0 -% 1, 0 -% 1];
        if[pid < 0] {
            return 127;
        };
        mut st: array[i64, 1];
        set st[0] = 0;
        fe_syscall[SYS_WAIT4, cstr_at[pid], bitcast[addr[st[0]], i64], 0, 0, 0];
        expr w = st[0] & 4294967295;
        if[(w & 127) == 0] {
            return (w >> 8) & 255;
        };
        return 128 +% (w & 127);
    };
}

// fork and exec av with envp; the child closes er/orr and sends its stdout
// and stderr to ow when it is not -1 -> the pid, or -1
func pr_spawn[av: i64, envp: i64, er: i64, orr: i64, ow: i64] return[i64] {
    @unsafe {
        expr n     = vec_len[av];
        expr arr   = fe_alloc[(n +% 1) *% 8];
        mut i: i64 = 0;
        limit[i < n][i +%= 1] {
            set deref[bitcast[arr +% i *% 8, rawptr], i64] = vec_at[av, i];
        };
        expr exe = drv_which[cstr_at[vec_at[av, 0]]];
        if[exe == 0] {
            err_cstr["sigc: cannot find "];
            err_cstr[cstr_at[vec_at[av, 0]]];
            err_cstr["\n"];
            return 0 -% 1;
        };
        expr parent = fe_syscall[SYS_GETPID, cstr_at[0], 0, 0, 0, 0];
        expr pid    = fe_syscall[SYS_FORK, cstr_at[0], 0, 0, 0, 0];
        if[pid == 0] {
            fe_syscall[SYS_PRCTL, cstr_at[1], 9, 0, 0, 0]; // PR_SET_PDEATHSIG, SIGKILL
            if[fe_syscall[SYS_GETPPID, cstr_at[0], 0, 0, 0, 0] != parent] {
                fe_exit[137];
            };
            if[er >= 0] {
                fe_syscall[SYS_CLOSE, cstr_at[er], 0, 0, 0, 0];
            };
            if[orr >= 0] {
                fe_syscall[SYS_CLOSE, cstr_at[orr], 0, 0, 0, 0];
            };
            if[ow >= 0] {
                // stdout too when it is the terminal (a redirected stdout,
                // `sigc fmt --stdin > f`, stays the tool's own)
                if[drv_tty[1] == 1] {
                    fe_syscall[SYS_DUP2, cstr_at[ow], 1, 0, 0, 0];
                };
                fe_syscall[SYS_DUP2, cstr_at[ow], 2, 0, 0, 0];
                fe_syscall[SYS_CLOSE, cstr_at[ow], 0, 0, 0, 0];
            };
            fe_syscall[SYS_EXECVE, cstr_at[exe], arr, envp, 0, 0];
            err_cstr["sigc: cannot run "];
            err_cstr[cstr_at[exe]];
            err_cstr["\n"];
            fe_exit[127];
        };
        return pid;
    };
}

// sigc progress CMD [ARGS...]: run CMD under the footer (make ci, make test)
export func progress_cli[argc: i64, argv: i64] return[i64] {
    if[argc < 3] {
        err_cstr["usage: sigc progress CMD [ARGS...]\n"];
        return 2;
    };
    expr av    = vec_new[];
    mut i: i64 = 2;
    limit[i < argc][i +%= 1] {
        vec_push[av, cli_argv_at[argv, i]];
    };
    return pr_run[av, cli_argv_at[argv, 2]];
}

// ── a program's compile (cli/main, driver/unit) ─────────────────────────

mut G_pr_receipt: i64 = 1;

export func pr_set_receipt[on: i64] {
    set G_pr_receipt = on;
}

// "✓ built OUT (24 modules, 18.4 MB peak, 0.41s)", on a terminal only
export func pr_build_receipt[outp: i64] {
    if[G_pr_begun == 0] {
        return;
    };
    if[G_pr_mode != 1 || G_pr_receipt == 0] {
        pr_abort[];
        return;
    };
    expr b = buf_new[256];
    buf_cstr[b, "built "];
    buf_cstr[b, cstr_at[outp]];
    buf_cstr[b, " ("];
    buf_int[b, G_pr_total];
    buf_cstr[b, " modules, "];
    pr_mb_into[b, pr_peak_kib[]];
    buf_cstr[b, " peak, "];
    pr_clock_into[b, pr_elapsed_ms[]];
    buf_byte[b, ')' as i64];
    pr_end[1, buf_data[b], buf_len[b]];
}

// a module's canonical name (std.io.pool) as the footer shows it (std::io::pool)
export func pr_mod_name[canon: cstr] return[cstr] {
    expr b     = buf_new[64];
    expr p     = cstr_addr[canon];
    mut i: i64 = 0;
    limit[byte_at[p, i] != 0][i +%= 1] {
        if[byte_at[p, i] == '.' as i64] {
            buf_cstr[b, "::"];
        } else {
            buf_byte[b, byte_at[p, i]];
        };
    };
    return cstr_at[fe_cstr_of[buf_data[b], buf_len[b]]];
}
