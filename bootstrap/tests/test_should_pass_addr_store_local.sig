// Positive test: op set[local_var] = addr[other_local] should compile fine
// Both are local variables on the same stack frame.
// expect-out-raw: ok

use[std.io];

declare func[main] {
    expr[local_x] = 42;
    expr[p] = addr[local_x];
    op io.out[str]["ok"];
}
