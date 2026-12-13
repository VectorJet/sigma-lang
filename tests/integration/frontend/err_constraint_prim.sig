// str has no + : it does not satisfy Addable (book 16.2.2, Chapter 6).
// expect-error: S050
constraint Addable[T] {
    op add[lhs: T, rhs: T] return[T];
}
func total[T: Addable][a: T, b: T] return[T] {
    return add[a, b];
}
func main[] {
    expr s = total["a", "b"];
}
