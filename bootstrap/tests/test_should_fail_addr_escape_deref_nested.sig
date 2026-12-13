// Test: op set[deref[deref[ptr]][field]] = addr[local_x] should be rejected
// Nested deref chains through member access are also dangerous.
// expect-error: 1 error[S014]

use[std.io];

declare func[main] {
    expr[local_x] = 42;
    expr[p] = addr[local_x];
    op set[deref[deref[p]][0]] = addr[local_x];
}
