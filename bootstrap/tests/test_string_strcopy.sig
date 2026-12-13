// expect-out-raw: sigmahi0

use[std.io];
use[std.string];

declare func[main] {
    vec[byte][dst] size[64];
    expr[dp] = addr[dst];

    eval string.strcopy["sigma", dp];
    op io.out[str][dp];

    // overwrite with something shorter to confirm null term
    eval string.strcopy["hi", dp];
    op io.out[str][dp];

    // overwrite with empty string
    eval string.strcopy["", dp];
    eval string.slen[dp];
    expr[n] = string[len];
    eval io.print[n];
}
