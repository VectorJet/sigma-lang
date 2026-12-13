// A C029 diagnostic.
// expect-error: C029
store p { mut x: i64; }
func main[] {
    expr v = p[x = 1];
    expr w = v.y;
}
