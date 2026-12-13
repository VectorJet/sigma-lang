// A S057 diagnostic.
// expect-error: S057
func f[x: i64] return[i64] {
    if[x > 0] { return 1; };
}
func main[] {}
