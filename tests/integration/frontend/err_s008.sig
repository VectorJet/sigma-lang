// A S008 diagnostic.
// expect-error: S008
func f[a: i64] return[i64] { return a; }
func main[] {
    f[1, 2];
}
