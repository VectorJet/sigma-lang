// A borrow through an owned binding dies when the binding moves (S018).
// expect-error: S018
mut cell_a: i64 = 0;
mut cell_b: i64 = 0;
// ownership is compile-time only (book 5.10): static cells stand in for
// heap blocks here
func acquire[v: i64] return[own ptr[i64]] {
    set cell_a = v;
    return addr[cell_a];
}
func release[p: own ptr[i64]] {
}
func main[] {
    expr p = acquire[1];
    expr view = addr[deref[p]];
    release[p];
    expr v = deref[view];
}
