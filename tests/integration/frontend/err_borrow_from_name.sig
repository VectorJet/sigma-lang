// from names parameters of the function (S012).
// expect-error: S012
func pick[a: str, b: str] return[str from a, c] {
    return a;
}
func main[] {
    expr s = pick["x", "y"];
}
