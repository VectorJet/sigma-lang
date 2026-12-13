// @asm is an op body; sigil cannot place raw assembly among statements.
// expect-error: C080
func main[] {
    expr x = 1;
    @asm {
        nop
    }
}
