// 'hello' is a string, not a character (book 28.7).
// expect-error: L013
// expect-errors: 1
// expect-diag: lex_char_word.sig:6:20
func main[] return[i64] {
    expr c: char = 'hello';
    return 0;
}
