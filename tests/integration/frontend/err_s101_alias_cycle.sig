// Aliases that refer to each other are an error, not a crash (book 2.3.2).
// expect-error: S101
// expect-diag: refers to itself
type First = Second;
type Second = First;
func main[] {
    expr x: First = 1;
}
