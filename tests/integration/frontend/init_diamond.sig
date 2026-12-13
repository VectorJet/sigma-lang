// Mixed initialization follows the import order (book 18.2.2, 18.6): the
// shared import of a diamond initializes before both of its importers.
// expect-out: c
// expect-out: a sees 5
// expect-out: b sees 5
// expect-out: main
mode[mixed];
use[std::io];
use[tests::integration::frontend::mods::dia_a];
use[tests::integration::frontend::mods::dia_b];
func main[] {
    io::out["main\n"];
}
