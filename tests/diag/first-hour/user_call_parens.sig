// A C habit on a user function: a call written with parentheses.
// expect-error: P001
// expect-errors: 1
// expect-golden: user_call_parens.out
func twice[x: i64] return[i64] {
    return x * 2;
}
func main[] return[i64] {
    return twice(21);
}
