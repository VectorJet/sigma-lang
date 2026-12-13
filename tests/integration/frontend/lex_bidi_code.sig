// a bidirectional control in code: L017 (book 28.7).
// expect-error: L017
// expect-errors: 1
// expect-diag: lex_bidi_code.sig:7:20
// expect-diag: RIGHT-TO-LEFT OVERRIDE
func main[] return[i64] {
    expr a: i64 = 1‮;
    return 0;
}
