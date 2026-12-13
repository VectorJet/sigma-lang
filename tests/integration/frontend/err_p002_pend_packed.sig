// A pending attribute at the end of an imported module is diagnosed there
// and does not carry into this file (parse state is per source).
// expect-error: P002
// expect-diag: pend_packed.sig
// expect-diag: no declaration after it
use[tests::integration::frontend::mods::pend_packed];
func main[] {
}
