/*
 * examples/apps/editor.sig — a small nano-style terminal editor.
 *
 * Run: ./build/editor [FILE]
 * Ctrl-S saves, Ctrl-Q quits (with a save prompt), arrows move, Home/End
 * move within a line, Backspace/Delete edit, Enter splits a line, Tab inserts
 * four spaces.
 *
 * A deliberately bounded 64 KiB text buffer keeps the example allocation-
 * free. The terminal, reader, buffered writer and filesystem are all libsig.
 */

use[std::io];
use[std::io::writer];
use[std::io::reader];
use[std::io::buffered];
use[std::io::format];
use[std::io::terminal];
use[std::fs::file];
use[std::fs::error];
use[std::process::args];
use[std::collections::text];

const CAPACITY: i64  = 65536;
const KEY_UP: i64    = 1000;
const KEY_DOWN: i64  = 1001;
const KEY_RIGHT: i64 = 1002;
const KEY_LEFT: i64  = 1003;
const KEY_HOME: i64  = 1004;
const KEY_END: i64   = 1005;
const KEY_DEL: i64   = 1006;

func line_count[buf: slice[u8], len: i64] return[i64] {
    mut count: i64 = 1;
    over[i = 0 until len] {
        if[buf[i] == 10] {
            set count += 1;
        };
    };
    return count;
}

func line_start[buf: slice[u8], len: i64, line: i64] return[i64] {
    mut current: i64 = 0;
    mut at: i64      = 0;
    limit[at < len && current < line][at += 1] {
        if[buf[at] == 10] {
            set current += 1;
        };
    };
    return at;
}

func line_end[buf: slice[u8], len: i64, start: i64] return[i64] {
    mut at = start;
    limit[at < len && buf[at] != 10][at += 1] {
    };
    return at;
}

func line_of[buf: slice[u8], len: i64, pos: i64] return[i64] {
    mut line: i64 = 0;
    over[i = 0 until pos] {
        if[buf[i] == 10] {
            set line += 1;
        };
    };
    return line;
}

func insert_byte[buf: mut slice[u8], len: i64, at: i64, value: u8] return[i64] {
    mut i = len;
    limit[i > at][i -= 1] {
        set buf[i] = buf[i - 1];
    };
    set buf[at] = value;
    return len + 1;
}

func delete_byte[buf: mut slice[u8], len: i64, at: i64] return[i64] {
    mut i = at;
    limit[i < len - 1][i += 1] {
        set buf[i] = buf[i + 1];
    };
    return len - 1;
}

func save_file[path: str, buf: slice[u8], len: i64] return[bool] {
    match file::save[path, buf[0 until (len as u64)] as str] {
        Ok[n] => { return true; },
        Err[e] => { return false; },
    };
}

@nit allow[too-many-params, "the screen state is passed flat, frame by frame"]
func draw[
    w: writer::writer,
    path: str,
    buf: slice[u8],
    len: i64,
    cursor: i64,
    top: i64,
    left: i64,
    rows: i64,
    cols: i64,
    dirty: bool,
    message: str,
] {
    terminal::clear_screen[w];

    expr total_lines = line_count[buf, len];
    expr cursor_line = line_of[buf, len, cursor];
    expr start       = line_start[buf, len, cursor_line];
    expr cursor_col  = cursor - start;
    mut line_at      = line_start[buf, len, top];

    over[row = 0 until rows - 1] {
        terminal::cursor_to[w, row + 1, 1];
        if[top + row < total_lines] {
            expr finish   = line_end[buf, len, line_at];
            mut source_at = line_at + left;
            if[source_at > finish] {
                set source_at = finish;
            };
            mut count = finish - source_at;
            if[count > cols - 1] {
                set count = cols - 1;
            };
            if[count > 0] {
                w.write_str[buf[(source_at as u64) until ((source_at + count) as u64)] as str];
            };
            if[finish < len] {
                set line_at = finish + 1;
            };
        };
        w.write_str["\x1b[K"];
    };

    terminal::cursor_to[w, rows, 1];
    terminal::sgr[w, 30 + terminal::BLACK];
    terminal::sgr[w, 40 + terminal::CYAN];
    terminal::sgr[w, 1];
    w.write_str[" "];
    w.write_str[path];
    if[dirty] {
        w.write_str[" *"];
    };
    w.write_str["  Ln "];
    format::write_i64[w, cursor_line + 1];
    w.write_str[", Col "];
    format::write_i64[w, cursor_col + 1];
    w.write_str["   ^S Save  ^Q Quit"];
    w.write_str["  "];
    w.write_str[message];
    w.write_str["\x1b[K"];
    terminal::sgr[w, 0];

    mut screen_row = cursor_line - top + 1;
    mut screen_col = cursor_col - left + 1;
    if[screen_row < 1] {
        set screen_row = 1;
    };
    if[screen_row > rows - 1] {
        set screen_row = rows - 1;
    };
    if[screen_col < 1] {
        set screen_col = 1;
    };
    if[screen_col > cols] {
        set screen_col = cols;
    };
    terminal::cursor_to[w, screen_row, screen_col];
}

func run_editor[path: str] return[i64] {
    if[!terminal::is_tty[0] || !terminal::is_tty[1]] {
        io::eprint[["editor: stdin and stdout must be terminals\n"]];
        return 2;
    };

    mut buf: array[u8, CAPACITY];
    mut len: i64 = 0;
    match file::load[path] {
        Ok[source] => {
            if[source.len as i64 > CAPACITY] {
                text::free[source];
                io::eprint[["editor: file exceeds the 64 KiB example limit\n"]];
                return 1;
            };
            over[i = 0 until source.len] {
                set buf[i] = source[i];
            };
            set len = source.len as i64;
            text::free[source];
        },
        Err[e] => {
            match e {
                NotFound => {},
                _ => {
                    io::eprint[["editor: cannot read file: ", error::describe[e], "\n"]];
                    return 1;
                },
            };
        },
    };

    mut rows: i64 = 24;
    mut cols: i64 = 80;
    match terminal::window_size[1] {
        Ok[win] => {
            set rows = win.rows;
            set cols = win.cols;
        },
        Err[e] => {},
    };
    if[rows < 4] {
        set rows = 4;
    };
    if[cols < 20] {
        set cols = 20;
    };

    mut raw_state = terminal::rawmode_new[];
    expr raw_ptr  = addr[raw_state];
    match raw_ptr.enter[0] {
        Ok[n] => {},
        Err[e] => {
            io::eprint[["editor: cannot enter raw mode\n"]];
            return 1;
        },
    };

    mut output_buf: array[u8, 4096];
    mut output_state  = buffered::bufw_new_at[writer::stdout[], addr[output_buf[0]], 4096];
    expr buffered_ptr = addr[output_state];
    expr out          = buffered::bufw_writer_of[buffered_ptr];
    expr input        = reader::stdin[];

    terminal::enter_alt_screen[out];
    terminal::hide_cursor[out];

    mut cursor: i64  = 0;
    mut top: i64     = 0;
    mut left: i64    = 0;
    mut dirty        = false;
    mut done         = false;
    mut message: str = "ready";

    limit[!done] {
        expr total_lines = line_count[buf[..], len];
        expr cursor_line = line_of[buf[..], len, cursor];
        expr start       = line_start[buf[..], len, cursor_line];
        expr finish      = line_end[buf[..], len, start];
        expr cursor_col  = cursor - start;

        if[cursor_line < top] {
            set top = cursor_line;
        };
        if[cursor_line >= top + rows - 1] {
            set top = cursor_line - rows + 2;
        };
        if[cursor_col < left] {
            set left = cursor_col;
        };
        if[cursor_col >= left + cols] {
            set left = cursor_col - cols + 1;
        };

        draw[out, path, buf[..], len, cursor, top, left, rows, cols, dirty, message];
        buffered_ptr.flush[];
        set message = "";

        expr key = terminal::read_key[input];
        if[key == 0 - 1] {
            set done = true;
        } elif[key == 17] {
            if[dirty] {
                terminal::cursor_to[out, rows, 1];
                terminal::sgr[out, 30 + terminal::YELLOW];
                out.write_str["Unsaved changes: save? (y/n/c) "];
                terminal::sgr[out, 0];
                buffered_ptr.flush[];
                expr answer = terminal::read_key[input];
                if[answer == 121 || answer == 89] {
                    if[save_file[path, buf[..], len]] {
                        set dirty = false;
                        set done  = true;
                    } else {
                        set message = "save failed";
                    };
                } elif[answer == 110 || answer == 78] {
                    set done = true;
                };
            } else {
                set done = true;
            };
        } elif[key == 19] {
            if[save_file[path, buf[..], len]] {
                set dirty   = false;
                set message = "saved";
            } else {
                set message = "save failed";
            };
        } elif[key == KEY_LEFT] {
            if[cursor > 0] {
                set cursor -= 1;
            };
        } elif[key == KEY_RIGHT] {
            if[cursor < len] {
                set cursor += 1;
            };
        } elif[key == KEY_HOME] {
            set cursor = start;
        } elif[key == KEY_END] {
            set cursor = finish;
        } elif[key == KEY_UP] {
            if[cursor_line > 0] {
                expr prev_start = line_start[buf[..], len, cursor_line - 1];
                expr prev_end   = line_end[buf[..], len, prev_start];
                mut col         = cursor_col;
                if[col > prev_end - prev_start] {
                    set col = prev_end - prev_start;
                };
                set cursor = prev_start + col;
            };
        } elif[key == KEY_DOWN] {
            if[cursor_line + 1 < total_lines] {
                expr next_start = finish + 1;
                expr next_end   = line_end[buf[..], len, next_start];
                mut col         = cursor_col;
                if[col > next_end - next_start] {
                    set col = next_end - next_start;
                };
                set cursor = next_start + col;
            };
        } elif[key == 127 || key == 8] {
            if[cursor > 0] {
                set len = delete_byte[buf[..], len, cursor - 1];
                set cursor -= 1;
                set dirty = true;
            };
        } elif[key == KEY_DEL] {
            if[cursor < len] {
                set len   = delete_byte[buf[..], len, cursor];
                set dirty = true;
            };
        } elif[key == 10 || key == 13] {
            if[len < CAPACITY] {
                set len = insert_byte[buf[..], len, cursor, 10];
                set cursor += 1;
                set dirty = true;
            } else {
                set message = "buffer full";
            };
        } elif[key == 9] {
            if[len + 4 <= CAPACITY] {
                over[i = 0 until 4] {
                    set len = insert_byte[buf[..], len, cursor, 32];
                    set cursor += 1;
                };
                set dirty = true;
            } else {
                set message = "buffer full";
            };
        } elif[key >= 32 && key <= 126] {
            if[len < CAPACITY] {
                set len = insert_byte[buf[..], len, cursor, key as u8];
                set cursor += 1;
                set dirty = true;
            } else {
                set message = "buffer full";
            };
        };
    };

    terminal::show_cursor[out];
    terminal::sgr[out, 0];
    terminal::leave_alt_screen[out];
    buffered_ptr.flush[];
    raw_ptr.leave[];
    io::print["\n"];
    return 0;
}

func main[] return[i64] {
    mut path: str = "untitled.txt";
    if[args::count[] > 1] {
        set path = args::get[1];
    };
    return run_editor[path];
}
