// C aliases share one runtime discriminant, so separate match arms overlap.
// expect-error: S042
use header "data/cffi.h" as c;
func bad[m: c::alias_mode] return[i64] {
    return match m {
        c::alias_mode.ALIAS_MODE_FIRST => 1,
        c::alias_mode.ALIAS_MODE_SECOND => 2,
        c::alias_mode.ALIAS_MODE_LAST => 3,
    };
}
func main[] {}
