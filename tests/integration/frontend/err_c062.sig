// A re-export clashing with a declaration is C062 (book 20.5).
// expect-error: C062
use[tests::integration::frontend::mods::dupexport];
func main[] {
}
