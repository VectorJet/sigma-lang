declare op[sys_write()] = @asm {
    ; rdi = fd, rsi = buf, rdx = len
    mov rax, 1
    syscall
};

declare op[sys_read()] = @asm {
    ; rdi = fd, rsi = buf, rdx = len
    mov rax, 0
    syscall
};

declare op[print()] = @asm {
    ; We expect integer in rdi
    ; Need to convert to string and sys_write
    ; Wait, we can implement itoa natively in assembly inside print, or write itoa in Sigma!
    
    ; write_int(rdi = number)
    push rax
    push rbx
    push rcx
    push rdx
    push rdi
    push rsi
    
    mov rax, rdi
    mov rcx, 0
    mov rbx, 10
    
    cmp rax, 0
    jge .wi_loop
    neg rax
    
    push rax
    push rcx
    mov rax, 1
    mov rdi, 1
    sub rsp, 8
    mov byte [rsp], '-'
    mov rsi, rsp
    mov rdx, 1
    syscall
    add rsp, 8
    pop rcx
    pop rax
    
.wi_loop:
    xor rdx, rdx
    div rbx
    push rdx
    inc rcx
    cmp rax, 0
    jne .wi_loop
    
.wi_print_loop:
    pop rax
    add rax, '0'
    push rcx
    
    sub rsp, 8
    mov byte [rsp], al
    mov rax, 1
    mov rdi, 1
    mov rsi, rsp
    mov rdx, 1
    syscall
    add rsp, 8
    
    pop rcx
    dec rcx
    jnz .wi_print_loop
    
    pop rsi
    pop rdi
    pop rdx
    pop rcx
    pop rbx
    pop rax
};

declare op[println()] = @asm {
    ; rdi contains integer
    ; First call print
    call print
    
    ; Then print newline
    push rax
    push rdi
    push rsi
    push rdx
    
    mov rax, 1
    mov rdi, 1
    sub rsp, 8
    mov byte [rsp], 10
    mov rsi, rsp
    mov rdx, 1
    syscall
    add rsp, 8
    
    pop rdx
    pop rsi
    pop rdi
    pop rax
};
declare func[main()] return[void] {
    expr[x] = 42;
    eval println[x];
    
    limit[i = 0][i < 5][i += 1] {
        expr[x] = x + 10;
        eval println[x];
    }
}
