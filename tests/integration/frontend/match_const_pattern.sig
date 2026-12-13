// A const pattern compares by value (book 10.9.1); no W039 when the name
// is a constant in scope.
// expect-out: a b other
use[std::io];
const K_A: i64 = 1;
const K_B: i64 = 2;
func name[k: i64] return[str] {
    return match k { K_A => "a", K_B => "b", _ => "other" };
}
func main[] {
    io::print[name[1], " ", name[2], " ", name[3], "\n"];
}
