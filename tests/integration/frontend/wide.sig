// Integers of any width (book 2.2.5, 30.10): exact arithmetic past 64 bits.
// expect-out: true
// expect-out: 0
use[std::io];
func main[] {
    expr x: u256 = 1267650600228229401496703205376;
    expr y: u256 = x * x;
    expr z: u256 = y / x;
    io::print[z == x, "\n"];
    expr m: u7 = 127;
    io::print[m +% 1, "\n"];
}
