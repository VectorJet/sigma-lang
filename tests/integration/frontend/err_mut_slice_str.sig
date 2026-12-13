// A str's bytes are read-only: it cannot become a mut slice (book 2.2.4).
// expect-error: S009
// expect-diag: A str cannot be passed as a mut slice
use[std::io];
func main[] {
    mut name = "";
    io::readln[name[..]];
}
