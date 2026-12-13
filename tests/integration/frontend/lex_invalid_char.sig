// expect-error: L004
// A lexer error stops the compiler before parsing (book 28.7).
func main[] return[i64] {
    expr a: i64 = 1 $ 2;
    return 0;
}
