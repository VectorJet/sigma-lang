// b'ab' holds two bytes: L013 (book 28.7).
// expect-error: L013
// expect-errors: 1
// expect-diag: lex_byte_two.sig:6:18
func main[] return[i64] {
    expr c: u8 = b'ab';
    return 0;
}
