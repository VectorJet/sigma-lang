// expect-out-raw: 9223372036854775807\n

use[std.io];

// Test print/println with MAX_INT64 (9223372036854775807).
// This is the largest signed 64-bit integer (2^63 - 1 = 19 digits).
// Verifies that itoa_write can convert the maximum 64-bit value
// without overflow or truncation in the digit loop.

declare func[main]() return[void] {
    eval println[9223372036854775807];
}
