// @ctx[] names the fields it has.
// expect-error: C029
// expect-diag: @ctx[] has target, ptr_bytes
func main[] {
    expr x = @ctx[].colour;
}
