/*
 * term/session — terminal input and (optionally) a full-screen session:
 * raw mode, alternate screen, mouse / paste / focus reporting, capability queries, and input
 * as events (after opentui's terminal.zig; the parsing is term::input).
 *
 *   mut s = session::session_new[];
 *   expr sp = addr[s];
 *   eval sp.enter[session::MOUSE | session::PASTE | session::FOCUS];
 *   limit[running] {
 *       expr n = sp.poll[100];               // events within 100 ms (resize included)
 *       limit[i < n][i += 1] { ... sp.kind[i], sp.code[i], sp.text_of[i] ... };
 *   };
 *   sp.leave[];
 *
 * enter asks the terminal what it supports (synchronized output, the Kitty
 * keyboard protocol) and waits briefly for the answers, ended by a DA1
 * reply every terminal sends; replies never reach the program. With the
 * Kitty protocol, keys are pushed in its disambiguate mode, so Escape,
 * Alt+key and Ctrl+key arrive unambiguous.
 *
 * A resize arrives as a KIND_RESIZE event (SIGWINCH wakes the wait).
 *
 * poll_with[fd, timeout] waits on the terminal and one other descriptor (a
 * socket, a pipe) together, so a single-threaded program can keep reading
 * keys while it waits for something else: it returns at the first event or
 * when fd is readable (fd_ready[] says which).
 *
 * INLINE sessions skip the capability probes, but INLINE | KITTY asks for
 * the Kitty keyboard protocol alone (CSI ? u, then DA1 to end the wait; the
 * answer is kept for the rest of the process) and, if the terminal has it,
 * pushes disambiguate mode for the session: Escape, Alt+key, Ctrl+key,
 * Shift+Enter and Super+key then arrive unambiguous, with no Escape timeout.
 *
 * In raw mode Ctrl+J sends a line feed, which the parser reports as Enter
 * like the carriage return Enter sends; such a key has FLAG_KEY_LINEFEED, so
 * a program can tell Ctrl+J (often "insert a newline") from Enter.
 *
 * leave restores everything. SIGTERM, SIGHUP and SIGQUIT restore the
 * terminal before the process dies of them; raw mode turns Ctrl+C into a
 * key, so the program decides what it does.
 */

mode[functional];

use[std::io::terminal];
use[std::platform::linux::signal];
use[std::platform::syscall::calls];
use[std::sync::atomic];
use[std::time::clock];
use[std::crypto::base64];
use[term::input];
use[alloc, byte_at, put, put_byte, word from term::heapbuf];

// what enter turns on
const MOUSE: i64  = 1;  // clicks, drags, motion and the wheel (SGR reporting)
const PASTE: i64  = 2;  // bracketed paste: a paste is one event
const FOCUS: i64  = 4;  // focus in / out events
const INLINE: i64 = 8;  // raw keyboard input without alternate-screen takeover or capability probes
const KITTY: i64  = 32; // INLINE sessions: the Kitty keyboard protocol when the terminal has it (asked once per process)
const OUTPUT: i64 = 16; // output processing stays on ("\n" written as "\r\n"): keys are read while lines go on printing

// event kinds beyond term::input's KIND_*
const KIND_RESIZE: i64 = 6;

const QUEUE_MAX: i64 = 512;
const TEXT_MAX: i64  = 262144;
const E_WORDS: i64   = 10; // kind, action, mods, code, base, x, y, text offset, text length, flags

private func write_str[fd: i64, s: str] {
    @unsafe {
        mut off: i64 = 0;
        expr n       = s.len as i64;
        limit[off < n] {
            expr k = calls::sys_write[fd, bitcast[s.data, i64] + off, n - off];
            if[k <= 0] {
                return;
            };
            set off += k;
        };
    };
}

store session {
    mut in_fd:  i64;
    mut out_fd: i64;
    mut raw:    terminal::rawmode;
    mut active: bool;
    mut modes:  i64;
    mut parser: input::parser;
    mut sink:   input::sink;
    // capabilities
    mut sync:     bool; // DEC 2026 synchronized output
    mut kitty:    bool; // the Kitty keyboard protocol (pushed while active)
    mut da1:      bool; // the startup batch's DA1 reply arrived
    mut graphics: bool; // the Kitty graphics protocol
    mut sixel:    bool; // DA1 lists sixel graphics (attribute 4)
    mut cell_w:   i64;  // a cell in pixels (CSI 16 t), or 0
    mut cell_h:   i64;
    mut level:    i64;  // terminal::COLOR_*
    mut cols:     i64;
    mut rows:     i64;
    // the events of the last poll
    mut queue:             i64;
    mut count:             i64;
    mut text:              i64;
    mut text_len:          i64;
    mut readbuf:           i64;
    mut clipboard:         i64; // most recent OSC 52 response, UTF-8 bytes
    mut clipboard_len:     i64;
    mut clipboard_ready:   bool;
    mut clipboard_pending: bool;
    mut cur_row:           i64;  // the last cursor position report, zero-based (-1: none)
    mut cur_col:           i64;
    mut fd_hit:            bool; // the last poll_with saw its descriptor readable

    // Takes over the terminal (MOUSE / PASTE / FOCUS as asked). False when
    // input is not a terminal.
    op enter[self: noescape ptr[session], modes: i64] return[bool] {
        return enter_session[self, modes];
    }

    op leave[self: noescape ptr[session]] {
        leave_session[self];
    }

    // Waits up to timeout_ms (-1: until something arrives) for input; the
    // number of events now in the queue. A resize is an event too.
    op poll[self: noescape ptr[session], timeout_ms: i64] return[i64] {
        return poll_events[self, timeout_ms];
    }

    // poll, also returning when fd is readable (or hung up): the number of
    // events, and fd_ready[] tells whether fd is ready
    op poll_with[self: noescape ptr[session], fd: i64, timeout_ms: i64] return[i64] {
        return poll_events_with[self, fd, timeout_ms];
    }

    op fd_ready[self: noescape ptr[session]] return[bool] { return self.fd_hit; }

    // Asks where the cursor is (CSI 6 n) and waits up to timeout_ms for the
    // answer; true when it came, then cursor_row / cursor_col say where
    // (zero-based). Input that arrives meanwhile is queued as usual.
    op query_cursor[self: noescape ptr[session], timeout_ms: i64] return[bool] {
        return query_cursor_position[self, timeout_ms];
    }

    op cursor_row[self: noescape ptr[session]] return[i64] { return self.cur_row; }
    op cursor_col[self: noescape ptr[session]] return[i64] { return self.cur_col; }

    // Turns click and wheel reporting (SGR) on or off while the session runs,
    // for inline programs that want the mouse only while a menu is open.
    op set_mouse[self: noescape ptr[session], on: bool] {
        @unsafe {
            if[on && (self.modes & MOUSE) == 0] {
                write_str[self.out_fd, "\x1b[?1000h\x1b[?1006h"];
                set self.modes = self.modes | MOUSE;
            } elif[!on && (self.modes & MOUSE) != 0] {
                write_str[self.out_fd, "\x1b[?1006l\x1b[?1003l\x1b[?1002l\x1b[?1000l"];
                set self.modes = self.modes - MOUSE;
            };
        };
    }

    op ev[self: noescape ptr[session], i: i64, f: i64] return[i64] {
        @unsafe {
            return word[self.queue, i * E_WORDS + f];
        };
    }

    op kind[self: noescape ptr[session], i: i64] return[i64] { return self.ev[i, 0]; }
    op action[self: noescape ptr[session], i: i64] return[i64] { return self.ev[i, 1]; }
    op mods[self: noescape ptr[session], i: i64] return[i64] { return self.ev[i, 2]; }
    op code[self: noescape ptr[session], i: i64] return[i64] { return self.ev[i, 3]; }
    op base_code[self: noescape ptr[session], i: i64] return[i64] { return self.ev[i, 4]; }
    op x[self: noescape ptr[session], i: i64] return[i64] { return self.ev[i, 5]; }
    op y[self: noescape ptr[session], i: i64] return[i64] { return self.ev[i, 6]; }
    op flags[self: noescape ptr[session], i: i64] return[i64] { return self.ev[i, 9]; }

    // the text a key types or a paste carries
    // unsafe: returns a view into the session's text buffer, valid until the next poll
    @unsafe op text_of[self: noescape ptr[session], i: i64] return[str] {
        return view[bitcast[self.text + self.ev[i, 7], ptr[u8]], self.ev[i, 8]] as str;
    }

    op width[self: noescape ptr[session]] return[i64] {
        @unsafe {
            return self.cols;
        };
    }

    op height[self: noescape ptr[session]] return[i64] {
        @unsafe {
            return self.rows;
        };
    }

    op has_sync[self: noescape ptr[session]] return[bool] {
        @unsafe {
            return self.sync;
        };
    }

    // the terminal shows sixel images
    op has_sixel[self: noescape ptr[session]] return[bool] {
        @unsafe {
            return self.sixel;
        };
    }

    // a cell's size in pixels (0 when the terminal did not say)
    op cell_width[self: noescape ptr[session]] return[i64] {
        @unsafe {
            return self.cell_w;
        };
    }

    op cell_height[self: noescape ptr[session]] return[i64] {
        @unsafe {
            return self.cell_h;
        };
    }

    // the terminal shows real images (the Kitty graphics protocol)
    op has_images[self: noescape ptr[session]] return[bool] {
        @unsafe {
            return self.graphics;
        };
    }

    op color_level[self: noescape ptr[session]] return[i64] {
        @unsafe {
            return self.level;
        };
    }

    // The last validated OSC 52 clipboard response, set only after a request.
    op clipboard_text[self: noescape ptr[session]] return[str] {
        @unsafe { return view[bitcast[self.clipboard, ptr[u8]], self.clipboard_len] as str; }
    }

    op clipboard_has_text[self: noescape ptr[session]] return[bool] {
        return self.clipboard_ready;
    }

    op clear_clipboard[self: noescape ptr[session]] {
        set self.clipboard_len     = 0;
        set self.clipboard_ready   = false;
        set self.clipboard_pending = false;
    }

    op begin_clipboard_request[self: noescape ptr[session]] {
        set self.clipboard_len     = 0;
        set self.clipboard_ready   = false;
        set self.clipboard_pending = true;
    }

    // Testable entry point shared with the input event path. Only a pending
    // explicit request can consume a complete OSC 52 response.
    op accept_clipboard_reply[self: noescape ptr[session], raw: str] return[bool] {
        @unsafe {
            return clipboard_reply[self, bitcast[raw.data, i64], raw.len as i64];
        }
    }

    // write bytes to the terminal
    op write[self: noescape ptr[session], at: i64, n: i64] {
        @unsafe {
            mut off: i64 = 0;
            limit[off < n] {
                expr k = calls::sys_write[self.out_fd, at + off, n - off];
                if[k <= 0] {
                    return;
                };
                set off += k;
            };
        };
    }
}

func session_new[] return[session] {
    return session[
        in_fd = 0,
        out_fd = 1,
        raw = terminal::rawmode_new[],
        active = false,
        modes = 0,
        parser = input::parser_new[],
        sink = input::sink_new[64, 65536],
        sync = false,
        kitty = false,
        da1 = false,
        graphics = false,
        sixel = false,
        cell_w = 0,
        cell_h = 0,
        level = terminal::COLOR_NONE,
        cols = 80,
        rows = 24,
        queue = alloc[QUEUE_MAX * E_WORDS * 8],
        count = 0,
        text = alloc[TEXT_MAX],
        text_len = 0,
        readbuf = alloc[4096],
        clipboard = alloc[3000],
        clipboard_len = 0,
        clipboard_ready = false,
        clipboard_pending = false,
        cur_row = -1,
        cur_col = -1,
        fd_hit = false,
    ];
}

// set by SIGWINCH: the window changed size (the handler is isolated, so it
// only touches this atomic; ppoll returns early when the signal arrives)
mut G_winch: atomic::atomic_i64 = atomic::atomic_i64_new[0];

// what INLINE | KITTY learned: 0 not asked yet, 1 the terminal has the
// Kitty keyboard protocol, 2 it does not
mut G_kitty_known: atomic::atomic_i64 = atomic::atomic_i64_new[0];

isolated func on_winch[sig: i64] {
    @unsafe {
        expr w = addr[G_winch];
        w.set_to[1];
    };
}

// ---- entering and leaving --------------------------------------------------------------------------------

func enter_session[s: noescape ptr[session], modes: i64] return[bool] {
    @unsafe {
        expr rp = addr[s.raw];
        if[(modes & OUTPUT) != 0] {
            match rp.enter_input[s.in_fd] {
                Ok[n] => {},
                Err[e] => { return false; },
            };
        } else {
            match rp.enter[s.in_fd] {
                Ok[n] => {},
                Err[e] => { return false; },
            };
        };
        set s.active = true;
        set s.modes  = modes;
        set s.level  = terminal::color_level[s.out_fd];
        update_size[s];
        signal::set_handler[1, restore_and_die, 0, 0];  // SIGHUP
        signal::set_handler[3, restore_and_die, 0, 0];  // SIGQUIT
        signal::set_handler[15, restore_and_die, 0, 0]; // SIGTERM
        signal::set_handler[28, on_winch, 0, 0];        // SIGWINCH
        expr out = s.out_fd;
        if[(modes & INLINE) == 0] {
            write_str[out, "\x1b[?1049h\x1b[?25l\x1b[H\x1b[2J"];
        };
        if[(modes & MOUSE) != 0] {
            write_str[out, "\x1b[?1000h\x1b[?1002h\x1b[?1003h\x1b[?1006h"];
        };
        if[(modes & PASTE) != 0] {
            write_str[out, "\x1b[?2004h"];
        };
        if[(modes & FOCUS) != 0] {
            write_str[out, "\x1b[?1004h"];
        };
        expr pp        = addr[s.parser];
        set s.count    = 0;
        set s.text_len = 0;
        if[(modes & INLINE) == 0] {
            // Full-screen sessions probe synchronized output, Kitty keys,
            // graphics and cell size. Inline editors need none of that: keep
            // their startup silent and let the parser consume ordinary keys.
            write_str[out, "\x1b[?2026$p\x1b[?u\x1b_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\x1b\\\x1b[16t\x1b[c"];
            pp.set_expect[input::EXPECT_REPLIES | input::EXPECT_SENTINEL | input::EXPECT_KITTY_QUERY];
            expr deadline = clock::nanos[] + 300000000;
            limit {
                expr left = (deadline - clock::nanos[]) / 1000000;
                if[left <= 0 || saw_da1[s]] { break; };
                read_some[s, left];
            };
            // startup replies have settled; keys may now be decoded
            mut expect: i64 = 0;
            if[s.kitty] {
                write_str[out, "\x1b[>1u"];
                set expect = input::EXPECT_KITTY_KEYBOARD;
            };
            pp.set_expect[expect];
        } else {
            set s.kitty = false;
            set s.sync  = false;
            pp.set_expect[0];
            if[(modes & KITTY) != 0] {
                expr known = addr[G_kitty_known];
                if[known.get[] == 0] {
                    write_str[out, "\x1b[?u\x1b[c"];
                    pp.set_expect[input::EXPECT_REPLIES | input::EXPECT_SENTINEL | input::EXPECT_KITTY_QUERY];
                    expr deadline = clock::nanos[] + 300000000;
                    limit {
                        expr left = (deadline - clock::nanos[]) / 1000000;
                        if[left <= 0 || saw_da1[s]] { break; };
                        read_some[s, left];
                    };
                    if[s.kitty] { known.set_to[1]; } else { known.set_to[2]; };
                    // (once per process, before the first prompt: a key typed in
                    // those few milliseconds is not kept)
                };
                if[known.get[] == 1] {
                    set s.kitty = true;
                    write_str[out, "\x1b[>1u"];
                    pp.set_expect[input::EXPECT_KITTY_KEYBOARD];
                } else {
                    set s.kitty = false;
                    pp.set_expect[0];
                };
            };
        };
        set s.da1 = false;
        return true;
    };
}

func leave_session[s: noescape ptr[session]] {
    @unsafe {
        if[!s.active] {
            return;
        };
        expr out = s.out_fd;
        if[s.kitty] {
            write_str[out, "\x1b[<u"];
        };
        expr m = s.modes;
        if[(m & FOCUS) != 0] {
            write_str[out, "\x1b[?1004l"];
        };
        if[(m & PASTE) != 0] {
            write_str[out, "\x1b[?2004l"];
        };
        if[(m & MOUSE) != 0] {
            write_str[out, "\x1b[?1006l\x1b[?1003l\x1b[?1002l\x1b[?1000l"];
        };
        if[(m & INLINE) == 0] {
            write_str[out, "\x1b[0m\x1b[0 q\x1b[?25h\x1b[?1049l"];
        } else {
            write_str[out, "\x1b[0m"];
        };
        expr rp = addr[s.raw];
        rp.leave[];
        signal::set_default[1];
        signal::set_default[3];
        signal::set_default[15];
        signal::set_default[28];
        set s.active = false;
    };
}

// A fatal signal while the session is active: turn the line discipline back
// on (the bits raw mode cleared), undo the screen modes, then die of the
// signal. Isolated: it uses no saved state.
isolated func restore_and_die[sig: i64] {
    @unsafe {
        mut t: array[u8, 64];
        expr ta = bitcast[addr[t[0]], i64];
        if[calls::sys_ioctl[0, 21505, ta] == 0] {
            // iflag ICRNL IXON BRKINT; oflag OPOST; lflag ECHO ICANON ISIG IEXTEN
            set deref[bitcast[ta, rawptr], u32]      = deref[bitcast[ta, rawptr], u32] | (256 | 1024 | 2);
            set deref[bitcast[ta + 4, rawptr], u32]  = deref[bitcast[ta + 4, rawptr], u32] | 1;
            set deref[bitcast[ta + 12, rawptr], u32] = deref[bitcast[ta + 12, rawptr], u32] | (8 | 2 | 1 | 32768);
            calls::sys_ioctl[0, 21506, ta];
        };
        expr m = "\x1b[<u\x1b[?1004l\x1b[?2004l\x1b[?1006l\x1b[?1003l\x1b[?1002l\x1b[?1000l\x1b[0m\x1b[0 q\x1b[?25h\x1b[?1049l";
        calls::sys_write[1, bitcast[m.data, i64], m.len as i64];
        signal::set_default[sig];
        signal::raise[sig];
    };
}

private func update_size[s: noescape ptr[session]] return[bool] {
    @unsafe {
        expr w = addr[G_winch];
        w.swap_with[0];
        match terminal::window_size[s.out_fd] {
            Ok[sz] => {
                if[sz.cols > 0 && sz.rows > 0 && (sz.cols != s.cols || sz.rows != s.rows)] {
                    set s.cols = sz.cols;
                    set s.rows = sz.rows;
                    return true;
                };
            },
            Err[e] => {},
        };
        return false;
    };
}

// ---- input -----------------------------------------------------------------------------------------------

// Wait up to timeout_ms for input on in_fd (none: 0, forever: -1), read what
// is there and feed it; then feed the parser its pending timeout.
private func read_some[s: noescape ptr[session], timeout_ms: i64] {
    read_some_with[s, 0 - 1, timeout_ms];
}

// read_some, also waiting on extra (-1: none); whether extra is ready
private func read_some_with[s: noescape ptr[session], extra: i64, timeout_ms: i64] return[bool] {
    @unsafe {
        expr pp  = addr[s.parser];
        mut wait = timeout_ms;
        // the parser's own deadline (a lone ESC becomes the Escape key)
        expr dl = pp.deadline[];
        if[dl >= 0] {
            mut until = (dl - clock::nanos[]) / 1000000 + 1;
            if[until < 0] {
                set until = 0;
            };
            if[wait < 0 || until < wait] {
                set wait = until;
            };
        };
        // struct pollfd: fd i32, events i16, revents i16 (POLLIN = 1)
        mut fds: array[i64, 2] = [0, 0];
        set fds[0]             = s.in_fd | (1 << 32);
        mut nfds: i64          = 1;
        if[extra >= 0] {
            set fds[1] = extra | (1 << 32);
            set nfds   = 2;
        };
        mut ts: array[i64, 2] = [0, 0];
        mut tsp: i64          = 0;
        if[wait >= 0] {
            set ts[0] = wait / 1000;
            set ts[1] = (wait % 1000) * 1000000;
            set tsp   = bitcast[addr[ts[0]], i64];
        };
        expr ready      = calls::sys_ppoll[bitcast[addr[fds[0]], i64], nfds, tsp, 0, 8];
        expr now        = clock::nanos[];
        mut extra_ready = false;
        if[ready > 0] {
            if[((fds[0] >> 48) & 65535) != 0] {
                expr n = calls::sys_read[s.in_fd, s.readbuf, 4096];
                if[n > 0] {
                    feed[s, s.readbuf, n, now];
                };
            };
            if[extra >= 0 && ((fds[1] >> 48) & 65535) != 0] {
                set extra_ready = true;
            };
        };
        // expire a pending unit
        feed[s, s.readbuf, 0, now];
        return extra_ready;
    };
}

private func feed[s: noescape ptr[session], a: i64, n: i64, now: i64] {
    @unsafe {
        expr pp      = addr[s.parser];
        expr sp      = addr[s.sink];
        mut off: i64 = 0;
        limit {
            sp.clear[];
            expr used = pp.feed[a + off, n - off, now, sp];
            take[s, sp];
            set off += used;
            if[off >= n || used == 0 && sp.count == 0] {
                break;
            };
        };
    };
}

private func saw_da1[s: noescape ptr[session]] return[bool] {
    @unsafe {
        return s.da1;
    };
}

// the sink's events into the queue; replies update the capabilities
private func take[s: noescape ptr[session], sp: noescape ptr[input::sink]] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < sp.count][i += 1] {
            expr kind = sp.kind[i];
            if[kind == input::KIND_REPLY] {
                if[sp.code[i] == input::PROTO_OSC] {
                    expr raw = view[bitcast[sp.raw_at[i], ptr[u8]], sp.raw_len[i]] as str;
                    if[s.accept_clipboard_reply[raw]] { continue; };
                };
                reply[s, sp.raw_at[i], sp.raw_len[i]];
                continue;
            };
            if[kind == input::KIND_PASTE && s.count > 0] {
                // a paste split across records continues the last one
                expr last = s.queue + (s.count - 1) * E_WORDS * 8;
                if[word[last, 0] == input::KIND_PASTE && word[last, 7] + word[last, 8] == s.text_len] {
                    put[last, 8, word[last, 8] + copy_text[s, sp.text_at[i], sp.text_len[i]]];
                    continue;
                };
            };
            mut flags = sp.flags[i];
            // Ctrl+J: a line feed, which the parser reports as Enter
            if[kind == input::KIND_KEY && sp.code[i] == input::KEY_ENTER && sp.raw_len[i] >= 1 &&
                deref[bitcast[sp.raw_at[i] + sp.raw_len[i] - 1, ptr[u8]]] == 10] {
                set flags = flags | input::FLAG_KEY_LINEFEED;
            };
            push[
                s,
                kind,
                sp.action[i],
                sp.mods[i],
                sp.code[i],
                sp.base_code[i],
                sp.x[i],
                sp.y[i],
                sp.text_at[i],
                sp.text_len[i],
                flags,
            ];
        };
    };
}

private func copy_text[s: noescape ptr[session], a: i64, n: i64] return[i64] {
    @unsafe {
        mut k = n;
        if[s.text_len + k > TEXT_MAX] {
            set k = TEXT_MAX - s.text_len;
        };
        mut i: i64 = 0;
        limit[i < k][i += 1] {
            put_byte[s.text, s.text_len + i, byte_at[a, i]];
        };
        set s.text_len += k;
        return k;
    };
}

private func push[
    s: noescape ptr[session],
    kind: i64,
    action: i64,
    mods: i64,
    code: i64,
    base: i64,
    x: i64,
    y: i64,
    ta: i64,
    tn: i64,
    flags: i64,
] {
    @unsafe {
        if[s.count >= QUEUE_MAX] {
            return;
        };
        expr e = s.queue + s.count * E_WORDS * 8;
        put[e, 0, kind];
        put[e, 1, action];
        put[e, 2, mods];
        put[e, 3, code];
        put[e, 4, base];
        put[e, 5, x];
        put[e, 6, y];
        put[e, 7, s.text_len];
        put[e, 8, copy_text[s, ta, tn]];
        put[e, 9, flags];
        set s.count += 1;
    };
}

// An OSC 52 response is ESC ] 52 ; selection ; base64 BEL/ST. Decode it
// into the session-owned bounded clipboard buffer; unrelated OSC replies
// continue through the capability handler below.
private func clipboard_reply[s: noescape ptr[session], a: i64, n: i64] return[bool] {
    @unsafe {
        if[!s.clipboard_pending || n < 8 || !starts[a, n, "\x1b]52;"]] { return false; };
        mut sep: i64 = 5;
        limit[sep < n && byte_at[a, sep] != 59][sep += 1] {};
        if[sep >= n] { return false; };
        mut end = n;
        if[end > sep + 1 && byte_at[a, end - 1] == 7] { set end -= 1; };
        if[end >= sep + 2 && byte_at[a, end - 2] == 27 && byte_at[a, end - 1] == 92] {
            set end -= 2;
        } elif[end >= sep + 2 && byte_at[a, end - 2] == 194 && byte_at[a, end - 1] == 156] {
            set end -= 2;
        };
        expr payload = view[bitcast[a + sep + 1, ptr[u8]], end - sep - 1] as str;
        expr dst     = view[bitcast[s.clipboard, ptr[u8]], 3000] as mut slice[u8];
        match base64::decode[payload, dst, base64::Alphabet.Standard] {
            Ok[k] => {
                set s.clipboard_len     = k;
                set s.clipboard_ready   = true;
                set s.clipboard_pending = false;
                return true;
            },
            Err[e] => { return false; },
        };
    }
}

// a terminal reply: DECRQM 2026 (synchronized output), the Kitty keyboard
// flags (CSI ? flags u), the Kitty graphics query's OK, and DA1 (CSI ? ... c),
// which ends the startup batch
private func reply[s: noescape ptr[session], a: i64, n: i64] {
    @unsafe {
        if[starts[a, n, "\x1b_Gi=31;OK"]] {
            set s.graphics = true;
            return;
        };
        // the cell size: CSI 6 ; height ; width t
        if[n > 6 && byte_at[a, n - 1] == 116 && starts[a, n, "\x1b[6;"]] {
            mut i: i64 = 4;
            mut h: i64 = 0;
            mut w: i64 = 0;
            limit[i < n - 1 && byte_at[a, i] != 59][i += 1] {
                set h = h * 10 + byte_at[a, i] - 48;
            };
            set i += 1;
            limit[i < n - 1][i += 1] {
                set w = w * 10 + byte_at[a, i] - 48;
            };
            set s.cell_w = w;
            set s.cell_h = h;
            return;
        };
        // a cursor position report: CSI row ; col R
        if[n >= 6 && byte_at[a, n - 1] == 82 && byte_at[a, 1] == 91 && byte_at[a, 2] >= 48 && byte_at[a, 2] <= 57] {
            mut i: i64 = 2;
            mut r: i64 = 0;
            mut c: i64 = 0;
            limit[i < n - 1 && byte_at[a, i] != 59][i += 1] { set r = r * 10 + byte_at[a, i] - 48; };
            set i += 1;
            limit[i < n - 1][i += 1] { set c = c * 10 + byte_at[a, i] - 48; };
            set s.cur_row = r - 1;
            set s.cur_col = c - 1;
            return;
        };
        if[n < 4 || byte_at[a, 0] != 27 || byte_at[a, 1] != 91 || byte_at[a, 2] != 63] {
            return;
        };
        expr final = byte_at[a, n - 1];
        if[final == 99] {
            set s.da1 = true;
            // its attributes: 4 is sixel graphics
            mut i: i64 = 3;
            mut v: i64 = 0;
            limit[i < n][i += 1] {
                expr b = byte_at[a, i];
                if[b >= 48 && b <= 57] {
                    set v = v * 10 + b - 48;
                } else {
                    if[v == 4] {
                        set s.sixel = true;
                    };
                    set v = 0;
                };
            };
        } elif[final == 117] {
            set s.kitty = true;
        } elif[final == 121 && n >= 11 && starts[a, n, "\x1b[?2026;"]] {
            // 1 set, 2 reset: supported; 0 unknown, 4 permanently off
            expr v     = byte_at[a, 8];
            set s.sync = v == 49 || v == 50 || v == 51;
        };
    };
}

private func starts[a: i64, n: i64, p: str] return[bool] {
    mut i: i64 = 0;
    limit[i < (p.len as i64)][i += 1] {
        if[i >= n || byte_at[a, i] != (p[i] as i64)] {
            return false;
        };
    };
    return true;
}

private func query_cursor_position[s: noescape ptr[session], timeout_ms: i64] return[bool] {
    @unsafe {
        expr pp        = addr[s.parser];
        set s.cur_row  = -1;
        set s.cur_col  = -1;
        set s.count    = 0;
        set s.text_len = 0;
        pp.set_expect[input::EXPECT_CURSOR_POSITION];
        write_str[s.out_fd, "\x1b[6n"];
        expr deadline = clock::nanos[] + timeout_ms * 1000000;
        limit[s.cur_row < 0] {
            expr left = (deadline - clock::nanos[]) / 1000000;
            if[left <= 0] { break; };
            read_some[s, left];
        };
        mut expect: i64 = 0;
        if[s.kitty] { set expect = input::EXPECT_KITTY_KEYBOARD; };
        pp.set_expect[expect];
        return s.cur_row >= 0;
    };
}

func poll_events_with[s: noescape ptr[session], fd: i64, timeout_ms: i64] return[i64] {
    @unsafe {
        set s.count    = 0;
        set s.text_len = 0;
        set s.fd_hit   = false;
        if[update_size[s]] {
            push[s, KIND_RESIZE, 0, 0, 0, 0, s.cols, s.rows, 0, 0, 0];
            return s.count;
        };
        expr start = clock::nanos[];
        limit[s.count == 0 && !s.fd_hit] {
            mut left = timeout_ms;
            if[timeout_ms >= 0] {
                set left = timeout_ms - (clock::nanos[] - start) / 1000000;
                if[left < 0] {
                    break;
                };
            };
            if[addr[G_winch].get[] != 0] {
                set left = 0;
            };
            set s.fd_hit = read_some_with[s, fd, left];
            if[update_size[s]] {
                push[s, KIND_RESIZE, 0, 0, 0, 0, s.cols, s.rows, 0, 0, 0];
            };
            if[timeout_ms >= 0 && (clock::nanos[] - start) / 1000000 >= timeout_ms] {
                break;
            };
        };
        return s.count;
    };
}

func poll_events[s: noescape ptr[session], timeout_ms: i64] return[i64] {
    @unsafe {
        set s.count    = 0;
        set s.text_len = 0;
        // a resize since the last poll is an event at once
        if[update_size[s]] {
            push[s, KIND_RESIZE, 0, 0, 0, 0, s.cols, s.rows, 0, 0, 0];
            return s.count;
        };
        expr start = clock::nanos[];
        limit[s.count == 0] {
            mut left = timeout_ms;
            if[timeout_ms >= 0] {
                set left = timeout_ms - (clock::nanos[] - start) / 1000000;
                if[left < 0] {
                    break;
                };
            };
            // a resize while waiting: SIGWINCH cuts the wait short (and a
            // second check covers one that came just before it began)
            if[addr[G_winch].get[] != 0] {
                set left = 0;
            };
            read_some[s, left];
            if[update_size[s]] {
                push[s, KIND_RESIZE, 0, 0, 0, 0, s.cols, s.rows, 0, 0, 0];
            };
            if[timeout_ms >= 0 && (clock::nanos[] - start) / 1000000 >= timeout_ms] {
                break;
            };
        };
        return s.count;
    };
}
