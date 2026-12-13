// test_should_fail_module_private_expr.sig — a qualified read of a module
// expr bind declared `private` must be rejected with E036 (module member is
// not public), exactly like private consts and funcs.
// expect-error: 1 error[C040]: Module member is not public

use[std.io];
use[mk_priv];

declare func[main] {
    expr[v] = mk_priv.PE;
    eval io.out[int][v];
}
