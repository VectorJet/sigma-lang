// stdin: read this line please\n
// expect-out-raw: 42\n1234567890123456789\nread this line please

use[std.io];

// Test reentrancy of print/println's stack-local itoa buffer when
// interleaved with readln calls.
//
// The test:
//   1. println(42)          — allocates 64 bytes of stack, writes "42\0" into [rbp-3..rbp-1], writes to stdout
//   2. readln(bp, 64)       — reads a line into input_buf vec (no stack allocation, uses caller's BSS buffer)
//   3. println(1234567890123456789)  — re-allocates 64 bytes of stack (same rsp as step 1 after clean frame teardown),
//                                     writes 19 digits into [rbp-20..rbp-1], writes to stdout
//   4. io.out[str][bp]      — prints the readln buffer via store dispatch path
//
// If readln or the call/ret mechanism corrupted the stack frame
// (rbp, rsp, or the stack region between calls), the second println
// would produce garbled output or crash.
//
// Uses input_buf (not buf) to avoid BSS name collision with store op parameters.

declare func[main]() return[void] {
    vec[byte][input_buf] size[64];
    expr[bp] = addr[input_buf];

    eval println[42];
    eval readln[bp, 64];
    eval println[1234567890123456789];
    op io.out[str][bp];
}
