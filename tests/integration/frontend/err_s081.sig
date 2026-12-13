// A precondition that constant arguments cannot satisfy is S081.
// expect-error: S081
pre[x != 0]
func inverse[x: i64] return[i64] {
    return 100 / x;
}
func main[] return[i64] {
    return inverse[0];
}
