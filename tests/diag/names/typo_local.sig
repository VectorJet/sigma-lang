// A local typo gets the closest in-scope name.
// expect-error: C020
// expect-diag: did you mean 'counter'?
func main[] return[i64] {
    expr counter: i64 = 1;
    return conter;
}
