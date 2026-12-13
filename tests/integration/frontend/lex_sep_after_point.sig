// a separator right after the decimal point (book 28.7).
// expect-error: L011
// expect-errors: 1
// expect-diag: lex_sep_after_point.sig:6:19
func main[] return[i64] {
    expr a: f64 = 1._5;
    return 0;
}
