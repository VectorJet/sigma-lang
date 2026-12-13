// Positive test: addr[global_x] should compile fine (global variable, on BSS)
// The global const is initialized at startup, and addr[global_x] targets a global,
// so sem_is_local returns false — no dangling pointer error.
// expect-out-raw: ok

use[std.io];

const[int][global_x] = 42;

declare func[main] {
    expr[p] = addr[global_x];
    op io.out[str]["ok"];
}
