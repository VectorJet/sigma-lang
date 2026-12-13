// expect-error: 1 error[C035]

use[std.io];

declare func[main]() return[void] {
    vec[byte][buf] size[16];
    expr[bp] = addr[buf];
    op io.in[str, addr[bp], int, addr[bp]];
}
