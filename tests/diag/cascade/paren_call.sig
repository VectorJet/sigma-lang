// A call written with parentheses: one error, with Sigma's spelling.
// expect-error: P001
// expect-errors: 1
// expect-diag: 'twice' is called with parentheses
// expect-diag: Write twice[x] instead of twice(x).
func twice[x: i64] return[i64] {
    return x * 2;
}
func main[] return[i64] {
    return twice(21);
}
