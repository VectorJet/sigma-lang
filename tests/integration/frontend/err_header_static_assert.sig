// A C-header parse failure must preserve sigcc's C087 diagnostic as well as
// the driver's D040 import failure.
// expect-error: D040
// expect-diag: static assertion failed: header static assertion diagnostic is preserved
// expect-errors: 2
use header "static_assert_failure.h";
func main[] {}
