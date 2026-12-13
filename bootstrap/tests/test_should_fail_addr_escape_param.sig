// Test: addr[param] in implicit return should be rejected (dangling pointer)
// expect-error: 1 error[S012]

use[std.io];

declare func[bad(param[int])] {
    addr[param]
}

declare func[main] {
    eval bad[42];
}
