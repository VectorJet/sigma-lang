// Idiom: foreach_( is not Sigma; the registry supplies the rewrite.
// expect-error: P001
// expect-diag: Sigma iterates with for[name in collection]
func main[] {
    foreach (x) {
    }
}
