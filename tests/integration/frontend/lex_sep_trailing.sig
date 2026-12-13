// a separator at the end of a number: L011 (book 28.7).
// expect-error: L011
// expect-errors: 1
// expect-diag: lex_sep_trailing.sig:7:19
// expect-diag: a trailing separator
func main[] return[i64] {
    expr a: i64 = 1_;
    return 0;
}
