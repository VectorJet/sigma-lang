// A precondition that fails at run time stops with R011 (a constant
// argument would be caught at compile time: S081).
// expect-exit: 11
pre[x > 0]
func half[x: i64] return[i64] {
    return x / 2;
}
func main[] return[i64] {
    mut v: i64 = 0 - 4;
    return half[v];
}
