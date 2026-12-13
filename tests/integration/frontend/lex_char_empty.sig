// '' holds no character: L013 (it was 39) (book 28.7).
// expect-error: L013
// expect-errors: 1
// expect-diag: lex_char_empty.sig:7:20
// expect-diag: but this one holds
func main[] return[i64] {
    expr c: char = '';
    return 0;
}
