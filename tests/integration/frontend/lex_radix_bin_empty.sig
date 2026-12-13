// 0b with no digits is L009 (book 28.7).
// expect-error: L009
// expect-errors: 1
// expect-diag: lex_radix_bin_empty.sig:6:19
func main[] return[i64] {
    expr a: i64 = 0b;
    return 0;
}
