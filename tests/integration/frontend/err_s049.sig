// A generic function used without type arguments is S049.
// expect-error: S049
func id[T][x: T] return[T] { return x; }
func main[] {
    expr f = id;
}
