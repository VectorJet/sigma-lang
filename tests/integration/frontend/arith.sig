// Arithmetic, precedence, compound set, consts (book 6.2, 6.3, 10.3).
// expect-out: 7
// expect-out: 14
// expect-out: -3
// expect-out: 1
// expect-out: 256
// expect-out: 42
use[std::io];
const K: i64 = 2 * 3 + 1;
func main[] {
    io::print[K, "\n"];
    mut x: i64 = K;
    set x *= 2;
    io::print[x, "\n", 7 / 2 - 6, "\n", -7 % 2 + 2, "\n", 2 ^ 8, "\n"];
    expr a: i64 = 40;
    io::print[a + (2 * 1), "\n"];
}
