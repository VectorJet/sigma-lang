// Test: eval foo[addr[local_x]] where foo stores the address in a global store.
// This should be rejected: the function stores a dangling pointer into global
// storage, making it accessible after the local's stack frame is gone.
// expect-error: 1 error[S015]

use[std.io];

store[my] {
    mut int[p];
}

declare func[foo(x)] {
    op set[my[p]] = x;
}

declare func[main] {
    expr[local_x] = 42;
    eval foo[addr[local_x]];
}
