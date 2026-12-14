// Idiom: for_( is not Sigma; the registry supplies the rewrite.
// expect-error: P001
// expect-diag: Write 'over[i = lo until hi] { ... }' for a half-open range.
func main[] {
    for (i = 0; i < 10; i++) {
    }
}
