// halt exits with code 1, no message (book 10.6, 23.16).
// expect-out: before
// expect-exit: 1
use[std::io];
func main[] {
    io::out["before\n"];
    halt;
    io::out["after\n"];
}
