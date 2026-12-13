// stdin: hello world!\n
// expect-out-raw: hello worl

use[std.io];

declare func[main]() return[void] {
    vec[byte][buf] size[16];
    op io.in[str, addr[buf], len, 10];
    op io.out[str][addr[buf]];
}
