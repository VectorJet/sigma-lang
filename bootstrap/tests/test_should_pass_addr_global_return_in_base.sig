// Positive test: return addr[global] inside a base body is safe
// Global variables persist beyond any scope, so returning their address
// via an explicit 'return' statement inside a base body does not create
// a dangling pointer. The return exits the whole function.
// expect-out-raw: ok

use[std.io];

const[int][global_x] = 42;

declare func[test(x)] return[int] {
    base[x -> 0] {
        expr[p] = 0;
        return addr[global_x];
    };
}

declare func[main]() return[void] {
    expr[p] = test[0];
    op io.out[str]["ok"];
}
