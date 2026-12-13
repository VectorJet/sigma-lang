// an overlong encoding of '/': L014 (book 28.7).
// expect-error: L014
// expect-errors: 1
// expect-diag: lex_utf8_overlong.sig:6:11
func main[] return[i64] {
    expr a¿Ø: i64 = 1;
    return 0;
}
