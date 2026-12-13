// A plain use is not re-exported (book 20.8): plainsel's clamp is local.
// expect-error: C029
use[tests::integration::frontend::mods::plainsel];
func main[] return[i64] {
    return plainsel::clamp[1, 0, 2];
}
