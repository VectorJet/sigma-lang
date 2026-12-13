// Slicing an immutable array gives a read-only slice[T] (book 2.2.4).
// expect-error: S009
// expect-diag: try:  mut buf: array[u8, 4];
use[std::io];
func main[] {
    expr buf: array[u8, 4];
    io::readln[buf[..]];
}
