// '\x4142' is one escape and two more characters (book 28.7).
// expect-error: L013
// expect-errors: 1
// expect-diag: lex_char_escapes.sig:6:20
func main[] return[i64] {
    expr c: char = '\x4142';
    return 0;
}
