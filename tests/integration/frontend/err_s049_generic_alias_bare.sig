// A generic alias without its type arguments.
// expect-error: S049
// expect-diag: needs type arguments
type Box[T] = array[T, 1];
func main[] {
    expr b: Box = [1];
}
