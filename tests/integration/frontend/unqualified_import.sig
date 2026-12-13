// A member of an imported module is reached through its module (book
// 11.3): a bare name is C020, whose message names oops::mk.
// expect-error: C020
use[tests::integration::frontend::mods::oops];
func main[] {
    expr e = mk[0];
}
