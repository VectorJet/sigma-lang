// public[...] names a parameter of the function (book 17.9.3): S118.
// expect-error: S118
@profile[constant_time, public[len]]
func f[a: u32] return[u32] {
    return a;
}
func main[] {
}
