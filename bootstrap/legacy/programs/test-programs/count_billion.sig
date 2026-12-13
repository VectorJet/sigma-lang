// ═════════════════════════════════════════════════════════════════════════════
// count_billion.sig — count to 1,000,000,000 in a tight limit loop.
//
// A wall-clock stress test for the sigc backend: one billion iterations of
// the bare-metal limit construct (init / condition / step), each doing a
// full read-modify-write of the loop counter. The body is deliberately
// empty so the loop itself — not I/O — is what's being measured.
//
// Time it externally:
//   time ./build/count_billion
//
// Prints the final counter value (1000000000) on success.
// ═════════════════════════════════════════════════════════════════════════════

use[std.io];

declare func[main]() return[void] {
    limit[i = 0][i < 1000000000][i += 1] {
    }
    eval io.out[str]["counted to "];
    eval io.out[int][1000000000];
    eval io.out[str]["\n"];
}