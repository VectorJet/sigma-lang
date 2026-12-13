// -Z contract-off (book 17.4): no contract checks are generated, so a
// violated precondition no longer stops the program.
// flags: -Z contract-off
// expect-exit: 0
pre[x > 0]
func half[x: i64] return[i64] {
    return x / 2;
}
func main[] return[i64] {
    mut v: i64 = 0 - 4;
    return half[v] + 2;
}
