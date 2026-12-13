// A misspelled keyword's fix replaces it.
// expect-error: P001
// expect-diag: fix:  Replace 'retrun' with 'return'.
func main[] return[i64] {
    retrun 5;
}
