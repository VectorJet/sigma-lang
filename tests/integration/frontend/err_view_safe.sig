// Rebuilding a slice from raw parts is unsafe (book 3.3.5, 5.15).
// expect-error: S006
func main[] {
    expr xs: array[i64, 3] = [1, 2, 3];
    expr s = view[addr[xs[0]], 3];
}
