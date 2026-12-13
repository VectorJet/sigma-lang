// expect-error: L007
// A lexer error stops the compiler before parsing (book 28.7).
func main[] return[i64] {
    expr n: i64 = 42_u32;
    return 0;
}
