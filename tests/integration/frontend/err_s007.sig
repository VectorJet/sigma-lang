// A S007 diagnostic.
// expect-error: S007
func f[a: i64] return[i64] { return a; }
func main[] {
    f["x"];
}
