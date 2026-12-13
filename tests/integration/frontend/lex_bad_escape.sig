// expect-error: L005
// A lexer error stops the compiler before parsing (book 28.7).
func main[] return[i64] {
    expr s: str = "a\qb";
    return 0;
}
