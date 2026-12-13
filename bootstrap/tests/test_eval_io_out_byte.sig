// Test: eval io.out[byte][x] — single-byte output via eval
// expect-out-raw: Hello\nW\nABC\n

use[std.io];

declare func[main]() return[void] {
    // Write byte 0x48 ('H')
    eval void io.out[byte][72];
    // Write byte 0x65 ('e')
    eval void io.out[byte][101];
    // Write byte 0x6C ('l')
    eval void io.out[byte][108];
    // Write byte 0x6C ('l')
    eval void io.out[byte][108];
    // Write byte 0x6F ('o')
    eval void io.out[byte][111];
    // Write byte 0x0A (newline)
    eval void io.out[byte][10];

    // Test with a variable
    expr[x] = 87; // 'W'
    eval void io.out[byte][x];
    eval void io.out[byte][10];

    // Test byte value 65-67 -> "ABC"
    expr[i] = 65;
    limit[][i <= 67][i += 1] {
        eval void io.out[byte][i];
    }
    eval void io.out[byte][10];
}
