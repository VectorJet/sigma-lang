// dot_unordered on two arrays of different lengths is a compile-time
// error (S007).
// expect-error: S007
use[std::io];
func main[] {
    mut a: array[f64, 4];
    mut b: array[f64, 5];
    io::print["", dot_unordered[a, b], "\n"];
}
