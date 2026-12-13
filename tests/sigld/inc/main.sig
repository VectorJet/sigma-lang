// sigld's incremental test program: the main module calls into inc::lib,
// which tests/harness/sigld.sig edits between links (tests/sigld/README.md)
use[std::io];
use[inc::lib];

func main[] return[i64] {
    io::print["value ", lib::value[], " twice ", lib::twice[21], "\n"];
    return lib::code[];
}
