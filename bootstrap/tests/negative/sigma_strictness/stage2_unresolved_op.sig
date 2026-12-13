use[pong];

store[pong] {
    declare op[ping()] = @asm {
        mov rax, 60
        mov rdi, 0
        syscall
    };
}

declare func[main] {
    op pong.missing[];
}
