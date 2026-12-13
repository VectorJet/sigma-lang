// Division by zero in a const of known values is a compile-time error
// (P031), not a run-time trap behind a quiet fallback.
// expect-error: P031
const A: i64 = 5 / (3 - 3);
func main[] {
}
