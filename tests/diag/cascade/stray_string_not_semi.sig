// Two strings in a row need an operator, not a ';'.
// expect-error: P001
// expect-errors: 1
// expect-diag: Two values in a row need an
func main[] {
    expr s = "a" "b";
}
