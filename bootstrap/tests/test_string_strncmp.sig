// Test: string.strncmp — compare first n bytes of two strings
// expect-out-raw: 1 1 0 1\n

use[std.io];
use[std.string];

declare func[main] {
    vec[byte][a] size[64];
    vec[byte][b] size[64];
    vec[byte][c] size[64];
    expr[ap] = addr[a];
    expr[bp] = addr[b];
    expr[cp] = addr[c];

    eval string.strcopy["hello world", ap];
    eval string.strcopy["hello world", bp];

    // identical first 11 bytes -> 1
    eval string.strncmp[ap, bp, 11];
    expr[r1] = string[result];

    // first 5 bytes of "hello world" vs "hello" -> 1 (prefix match)
    eval string.strcopy["hello", cp];
    eval string.strncmp[ap, cp, 5];
    expr[r2] = string[result];

    // "hello" vs "help": differs at byte 3 -> 0
    eval string.strcopy["help", cp];
    eval string.strncmp[ap, cp, 4];
    expr[r3] = string[result];

    // identical strings with n larger than both -> 1 (both hit null)
    eval string.strncmp[ap, bp, 100];
    expr[r4] = string[result];

    op io.out[int][r1];
    op io.out[str][" "];
    op io.out[int][r2];
    op io.out[str][" "];
    op io.out[int][r3];
    op io.out[str][" "];
    op io.out[int][r4];
    op io.out[str]["\n"];
}
