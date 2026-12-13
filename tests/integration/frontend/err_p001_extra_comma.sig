// A doubled comma is one error, and the call still parses.
// expect-error: P001
// expect-errors: 1
// expect-diag: extra ','
func f[a: i64, b: i64] { }
func main[] {
    f[1,,2];
}
