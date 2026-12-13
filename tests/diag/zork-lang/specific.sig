// A library's explanation for a built-in code competes with std's: the
// template that fills the most context slots wins, not the first (book 23.14).
@zork explain["S007", why, "{callee} wanted {a expected:noun} ({expected}) in {param}; {actual} came.", "arg-type"];
func f[d: str] { }
func main[] {
    f[3];
}
