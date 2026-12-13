// Positive test: addr[global_x] in implicit return should compile fine
// Global variables persist beyond function scope, so this is safe.
// expect-out-raw: ok

use[std.io];

const[int][global_x] = 42;

declare func[get_ptr()] {
    addr[global_x]
}

declare func[main] {
    expr[p] = get_ptr[];
    op io.out[str]["ok"];
}
