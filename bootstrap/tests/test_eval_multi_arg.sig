// ──────────────────────────────────────────────────────────────
// Test: eval with multiple arguments
//
// Evaluates a user-defined function that takes two typed params.
// Args are pushed left-to-right, popped into registers rdi..r9
// in reverse order, then `call <name>` is emitted.
// ──────────────────────────────────────────────────────────────
// expect-out-raw: hello world\nabc\n

use[std.io];

declare func[concat_print(a[str], b[str])] return[void] {
    eval void io.out[str][a];
    eval void io.out[str][b];
    eval void io.out[str]["\n"];
}

declare func[print_three(a[str], b[str], c[str])] return[void] {
    eval void io.out[str][a];
    eval void io.out[str][b];
    eval void io.out[str][c];
    eval void io.out[str]["\n"];
}

declare func[main]() return[void] {
    // Two-arg eval
    eval void concat_print["hello ", "world"];

    // Three-arg eval
    eval void print_three["a", "b", "c"];
}
