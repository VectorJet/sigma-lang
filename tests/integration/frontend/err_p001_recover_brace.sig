// A missing ']' must not swallow the enclosing '}' and the rest of the file:
// recovery keeps a stack of expected closers, so the error in later()
// is still found.
// expect-error: P001
// expect-diag: err_p001_recover_brace.sig:10:12
// expect-diag: expected a parameter name
func broken[] {
    expr x = foo[1, 2 }
func later[] {
    func g[1];
}
