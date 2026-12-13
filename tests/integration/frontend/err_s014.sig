// A scoped pointer stored through a pointer escapes (S014).
// expect-error: S014
func stash[slot: noescape ptr[ptr[i64]]] {
    mut x: i64 = 1;
    set deref[slot] = addr[x];
}
func main[] {
    mut y: i64 = 0;
    mut p: ptr[i64] = addr[y];
    stash[addr[p]];
}
