// Test: string.strdel — delete a byte at a position, shifting left
// expect-out-raw: ello|elo|el\n

use[std.io];
use[std.string];

declare func[main] {
    vec[byte][buf] size[64];
    expr[bp] = addr[buf];

    eval string.strcopy["hello", bp];

    // delete 'h' (position 0) -> "ello"
    eval string.strdel[bp, 0];
    op io.out[str][bp];
    op io.out[str]["|"];

    // delete 'l' at index 2 -> "elo"
    eval string.strdel[bp, 2];
    op io.out[str][bp];
    op io.out[str]["|"];

    // delete last char 'o' at index 2 -> "el"
    eval string.strdel[bp, 2];
    op io.out[str][bp];
    op io.out[str]["\n"];
}
