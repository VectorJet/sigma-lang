// An external test sees only what the module exports.
// flags: --test
// expect-error: C040
use[ext_mod];
func test_h[] { test::eq[ext_mod::hidden[], 1]; }
