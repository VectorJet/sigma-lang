// Checked + on simd[i16, 8]: R010 when one lane overflows (book 2.2.3a).
// expect-exit: 10
use[std::io];
func main[] {
    expr a: array[i16, 8] = [1, 2, 3, 4, 5, 6, 7, 32767];
    expr v = (a as simd[i16, 8]) + 1;
    io::print[v[0], "NOT REACHED\n"];
}
