// A const initializer that depends on a run-time value is S052.
// expect-error: S052
mut seed: i64 = 3;
func plus[x: i64] return[i64] {
    return x + seed;
}
const C: i64 = plus[1];
func main[] {
}
