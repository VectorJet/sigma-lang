// C headers imported like Sigma modules (book 26.4.3): use "x.h" and
// use[c::name] both make a module of the header's declarations.
// expect-out: 5 2.0 5 8192 3
use[std::io];
use "data/mini.h";
use[c::math];
use[c::stdlib as lib];
use[BUFSIZ from c::stdio];
use[strlen from c::string];
#[unsafe_ffi]
func main[] {
    io::print[mini::labs[0 - 5], " ", math::floor[2.7], " ", lib::abs[0 - 5], " ", BUFSIZ, " ", strlen["abc"], "\n"];
}
