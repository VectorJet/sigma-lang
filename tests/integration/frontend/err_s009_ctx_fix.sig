// The S009 fix names the binding.
// expect-error: S009
// expect-diag: Declare 'x' with mut where it is declared
func main[] {
    expr x: i64 = 1;
    set x = 2;
}
