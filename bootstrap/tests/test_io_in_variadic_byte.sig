// stdin: A\n
// expect-out-raw: A

use[std.io];

declare func[main] {
    expr[b] = 0;
    op io.in[byte, addr[b]];
    op io.out[byte][b];
}
