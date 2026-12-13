// bitcast is an unsafe capability (book 5.15, 7.9): S006 in safe code.
// expect-error: S006
func main[] {
    expr b = bitcast[1.0, u64];
}
