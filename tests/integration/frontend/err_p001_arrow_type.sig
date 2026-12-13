// A result is written return[T]; `-> T` is not Sigma.
// expect-error: P001
// expect-diag: after '->'
func f[] -> i64 {
    return;
}
func main[] {
}
