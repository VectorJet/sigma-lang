// A syntax form reached through a re-export is active in the importer that
// imports the re-exporter, and expands through both names (book 20.5, 22.17).
// expect-out: 6
use[std::io];
use[tests::integration::frontend::mods::reext_facade];
func main[] {
    mut n: i64 = 0;
    thrice 3 {
        set n += 2;
    };
    io::print[n, "\n"];
}
