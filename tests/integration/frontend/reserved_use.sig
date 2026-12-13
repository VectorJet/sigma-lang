// A reserved word used where a value goes is P036, not a bare syntax
// error (book Appendix B).
// expect-error: P036
func f[a: i64] return[i64] {
    return limit + a;
}
func main[] {
}
