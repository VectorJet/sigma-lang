// test_should_fail_module_private_func.sig — qualified call of a module
// func declared `private` must be rejected with E036 (module member is
// not public).
// expect-error: 1 error[C040]

use[std.io];
use[mpriv];

declare func[main] {
    expr[v] = mpriv.hidden[3];
    eval io.out[int][v];
}
