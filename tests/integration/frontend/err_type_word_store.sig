// Type words may name values, not types of your own: a store, alias or
// error set called str would hide the built-in type (book Appendix B.3).
// expect-error: P001
// expect-diag: 'str' is a built-in type's name
store str {
    a: i64;
}
func main[] {
}
