// ──────────────────────────────────────────────────────────────
// Test: unary minus with variable references
//
// Verifies that unary minus works when applied to a variable
// reference (not just a literal). Uses expr bindings and
// io.out[int] to print the negated values.
// ──────────────────────────────────────────────────────────────
// expect-out-raw: -42-10042100

use[std.io];

declare func[main]() return[void] {
    expr[x] = 42;
    expr[y] = 100;
    eval void io.out[int][-x];
    eval void io.out[int][-y];
    eval void io.out[int][x];
    eval void io.out[int][-(-y)];
}
