// Test: string.strchr — find first occurrence of a byte
// expect-out-raw: 6 2 -1 5\n

use[std.io];
use[std.string];

declare func[main] {
    vec[byte][buf] size[64];
    expr[bp] = addr[buf];

    eval string.strcopy["hello world", bp];

    // 'w' first appears at index 6
    eval string.strchr[bp, 119];
    expr[i1] = string[result];

    // 'l' first appears at index 2
    eval string.strchr[bp, 108];
    expr[i2] = string[result];

    // 'z' is not present -> -1
    eval string.strchr[bp, 122];
    expr[i3] = string[result];

    // space is at index 5
    eval string.strchr[bp, 32];
    expr[i4] = string[result];

    op io.out[int][i1];
    op io.out[str][" "];
    op io.out[int][i2];
    op io.out[str][" "];
    op io.out[int][i3];
    op io.out[str][" "];
    op io.out[int][i4];
    op io.out[str]["\n"];
}
