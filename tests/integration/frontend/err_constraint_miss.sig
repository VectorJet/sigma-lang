// A store without the constraint's op violates the bound: S050.
// expect-error: S050
constraint Addable[T] {
    op add[lhs: T, rhs: T] return[T];
}
store tag {
    id: i64;
}
func total[T: Addable][a: T, b: T] return[T] {
    return add[a, b];
}
func main[] {
    expr t = total[tag[id = 1], tag[id = 2]];
}
