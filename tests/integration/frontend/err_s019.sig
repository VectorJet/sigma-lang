// An inout argument may not share its root with another argument (S019).
// expect-error: S019
func copy_into[dst: inout ptr[array[i64, 4]], src: noescape ptr[i64]] {
    set deref[dst][0] = deref[src];
}
func main[] {
    mut data: array[i64, 4] = [1, 2, 3, 4];
    copy_into[addr[data], addr[data[1]]];
}
