// Mixed-mode initialization (book 18.2.2): top-level statements run before
// main in text order, interleaved with global initializers, and an
// imported module initializes first.
// expect-out: initlog: init
// expect-out: root: booted 7
// expect-out: root: total 15
// expect-out: main 15
mode[mixed];
use[std::io];
use[tests::integration::frontend::mods::initlog];
func five[] return[i64] {
    return 5;
}
io::print["root: booted ", initlog::booted, "\n"];
mut total: i64 = five[];
limit[i = 0][i < 2][i += 1] {
    set total += five[];
};
io::print["root: total ", total, "\n"];
func main[] {
    io::print["main ", total, "\n"];
}
