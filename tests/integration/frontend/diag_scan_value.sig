// A value is not an assignable destination for io::scan.
// expect-error: S006
// expect-diag: io::scan stores what it reads
use[std::io];
func main[] {
    io::scan[42];
}
