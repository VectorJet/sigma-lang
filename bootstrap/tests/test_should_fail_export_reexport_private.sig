// test_should_fail_export_reexport_private.sig — `export use` only carries
// PUBLIC members. exp_leaf's `private const Z` is invisible outside
// exp_leaf, even through exp_lib's re-export, so exp_lib.Z resolves to
// nothing (E028).
// expect-error: 1 error[C028]

use[std.io];
use[exp_lib];

declare func[main] {
    expr[v] = exp_lib.Z;
    eval io.out[int][v];
}
