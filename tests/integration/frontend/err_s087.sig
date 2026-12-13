// Setting a constant that breaks the refinement is S087 (book 2.3.3).
// expect-error: S087
func main[] {
    mut p: prime[i64] = 7;
    set p = 9;
}
