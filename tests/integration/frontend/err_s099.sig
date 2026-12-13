// A T!_ function with no error paths is S099 (book 23.4.3).
// expect-error: S099
func never[n: i64] return[i64!_] {
    return Ok[n];
}
func main[] {
    expr r = never[1];
}
