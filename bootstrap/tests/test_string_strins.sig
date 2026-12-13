// Test: string.strins — insert a byte at a position, shifting right
// expect-out-raw: aXbc|aXbcZ|YaXbcZ\n

use[std.io];
use[std.string];

declare func[main] {
    vec[byte][buf] size[64];
    expr[bp] = addr[buf];

    eval string.strcopy["abc", bp];

    // insert 'X' (88) at position 1 -> "aXbc"
    eval string.strins[bp, 1, 88];
    op io.out[str][bp];
    op io.out[str]["|"];

    // append 'Z' (90) at end (position 4) -> "aXbcZ"
    eval string.strins[bp, 4, 90];
    op io.out[str][bp];
    op io.out[str]["|"];

    // insert at front (position 0) -> "YaXbcZ"
    eval string.strins[bp, 0, 89];
    op io.out[str][bp];
    op io.out[str]["\n"];
}
