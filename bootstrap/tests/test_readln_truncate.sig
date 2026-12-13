// stdin: hello\n
// expect-out-raw: hell

use[std.io];

// Test readln truncation with a very short buffer.
// Input "hello\n" (6 bytes), buffer is 8 bytes, but readln
// is called with len=4 so only "hell" is read. No newline
// is found, so the buffer is null-terminated at position 4.
// Expected output: "hell" (truncated, no newline).
//
// Buffer is 8 bytes (not 4) so the null terminator written
// at position 4 stays within the buffer. (readln has a
// pre-existing overrun bug: when bytes_read == len, it writes
// the null at position len, which is one byte past the read
// data. A 4-byte buffer would corrupt adjacent BSS vars.)

declare func[main]() return[void] {
    vec[byte][small_buf] size[8];
    expr[bp] = addr[small_buf];

    eval readln[bp, 4];
    op io.out[str][bp];
}
