/*
 * std/nit/correctness — the correctness lints: code that is wrong, or does nothing useful (deny by default).
 *
 * Each def[] is a lint's table entry: name, code, group, a one-line
 * description, and the card `sigc explain` prints (why, how to fix, a bad
 * and an idiomatic example). Its check is in check.sig's walk.
 */

use[def from std::nit::table];

export func correctness_lints[] {
    def[
        "identical-operands",
        "N001",
        0,
        "The same expression on both sides of a comparison, a logical operator, '-', '^^', '&' or '/'",
        "Both operands are the same expression, so the result never changes.",
        "Compare or combine the two values that were meant.",
        "if[len == len] {\n    grow[];\n};",
        "if[len == cap] {\n    grow[];\n};",
    ];
    def[
        "self-assign",
        "N002",
        0,
        "A place assigned its own value ('set x = x')",
        "Assigning a place its own value does nothing; another value was meant.",
        "Assign the value that was meant, or drop the statement.",
        "set p.x = p.x;",
        "set p.x = q.x;",
    ];
    def[
        "tautological-compare",
        "N003",
        0,
        "An unsigned value compared with zero in a way that is always true or always false",
        "An unsigned value is never below zero, so the comparison has one answer.",
        "Compare with == 0 or != 0, or use a signed type if negatives can occur.",
        "mut n: u64 = count[];\nif[n < 0] {\n    return 0;\n};",
        "mut n: u64 = count[];\nif[n == 0] {\n    return 0;\n};",
    ];
    def[
        "precedence",
        "N017",
        0,
        "Arithmetic mixed into a shift or a bitwise operator without parentheses",
        "Shifts and bitwise operators bind differently from arithmetic, so the grouping is easy to misread.",
        "Add the parentheses that say which grouping is meant.",
        "expr mask = 1 << n - 1;",
        "expr mask = (1 << n) - 1;",
    ];
    def[
        "const-overflow",
        "N018",
        0,
        "A shift by the width of its operand's type or more",
        "Every bit is shifted out, so the result is 0 (or the sign) whatever the value.",
        "Shift a wider type, or by less than its width.",
        "expr x: u32 = 1;\nexpr mask = x << 32;",
        "expr x: u64 = 1;\nexpr mask = x << 32;",
    ];
    def[
        "ffi-size-mismatch",
        "N019",
        0,
        "A C function given a buffer and a byte count larger than the buffer",
        "The C side will read or write past the end of the Sigma buffer.",
        "Pass the buffer's real size (sizeof the buffer), or a larger buffer.",
        "mut buf: array[u8, 64];\nread[fd, addr[buf[0]], 128];",
        "mut buf: array[u8, 128];\nread[fd, addr[buf[0]], 128];",
    ];
    def[
        "unreachable-code",
        "N020",
        0,
        "A statement after a 'return', 'break', 'continue', 'halt' or a block that always leaves",
        "Control never reaches the statement, so it never runs.",
        "Delete it, or move it before the statement that leaves.",
        "return total;\nio::print[\"done\\n\"];",
        "io::print[\"done\\n\"];\nreturn total;",
    ];
}
