// Zork names the call's function and parameter in a type error (book 23.12, 23.21).
// expect-error: S007
// expect-diag: 'f' needs a signed 64-bit integer for 'a'
func f[a: i64] { }
func main[] {
    f["s"];
}
