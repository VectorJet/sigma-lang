// Test: addr[loop_var] in implicit return inside limit body should be rejected
// The loop variable is on the stack, returning its address creates a dangling pointer.
// expect-error: 1 error[S012]

use[std.io];

declare func[main] {
    limit[i = 0][i < 5][i += 1] {
        addr[i]
    }
}
