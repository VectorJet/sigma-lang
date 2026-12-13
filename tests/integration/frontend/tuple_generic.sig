// Tuple types through a generic alias and inference (book 16.2.6).
// expect-exit: 2
type Pair[T] = tuple[T, T];
func swp[T][p: Pair[T]] return[Pair[T]] {
    return (p[1], p[0]);
}
func main[] return[i64] {
    expr q = swp[(1, 2)];
    return q[0];
}
