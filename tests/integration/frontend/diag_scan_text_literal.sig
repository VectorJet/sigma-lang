// A string literal is text, not a writable buffer for io::scan.
// expect-error: S006
// expect-diag: byte buffer that has room for what is typed.
use[std::io];
func main[] {
    io::scan["typed text"];
}
