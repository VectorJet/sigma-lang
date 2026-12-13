// A module member typo gets that module's closest export.
// expect-error: C029
// expect-diag: did you mean 'clamp'?
use[tests::diag::names::mods::util];
func main[] return[i64] {
    return util::clammp[1, 0, 2];
}
