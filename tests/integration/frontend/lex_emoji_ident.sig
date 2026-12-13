// an emoji is not an identifier character: L016 (book 28.7).
// expect-error: L016
// expect-errors: 1
// expect-diag: lex_emoji_ident.sig:7:10
// expect-diag: cannot be part of an identifier
func main[] return[i64] {
    expr 😀: i64 = 1;
    return 0;
}
