// A bare identifier pattern binds (book 10.9.1), so a misspelled constant
// matches everything: W039 for the ALL-CAPS binding and for the arm after
// it, which can never run.
// expect-warn: W039
// expect-out: bound
use[std::io];
const K_A: i64 = 1;
func name[k: i64] return[str] {
    return match k { K_TYPO => "bound", _ => "other" };
}
func main[] {
    io::print[name[5], "\n"];
}
