// Symbolic formulas (book 21.4): sym bindings are compile-time formula
// trees; grad differentiates them symbolically; @eval substitutes
// values: constants fold at compile time, run-time values become plain
// arithmetic. The book's own example: f = x^2 + 3x + 1, g = 2x + 3, g(2) = 7.
// expect-out: 7 13 29 -0.25 11
use[std::io];
expr f: sym = x^2 + 3*x + 1;
expr g: sym = grad[f wrt x];
const result: i64 = @eval[g, x = 2];
func main[] {
    io::print[result, " "];
    mut t: i64 = 5;
    io::print[@eval[g, x = t], " "];
    expr h: sym = x * y + y^3;
    expr hy: sym = grad[h wrt y];
    io::print[@eval[hy, x = 2, y = 3], " "];
    expr q: sym = 1.0 / x;
    expr dq: sym = grad[q wrt x];
    io::print[@eval[dq, x = 2.0], " ", @eval[f, x = 2] + 0, "\n"];
}
