// an escape inside a """ string is reported where it is (book 28.7).
// expect-error: L005
// expect-errors: 1
// expect-diag: lex_multiline_escape.sig:8:12
func main[] return[i64] {
    expr s: str = """
    first
    second \q
    """;
    return 0;
}
