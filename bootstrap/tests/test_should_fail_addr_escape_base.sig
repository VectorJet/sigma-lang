// Test: addr[local] in implicit return inside base body should be rejected
// The base body's last expression is an implicit return; addr[local] creates a dangling pointer.
// expect-error: 1 error[S012]

use[std.io];

declare func[main] {
    expr[x] = 42;
    base[x -> 0] {
        addr[x]
    };
}
