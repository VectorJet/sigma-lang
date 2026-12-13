// x[a until b] with constant bounds outside an array is S093 (book 6.10).
// expect-error: S093
func main[] {
    expr values: array[i64, 10] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
    expr b = values[0 until 11];
}
