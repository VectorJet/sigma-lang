// A pure function cannot read or write mutable globals (S054).
// expect-error: S054
mut total: i64 = 0;
pure func add_to[x: i64] {
    set total += x;
}
func main[] {
}
