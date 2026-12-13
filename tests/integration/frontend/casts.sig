// as: widening, checked narrowing (R013), as[truncate, T], floats (ch. 7).
// expect-out: 200 -56 255 3
// expect-out: 2.5
// expect-exit: 13
use[std::io];
func main[] {
    expr b: u8 = 200;
    io::print[b as i64, " ", b as[truncate, i8], " "];
    expr w: i64 = 255;
    io::print[w as u8, " ", 3.75 as i64, "\n", (5 as f64) / 2.0, "\n"];
    expr big: i64 = 300;
    io::out[big as u8];
}
