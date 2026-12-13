// \x needs two hex digits: L006 (book 28.7).
// expect-error: L006
// expect-errors: 1
// expect-diag: lex_hex_escape_short.sig:6:20
func main[] return[i64] {
    expr s: str = "\x";
    return 0;
}
