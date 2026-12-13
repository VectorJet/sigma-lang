// Positive test: addr[global] as implicit return of base body is safe
// Global variables persist beyond any scope, so returning their address
// through a base body's implicit return does not create a dangling pointer.
// The addr[global_x] here is the base body's implicit return value.
// expect-out-raw: ok

use[std.io];

const[int][global_x] = 42;

declare func[main]() return[void] {
    expr[x] = 0;
    base[x -> 0] {
        op io.out[str]["ok"];
        addr[global_x]
    };
}
