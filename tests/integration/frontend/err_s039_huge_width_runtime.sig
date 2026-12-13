// u[2^1000] is an ordinary type, but a value of it in running code has no
// run-time form: S039 names the type instead of the backend failing.
// expect-error: S039
use[std::io];
const A: u[2^1000] = 5;
func main[] {
    expr x: u[2^1000] = A;
    io::print[(x % 7) as i64, "\n"];
}
