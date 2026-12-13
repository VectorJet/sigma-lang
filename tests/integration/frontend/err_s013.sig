// A scoped pointer stored into a global escapes (S013).
// expect-error: S013
mut keep: ptr[i64] = null;
func main[] {
    mut x: i64 = 1;
    set keep = addr[x];
}
