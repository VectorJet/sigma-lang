// a combining mark cannot start a name: L016 (book 28.7).
// expect-error: L016
// expect-errors: 1
// expect-diag: lex_combining_start.sig:7:10
// expect-diag: cannot start an identifier
func main[] return[i64] {
    expr ́a: i64 = 1;
    return 0;
}
