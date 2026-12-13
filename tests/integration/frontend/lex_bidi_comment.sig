// A bidirectional control in a comment is a warning, W040 (book 28.7).
// expect-warn: W040
// expect-out: ok
use[std::io];
func main[] return[i64] {
    // abc ‮ cba
    io::print["ok\n"];
    return 0;
}
