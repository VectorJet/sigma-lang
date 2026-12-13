// Modules may import each other in a cycle (book 18.6), but at most one of
// a cycle's modules may initialize at run time: two is D049.
// expect-error: D049
use[tests::integration::frontend::mods::cyc_a];
func main[] {
}
