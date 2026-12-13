// An unknown escape: the fix shows the escaped backslash.
// expect-error: L005
// expect-diag: fix:  Write '\q' as '\\q' if you mean a backslash
func main[] {
    expr s = "a\q";
}
