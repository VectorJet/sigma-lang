// Slicing past the end at run time traps R001; so does indexing a slice
// past its length.
// expect-exit: 1
func pick[xs: slice[i64], n: u64] return[i64] {
    expr part = xs[..n];
    return part[0];
}
func main[] return[i64] {
    expr values: array[i64, 4] = [1, 2, 3, 4];
    return pick[values, 7];
}
