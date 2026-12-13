// set through a slice[T] parameter: it is a read-only view (book 2.2.4).
// expect-error: S009
// expect-diag: Cannot write through a read-only slice
func poke[s: slice[u8]] {
    set s[0] = 1;
}
func main[] {
    mut a: array[u8, 4];
    poke[a[..]];
}
