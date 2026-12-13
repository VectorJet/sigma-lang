// expect-error: 1 error[S012]

use[std.io];

declare func[main] {
    expr[x] = 42;
    addr[x]
}
