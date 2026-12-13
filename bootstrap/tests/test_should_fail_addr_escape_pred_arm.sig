// Test: addr[param] in implicit return inside pred arm body should be rejected
// The parameter is on the stack, returning its address creates a dangling pointer.
// expect-error: 1 error[S012]

use[std.io];

store[my] {
    mut int[x];
}

declare func[bad(param[int])] {
    pred[bool][true] -> {
        addr[param]
    };
}

declare func[main] {
    eval bad[42];
}
