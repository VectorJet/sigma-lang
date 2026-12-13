// A callee cannot lend inout what it only holds noescape (S019).
// expect-error: S019
func fill[buf: inout ptr[i64]] {
    set deref[buf] = 0;
}
func wrap[p: noescape ptr[i64]] {
    fill[p];
}
func main[] {
    mut x: i64 = 3;
    wrap[addr[x]];
}
