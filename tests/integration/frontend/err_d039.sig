// A module that does not exist is D039.
// expect-error: D039
use[tests::integration::frontend::mods::nowhere];
func main[] {}
