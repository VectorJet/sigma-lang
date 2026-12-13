// Dereferencing a rawptr is unsafe (book 5.15).
// expect-error: S006
func main[] {
    mut v: i64 = 1;
    expr r = addr[v] as rawptr;
    expr w = deref[r, i64];
}
