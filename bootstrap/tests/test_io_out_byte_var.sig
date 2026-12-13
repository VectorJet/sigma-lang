// expect-out-raw: char=A next=BAB\n0,1,234\n5\nint=99 byte=A\nascii_add=1

use[std.io];

declare func[main]() return[void] {
    // Test 1: variadic op io.out with byte variable (non-digit char)
    expr[b] = 65;
    op io.out[str, "char=", byte, b];

    // Test 2: variadic eval io.out with byte variable
    expr[c] = 66;
    eval void io.out[str, " next=", byte, c];

    // Test 3: two-bracket syntax with byte variable
    op io.out[byte][b];

    // Test 4: eval two-bracket with byte variable
    eval void io.out[byte][c];

    // Test 5: digit literal 48-57 via variadic (tests optimization path)
    op io.out[str, "\n", byte, 48];
    op io.out[str, ",", byte, 49];
    op io.out[str, ",", byte, 50];

    // Test 6: digit literal via two-bracket (tests optimization path)
    op io.out[byte][51];
    eval void io.out[byte][52];

    // Test 7: byte variable set to digit ASCII value
    expr[d] = 53;
    op io.out[str, "\n", byte, d];

    // Test 8: mixed int and byte variables
    expr[x] = 99;
    op io.out[str, "\nint=", int, x, str, " byte=", byte, b];

    // Test 9: inline byte expression with arithmetic
    expr[e] = 48;
    expr[f] = 1;
    expr[g] = e + f;
    eval void io.out[str, "\nascii_add=", byte, g];
}
