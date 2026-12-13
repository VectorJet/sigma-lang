// A module type written with '.' is C063 too (book 18.5.1).
// expect-error: C063
use[tests::integration::frontend::mods::shapes];
func area[r: shapes.rect] return[i64] {
    return r.area[];
}
func main[] return[i64] {
    return 0;
}
