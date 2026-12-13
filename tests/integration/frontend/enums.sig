// store[enum] and errset (book 14.1, 23.4.1): tag-only and payload
// variants, Name.Variant construction, exhaustive match.
// expect-out: green
// expect-out: 7
// expect-out: leaf
// expect-out: timeout
use[std::io];
store[enum] Color {
    Red;
    Green;
    Blue;
}
store[enum] Tree {
    Leaf;
    Node[i64, i64];
}
errset IOError {
    NotFound;
    Timeout;
}
func name[c: Color] return[str] {
    return match c {
        Red => "red",
        Green => "green",
        Blue => "blue",
    };
}
func sum[t: Tree] return[i64] {
    return match t {
        Leaf => 0,
        Node[a, b] => a + b,
    };
}
func main[] {
    io::print[name[Color.Green], "\n", sum[Tree.Node[3, 4]], "\n"];
    expr l = Tree.Leaf;
    match l {
        Leaf => io::out["leaf\n"],
        Node[x, y] => io::out["node\n"],
    };
    expr e: IOError = IOError.Timeout;
    match e {
        NotFound => io::out["not found\n"],
        Timeout => io::out["timeout\n"],
    };
}
