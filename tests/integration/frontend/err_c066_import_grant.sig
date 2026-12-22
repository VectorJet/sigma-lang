// A module does more than its import grants, three calls down.
// expect-error: C066
use[tests::integration::frontend::mods::effkit with none];
func main[] { effkit::show[1]; }
