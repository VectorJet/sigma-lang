// A binding inferred from a generic call points back to that initializer.
// expect-error: S007
// expect-diag: because: n is str because of line 11: mut n = id[""];
func id[T][x: T] return[T] {
    return x;
}
func takes_i64[x: i64] return[i64] {
    return x;
}
func main[] return[i64] {
    mut n = id[""];
    return takes_i64[n];
}
