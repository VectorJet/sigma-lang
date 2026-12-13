// test_should_fail_module_double_colon_private_func.sig — `::` (deprecated
// alias of '.', emits W004) qualified CALL to a module func declared
// `private` is rejected with E036 (module member is not public), mirroring
// the dotted form (mpriv.hidden[...]).
// expect-error: 1 error[C040]

use[std.io];
use[mpriv];

declare func[main] {
    expr[v] = mpriv::hidden[5];
    eval io.out[int][v];
}
