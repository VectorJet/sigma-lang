// Test: io.out[byte][x] — single-byte output
// expect-out-raw: Hello\nW\nABC\n

use[std.io];

declare func[main()] {
    // Write byte 0x48 ('H')
    op io.out[byte][72];
    // Write byte 0x65 ('e')
    op io.out[byte][101];
    // Write byte 0x6C ('l')
    op io.out[byte][108];
    // Write byte 0x6C ('l')
    op io.out[byte][108];
    // Write byte 0x6F ('o')
    op io.out[byte][111];
    // Write byte 0x0A (newline)
    op io.out[byte][10];

    // Test with a variable
    expr[x] = 87; // 'W'
    op io.out[byte][x];
    op io.out[byte][10];

    // Test byte value 65-67 → "ABC"
    expr[i] = 65;
    limit[][i <= 67][i += 1] {
        op io.out[byte][i];
    }
    op io.out[byte][10];
}
