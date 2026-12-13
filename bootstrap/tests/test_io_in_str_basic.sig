// stdin: hello
// expect-out-raw: hello

use[std.io];

declare func[main]() return[void] {
    vec[byte][buf] size[16];
    op io.in[str, addr[buf], len, 5];
    op io.out[str][addr[buf]];
}
