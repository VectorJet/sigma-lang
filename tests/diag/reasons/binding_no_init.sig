// A binding with neither a type nor an initializer gets a targeted fix, not
// the old S006 conversion advice.
// expect-error: S006
// expect-errors: 1
// expect-diag: fix:  Write a type after ':' or a value after '='.
func main[] {
    expr x;
}
