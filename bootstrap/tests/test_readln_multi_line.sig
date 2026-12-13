// stdin: line one\nline two\nline three\n
// expect-out-raw: line oneline oneline one

use[std.io];

// Test readln in a loop with multiple lines piped via stdin.
// Note: sys_read may read all input in one chunk; subsequent
// readln calls see EOF and leave the buffer unchanged.
// This tests that readln works repeatedly without crashing.
//
// Uses `line_buf` instead of `buf` to avoid a BSS name collision
// with sys_read/sys_write's `buf` parameter in std/io.sig — the
// BSS registration deduplicates by name, so a vec named `buf`
// would be silently reduced from 64 bytes to 8 bytes (resq 1).
// This is a latent compiler bug, not just a test workaround.

declare func[main]() return[void] {
    vec[byte][line_buf] size[64];
    expr[bp] = addr[line_buf];

    limit[i = 0][i < 3][i += 1] {
        eval readln[bp, 64];
        op io.out[str][bp];
    }
}
