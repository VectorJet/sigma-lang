// An imported module's broken syntax declaration is reported where it is
// written, by that module, not at the importer's text (book 22.17).
// expect-error: P001
// expect-diag: badsyntax.sig:3:
use[tests::integration::frontend::mods::badsyntax];
func main[] {
}
