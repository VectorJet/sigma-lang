// test_should_fail_module_alias_private.sig — privacy survives aliasing:
// a private member read through use[module as alias] (here an INDEXED vec
// read) is still error[E036]: the alias resolves to the real module BEFORE
// the scan, so member_private_flag is set exactly as for direct access.
// expect-error: 1 error[C040]: Module member is not public

use[std.io];
use[mk_priv as pm];

declare func[main] {
    expr[v] = pm.PV[0];
    eval io.out[int][v];
}
