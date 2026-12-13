// 2 is not a binary digit: L010 (book 28.7).
// expect-error: L010
// expect-errors: 1
// expect-diag: lex_radix_bin_digit.sig:7:19
// expect-diag: '2' is not a binary digit
func main[] return[i64] {
    expr a: i64 = 0b102;
    return 0;
}
