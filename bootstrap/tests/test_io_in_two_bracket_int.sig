// stdin: 99\n
// expect-out-raw: 99

use[std.io];

declare func[main] {
    expr[x] = 0;
    op io.in[int][addr[x]];
    op io.out[int][x];
}
