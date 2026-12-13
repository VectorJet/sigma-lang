// Idiom: var_ is not Sigma; the registry supplies the rewrite.
// expect-error: P001
// expect-diag: Sigma declares a binding with expr, not var.
func main[] {
    var x = 1;
}
