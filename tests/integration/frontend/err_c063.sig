// A module member reached with '.' is C063 (book 18.5.1): write mathx::twice.
// expect-error: C063
use[tests::integration::frontend::mods::mathx];
func main[] return[i64] {
    return mathx.twice[2];
}
