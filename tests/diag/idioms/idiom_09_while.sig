// Idiom: while_( is not Sigma; the registry supplies the rewrite.
// expect-error: P001
// expect-diag: Sigma writes a loop condition in brackets
func main[] {
    while (1) {
    }
}
