// io::scan needs a place to store what it reads; the IO library's own
// misuse note supplies the explanation and the replacement.
// expect-error: S006
// expect-golden: scan_value.out
use[std::io];
func main[] {
    io::scan[42];
}
