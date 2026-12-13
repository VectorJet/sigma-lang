// Only before[...] and after[...] are execution hooks (book 18.3).
// expect-error: P001
// expect-diag: expected an execution hook
func f[] -> during[main] {
}
func main[] {
}
