// Swapped closers in nested groups: each wrong closer is one error, with
// no cascade into the following statements.
// expect-error: P001
// expect-errors: 2
// expect-diag: mismatched closing delimiter
func f[a: i64, b: i64] { }
func main[] {
    f[(1, 2], 3);
    f[1, 2];
}
