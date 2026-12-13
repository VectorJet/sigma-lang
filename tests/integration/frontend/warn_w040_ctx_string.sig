// A bidirectional control in a string: the fix spells it as escapes (book 28.7).
// expect-warn: W040
// expect-diag: in a string reorders the text
// expect-diag: fix:  Replace the U+202E control with \xE2\x80\xAE, so it is visible.
// expect-exit: 0
func main[] return[i64] {
    expr s = "ab‮cd";
    return 0;
}
