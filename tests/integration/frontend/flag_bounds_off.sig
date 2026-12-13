// -C bounds-check=off (book 27.5.1): no runtime bounds checks.
// flags: -C bounds-check=off
// expect-exit: 0
func pick[xs: array[i64, 3], i: i64] return[i64] {
    expr v = xs[i];
    return 0;
}
func main[] return[i64] {
    expr xs: array[i64, 3] = [1, 2, 3];
    mut i: i64 = 3;
    return pick[xs, i];
}
