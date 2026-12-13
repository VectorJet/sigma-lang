// An imported constant computed at compile time (book 21.3, 18.12.1): the
// importer reads its value from the interface and does not run down[].
// expect-out: 30 -4 3.0 ctemod
use[std::io];
use[tests::integration::frontend::mods::ctemod];
const TWICE: i64 = ctemod::DEPTH * 2;
func main[] {
    io::print[TWICE / 2, " ", ctemod::NEG, " ", ctemod::RATIO, " ", ctemod::NAME, "\n"];
}
