// A classic module may not import a mixed one (book 18.2.3, C042).
// expect-error: C042
mode[classic];
use[tests::integration::frontend::mods::initlog];
func main[] {
}
