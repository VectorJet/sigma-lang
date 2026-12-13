// A match statement whose arms all return ends its function (book 10.13):
// no S057, no trailing return needed. Block arms are fine in a statement
// match, nested ones included.
// expect-out: 1 2 3
use[std::io];
func k[x: i64] return[i64] {
    match x {
        0 => { return 1; },
        1 => match x { 1 => { return 2; }, _ => { return 9; } },
        _ => return 3,
    };
}
func main[] {
    io::print[k[0], " ", k[1], " ", k[5], "\n"];
}
