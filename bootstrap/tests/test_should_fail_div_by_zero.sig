// Expected failure: division or modulo by a compile-time constant zero should
// produce error[E031]: division by zero
// expect-error: 1 error[C031]

use[std.io];

declare func[main]() return[void] {
    expr[a] = 10 / 0;    // division by zero — E031
    expr[b] = 10 % 0;    // modulo by zero — E031
    op io.out[int][a];
    op io.out[int][b];
}
