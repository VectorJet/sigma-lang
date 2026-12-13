// A plain use is module-local (book 20.8): clamp is not exported from here.
use[clamp from tests::integration::frontend::mods::util];
func bounded[x: i64] return[i64] {
    return clamp[x, 0, 10];
}
