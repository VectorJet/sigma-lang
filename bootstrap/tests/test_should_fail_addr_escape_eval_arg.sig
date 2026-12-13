// Test: eval foo[addr[local_x]] should be rejected (dangling pointer escape)
// expect-error: 1 error[S015]

use[std.io];

declare func[foo(x)] {
    op io.out[int][x];
}

declare func[main] {
    expr[local_x] = 42;
    eval foo[addr[local_x]];
}
