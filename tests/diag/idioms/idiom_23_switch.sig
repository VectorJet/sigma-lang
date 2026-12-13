// Idiom: switch_( is not Sigma; the registry supplies the rewrite.
// expect-error: P001
// expect-diag: Sigma matches with match
func main[] {
    switch (1) {
    }
}
