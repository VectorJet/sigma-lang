// A ')' where the condition's ']' belongs is one mistake, not four.
// expect-error: P001
// expect-errors: 1
// expect-diag: Replace ')' with ']'.
func blank[b: i64] return[bool] {
    if[b == 32 || b == 9 || b == 10) {
        return true;
    };
    return false;
}
func main[] {}
