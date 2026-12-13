// stdin: Hello from stdin!\n
// expect-out-raw: Hello from stdin!

use[std.io];

declare func[main] {
    vec[byte][buf] size[64];
    expr[buf_ptr] = addr[buf];
    op io.readln[buf_ptr, 64];
    op io.out[str][buf_ptr];
}
