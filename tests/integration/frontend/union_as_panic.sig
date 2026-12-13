// u as T with the wrong tag panics (book 12.6: R003).
// expect-exit: 3
use[std::io];
func main[] {
    expr u: i64 | str = "x";
    io::out[u as i64];
}
