// after a tab the caret still lines up (book 28.7).
// expect-error: L004
// expect-errors: 1
// expect-diag: lex_tab_position.sig:7:22
// expect-diag: |     	                ^
func main[] return[i64] {
    	expr a: i64 = 1 $ 2;
    return 0;
}
