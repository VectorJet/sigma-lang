// A hook's target must be a step of the execution graph (book 18.3).
// expect-error: S006
func helper[] {
}
func early[] -> before[helper] {
}
func main[] {
}
