// Unbounded compile-time recursion stops at the depth limit (S053).
// expect-error: S053
func forever[n: i64] return[i64] {
    return forever[n + 1];
}
const C: i64 = forever[0];
func main[] {
}
