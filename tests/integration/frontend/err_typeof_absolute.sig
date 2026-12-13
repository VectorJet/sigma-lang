// any and void sit outside every meta-type family (book 1.9): typeof has no rung for them.
// expect-error: S006
func main[] {
    expr b = typeof any == meta;
}
