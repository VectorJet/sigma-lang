// A width that fits an i64 but not sigil (2^24 bits) is S039 from the
// frontend, not a backend error.
// expect-error: S039
func main[] {
    mut x: u[2^30] = 1;
    set x = x * 3;
}
