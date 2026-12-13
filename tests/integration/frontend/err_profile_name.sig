// An @profile entry that is no profile (book 17.9.3): S118.
// expect-error: S118
@profile[no_alloc, fast]
func f[a: u32] return[u32] {
    return a;
}
func main[] {
}
