// A @comptime func called with a run-time argument is S060 (book 22.2).
// expect-error: S060
@comptime func twice[n: i64] return[i64] {
    return n * 2;
}
func main[] return[i64] {
    mut x: i64 = 4;
    return twice[x];
}
