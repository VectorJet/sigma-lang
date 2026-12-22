// Capability imports (book 18.5.8): a grant covers what the module's functions
// do; its own globals and a function the importer passes in need none.
// expect-out: 3
// expect-out: 4
// expect-out: say 5
// expect-out: 7
// expect-out: 3 1
use[std::io with io];
use[audit, note, show, each, printer from tests::integration::frontend::mods::effkit with io, audit];
use[tests::integration::frontend::mods::effkit as pure_kit with io];
func say[x: i64] { io::print["say ", x, "\n"]; }
func main[] {
    note[3];
    show[4];
    each[i64][5, say];
    mut p = printer[v = 7];
    p.go[];
    io::print[pure_kit::add[1, 2], " ", pure_kit::bump[], "\n"];
}
