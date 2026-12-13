// Idiom: _?_ is not Sigma; the registry supplies the rewrite.
// expect-error: P001
// expect-diag: Sigma has no ?: operator
func main[] {
    expr x: i64 = 1 ? 2 : 3;
}
