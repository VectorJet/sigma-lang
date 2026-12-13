// A lexer error names the declaration it is in (book 23.12).
// expect-error: L002
// expect-diag: In the function 'main', this string literal has no closing
func main[] {
    expr s = "abc
}
