// A bare name exported by an imported module is qualified, not undefined.
// expect-error: C020
// expect-diag: use[clamp from util]
use[tests::diag::names::mods::util];
func main[] return[i64] {
    return clamp[1, 0, 2];
}
