// Hooks that run around each other are a cycle (book 18.3): C043.
// expect-error: C043
func a[] -> before[b] {
}
func b[] -> before[a] {
}
func main[] {
}
