// a separator before the exponent (book 28.7).
// expect-error: L011
// expect-errors: 1
// expect-diag: lex_sep_before_exp.sig:7:19
// expect-diag: a separator before the exponent
func main[] return[i64] {
    expr a: f64 = 1.5_e2;
    return 0;
}
