// Modules (book ch. 18): qualified access, aliases, selective imports,
// a module's store, consts, mutable globals, transitive imports.
// expect-out: 42
// expect-out: 100 30
// expect-out: 12
// expect-out: 2
// expect-exit: 10
use[std::io];
use[tests::integration::frontend::mods::mathx];
use[tests::integration::frontend::mods::shapes as sh];
use[twice from tests::integration::frontend::mods::mathx as dbl];
func main[] return[i64] {
    io::print[mathx::twice[21], "\n", mathx::scaled[50], " ", mathx::scaled[3], "\n"];
    expr r = sh::rect[w = 3, h = 4];
    io::print[r.area[], "\n"];
    dbl[1];
    io::print[mathx::calls, "\n"];
    return mathx::SCALE;
}
