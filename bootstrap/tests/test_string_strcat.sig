// expect-out-raw: Hello, world!13\n

use[std.io];
use[std.string];

declare func[main] {
    vec[byte][buf] size[128];
    expr[bp] = addr[buf];

    eval string.strcopy["Hello", bp];
    eval string.strcat[bp, ", "];
    eval string.strcat[bp, "world"];
    eval string.strcat[bp, "!"];
    op io.out[str][bp];

    // verify length of result
    eval string.slen[bp];
    expr[n] = string[len];
    op io.out[int][n];
    op io.out[str]["\n"];
}
