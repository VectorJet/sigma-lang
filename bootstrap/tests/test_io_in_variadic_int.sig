// stdin: 42\n
// expect-out-raw: 42

use[std.io];

declare func[main] {
    expr[x] = 0;
    op io.in[int, addr[x]];
    op io.out[int][x];
}
