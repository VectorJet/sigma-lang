// Constants that depend on each other are a cycle (book 21.1).
// expect-error: S102
// expect-diag: depends on its own value
const A: i64 = B;
const B: i64 = A;
func main[] {
}
