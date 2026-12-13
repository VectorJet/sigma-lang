// One mistake: the initializer is undefined. Using the binding afterwards must
// not add a second error.
// expect-error: C020
// expect-errors: 1
func main[] return[i64] {
    expr a = missing;
    expr b: str = a;
    return 0;
}
