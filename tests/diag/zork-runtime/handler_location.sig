// A zork handler gets the location of a panic (book 23.9).
// expect-stdout: caught 12: boom at line 14 col 10 in true
// expect-exit: 1
use[std::io];
zork handler Crash {
    op handle[self: Crash, e: Error] {
        io::print["caught ", e.code[], ": ", e.message[],
            " at line ", e.line[], " col ", e.col[], " in ", e.path[].len > 0, "\n"];
        halt;
    }
}
func main[] {
    io::print["start\n"];
    panic["boom"];
}
