// a zero-width space inside a name: L017 (book 28.7).
// expect-error: L017
// expect-errors: 1
// expect-diag: lex_zero_width.sig:7:15
// expect-diag: ZERO WIDTH SPACE
func main[] return[i64] {
    expr value​name: i64 = 1;
    return 0;
}
