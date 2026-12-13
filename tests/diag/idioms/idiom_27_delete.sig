// Idiom: delete_ is not Sigma; the registry supplies the rewrite.
// expect-error: P001
// expect-diag: Sigma has no delete operator
func main[] {
    delete x;
}
