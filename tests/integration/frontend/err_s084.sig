// -Z deny-unchecked (book 17.13): a precondition that cannot be proven
// here would need a runtime check, which the build forbids: S084.
// flags: -Z deny-unchecked
// expect-error: S084
pre[x > 0]
func half[x: i64] return[i64] {
    return x / 2;
}
func main[] return[i64] {
    mut v: i64 = 0 - 4;
    return half[v] + 2;
}
