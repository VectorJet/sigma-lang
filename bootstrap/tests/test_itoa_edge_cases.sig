// Integration test for itoa_write helper via print/println
// Edge cases: zero, sign handling, multi-digit, large numbers
// Note: Use 0 - N for negative values (no unary minus in the parser)
// expect-out-raw: 0\n5\n12345\n999999\n2147483647\n10\n100\n1000\n10000\n100000\n99999\n-7\n-42\n-1\n-123456\n-99999\n

use[std.io];
declare func[main]() return[void] {
    // Zero
    eval println[0];

    // Positive: small, multi-digit, large
    eval println[5];
    eval println[12345];
    eval println[999999];
    eval println[2147483647];

    // Powers of 10 (round numbers, digit boundary tests)
    eval println[10];
    eval println[100];
    eval println[1000];
    eval println[10000];
    eval println[100000];
    eval println[99999];

    // Negative values (via subtraction, since parser lacks unary minus)
    expr[n1] = 0 - 7;
    eval println[n1];
    expr[n2] = 0 - 42;
    eval println[n2];
    expr[n3] = 0 - 1;
    eval println[n3];
    expr[n4] = 0 - 123456;
    eval println[n4];
    expr[n5] = 0 - 99999;
    eval println[n5];
}
