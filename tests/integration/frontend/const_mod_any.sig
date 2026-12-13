// Another module's constants as variadic `any` arguments: the argument array
// takes their address, and a constant has none, so each one must be
// materialized in a slot instead of referenced as a global (K002 otherwise).
// expect-out: 4
// expect-out: depth 30
// expect-out: got https://x
use[std::io];
use[tests::integration::frontend::mods::constmod];
func main[] {
    // a computed i64 constant, alone in the any array
    io::println[[constmod::START]];
    // a computed i64 constant next to a literal
    io::println[["depth ", constmod::DEPTH]];
    // a const str in a str array, the form of the original report
    io::println[["got ", constmod::URL]];
}
