// test_dispatch_block.sig — verifies store dispatch with pure-Sigma block body
// NO_BUNDLE: defines sys_write, conflicts with std/io.sig
// store[testops] defines op[emit_char(ch)] with a pure Sigma block body (no @asm).
// sys_write is provided inline as an @asm op within the same store.
//
// Expected output: "B\n"

use[testops];

store[testops] {
    declare op[sys_write(fd, buf, len)] = @asm {
        // rdi = fd, rsi = buf, rdx = len
        mov rax, 1
        syscall
    };

    declare op[emit_char(ch)] {
        expr[buf_ptr] = addr[ch];
        eval sys_write[1, buf_ptr, 1];
    };
}

declare func[main] {
    op testops.emit_char[66];  // prints 'B'
    op testops.emit_char[10];  // prints newline
}
