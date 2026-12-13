// 1.5e- has no exponent digits: L012 (book 28.7).
// expect-error: L012
// expect-errors: 1
// expect-diag: lex_exp_frac_minus.sig:6:19
func main[] return[i64] {
    expr a: f64 = 1.5e-;
    return 0;
}
