/*
 * std/io/terminal — terminal queries, raw mode and ANSI control (libsig io).
 *
 * The queries and raw mode use the termios ioctls (TCGETS 0x5401, TCSETS
 * 0x5402, TIOCGWINSZ 0x5413), which are the same on amd64, arm64 and rv64.
 * The ANSI helpers are plain output on a writer, so they work on any sink
 * (a file descriptor, a buffered writer, a memory sink for tests); they do
 * not check that the destination is a terminal, use is_tty for that.
 * color_level says how much color a stream should get (NO_COLOR, FORCE_COLOR,
 * TERM, COLORTERM).
 */

mode[functional];

use[std::core::errors];
use[std::core::bytes];
use[std::core::memory];
use[std::io::writer];
use[std::io::reader];
use[std::io::format];
use[std::core::strings];
use[std::process::env];
use[std::platform::syscall::calls];

effect[io] func ioctl[fd: i64, req: i64, arg: noescape rawptr] return[i64] = @sigil {
    %fd = arg fd
    %rq = arg req
    %a = arg arg
    %r = syscall ioctl %fd, %rq, %a
    ret i64 %r
};

const TCGETS: i64     = 21505;
const TCSETS: i64     = 21506;
const TIOCGWINSZ: i64 = 21523;
const ENOTTY: i64     = 25;

// termios offsets (the kernel struct: four u32 flag words, c_line, c_cc[19])
const O_IFLAG: i64 = 0;
const O_OFLAG: i64 = 4;
const O_CFLAG: i64 = 8;
const O_LFLAG: i64 = 12;
const O_VTIME: i64 = 22;
const O_VMIN: i64  = 23;

// ---- queries ------------------------------------------------------------------------------------------

// is fd a terminal?
func is_tty[fd: i64] return[bool] {
    @unsafe {
        mut t: array[u8, 64];
        return ioctl[fd, TCGETS, bitcast[addr[t[0]], rawptr]] == 0;
    };
}

store winsize {
    mut rows: i64;
    mut cols: i64;
}

// the terminal's size in character cells, or an error (not a terminal)
func window_size[fd: i64] return[winsize!errors::CoreError] {
    @unsafe {
        mut w: array[u8, 8];
        expr r = ioctl[fd, TIOCGWINSZ, bitcast[addr[w[0]], rawptr]];
        if[r != 0] {
            return Err[errors::from_errno[0 - r]];
        };
        expr a = bitcast[addr[w[0]], i64];
        return Ok[winsize[rows = bytes::read_le16[a] as i64, cols = bytes::read_le16[a + 2] as i64]];
    };
}

// ---- raw mode -----------------------------------------------------------------------------------------------

// The saved terminal settings of a fd put in raw mode. `saved` must stay
// the first field: its address is the store's.
store rawmode {
    mut saved:  array[u8, 64];
    mut fd:     i64;
    mut active: bool;

    // no line editing, no echo, no signals from keys, no output processing;
    // reads return after one byte. Idempotent.
    op enter[self: noescape ptr[rawmode], tty: i64] return[i64!errors::CoreError] {
        return enter_raw[self, tty, false];
    }

    // enter, but output processing (OPOST: "\n" written as "\r\n") stays
    // on: for a program that reads keys while it goes on printing lines
    op enter_input[self: noescape ptr[rawmode], tty: i64] return[i64!errors::CoreError] {
        return enter_raw[self, tty, true];
    }

    // put the saved settings back
    op leave[self: noescape ptr[rawmode]] return[i64!errors::CoreError] {
        @unsafe {
            if[!self.active] {
                return Ok[0];
            };
            expr r = ioctl[self.fd, TCSETS, bitcast[bitcast[self, i64], rawptr]];
            if[r != 0] {
                return Err[errors::from_errno[0 - r]];
            };
            set self.active = false;
            return Ok[0];
        };
    }
}

private func enter_raw[self: noescape ptr[rawmode], tty: i64, keep_output: bool] return[i64!errors::CoreError] {
    @unsafe {
        if[self.active] {
            return Ok[0];
        };
        expr base_at = bitcast[self, i64];
        expr r       = ioctl[tty, TCGETS, bitcast[base_at, rawptr]];
        if[r != 0] {
            return Err[errors::from_errno[0 - r]];
        };
        mut cur: array[u8, 64];
        expr c = bitcast[addr[cur[0]], i64];
        bytes::copy[c, base_at, 64];
        // iflag: ICRNL IXON BRKINT INPCK ISTRIP; oflag: OPOST; lflag: ECHO ICANON ISIG IEXTEN
        bytes::write_le32[c + O_IFLAG, bytes::read_le32[c + O_IFLAG] & (~(256 | 1024 | 2 | 16 | 32) as u32)];
        if[!keep_output] {
            bytes::write_le32[c + O_OFLAG, bytes::read_le32[c + O_OFLAG] & (~1 as u32)];
        };
        bytes::write_le32[c + O_LFLAG, bytes::read_le32[c + O_LFLAG] & (~(8 | 2 | 1 | 32768) as u32)];
        memory::store_u8[c + O_VMIN, 1];
        memory::store_u8[c + O_VTIME, 0];
        expr r2 = ioctl[tty, TCSETS, bitcast[c, rawptr]];
        if[r2 != 0] {
            return Err[errors::from_errno[0 - r2]];
        };
        set self.fd     = tty;
        set self.active = true;
        return Ok[0];
    };
}

// a zeroed settings block (enter fills it from the terminal first)
private func zero64[] return[array[u8, 64]] {
    mut z: array[u8, 64];
    over[i = 0 until 64] {
        set z[i] = 0;
    };
    return z;
}

func rawmode_new[] return[rawmode] {
    return rawmode[saved = zero64[], fd = 0, active = false];
}

/*
 * A scoped guard for a full-screen terminal session: raw input, the
 * alternate screen, a hidden cursor, and synchronized output markers
 * around each frame (CSI ?2026h / CSI ?2026l; harmless where unsupported).
 *
 *   mut g = terminal::guard_new[];
 *   expr gp = addr[g];
 *   match gp.enter[0, 1] { Ok[n] => {}, Err[e] => { ... }, };
 *   defer gp.leave[];
 *   gp.sync_begin[];
 *   // draw a frame
 *   gp.sync_end[];
 *
 * leave is idempotent and restores everything in reverse order.
 */
store termguard {
    mut raw:    rawmode;
    mut out:    i64;
    mut active: bool;
    mut sync:   bool;

    // raw input on tty_in, alternate screen and hidden cursor on tty_out;
    // sync_on also brackets enter/leave with synchronized output markers.
    op enter[self: noescape ptr[termguard], tty_in: i64, tty_out: i64, sync_on: bool] return[i64!errors::CoreError] {
        if[self.active] {
            return Ok[0];
        };
        expr rp = addr[self.raw];
        rp.enter[tty_in]?;
        expr w = writer::fd_writer[tty_out];
        if[sync_on] {
            sync_begin[w]?;
        };
        enter_alt_screen[w]?;
        hide_cursor[w]?;
        if[sync_on] {
            sync_end[w]?;
        };
        set self.out    = tty_out;
        set self.active = true;
        set self.sync   = sync_on;
        return Ok[0];
    }

    // begin a synchronized output update (CSI ?2026h)
    op sync_begin[self: noescape ptr[termguard]] return[i64!errors::CoreError] {
        if[!self.active] {
            return Ok[0];
        };
        return sync_begin[writer::fd_writer[self.out]];
    }

    // end a synchronized output update (CSI ?2026l)
    op sync_end[self: noescape ptr[termguard]] return[i64!errors::CoreError] {
        if[!self.active] {
            return Ok[0];
        };
        return sync_end[writer::fd_writer[self.out]];
    }

    // close synchronized output, show the cursor, leave the alternate
    // screen and restore the terminal settings; idempotent
    op leave[self: noescape ptr[termguard]] return[i64!errors::CoreError] {
        if[!self.active] {
            return Ok[0];
        };
        expr w = writer::fd_writer[self.out];
        if[self.sync] {
            sync_end[w]?;
        };
        show_cursor[w]?;
        leave_alt_screen[w]?;
        expr rp = addr[self.raw];
        rp.leave[]?;
        set self.active = false;
        set self.sync   = false;
        return Ok[0];
    }
}

func guard_new[] return[termguard] {
    return termguard[raw = rawmode_new[], out = 1, active = false, sync = false];
}

// ---- descriptor I/O ------------------------------------------------------------------------------------

// write all n bytes at address a to fd; stops at the first error
func write_at[fd: i64, a: i64, n: i64] {
    mut off: i64 = 0;
    limit[off < n] {
        expr k = calls::sys_write[fd, a + off, n - off];
        if[k <= 0] {
            return;
        };
        set off += k;
    };
}

// write all of s to fd; stops at the first error
func write_str[fd: i64, s: str] {
    @unsafe {
        write_at[fd, bitcast[s.data, i64], s.len as i64];
    };
}

// read what fd has into buf: the byte count, 0 at end of input, or -errno
func read_fd[fd: i64, buf: mut slice[u8]] return[i64] {
    @unsafe {
        if[buf.len == 0] {
            return 0;
        };
        return calls::sys_read[fd, bitcast[addr[buf[0]], i64], buf.len as i64];
    };
}

const READY_A: i64 = 1;
const READY_B: i64 = 2;

// Wait until a or b is readable (a negative descriptor is not watched) or
// timeout_ms passes (-1: forever). READY_A | READY_B for those that are;
// 0 on a timeout or when a signal cut the wait short.
func wait_readable[a: i64, b: i64, timeout_ms: i64] return[i64] {
    @unsafe {
        // struct pollfd: fd i32, events i16, revents i16 (POLLIN = 1)
        mut fds: array[i64, 2] = [0, 0];
        set fds[0]             = a | (1 << 32);
        mut nfds: i64          = 1;
        if[b >= 0] {
            set fds[1] = b | (1 << 32);
            set nfds   = 2;
        };
        mut ts: array[i64, 2] = [0, 0];
        mut tsp: i64          = 0;
        if[timeout_ms >= 0] {
            set ts[0] = timeout_ms / 1000;
            set ts[1] = (timeout_ms % 1000) * 1000000;
            set tsp   = bitcast[addr[ts[0]], i64];
        };
        mut ready: i64 = 0;
        if[calls::sys_ppoll[bitcast[addr[fds[0]], i64], nfds, tsp, 0, 8] > 0] {
            if[((fds[0] >> 48) & 65535) != 0] {
                set ready = READY_A;
            };
            if[b >= 0 && ((fds[1] >> 48) & 65535) != 0] {
                set ready = ready | READY_B;
            };
        };
        return ready;
    };
}

// a word of the set wait_many takes: wait for fd to be readable (a negative
// fd is skipped)
pure func poll_word[fd: i64] return[i64] {
    return (fd & 4294967295) | (1 << 32);
}

// after wait_many: was this word's descriptor readable or hung up?
pure func poll_ready[word: i64] return[bool] {
    return ((word >> 48) & 65535) != 0;
}

// wait_readable for any number of descriptors: wait until one of the first n
// words (poll_word) is ready or timeout_ms passes (-1: forever). How many
// are; 0 on a timeout or when a signal cut the wait short.
func wait_many[words: mut slice[i64], n: i64, timeout_ms: i64] return[i64] {
    @unsafe {
        mut count = n;
        if[count > (words.len as i64)] {
            set count = words.len as i64;
        };
        mut ts: array[i64, 2] = [0, 0];
        mut tsp: i64          = 0;
        if[timeout_ms >= 0] {
            set ts[0] = timeout_ms / 1000;
            set ts[1] = (timeout_ms % 1000) * 1000000;
            set tsp   = bitcast[addr[ts[0]], i64];
        };
        expr r = calls::sys_ppoll[bitcast[addr[words[0]], i64], count, tsp, 0, 8];
        if[r < 0] {
            return 0;
        };
        return r;
    };
}

// For a fatal-signal handler: turn back on the line-discipline bits raw mode
// cleared on tty_in, then write reset to tty_out. Isolated: it uses no saved
// state.
isolated func emergency_restore[tty_in: i64, tty_out: i64, reset: str] {
    @unsafe {
        mut t: array[u8, 64];
        expr ta = bitcast[addr[t[0]], i64];
        if[calls::sys_ioctl[tty_in, TCGETS, ta] == 0] {
            // iflag ICRNL IXON BRKINT; oflag OPOST; lflag ECHO ICANON ISIG IEXTEN
            set deref[bitcast[ta, rawptr], u32]      = deref[bitcast[ta, rawptr], u32] | (256 | 1024 | 2);
            set deref[bitcast[ta + 4, rawptr], u32]  = deref[bitcast[ta + 4, rawptr], u32] | 1;
            set deref[bitcast[ta + 12, rawptr], u32] = deref[bitcast[ta + 12, rawptr], u32] | (8 | 2 | 1 | 32768);
            calls::sys_ioctl[tty_in, TCSETS, ta];
        };
        calls::sys_write[tty_out, bitcast[reset.data, i64], reset.len as i64];
    };
}

// ---- ANSI output --------------------------------------------------------------------------------------------

const BLACK: i64   = 0;
const RED: i64     = 1;
const GREEN: i64   = 2;
const YELLOW: i64  = 3;
const BLUE: i64    = 4;
const MAGENTA: i64 = 5;
const CYAN: i64    = 6;
const WHITE: i64   = 7;

// ESC [ n <final>
func csi[w: writer::writer, n: i64, final: u8] return[i64!errors::CoreError] {
    mut total = w.write_str["\x1b["]?;
    set total += format::write_i64[w, n]?;
    set total += w.write_byte[final]?;
    return Ok[total];
}

func clear_screen[w: writer::writer] return[i64!errors::CoreError] {
    return w.write_str["\x1b[2J\x1b[H"];
}

func clear_line[w: writer::writer] return[i64!errors::CoreError] {
    return w.write_str["\x1b[2K\r"];
}

// 1-based row and column
func cursor_to[w: writer::writer, row: i64, col: i64] return[i64!errors::CoreError] {
    mut total = w.write_str["\x1b["]?;
    set total += format::write_i64[w, row]?;
    set total += w.write_str[";"]?;
    set total += format::write_i64[w, col]?;
    set total += w.write_str["H"]?;
    return Ok[total];
}

func cursor_up[w: writer::writer, n: i64] return[i64!errors::CoreError] {
    return csi[w, n, 65];
}

func cursor_down[w: writer::writer, n: i64] return[i64!errors::CoreError] {
    return csi[w, n, 66];
}

func cursor_right[w: writer::writer, n: i64] return[i64!errors::CoreError] {
    return csi[w, n, 67];
}

func cursor_left[w: writer::writer, n: i64] return[i64!errors::CoreError] {
    return csi[w, n, 68];
}

func hide_cursor[w: writer::writer] return[i64!errors::CoreError] {
    return w.write_str["\x1b[?25l"];
}

func show_cursor[w: writer::writer] return[i64!errors::CoreError] {
    return w.write_str["\x1b[?25h"];
}

// the alternate screen buffer
func enter_alt_screen[w: writer::writer] return[i64!errors::CoreError] {
    return w.write_str["\x1b[?1049h"];
}

func leave_alt_screen[w: writer::writer] return[i64!errors::CoreError] {
    return w.write_str["\x1b[?1049l"];
}

// synchronized output (DEC 2026): a terminal without it ignores both
func sync_begin[w: writer::writer] return[i64!errors::CoreError] {
    return w.write_str["\x1b[?2026h"];
}

func sync_end[w: writer::writer] return[i64!errors::CoreError] {
    return w.write_str["\x1b[?2026l"];
}

// SGR (Select Graphic Rendition): ESC [ code m. 0 resets, 1 bold, 30+c / 40+c
// a base foreground / background color (BLACK .. WHITE). Richer styling is
// the `term` library's job.
func sgr[w: writer::writer, code: i64] return[i64!errors::CoreError] {
    return csi[w, code, 109];
}

// ---- color support ------------------------------------------------------------------------------------

// how much color a stream supports (after supports-color / termenv)
const COLOR_NONE: i64  = 0;
const COLOR_BASIC: i64 = 1; // the 16 base colors
const COLOR_256: i64   = 2; // the xterm 256-color palette
const COLOR_TRUE: i64  = 3; // 24-bit RGB

/*
 * the color level from its inputs, so it can be tested without a terminal:
 * NO_COLOR (set and not empty) wins, then FORCE_COLOR (0 none, 1/empty basic,
 * 2 256, 3 true), then a non-terminal or TERM=dumb has none, then COLORTERM
 * and TERM decide.
 */
func color_level_of[tty: bool, no_color: str, force: str, has_force: bool, term: str, colorterm: str] return[i64] {
    if[no_color.len > 0] {
        return COLOR_NONE;
    };
    if[has_force] {
        if[strings::equal[force, "0"] || strings::equal[force, "false"]] { return COLOR_NONE; };
        if[strings::equal[force, "2"]] { return COLOR_256; };
        if[strings::equal[force, "3"]] { return COLOR_TRUE; };
        return COLOR_BASIC;
    };
    if[!tty || strings::equal[term, "dumb"]] {
        return COLOR_NONE;
    };
    if[strings::equal[colorterm, "truecolor"] || strings::equal[colorterm, "24bit"]] {
        return COLOR_TRUE;
    };
    if[strings::ends_with[term, "-direct"]] {
        return COLOR_TRUE;
    };
    if[strings::ends_with[term, "256color"]] {
        return COLOR_256;
    };
    return COLOR_BASIC;
}

// the color level of fd, from whether it is a terminal and the environment
func color_level[fd: i64] return[i64] {
    return color_level_of[
        is_tty[fd],
        env::get["NO_COLOR"],
        env::get["FORCE_COLOR"],
        env::has["FORCE_COLOR"],
        env::get["TERM"],
        env::get["COLORTERM"],
    ];
}

// ---- keys -------------------------------------------------------------------------------------------------

// read_key returns a byte (0-255), or for an escape sequence one of these
// codes; -1 at end of input.
const KEY_UP: i64      = 1000;
const KEY_DOWN: i64    = 1001;
const KEY_RIGHT: i64   = 1002;
const KEY_LEFT: i64    = 1003;
const KEY_HOME: i64    = 1004;
const KEY_END: i64     = 1005;
const KEY_DEL: i64     = 1006;
const KEY_INSERT: i64  = 1007;
const KEY_PAGE_UP: i64 = 1008;
const KEY_PAGE_DN: i64 = 1009;
const KEY_F1: i64      = 1010; // F n is KEY_F1 + n - 1, up to F12

// one byte from r, or -1 at end of input / on an error
func next_byte[r: reader::reader] return[i64] {
    @unsafe {
        mut one: array[u8, 1] = [0];
        match r.read_some[bitcast[addr[one[0]], i64], 1] {
            Ok[n] => {
                if[n == 1] {
                    return one[0] as i64;
                };
                return 0 - 1;
            },
            Err[e] => { return 0 - 1; },
        };
    };
}

/*
 * the next key press from r (in raw mode, one byte at a time): a plain byte,
 * or a KEY_* code for arrows, home, end, insert, delete, page up/down and
 * F1..F12 (CSI and SS3 forms, modifiers skipped); a lone or unrecognised
 * escape is 27. term::input is the full decoder (mouse, paste, Kitty keys).
 */
func read_key[r: reader::reader] return[i64] {
    expr c = next_byte[r];
    if[c != 27] {
        return c;
    };
    expr c1 = next_byte[r];
    if[c1 == 79] {
        // SS3: ESC O P/Q/R/S are F1..F4
        expr f = next_byte[r];
        if[f == 80] { return KEY_F1; };
        if[f == 81] { return KEY_F1 + 1; };
        if[f == 82] { return KEY_F1 + 2; };
        if[f == 83] { return KEY_F1 + 3; };
        return 27;
    };
    if[c1 != 91] {
        return 27;
    };
    // CSI: parameter bytes 0x30..0x3f, then intermediates, then the final
    mut par: i64 = 0 - 1;
    mut sub: i64 = 0;
    limit {
        expr b = next_byte[r];
        if[b < 0] { return 27; };
        if[b >= 48 && b <= 57] {
            if[sub == 0] {
                if[par < 0] { set par = b - 48; } else { set par = par * 10 + (b - 48); };
            };
            continue;
        };
        if[b == 59] { // ';' between parameters
            set sub += 1;
            continue;
        };
        if[b >= 64 && b <= 126] {
            if[b == 65] { return KEY_UP; };
            if[b == 66] { return KEY_DOWN; };
            if[b == 67] { return KEY_RIGHT; };
            if[b == 68] { return KEY_LEFT; };
            if[b == 72] { return KEY_HOME; };
            if[b == 70] { return KEY_END; };
            if[b == 80] { return KEY_F1; }
            if[b == 81] { return KEY_F1 + 1; }
            if[b == 82] { return KEY_F1 + 2; }
            if[b == 83] { return KEY_F1 + 3; }
            if[b == 126] {
                if[par == 1 || par == 7] { return KEY_HOME; }
                if[par == 4 || par == 8] { return KEY_END; }
                if[par == 2] { return KEY_INSERT; }
                if[par == 3] { return KEY_DEL; }
                if[par == 5] { return KEY_PAGE_UP; }
                if[par == 6] { return KEY_PAGE_DN; }
                if[par >= 11 && par <= 15] { return KEY_F1 + (par - 11); }
                if[par >= 17 && par <= 21] { return KEY_F1 + 5 + (par - 17); }
                if[par >= 23 && par <= 24] { return KEY_F1 + 10 + (par - 23); }
            };
            return 27;
        };
    };
    return 27;
}
