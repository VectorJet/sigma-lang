// An unbounded type parameter allows only assignment, copy and identity:
// indexing it is S050 (book 16.2.2).
// expect-error: S050
func first[T][xs: T] return[i64] {
    return xs[0];
}
func main[] {
    expr a: array[i64, 2] = [1, 2];
    expr v = first[a];
}
