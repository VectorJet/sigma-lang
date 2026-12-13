// \xGG is not hexadecimal: L006 (book 28.7).
// expect-error: L006
// expect-errors: 1
// expect-diag: lex_hex_escape_bad.sig:7:20
// expect-diag: ^^^^
func main[] return[i64] {
    expr s: str = "\xGG";
    return 0;
}
