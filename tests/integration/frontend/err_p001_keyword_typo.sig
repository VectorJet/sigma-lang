// A misspelled statement keyword gets a suggestion.
// expect-error: P001
// expect-errors: 1
// expect-diag: did you mean 'return'
func main[] return[i64] {
    retrun 5;
}
