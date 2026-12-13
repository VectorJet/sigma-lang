// A plain whole-module use is not re-exported either (book 20.8).
// expect-error: C029
use[tests::integration::frontend::mods::mathx];
func main[] return[i64] {
    return mathx::util::clamp[1, 0, 2];
}
