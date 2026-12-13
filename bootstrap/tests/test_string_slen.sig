// expect-out-raw: 501

use[std.io];
use[std.string];

declare func[main] {
    // strlen of a literal — we need a buf to work with
    vec[byte][buf] size[32];
    expr[bp] = addr[buf];

    // copy a known string in so we can measure it
    eval string.strcopy["hello", bp];
    eval string.slen[bp];
    expr[n] = string[len];
    eval io.print[n];

    // empty string
    op set[deref[bp]] = 0;
    eval string.slen[bp];
    expr[m] = string[len];
    eval io.print[m];

    // single char
    eval string.strcopy["x", bp];
    eval string.slen[bp];
    expr[k] = string[len];
    eval io.print[k];
}
