// An unclosed [ at EOF is P003 at the opener.
// expect-error: P003
// expect-diag: err_p003_unclosed_bracket.sig:6:6
// expect-diag: this '[' is never closed
func main[] {
    f[1, 2
