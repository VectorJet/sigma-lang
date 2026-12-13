// A tuple index must be in range.
// expect-error: S093
// expect-diag: outside the tuple tuple[i64, i64]
func main[] return[i64] {
    expr t = (1, 2);
    return t[2];
}
