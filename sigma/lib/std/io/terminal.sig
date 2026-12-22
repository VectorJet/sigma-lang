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

func rawmode_new[] return[rawmode] {
    return rawmode[
        saved = [
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
        ],
        fd = 0,
        active = false,
    ];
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
const KEY_UP: i64    = 1000;
const KEY_DOWN: i64  = 1001;
const KEY_RIGHT: i64 = 1002;
const KEY_LEFT: i64  = 1003;
const KEY_HOME: i64  = 1004;
const KEY_END: i64   = 1005;
const KEY_DEL: i64   = 1006;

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

// the next key press from r (in raw mode, one byte at a time): a plain byte,
// or a KEY_* code for the arrow, home, end and delete sequences; a lone or
// unrecognised escape is 27
func read_key[r: reader::reader] return[i64] {
    expr c = next_byte[r];
    if[c != 27] {
        return c;
    };
    expr c1 = next_byte[r];
    if[c1 != 91] {
        return 27;
    };
    expr c2 = next_byte[r];
    if[c2 == 65] { return KEY_UP; };
    if[c2 == 66] { return KEY_DOWN; };
    if[c2 == 67] { return KEY_RIGHT; };
    if[c2 == 68] { return KEY_LEFT; };
    if[c2 == 72] { return KEY_HOME; };
    if[c2 == 70] { return KEY_END; };
    if[c2 == 51 && next_byte[r] == 126] { return KEY_DEL; };
    return 27;
}
