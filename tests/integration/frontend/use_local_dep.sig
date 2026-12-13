// A module whose only import is a block use still brings that module into
// the program (book 18.5.7).
// expect-exit: 0
use[tests::integration::frontend::mods::localuse];
func main[] return[i64] {
    if[localuse::quad[3] != 12] {
        return 1;
    };
    return 0;
}
