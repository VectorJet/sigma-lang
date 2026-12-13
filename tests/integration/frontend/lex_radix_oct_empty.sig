// 0o with no digits is L009 (book 28.7).
// expect-error: L009
// expect-errors: 1
// expect-diag: lex_radix_oct_empty.sig:6:19
func main[] return[i64] {
    expr a: i64 = 0o;
    return 0;
}
