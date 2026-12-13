// A plain array is a container but not mathematical: T: mathematical rejects it (S050).
// expect-error: S050
func wrap[T: mathematical][xs: T] return[i64] {
    return 7;
}
func main[] {
    expr a: array[i64, 3] = [1, 2, 3];
    expr r = wrap[a];
}
