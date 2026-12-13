// Positive test: addr[local] used in limit body expr binding (not a return) is safe
// expect-out-raw: ok

use[std.io];

declare func[main] {
    limit[i = 0][i < 3][i += 1] {
        expr[p] = addr[i];
    }
    op io.out[str]["ok"];
}
