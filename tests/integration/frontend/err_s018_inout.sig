// Lending a root inout ends every pointer into it (book 5.11, S018).
// expect-error: S018
func refill[buf: inout ptr[array[i64, 4]]] {
    set deref[buf][0] = 9;
}
func main[] {
    mut data: array[i64, 4] = [1, 2, 3, 4];
    expr first = addr[data[0]];
    refill[addr[data]];
    expr v = deref[first];
}
