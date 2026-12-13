// The why row aggregates facts about one name (book 23.14).
// expect-error: S009
// expect-diag: 'n' is a signed 64-bit integer, was declared without mut at line 6,
func main[] {
    // pad the line number to one digit
    expr n: i64 = 1;
    set n = 2;
}
