// A missing ']' inside nested arguments: one error, the rest parses.
// expect-error: P001
// expect-errors: 2
// expect-diag: to close the bracket list
func f[a: i64, b: i64] return[i64] { return a; }
func main[] {
    f[f[1, 2), 3];
}
func later[] {
    expr y: i64 = 1 + ;
}
