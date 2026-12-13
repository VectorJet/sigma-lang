// two separators in a row: L011 (book 28.7).
// expect-error: L011
// expect-errors: 1
// expect-diag: lex_sep_double.sig:7:19
// expect-diag: two separators in a row
func main[] return[i64] {
    expr a: i64 = 1__2;
    return 0;
}
