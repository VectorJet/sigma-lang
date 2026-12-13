// a continuation byte with no lead byte: L014 (book 28.7).
// expect-error: L014
// expect-errors: 1
// expect-diag: lex_utf8_continuation.sig:7:11
// expect-diag: byte 0x80
func main[] return[i64] {
    expr a€: i64 = 1;
    return 0;
}
