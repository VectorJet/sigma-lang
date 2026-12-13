// A raw @asm op body (book 15.8): the target's assembly; self arrives in
// the first argument register, so the syscall arguments move down a slot.
// targets: amd64
// expect-out: raw asm write
// expect-exit: 14
store sys_raw {
    op write[self: sys_raw, fd: i64, buf: noescape ptr[u8], len: i64] return[i64] = @asm x86_64 {
        mov rax, 1      // SYS_write
        mov rdi, rsi    // fd   (rdi held self)
        mov rsi, rdx    // buf
        mov rdx, rcx    // len
        syscall         // result in rax
    };
}
func main[] return[i64] {
    expr s = "raw asm write\n";
    expr n = sys_raw.write[1, s.data, s.len as i64];
    return n;
}
