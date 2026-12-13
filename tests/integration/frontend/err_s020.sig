// value[x] of an owned value would duplicate it (S020).
// expect-error: S020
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
    expr peek = closure[value[p]][] return[i64] { return deref[p]; };
}
