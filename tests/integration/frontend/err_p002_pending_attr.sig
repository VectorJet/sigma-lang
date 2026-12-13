// An attribute with nothing after it is an error, not state that would carry
// into the next source file's first function.
// expect-error: P002
// expect-errors: 1
// expect-diag: no declaration after it
func main[] {
}
#[unsafe_ffi]
