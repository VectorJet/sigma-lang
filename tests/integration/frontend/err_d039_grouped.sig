// The same error at several places prints once: the places as file and line
// ranges, one snippet, one explanation (book 23).
// expect-error: D039
// expect-errors: 2
// expect-diag: --> 4 places
// expect-diag: err_d039_grouped.sig  L9-11, L13
// expect-diag: 9 | use[tests::integration::frontend::mods::nowhere];
// expect-diag: err_d039_grouped.sig:12:1
use[tests::integration::frontend::mods::nowhere];
use[a from tests::integration::frontend::mods::nowhere];
use[b from tests::integration::frontend::mods::nowhere];
use[tests::integration::frontend::mods::elsewhere];
use[c from tests::integration::frontend::mods::nowhere];
func main[] {}
