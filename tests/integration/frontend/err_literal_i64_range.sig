// 2^63 in decimal does not fit an i64, with or without a slot that says so.
// expect-error: S005
func main[] {
    expr n: i64 = 9223372036854775808;
}
