// Idiom: val_ is not Sigma; the registry supplies the rewrite.
// expect-error: P001
// expect-diag: Sigma declares a binding with expr, not val.
func main[] {
    val x = 1;
}
