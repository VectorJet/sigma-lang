// -----------------------------------------------------------------------------
// sigc regression: bss_register_name collision-check stack buffer.
//
// Driver-shaped file: a store with several ops + a top-level func with
// params (mirrors the sigilc bootstrap driver). The BSS pre-scan registers
// store-prefixed vars for the store, then scans the func's params, which
// runs bss_register_name's collision check over every "<store>_<var>" pair.
//
// Pins a deterministic compile-time sigc segfault (SIGSEGV):
//   1. ident_equal used to clobber r10/r11, drifting the store scan's live
//      store-name pointer into a comment banner (garbage table entries).
//   2. The collision-check name build wrote into a fixed 128-byte stack
//      buffer with NO bounds check - a long combined name overflowed it,
//      clobbering saved registers (r8 -> write_str_lex(NULL) -> SIGSEGV).
//
// The 260-char field name below forces the combined name well past 128
// bytes. Pre-fix, sigc segfaults deterministically while compiling this
// file; the suite then reports FAILED TO COMPILE. Post-fix, the build
// truncates safely at the buffer boundary and compilation succeeds.
// -----------------------------------------------------------------------------
// expect-out-raw: bss collision ok\n

use[std.io];

store[Lo] {

    field[aaa];
    field[bbb];

    // 260-char field name - combined "Lo_<name>" = 263 bytes >= 128.
    field[llllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllllll];

    declare op[twiddle(x, y, z)] = @asm {
        mov rax, 1
        syscall
    };

    declare op[bump(n)] {
        op set[aaa] = n;
    };

    declare op[set2(n)] {
        op set[bbb] = n;
    };
}

declare func[helper(argc[int], argv[ptr])] return[void] {
}

declare func[main()] return[void] {
    op io.out[str]["bss collision ok\n"];
}
