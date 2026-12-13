// An unclosed bracket says which construct never ends.
// expect-error: P003
// expect-diag: so the body of the function 'main' never ends
func main[] {
    expr x: i64 = 1;
