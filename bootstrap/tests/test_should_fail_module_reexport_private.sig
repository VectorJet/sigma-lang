// test_should_fail_module_reexport_private.sig — re-exports only carry
// PUBLIC members. rexp_a's `private const Z` is invisible outside rexp_a,
// even through rexp_b's re-export, so rexp_b.Z resolves to nothing (E028).
// expect-error: 1 error[C028]

use[std.io];
use[rexp_b];

declare func[main] {
    expr[v] = rexp_b.Z;
    eval io.out[int][v];
}
