// Test: addr[loop_var] in limit body implicit return inside base body should be rejected
// Demonstrates the addr-escape checker correctly propagates through multiple
// nesting levels: base body -> limit body -> implicit return addr[loop_var].
// expect-error: 1 error[S012]

use[std.io];

declare func[main] {
    base[x -> 0] {
        limit[i = 0][i < 5][i += 1] {
            addr[i]
        }
    };
}
