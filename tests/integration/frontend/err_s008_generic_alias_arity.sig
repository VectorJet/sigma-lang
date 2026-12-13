// A generic alias with the wrong number of type arguments.
// expect-error: S008
type Box[T] = array[T, 1];
func main[] {
    expr b: Box[i64, i64] = [1];
}
