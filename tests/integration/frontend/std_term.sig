// std/io/terminal (book 25.5.10): escape sequences for move / clear, key
// codes decoded from stdin, and a pipe's lack of a terminal (raw mode refused,
// window size 0).
// expect-out-raw: \x1b[3;7H\x1b[2J\x1b[H|1000 1003 120 1006 -1|0 0 0\n
// stdin: [A[Dx[3~
use[std::io];
use[std::io::writer];
use[std::io::reader];
use[std::io::terminal];
@unsafe func main[] {
    expr w = writer::stdout[];
    terminal::cursor_to[w, 3, 7];
    terminal::clear_screen[w];
    io::print["|"];
    expr in = reader::stdin[];
    io::print[
        terminal::read_key[in],
        " ",
        terminal::read_key[in],
        " ",
        terminal::read_key[in],
        " ",
        terminal::read_key[in],
        " ",
    ];
    expr nl = terminal::read_key[in];
    io::print[terminal::read_key[in], "|"];
    mut rm = terminal::rawmode_new[];
    expr rmp = addr[rm];
    mut raw_on: i64 = 1;
    match rmp.enter[0] { Ok[n] => {}, Err[e] => { set raw_on = 0; }, };
    io::out[raw_on];
    mut rows: i64 = 0;
    mut cols: i64 = 0;
    match terminal::window_size[1] { Ok[sz] => { set rows = sz.rows; set cols = sz.cols; }, Err[e] => {}, };
    io::print[" ", rows, " ", cols, "\n"];
}
