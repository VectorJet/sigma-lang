// A narrowed binding's type points back to the arm that fixed it.
// expect-error: S007
// expect-diag: because: u is i64 because of line 10
func want_str[s: str] return[i64] {
    return 0;
}
func main[] return[i64] {
    expr u: union[i64, str] = 1;
    match u {
        i64 => {
            return want_str[u];
        }
        str => {
            return 0;
        }
    }
}
