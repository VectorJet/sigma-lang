// Test: `use[std.x as y]` alias on a NON-io store (std.term as t) — exercises
// store-field reads through the alias, which must resolve to the real store's
// var_term_* labels. Deterministic in the harness: getkey reads piped stdin
// ('Z' -> key 90, bytes_read 1), and winsize's ioctl fails without a tty so
// rows/cols stay at their BSS-zero value 0.
// stdin: Z
// expect-out-raw: 0x0 90 1\n

use[std.term as t];
use[std.io];

declare func[main()] return[void] {
    // aliased eval dispatch op
    eval t.winsize[];

    // store-field reads through the alias
    expr[r] = t[rows];
    expr[c] = t[cols];

    // aliased eval dispatch op (reads piped stdin)
    eval t.getkey[];
    expr[k] = t[key];
    expr[n] = t[bytes_read];

    // output via the real io name
    op io.out[int][r];
    op io.out[str]["x"];
    op io.out[int][c];
    op io.out[str][" "];
    op io.out[int][k];
    op io.out[str][" "];
    op io.out[int][n];
    op io.out[str]["\n"];
}
