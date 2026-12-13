// 0x with no digits is L009, not zero (book 28.7).
// expect-error: L009
// expect-errors: 1
// expect-diag: lex_radix_hex_empty.sig:7:19
// expect-diag: ^^
func main[] return[i64] {
    expr a: i64 = 0x;
    return 0;
}
