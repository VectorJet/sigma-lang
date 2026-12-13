// Re-exporting a private member is C061 (book 20.5).
// expect-error: C061
use[tests::integration::frontend::mods::badexport];
func main[] {
}
