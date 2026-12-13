// Positive test: op set[deref[p]] = addr[global_x] should compile fine
// Global variables persist beyond function scope, so this is safe.
// expect-out-raw: ok

use[std.io];

const[int][global_x] = 42;

declare func[main] {
    expr[p] = addr[global_x];
    op set[deref[p]] = addr[global_x];
    op io.out[str]["ok"];
}
