// S088: the failure block of a guard must terminate on every path.
// expect-error: S088
func main[] {
    guard[true] else {};
}
