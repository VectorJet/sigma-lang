// test_should_fail_module_private_vec_index.sig — an INDEXED qualified read
// of a private module vec (mod.vec[i]) must be rejected with E036, not
// silently compiled: the array-index path resolves the base through
// module_member_lookup, which reports private members.
// expect-error: 1 error[C040]: Module member is not public

use[std.io];
use[mk_priv];

declare func[main] {
    expr[v] = mk_priv.PV[0];
    eval io.out[int][v];
}
