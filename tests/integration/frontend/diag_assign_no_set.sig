// `x = v;` needs set (or a declaration).
// expect-error: P001
// expect-diag: set x = 2;
func main[] {
    mut x: i64 = 1;
    x = 2;
}
