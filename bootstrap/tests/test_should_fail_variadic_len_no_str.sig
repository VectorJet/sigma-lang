// expect-error: 1 error[C033]

use[std.io];

declare func[main]() return[void] {
    vec[byte][buf] size[16];
    op io.in[len, 5, str, addr[buf]];
}
