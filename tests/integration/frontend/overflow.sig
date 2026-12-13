// Checked arithmetic traps on overflow (book 6.3: R010); +% wraps.
// expect-out: -128
// expect-exit: 10
use[std::io];
func main[] {
    expr a: i8 = 127;
    io::print[a +% 1, "\n", a + 1];
}
