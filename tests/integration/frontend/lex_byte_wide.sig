// b'Ā' is one character but two bytes: L013 (book 28.7).
// expect-error: L013
// expect-errors: 1
// expect-diag: lex_byte_wide.sig:7:18
// expect-diag: several bytes
func main[] return[i64] {
    expr c: u8 = b'Ā';
    return 0;
}
