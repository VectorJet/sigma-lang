// Idiom: for_( is not Sigma; the registry supplies the rewrite.
// expect-error: P001
// expect-diag: Sigma has no C-style for statement
func main[] {
    for (;;) {
    }
}
