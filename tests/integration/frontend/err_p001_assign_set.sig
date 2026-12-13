// A set needs '=' or a compound assignment; the parser reports the whole set.
// expect-error: P001
// expect-diag: expected '=' or a compound assignment
// expect-diag: Add '=' before the number 1
func main[] {
    mut x: i64 = 1;
    set x 1;
}
