// Three steps, the last joined with "and then" (book 23.14).
// expect-error: S009
// expect-diag: First declare the parameter 'o' as mut slice[...], then pass a
func f[d: mut slice[u8]] { }
func g[o: slice[u8]] {
    f[o];
}
func main[] { }
