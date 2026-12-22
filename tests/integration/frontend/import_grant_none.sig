// `with none`: a module whose used functions do nothing outside it.
// expect-exit: 4
use[add, bump from tests::integration::frontend::mods::effkit with none];
func main[] return[i64] { return add[1, 2] + bump[]; }
