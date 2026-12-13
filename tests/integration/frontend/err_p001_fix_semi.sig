// A missing ';' is added at the end of the line above.
// expect-error: P001
// expect-diag: fix:  Add ';' at the end of the previous line.
func main[] {
    expr x: i64 = 1
    expr y: i64 = 2;
}
