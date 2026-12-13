// Idiom: ++ is not Sigma; the registry supplies the rewrite.
// expect-error: P001
// expect-diag: Sigma increments with set x += 1
func main[] {
    x++;
}
