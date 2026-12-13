// An `isolated unsafe` function may call only isolated or pure code, not
// arbitrary unsafe functions (S054, book 17.9.1).
// expect-error: S054
@unsafe func rawfn[] {
}
isolated @unsafe func wrapped[] {
    rawfn[];
}
func main[] {
    wrapped[];
}
