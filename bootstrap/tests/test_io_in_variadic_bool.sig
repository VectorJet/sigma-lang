// stdin: true\n
// expect-out-raw: 1

use[std.io];

declare func[main] {
    expr[flag] = 0;
    op io.in[bool, addr[flag]];
    op io.out[bool][flag];
}
