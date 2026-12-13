// 0x_ has a separator but no digits: L009 (book 28.7).
// expect-error: L009
// expect-errors: 1
// expect-diag: lex_radix_sep_only.sig:7:19
// expect-diag: ^^^
func main[] return[i64] {
    expr a: i64 = 0x_;
    return 0;
}
