// sum_unordered adds floats only: an integer sum has an order (its
// overflow checks), so it is an error (S007).
// expect-error: S007
use[std::io];
func main[] {
    mut xs: array[i64, 4];
    io::print["", sum_unordered[xs], "\n"];
}
