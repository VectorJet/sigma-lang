// stdin: \n
// expect-out-raw: 

use[std.io];

// Test readln with empty input (just a bare newline).
// When stdin is "\n", sys_read returns 1 byte, readln finds
// the newline at position 0, null-terminates there, and the
// buffer becomes an empty string ("").  Subsequent io.out
// calls strlen → 0 → sys_write(1, buf, 0), which prints
// nothing.
//
// Uses `tmp_buf` (not `buf`) to avoid a BSS name collision
// with sys_read/sys_write's `buf` parameter in std/io.sig.

declare func[main]() return[void] {
    vec[byte][tmp_buf] size[16];
    expr[bp] = addr[tmp_buf];

    // Read the empty line
    eval readln[bp, 16];

    // Print result — should produce nothing (empty string)
    op io.out[str][bp];
}
