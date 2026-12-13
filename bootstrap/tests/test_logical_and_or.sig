// Test: && and || logical operators with short-circuit evaluation
// expect-out-raw: 00553041054513

use[std.io];

declare func[main]() return[void] {
    // ── Basic && short-circuit (int operands) ──
    // 0 && anything should short-circuit (result is 0, skip right)
    expr[r1] = 0 && 0;
    eval io.out[int][r1];  // 0

    // 1 && 0: left truthy, evaluates right (0)
    expr[r2] = 1 && 0;
    eval io.out[int][r2];  // 0

    // 1 && 5: left truthy, evaluates right (5)
    expr[r3] = 1 && 5;
    eval io.out[int][r3];  // 5

    // ── Basic || short-circuit (int operands) ──
    // 5 || 0: left truthy, short-circuits (result is 5, skip right)
    expr[r4] = 5 || 0;
    eval io.out[int][r4];  // 5

    // 0 || 3: left falsy, evaluates right (3)
    expr[r5] = 0 || 3;
    eval io.out[int][r5];  // 3

    // 0 || 0: left falsy, evaluates right (0)
    expr[r6] = 0 || 0;
    eval io.out[int][r6];  // 0

    // ── Nested: mixed && and || (int operands, intermediate bools are compatible with each other) ──
    // (1 && 0) || (3 && 4): left=0, right=4 → result 4
    expr[r7] = (1 && 0) || (3 && 4);
    eval io.out[int][r7];  // 4

    // ── Mixed && and || with comparison operators (bool operands throughout) ──
    // (5 == 5) && (3 < 7): both are bool, 1 && 1 = 1
    expr[r8] = (5 == 5) && (3 < 7);
    eval io.out[int][r8];  // 1

    // Short-circuit with comparison: (5 != 5) evaluates to false (0), && skips (3 < 7)
    expr[r9] = (5 != 5) && (3 < 7);
    eval io.out[int][r9];  // 0

    // ── Arithmetic inside && (int operands) ──
    // (0 + 3) = 3 (truthy), (1 * 5) = 5 (truthy), result = 5 (right operand)
    expr[r10] = (0 + 3) && (1 * 5);
    eval io.out[int][r10];  // 5

    // ── Mixed precedence: && binds tighter than || ──
    // Parses as: (0 && 1) || (3 && 4) → 0 || 4 → 4
    expr[r11] = 0 && 1 || 3 && 4;
    eval io.out[int][r11];  // 4

    // ── Both sides are || with int operands ──
    // (0 || 0) = 0, (0 || 5) = 5, 0 || 5 = 5
    expr[r12] = (0 || 0) || (0 || 5);
    eval io.out[int][r12];  // 5

    // ── Multiple && with bool operands (left-associative) ──
    // ((true && true) && true) && true, each step: left truthy → eval right
    // All comparisons are true → result is last right operand value (1)
    expr[r13] = (5 == 5) && (3 < 7) && (2 <= 2) && (1 != 0);
    eval io.out[int][r13];  // 1

    // ── || inside && operands (int operands, intermediate bools are compatible) ──
    // (1 || 0) = 1 (short-circuit), (0 || 3) = 3, 1 && 3 = 3
    expr[r14] = (1 || 0) && (0 || 3);
    eval io.out[int][r14];  // 3
}
