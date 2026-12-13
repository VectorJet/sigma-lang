// load / store misuse is diagnosed (book 2.2.3a).
// expect-errors: 4
// expect-error: S007
// expect-error: S009
func main[] {
    expr a: array[f32, 8] = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0];
    expr v = load[simd[f32, 4], a, 5];
    expr w = load[simd[i32, 4], a, 0];
    expr x = load[f32, a, 0];
    expr y = load[simd[f32, 16], a, 0];
    store[a, 0, load[simd[f32, 4], a, 0]];
}
