// stdin: B\n
// expect-out-raw: B

use[std.io];

declare func[main] {
    expr[b] = 0;
    op io.in[byte][addr[b]];
    op io.out[byte][b];
}
