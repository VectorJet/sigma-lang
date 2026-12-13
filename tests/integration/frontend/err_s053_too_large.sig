// A const whose value passes the bc engine's memory guard is S053, never
// a silent run-time fallback (book 21.1); the log2 bound refuses it at once.
// expect-error: S053
const A: i64 = (3 ^ 100000000) % 7;
func main[] {
}
