// The fix row says what to add and where.
// expect-error: P001
// expect-diag: fix:  Add ',' before the number 2.
func f[a: i64, b: i64] { }
func main[] {
    f[1 2];
}
