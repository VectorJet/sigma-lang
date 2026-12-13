// A user predicate is run on a constant at compile time (book 2.3.3).
// expect-error: S087
predicate Positive[x: i64] = x > 0;
func main[] {
    expr p: Positive[i64] = 0 - 3;
}
