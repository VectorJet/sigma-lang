// A scoped pointer may only be passed to a noescape or inout parameter
// (S015).
// expect-error: S015
func keep_it[p: ptr[i64]] {
}
func main[] {
    mut x: i64 = 1;
    keep_it[addr[x]];
}
