// Variant patterns may be qualified by their module (book 18.5.1), the
// same way constructors are: oops::Oops.Bad as a pattern.
// expect-out: 1 2 7
use[std::io];
use[tests::integration::frontend::mods::oops];
func g[e: oops::Oops] return[i64] {
    return match e { oops::Oops.Bad => 1, oops::Oops.Worse => 2 };
}
func h[s: oops::Shape] return[i64] {
    return match s { oops::Shape.Dot => 0, oops::Shape.Box[n] => n };
}
func main[] {
    io::print[g[oops::mk[0]], " ", g[oops::mk[1]], " ", h[oops::Shape.Box[7]], "\n"];
}
