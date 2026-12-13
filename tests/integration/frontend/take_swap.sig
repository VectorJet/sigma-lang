// take and swap move owned values out of memory (book 5.10): take leaves
// null, swap stores its replacement; both return the old value.
// expect-out: 11 empty
// expect-out: 22 11
use[std::io];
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
func show[v: ptr[i64] | null] {
    match v {
        null => io::out["empty"],
        ptr[i64][p] => io::out[deref[p]],
    };
}
func main[] {
    mut h = holder[slot = acquire_a[]];
    expr got = take[h.slot];
    show[got];
    io::out[" "];
    show[h.slot];
    io::out["\n"];
    set h.slot = acquire_a[];
    expr old = swap[h.slot, acquire_b[]];
    show[h.slot];
    io::out[" "];
    show[old];
    io::out["\n"];
}
