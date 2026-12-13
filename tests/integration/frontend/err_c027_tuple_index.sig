// A tuple index must be constant: each slot has its own type.
// expect-error: C027
func main[] return[i64] {
    expr t = (1, 2);
    mut i: i64 = 0;
    return t[i];
}
