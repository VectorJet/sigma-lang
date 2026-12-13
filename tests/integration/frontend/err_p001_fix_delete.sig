// A doubled comma's fix deletes it.
// expect-error: P001
// expect-diag: fix:  Delete the extra ','.
func f[a: i64, b: i64] { }
func main[] {
    f[1,,2];
}
