// A constant slice range outside a fixed-length array is S093.
// expect-error: S093
func main[] {
    expr values: array[i64, 4] = [1, 2, 3, 4];
    expr s: slice[i64] = values[2..4];
}
