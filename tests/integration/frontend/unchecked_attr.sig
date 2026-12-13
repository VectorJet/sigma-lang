// #[unchecked] (book 27.5.1) removes one function's bounds checks; under
// -Z report-checks it is W037.
// flags: -Z report-checks
// expect-warn: W037
// expect-exit: 0
#[unchecked]
func pick[xs: array[i64, 3], i: i64] return[i64] {
    expr v = xs[i];
    return 0;
}
func main[] return[i64] {
    expr xs: array[i64, 3] = [1, 2, 3];
    mut i: i64 = 3;
    return pick[xs, i];
}
