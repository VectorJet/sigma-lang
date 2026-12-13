// Moving an owned field out without take / swap is S020 (book 5.10).
// expect-error: S020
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
func main[] {
    mut h = holder[slot = acquire_a[]];
    expr stolen = h.slot;
}
