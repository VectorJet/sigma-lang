// test_should_fail_module_private_const.sig — qualified read of a module
// const declared `private` must be rejected with E036 (module member is
// not public), not silently allowed.
// expect-error: 1 error[C040]: Module member is not public

use[std.io];
use[mpriv];

declare func[main] {
    expr[v] = mpriv.SECRET;
    eval io.out[int][v];
}
