// 'ab' holds two characters: L013 (was 'a') (book 28.7).
// expect-error: L013
// expect-errors: 1
// expect-diag: lex_char_two.sig:7:20
// expect-diag: ^^^^
func main[] return[i64] {
    expr c: char = 'ab';
    return 0;
}
