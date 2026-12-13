// A typed deref wider than the pointee reinterprets memory: unsafe only
// (book 9.1, 5.15).
// expect-error: S006
func main[] {
    mut b: u8 = 1;
    expr w = deref[addr[b], i64];
}
