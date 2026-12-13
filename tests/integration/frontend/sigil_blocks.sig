// @sigil blocks among statements (book 25.3, 31.2): one block per
// architecture in the per-target register style (the numbered syscall
// takes its number from a const), the others skipped; a portable block
// between ordinary statements, reading a parameter with arg.
// expect-out: per-arch
// expect-out: before 9 after
// expect-exit: 3
use[std::io];
func banner[] {
    @sigil x86_64 {
        %msg = const ptr(u8) "per-arch\n"
        %len = const i64 9
        %rax = const i64 1          // SYS_write
        %rdi = const i64 1
        %rsi = %msg
        %rdx = %len
        syscall %rax, %rdi, %rsi, %rdx
    }
    @sigil aarch64 {
        %msg = const ptr(u8) "per-arch\n"
        %x8 = const i64 64          // write
        %x0 = const i64 1
        %x1 = %msg
        %x2 = const i64 9
        syscall %x8, %x0, %x1, %x2
    }
    @sigil riscv64 {
        %msg = const ptr(u8) "per-arch\n"
        %a7 = const i64 64          // write
        %a0 = const i64 1
        %a1 = %msg
        %a2 = const i64 9
        syscall %a7, %a0, %a1, %a2
    }
}
func show[n: i64] {
    io::print["before "];
    @sigil {
        %fd = const i64 1
        %d = arg n
        %c = add i64 %d, 48
        %cell = alloca i64
        store i64 %c, ptr(i64) %cell
        syscall write %fd, %cell, 1
    }
    io::print[" after\n"];
}
func main[] return[i64] {
    banner[];
    show[9];
    return 3;
}
