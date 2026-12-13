// test_store_dispatch_no_params.sig — verifies store dispatch with a no-parameter @asm op
// NO_BUNDLE: defines sys_write, conflicts with std/io.sig
// store[pong] defines op[ping()] with no params that writes "pong\n" to stdout.
// Expected output: "pong\n"
// expect-out-raw: pong\n

use[pong];

store[pong] {
    declare op[sys_write(fd, buf, len)] = @asm {
        mov rax, 1
        syscall
    };

    // No-parameter @asm op: writes fixed string "pong\n"
    declare op[ping()] = @asm {
        sub rsp, 16
        mov dword [rsp], 'pong'
        mov byte [rsp+4], 10
        mov rax, 1
        mov rdi, 1
        lea rsi, [rsp]
        mov rdx, 5
        syscall
        add rsp, 16
    };
}

declare func[main] {
    op pong.ping[];   // no args
}
