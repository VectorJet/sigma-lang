// Separators between digits and after a radix prefix are fine (book 28.7).
// expect-out: 1000000 255 5 10 150
use[std::io];
func main[] return[i64] {
    expr a: i64 = 1_000_000;
    expr b: i64 = 0x_FF;
    expr c: i64 = 0b101;
    expr d: i64 = 0o12;
    expr e: f64 = 1.5e2;
    io::print[a, " ", b, " ", c, " ", d, " ", e as i64, "\n"];
    return 0;
}
