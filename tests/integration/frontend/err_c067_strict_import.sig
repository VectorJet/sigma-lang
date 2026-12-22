// defaults[capabilities]: every import states its grant.
// expect-error: C067
defaults[capabilities];
use[tests::integration::frontend::mods::effkit];
func main[] { effkit::show[1]; }
