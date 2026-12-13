// Two bindings fit the parameter: Zork asks which (book 23.14).
// expect-error: S007
// expect-diag: Did you mean 'a' or 'b'? Each is a string.
func greet[who: str] { }
func main[] {
    expr a: str = "x";
    expr b: str = "y";
    greet[3];
}
