// stdin: Hello via store dispatch!\n
// expect-out-raw: Hello via store dispatch!

use[std.io];

// Test that io.out[str] with a non-string-literal argument
// correctly uses the store dispatch path (io_out op),
// which calls strlen + sys_write.
//
// This is distinct from the intrinsic path used for string
// literals like io.out[str]["hello"]. The store dispatch
// evaluates the variable argument, passes it in rdi, and
// calls the io_out label (strlen + sys_write).
//
// Uses `msg_buf` (not `buf`) to avoid BSS name collision
// with sys_read/sys_write's `buf` parameter.

declare func[main]() return[void] {
    vec[byte][msg_buf] size[32];
    expr[bp] = addr[msg_buf];
    eval readln[bp, 32];
    op io.out[str][bp];
}
