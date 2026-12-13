// A generic alias cannot expand into itself.
// expect-error: S101
type L[T] = ptr[L[T]];
func main[] {
    expr p: L[i64] = null;
}
