// an exponent marker with no digits: L012 (book 28.7).
// expect-error: L012
// expect-errors: 1
// expect-diag: lex_exp_empty.sig:6:19
func main[] return[i64] {
    expr a: f64 = 1e;
    return 0;
}
