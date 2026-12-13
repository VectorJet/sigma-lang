// take through a noescape parameter is S019 (book 5.11).
// expect-error: S019
mut cell_a: i64 = 11;
mut cell_b: i64 = 22;
// ownership is compile-time only (book 5.10): static cells stand in for
// heap blocks here
func acquire_a[] return[own ptr[i64]] {
    return addr[cell_a];
}
func acquire_b[] return[own ptr[i64]] {
    return addr[cell_b];
}
store holder {
    mut slot: own ptr[i64] | null;
}
func drain[h: noescape ptr[holder]] {
    expr got = take[h.slot];
}
func main[] {
    mut h = holder[slot = acquire_a[]];
    drain[addr[h]];
}
