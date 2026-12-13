// A violated bound is one S050, at the call: the instance is not made, so
// the generic body (clamp calls min and max) is not checked against str
// and reports nothing more from the library (book 16.2.2).
// expect-error: S050
// expect-errors: 1
// expect-diag: err_bound_once.sig:9:
use[clamp from std::core::order];
func main[] {
    expr b = clamp["m", "a", "z"];
}
