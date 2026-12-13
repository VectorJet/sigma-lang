// Test: op set[deref[ptr][0]] = addr[local_x] should be rejected
// Member access through a deref base (deref[ptr][0]) can reach global
// memory just like a bare deref, so storing addr[local] through it is
// a dangling pointer risk.
// expect-error: 1 error[S014]

use[std.io];

declare func[main] {
    expr[local_x] = 42;
    expr[p] = addr[local_x];
    op set[deref[p][0]] = addr[local_x];
}
