// Only the parameters named after from may be returned (S012).
// expect-error: S012
func first[a: str, b: str] return[str from a] {
    return b;
}
func main[] {
    expr s = first["x", "y"];
}
