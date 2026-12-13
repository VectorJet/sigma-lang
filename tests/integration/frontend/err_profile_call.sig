// A profiled function calls only functions promising its profile (book 17.9.3): S119.
// expect-error: S119
func helper[a: u32] return[u32] {
    return a +% 1;
}
@profile[no_alloc]
func f[a: u32] return[u32] {
    return helper[a];
}
func main[] {
}
