// a backslash cannot end a line: L015, and nothing after it (book 28.7).
// expect-error: L015
// expect-errors: 1
// expect-diag: lex_line_continuation.sig:6:25
func main[] return[i64] {
    expr s: str = "hello\
world";
    return 0;
}
