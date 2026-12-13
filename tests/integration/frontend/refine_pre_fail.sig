// A refined parameter is a precondition: R011 at runtime (book 17.5).
// expect-exit: 11
func half[n: even[i64]] return[i64] {
    return n / 2;
}
func main[] return[i64] {
    mut v: i64 = 5;
    return half[v];
}
