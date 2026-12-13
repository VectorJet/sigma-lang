// A tuple pattern needs one element per slot.
// expect-error: S006
// expect-diag: wrong number of elements
func main[] return[i64] {
    expr p = (1, 2);
    match p {
        (1, 2, 3) => return 1,
        _ => return 0,
    };
}
