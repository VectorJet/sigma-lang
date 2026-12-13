// no_panic: an index without a bounds proof traps (book 17.9.3): S121.
// expect-error: S121
@profile[no_panic]
func f[xs: slice[u32], i: u64] return[u32] {
    return xs[i];
}
func main[] {
}
