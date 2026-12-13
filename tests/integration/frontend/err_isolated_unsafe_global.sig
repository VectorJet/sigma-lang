// An `isolated unsafe` function is still isolated: it may not write a
// mutable global (S054, book 17.9.1).
// expect-error: S054
mut counter: i64 = 0;
isolated @unsafe func bump[] {
    set counter += 1;
}
func main[] {
    bump[];
}
