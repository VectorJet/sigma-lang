// A literal argument binds T only until a typed one does (book 4.4), so
// the order of arguments does not matter: min[0, x_i32] is T = i32, and
// min[0, 1.5] is T = f64. Only literals left over default to i64 / f64.
// expect-out: -2 -2 0.5 2 9 1.5
use[std::io];
use[clamp, max, min from std::core::order];
func main[] {
    expr x: i32 = 0 - 2;
    expr u: u8 = 9;
    expr a: i32 = min[0, x];
    expr b: i32 = min[x, 0];
    expr c: f64 = min[1, 0.5];
    expr d: u8 = clamp[5, 2, u];
    io::print[a, " ", b, " ", c, " ", min[3, 2], " ", max[1, u], " ", max[0, 1.5], "\n"];
    d;
}
