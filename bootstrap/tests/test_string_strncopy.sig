// Test: string.strncopy — bounded copy with null termination
// expect-out-raw: hello|hello world|hello world\n

use[std.io];
use[std.string];

declare func[main] {
    vec[byte][src] size[64];
    vec[byte][dst] size[64];
    expr[sp] = addr[src];
    expr[dp] = addr[dst];

    eval string.strcopy["hello world", sp];

    // copy first 5 bytes -> "hello"
    eval string.strncopy[sp, dp, 5];
    op io.out[str][dp];
    op io.out[str]["|"];

    // copy more than available -> whole string
    eval string.strncopy[sp, dp, 100];
    op io.out[str][dp];
    op io.out[str]["|"];

    // copy exactly to the null -> still the whole string
    eval string.strncopy[sp, dp, 11];
    op io.out[str][dp];
    op io.out[str]["\n"];
}
