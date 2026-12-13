// The capability ends with the block: S006 right after it.
// expect-error: S006
func f[x: f64] return[u64] {
    @unsafe {
        expr a = bitcast[x, u64];
    };
    return bitcast[x, u64];
}
func main[] {
}
