// 8 and 9 are not octal digits: L010 (book 28.7).
// expect-error: L010
// expect-errors: 1
// expect-diag: lex_radix_oct_digit.sig:7:19
// expect-diag: '8' is not a octal digit
func main[] return[i64] {
    expr a: i64 = 0o89;
    return 0;
}
