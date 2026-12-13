// Test: op set[deref[ptr]] = addr[local_x] should be rejected
// Writing a local address through a deref could reach global memory.
// expect-error: 1 error[S014]

use[std.io];

declare func[main] {
    expr[local_x] = 42;
    expr[p] = addr[local_x];
    op set[deref[p]] = addr[local_x];
}
