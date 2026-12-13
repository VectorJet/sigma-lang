// A dynamic value that breaks a refinement stops with R011 (book 2.3.3).
// expect-exit: 11
func pick[n: i64] return[i64] {
    return n * 3;
}
func main[] {
    expr p: prime[i64] = pick[3];
}
