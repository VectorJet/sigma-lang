// A missing comma between arguments is recovered as if it were there.
// expect-error: P001
// expect-errors: 1
// expect-diag: err_p001_missing_comma.sig:8:9
// expect-diag: between the items
func f[a: i64, b: i64] { }
func main[] {
    f[1 2];
}
