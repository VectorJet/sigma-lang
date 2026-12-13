// expect-out-raw: x = 42\ny = 100\nstr:7 int:A byte\nabc99Bb1=1 b0=0\nbool:1\nval=42\ny=100\nb=142A1A99B0

use[std.io];

declare func[main]() return[void] {
    // Test 1: op io.out with variadic mixed slots (str, int)
    op io.out[str, "x = ", int, 42, str, "\n"];

    // Test 2: eval io.out with variadic mixed slots (str, int)
    eval void io.out[str, "y = ", int, 100, str, "\n"];

    // Test 3: mix of str, int, byte
    op io.out[str, "str:", int, 7, str, " int:", byte, 65, str, " byte\n"];

    // Test 4: eval with all three types (str, int, byte)
    eval void io.out[str, "abc", int, 99, byte, 66];

    // Test 5: op with bool type (true)
    op io.out[str, "b1=", bool, 1, str, " b0=", bool, 0, str, "\n"];

    // Test 6: eval with bool type
    eval void io.out[str, "bool:", bool, 1];

    // Test 7: op io.out with variable expression (int)
    expr[x] = 42;
    op io.out[str, "\nval=", int, x];

    // Test 8: eval io.out with variable expression (int)
    expr[y] = 100;
    eval void io.out[str, "\ny=", int, y];

    // Test 9: op io.out with bool variable
    expr[b] = 1;
    op io.out[str, "\nb=", bool, b];

    // Test 10: Two-bracket syntax: io.out[int][x]
    op io.out[int][42];

    // Test 11: Two-bracket syntax: io.out[byte][x]
    op io.out[byte][65];

    // Test 12: Two-bracket syntax: io.out[bool][1]
    op io.out[bool][1];

    // Test 13: Two-bracket syntax: io.out[str][x] (string literal)
    op io.out[str]["A"];

    // Test 14: eval two-bracket syntax: io.out[int][x]
    eval void io.out[int][99];

    // Test 15: eval two-bracket syntax: io.out[byte][66]
    eval void io.out[byte][66];

    // Test 16: eval two-bracket syntax: io.out[bool][0]
    eval void io.out[bool][0];
}
