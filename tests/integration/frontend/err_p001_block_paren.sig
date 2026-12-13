// A ')' where a block's '}' belongs is one mismatched-closer error, and
// later declarations still parse (the error in later() is found).
// expect-error: P001
// expect-errors: 2
// expect-diag: expected '}' to close the block
func a[x: bool] {
    if[x] { a[x]; );
}
func later[] {
    expr y: i64 = 1 + ;
}
func main[] {
}
