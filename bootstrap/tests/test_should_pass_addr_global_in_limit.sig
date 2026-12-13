// Positive test: addr[global_x] used in limit body expr binding should compile fine
// Global variables persist, so their address is safe to use anywhere.
// expect-out-raw: ok

use[std.io];

const[int][global_x] = 42;

declare func[main] {
    limit[i = 0][i < 3][i += 1] {
        expr[p] = addr[global_x];
    }
    op io.out[str]["ok"];
}
