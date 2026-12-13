// Test: unary minus in expression-based vec sizes — directly in the size[] slot.
// The compiler's constant expression evaluator must handle AST_UNARY_EXPR
// so that expressions like (-5) inside parentheses resolve correctly.
//
//   10 + (-5) = 5
//   20 + (-5) = 15
// expect-out-raw: 42799

use[std.io];

vec[int][a] size[10 + (-5)];    // size 5
vec[int][b] size[20 + (-5)];    // size 15

declare func[main()] return[void] {
    // Write to vec a at index 4 (max valid — a is size 5: indices 0..4)
    op set[a[4]] = 42;
    op set[a[0]]  = 7;

    // Write to vec b at index 14 (max valid — b is size 15: indices 0..14)
    op set[b[14]] = 99;

    // Read back
    expr[v0] = a[4];
    expr[v1] = a[0];
    expr[v2] = b[14];

    // Print outputs: 42, 7, 99
    op io.out[int][v0];
    op io.out[int][v1];
    op io.out[int][v2];
}
