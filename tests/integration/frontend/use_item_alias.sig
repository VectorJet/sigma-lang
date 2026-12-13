// Selected names can have independent aliases; re-exported aliases can be
// imported and renamed again (book 18.5 / 20.5).
// expect-out: 4 30 4 30
use[std::io];
use[twice as double, scaled as scale from tests::integration::frontend::mods::mathx];
use[double as double_again, scale as scale_again from tests::integration::frontend::mods::facade_alias];
func main[] {
    io::print[double[2], " ", scale[3], " ", double_again[2], " ", scale_again[3], "\n"];
}
