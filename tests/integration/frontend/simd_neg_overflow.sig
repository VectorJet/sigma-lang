// Checked unary - on simd[i64, 2]: R010 on the most negative lane.
// expect-exit: 10
use[std::io];
func main[] {
    expr a: array[i64, 2] = [5, -9223372036854775807 - 1];
    expr v = -(a as simd[i64, 2]);
    io::print[v[0], "NOT REACHED\n"];
}
