// Idiom: auto_ is not Sigma; the registry supplies the rewrite.
// expect-error: P001
// expect-diag: Sigma declares a binding with expr, not auto.
func main[] {
    auto x = 1;
}
