// A missing operand names its operator.
// expect-error: P001
// expect-diag: expected an expression after '+'
func main[] {
    expr x: i64 = 1 + ;
}
