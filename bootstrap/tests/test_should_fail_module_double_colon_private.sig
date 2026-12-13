// test_should_fail_module_double_colon_private.sig — `::` (deprecated alias
// of '.', emits W004) qualified access to a module member declared
// `private` is rejected with E036 (module member is not public), mirroring
// the dotted form (mpriv.SECRET).
// expect-error: 1 error[C040]

use[std.io];
use[mpriv];

declare func[main] {
    expr[v] = mpriv::SECRET;
    eval io.out[int][v];
}
