// expect-out-raw: 01234567890123456789\nvar:0,1,2,3,4\nABC

use[std.io];

declare func[main]() return[void] {
    // ── Variadic op: compile-time digit literals 48-57 (optimization path) ──
    // Each emits .L_char_X_C data entry + lea rdi / call io_out
    op io.out[byte, 48];  // '0'
    op io.out[byte, 49];  // '1'
    op io.out[byte, 50];  // '2'
    op io.out[byte, 51];  // '3'
    op io.out[byte, 52];  // '4'
    op io.out[byte, 53];  // '5'
    op io.out[byte, 54];  // '6'
    op io.out[byte, 55];  // '7'
    op io.out[byte, 56];  // '8'
    op io.out[byte, 57];  // '9'

    // ── Two-bracket op: compile-time digit literals (optimization path) ──
    op io.out[byte][48];  // '0'
    op io.out[byte][49];  // '1'
    op io.out[byte][50];  // '2'

    // ── Two-bracket eval: compile-time digit literals (optimization path) ──
    eval void io.out[byte][51];  // '3'
    eval void io.out[byte][52];  // '4'

    // ── Variadic eval: compile-time digit literals (optimization path) ──
    eval void io.out[byte, 53];  // '5'
    eval void io.out[byte, 54];  // '6'
    eval void io.out[byte, 55];  // '7'
    eval void io.out[byte, 56];  // '8'
    eval void io.out[byte, 57];  // '9'

    // ── Separator ──
    op io.out[str, "\n"];

    // ── Byte variables set to digit values (runtime fallback, not AST_INT_LIT) ──
    expr[a] = 48;
    expr[b] = 49;
    expr[c] = 50;
    expr[d] = 51;
    expr[e] = 52;
    op io.out[str, "var:", byte, a, str, ",", byte, b, str, ",", byte, c, str, ",", byte, d, str, ",", byte, e];

    // ── Non-digit byte values (always fallback, never optimization) ──
    op io.out[str, "\n"];
    op io.out[byte, 65];  // 'A'
    op io.out[byte, 66];  // 'B'
    op io.out[byte, 67];  // 'C'
}
