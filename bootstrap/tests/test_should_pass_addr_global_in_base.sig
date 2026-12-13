// Positive test: addr[global] in a base statement body is allowed
// Verifies that taking the address of a global inside a base body
// compiles and runs fine (no dangling-pointer error).
// expect-out-raw: ok

use[std.io];

const[int][global_x] = 42;

declare func[main]() return[void] {
    expr[x] = 0;
    base[x -> 0] {
        expr[p] = addr[global_x];
        op io.out[str]["ok"];
    };
}
