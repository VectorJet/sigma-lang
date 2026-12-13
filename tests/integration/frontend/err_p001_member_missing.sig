// A member path missing its member says which part is missing.
// expect-error: P001
// expect-diag: expected a member name after '.'
func main[] {
    expr x: i64 = 1;
    x.;
}
