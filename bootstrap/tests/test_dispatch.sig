// test_dispatch.sig — verifies the store dispatch mechanism
// store[test] defines op[greet] which writes its integer arg as a byte to stdout
//
// Expected output (if dispatch works): "A\n"
// If dispatch fails (silent no-op): no output

use[test];

store[test] {
    declare op[greet(ch)] = @asm {
        sub rsp, 8
        mov byte [rsp], dil
        mov rax, 1
        mov rdi, 1
        mov rsi, rsp
        mov rdx, 1
        syscall
        add rsp, 8
        ret
    };
}

declare func[main] {
    op test.greet[65];   // prints 'A'
    op test.greet[10];   // prints newline
}
