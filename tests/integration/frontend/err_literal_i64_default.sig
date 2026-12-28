// A sum that ends above an i64 is no value of the default type either.
// expect-error: S005
func main[] {
    expr n = 9223372036854775807 + 9223372036854775808;
}
