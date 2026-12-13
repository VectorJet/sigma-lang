// A S004 diagnostic.
// expect-error: S004
func main[] {
    expr a: i64 = 1;
    expr b: u64 = 2;
    expr c = a + b;
}
