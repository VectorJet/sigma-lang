// The Unicode spellings of <= and >= (book 6.3).
// expect-out: le ge
use[std::io];
func main[] return[i64] {
    expr a: i64 = 2;
    if[a ≤ 2] {
        io::print["le "];
    };
    if[a ≥ 2] {
        io::print["ge\n"];
    };
    return 0;
}
