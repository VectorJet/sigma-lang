// Initializing from an owned binding moves it; the source is then
// unavailable (S017), and a second release is a use after move.
// expect-error: S017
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
    expr q = p;
    release[q];
    release[p];
}
