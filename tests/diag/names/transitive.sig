// A name from a module that is only imported transitively names its module.
// expect-error: C020
// expect-diag: use[clamp from tests::diag::names::mods::util]
use[tests::diag::names::mods::mathx];
func main[] return[i64] {
    return clamp[1, 0, 2];
}
