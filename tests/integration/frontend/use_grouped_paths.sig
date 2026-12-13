// Nested path groups expand into ordinary imports and preserve per-leaf
// aliases and export semantics through an intermediate facade.
// expect-out: grouped 14
use[std::{io}];
use[tests::integration::frontend::mods::grouped_facade as facade];
func main[] return[i64] {
    io::print["grouped ", facade::math::twice[2] + facade::util::clamp[11, 0, 10], "\n"];
    return 0;
}
