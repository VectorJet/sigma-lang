// Checked * on simd[u32, 4]: R010 when one lane overflows (book 2.2.3a).
// expect-exit: 10
use[std::io];
func main[] {
    expr a: array[u32, 4] = [1, 2, 3, 70000];
    expr v = (a as simd[u32, 4]) * (a as simd[u32, 4]);
    io::print[v[0], "NOT REACHED\n"];
}
