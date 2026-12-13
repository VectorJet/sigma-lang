// Idiom: let_ is not Sigma; the registry supplies the rewrite.
// expect-error: P001
// expect-diag: Sigma declares a binding with expr.
func main[] {
    let x = 1;
}
