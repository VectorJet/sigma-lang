// The only binding in scope that fits the parameter is named (book 23.14).
// expect-error: S007
// expect-diag: Pass 'label', the only string in scope
func greet[who: str, times: i64] { }
func main[] {
    expr label: str = "box";
    expr width: i64 = 3;
    greet[width, 2];
}
