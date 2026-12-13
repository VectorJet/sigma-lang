// A later report about the same name says so (book 23.14).
// expect-error: S007
// expect-diag: The name 'n' is also in the S009 error at line 7.
func w[s: str] { }
func main[] {
    expr n: i64 = 1;
    set n = 2;
    w[n];
}
