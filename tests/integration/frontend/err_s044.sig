// as to a type that is not a variant is S044.
// expect-error: S044
func main[] {
    expr u: i64 | str = 1;
    expr b = u as bool;
}
