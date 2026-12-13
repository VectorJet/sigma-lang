// A brace after a finished expression on the same line is not a missing ';'
// (the old report said "Add ';' before '{'").
// expect-error: P001
// expect-errors: 1
// expect-diag: Write Name[a, b] to construct it
func main[] {
    expr p = Point{x: 1};
}
