// A return value's error names the function.
// expect-error: S006
// expect-diag: The return value in the function 'g' is str
func g[] return[i64] {
    return "s";
}
func main[] {
}
