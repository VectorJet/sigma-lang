// CRLF line endings are fine (book 28.7).
// expect-out: ok
use[std::io];
func main[] return[i64] {
    io::print["ok\n"];
    return 0;
}
