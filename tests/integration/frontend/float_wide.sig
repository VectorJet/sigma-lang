// Conversions between floats and integers wider than 64 bits (decision
// #10, book 7.x / 30.10).
// expect-out: true true -7 true
use[std::io];
func main[] {
    mut big: i128 = 1;
    set big = big << 100;
    expr f = big as f64;
    io::print[f == 1267650600228229401496703205376.0, " "];
    expr back = f as i128;
    io::print[back == big, " "];
    expr neg = (0.0 - 7.9) as i128;
    io::print[neg as i64, " "];
    expr u: u128 = 340282366920938463463374607431768211455;
    io::print[u as f64 > 3.0e38, "\n"];
}
