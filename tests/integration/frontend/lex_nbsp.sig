// a no-break space between tokens: L017 (book 28.7).
// expect-error: L017
// expect-errors: 1
// expect-diag: lex_nbsp.sig:7:9
// expect-diag: NO-BREAK SPACE
func main[] return[i64] {
    expr a: i64 = 1;
    return 0;
}
