// Forwarding needs every source: longer may return y, which forward does
// not name, so the result cannot be returned (S012).
// expect-error: S012
func longer[a: str, b: str] return[str from a, b] {
    if[a.len > b.len] {
        return a;
    };
    return b;
}
func forward[x: str, y: str] return[str from x] {
    return longer[x, y];
}
func main[] {
    expr s = forward["x", "y"];
}
