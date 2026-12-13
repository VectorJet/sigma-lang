// Only store[sync] globals are open to isolated code: a plain mutable
// global still is not (S054).
// expect-error: S054
mut counter: i64 = 0;
isolated func f[] return[i64] {
    return counter;
}
func main[] {
}
