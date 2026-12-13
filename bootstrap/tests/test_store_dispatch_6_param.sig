// test_store_dispatch_6_param.sig — verifies store dispatch with 6 parameters
// Tests the maximum register count (rdi, rsi, rdx, rcx, r8, r9) for @asm ops.
// NO_BUNDLE: defines sys_write, conflicts with std/io.sig
// Expected output: "ABCDE\n"
// expect-out-raw: ABCDE\n

use[maxp];

store[maxp] {
    declare op[writehex(a, b, c, d, e, f)] = @asm {
        mov rdi, 1
        lea rsi, [var_maxp_a]
        mov rdx, 1
        mov rax, 1
        syscall
        mov rdi, 1
        lea rsi, [var_maxp_b]
        mov rdx, 1
        mov rax, 1
        syscall
        mov rdi, 1
        lea rsi, [var_maxp_c]
        mov rdx, 1
        mov rax, 1
        syscall
        mov rdi, 1
        lea rsi, [var_maxp_d]
        mov rdx, 1
        mov rax, 1
        syscall
        mov rdi, 1
        lea rsi, [var_maxp_e]
        mov rdx, 1
        mov rax, 1
        syscall
        mov rdi, 1
        lea rsi, [var_maxp_f]
        mov rdx, 1
        mov rax, 1
        syscall
        ret
    };
}

declare func[main] {
    // 6 args: 'A'(65) in rdi, 'B'(66) in rsi, 'C'(67) in rdx,
    //         'D'(68) in rcx, 'E'(69) in r8, newline(10) in r9
    op maxp.writehex[65, 66, 67, 68, 69, 10];   // 'ABCDE\n'
}
