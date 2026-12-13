// A plain function does not fit an isolated function pointer (S007).
// expect-error: S007
func plain[x: i64] return[i64] { return x + 1; }
isolated func apply[f: isolated func[i64] return[i64], v: i64] return[i64] {
    return f[v];
}
func main[] {
    expr r = apply[plain, 4];
}
