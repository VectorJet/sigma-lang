// a sequence that ends too early: L014 (book 28.7).
// expect-error: L014
// expect-errors: 1
// expect-diag: lex_utf8_truncated.sig:7:11
// expect-diag: ends too early
func main[] return[i64] {
    expr aâ‰: i64 = 1;
    return 0;
}
