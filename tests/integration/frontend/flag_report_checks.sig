// -Z report-checks (book 17.13): each runtime contract check is W031.
// flags: -Z report-checks
// expect-warn: W031
// expect-exit: 11
pre[x > 0]
func half[x: i64] return[i64] {
    return x / 2;
}
func main[] return[i64] {
    mut v: i64 = 0 - 4;
    return half[v] + 2;
}
