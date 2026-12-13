// A type argument outside the bound is S050.
// expect-error: S050
func add[T: num][a: T, b: T] return[T] { return a + b; }
func main[] {
    expr x = add["a", "b"];
}
