// std/io/stdio — the standard streams, line-at-a-time (book 25.5.2): eprint
// to stderr and readln from stdin. (io::out, io::print, io::in and io::scan,
// the typed forms, are lowered by the compiler; see ARCHITECTURE.md.)

mode[functional];

use[std::io::fd];
use[std::io::print];
use[std::io::writer];

// Write any number of printable values to stderr, in order, without a
// trailing newline. Like println, arguments are collected into slice[any]:
//   io::eprint[["cat: ", path, ": ", errno::message[err], "\n"]];
func eprint[args: noescape slice[any]] {
    expr w = writer::stderr[];
    over[i = 0 until args.len] {
        print::write_any[w, args[i]];
    };
}

/*
 * IO intrinsic misuse advice (@zork misuse, book 23.21) lives beside the
 * standard operation it points to. The compiler reads this metadata through
 * the module interface; it does not own the wording or the suggested
 * replacement.
 */
@zork misuse[
    "scan-into-slice",
    "io::scan reads one number, bool or char and stores it in a variable. A slice of bytes is not a variable it can store into.",
    "To read a line of text, pass a byte buffer to io::readln instead.",
    "mut $name: array[u8, 256];\nexpr len = io::readln[$name[..]];\nio::print[$name[0 until len]];",
    "25.5.2",
];
@zork misuse[
    "scan-text-value",
    "io::scan reads one number, bool or char into a variable. Text needs a byte buffer that has room for what is typed.",
    "To read a line of text, use io::readln with a byte buffer.",
    "mut $name: array[u8, 256];\nexpr len = io::readln[$name[..]];\nio::print[$name[0 until len]];",
    "25.5.2",
];
@zork misuse[
    "scan-non-place",
    "io::scan stores what it reads, so each argument must be something that can be assigned: a mut variable, a field, or an array element.",
    "Pass a mut variable, e.g. `mut x: i64 = 0;` then `io::scan[x];`.",
    "mut $name: i64 = 0;\nio::scan[$name];",
    "25.5.2",
];
@zork misuse[
    "scan-into-string",
    "io::scan reads numbers, bool and char. A str is fixed text: it has no room to store what is typed.",
    "Read the line into a byte buffer with io::readln, then print the bytes it read.",
    "mut $name: array[u8, 256];\nexpr len = io::readln[$name[..]];\nio::print[$name[0 until len]];",
    "25.5.2",
];
// read one line from stdin into buf (without its newline), at most
// buf.len bytes; the number of bytes read, 0 at end of input
func readln[buf: mut slice[u8]] return[i64] {
    mut n: i64 = 0;
    limit[n < (buf.len as i64)] {
        @unsafe {
            expr got = fd::read_addr[fd::STDIN_FILENO, addr[buf[n]], 1];
            if[got <= 0] {
                break;
            };
        };
        if[buf[n] == 10] {
            break;
        };
        set n += 1;
    };
    return n;
}
