// A C-style call after a member is not a missing ';'.
// expect-error: P001
// expect-errors: 1
// expect-diag: Write f[x] instead of f(x).
func main[] {
    expr x: i64 = 1;
    expr y = x.len();
}
