// simd and mask misuse is diagnosed (book 2.2.3a).
// expect-errors: 4
// expect-error: S007
// expect-error: S004
func main[] {
    expr b: simd[bool, 4] = [true, true, true, true] as simd[bool, 4];
    expr a: array[f32, 4] = [1.0, 2.0, 3.0, 4.0];
    expr v = a as simd[f32, 4];
    expr x = v % v;
    expr w: array[f32, 8] = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0];
    expr y = v + (w as simd[f32, 8]);
    expr z = shuffle[v, v, [9]];
}
