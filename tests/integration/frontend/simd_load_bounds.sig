// load of simd[T, N] past the end of a slice traps R001 (book 2.2.3a).
// expect-exit: 1
use[std::io];
func at[xs: slice[f32], i: u64] return[f32] {
    expr v = load[simd[f32, 4], xs, i];
    return v[0];
}
func main[] {
    expr fa: array[f32, 6] = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0];
    expr ok = at[fa, 2];
    io::print[ok + at[fa, 3], "NOT REACHED\n"];
}
