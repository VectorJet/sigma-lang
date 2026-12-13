// Test: string.strsub — copy a substring into another buffer
// expect-out-raw: world|hello|hello world\n

use[std.io];
use[std.string];

declare func[main] {
    vec[byte][src] size[64];
    vec[byte][dst] size[64];
    expr[sp] = addr[src];
    expr[dp] = addr[dst];

    eval string.strcopy["hello world", sp];

    // bytes 6..10 -> "world"
    eval string.strsub[sp, dp, 6, 5];
    op io.out[str][dp];
    op io.out[str]["|"];

    // bytes 0..4 -> "hello"
    eval string.strsub[sp, dp, 0, 5];
    op io.out[str][dp];
    op io.out[str]["|"];

    // request more than remains: bytes 0..100 -> whole string
    eval string.strsub[sp, dp, 0, 100];
    op io.out[str][dp];
    op io.out[str]["\n"];
}
