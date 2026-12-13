// \u{...} is reserved (book 4.4): L005 (book 28.7).
// expect-error: L005
// expect-errors: 1
// expect-diag: lex_unicode_escape.sig:7:20
// expect-diag: reserved
func main[] return[i64] {
    expr s: str = "\u{41}";
    return 0;
}
