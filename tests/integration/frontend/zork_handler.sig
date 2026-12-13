// A zork handler (book 23.9) receives every runtime panic as an Error
// (message[] and code[]) and must not return: it halts.
// expect-out: caught 12: boom
// expect-exit: 1
use[std::io];
zork handler Crash {
    op handle[self: Crash, e: Error] {
        io::print["caught ", e.code[], ": ", e.message[], "\n"];
        halt;
    }
}
func main[] {
    panic["boom"];
}
// batch: no (a root-only feature: compiled on its own, not in the run batch)
