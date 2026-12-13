// Several items from one module in one use (book 18.5.3), a module type in
// a type position (io::File style), and '.' for a store static and a
// variant beside '::' for the module (book 18.5.1).
// expect-out: 4 30
// expect-out: 12 7
// expect-exit: 2
use[std::io];
use[twice, scaled from tests::integration::frontend::mods::mathx];
use[tests::integration::frontend::mods::shapes];
store dir {
    const NORTH: i64 = 7;
}
func area[r: shapes::rect] return[i64] {
    return r.area[];
}
func main[] return[i64] {
    io::print[twice[2], " ", scaled[3], "\n", area[shapes::rect[w = 3, h = 4]], " ", dir.NORTH, "\n"];
    return 2;
}
