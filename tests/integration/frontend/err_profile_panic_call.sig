// no_panic: panic[...] (book 17.9.3): S121.
// expect-error: S121
@profile[no_panic]
func f[a: u32] return[u32] {
    panic["no"];
    return a;
}
func main[] {
}
