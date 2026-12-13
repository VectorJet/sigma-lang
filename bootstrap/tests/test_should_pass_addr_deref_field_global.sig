// Positive test: addr[global] through deref[ptr][field] is safe.
// The escape check only fires for addr[local]; globals are fine.
// expect-out-raw: ok

use[std.io];

const[int][global_x] = 42;

declare func[main] {
    expr[p] = addr[global_x];
    op set[deref[p][0]] = addr[global_x];
    op io.out[str]["ok"];
}
