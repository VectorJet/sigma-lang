// Test: op set[global_var] = addr[local_var] should be rejected (dangling pointer)
// expect-error: 1 error[S013]

use[std.io];

store[my] {
    mut int[x];
}

declare func[main] {
    expr[local_x] = 42;
    op set[my[x]] = addr[local_x];
}
