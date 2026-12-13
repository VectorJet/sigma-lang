// ^ is integer exponentiation; a float ^ used to compile to a multiply
// (2.0 ^ 3.0 gave 6.0). Floats use std::core::math::pow.
// expect-error: S004
mut B: f64 = 2.0;
func main[] {
    expr x: f64 = B ^ 3.0;
}
