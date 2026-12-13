// no_panic: checked arithmetic traps on overflow (book 17.9.3): S121.
// expect-error: S121
@profile[no_panic]
func f[a: u32, b: u32] return[u32] {
    return a + b;
}
func main[] {
}
