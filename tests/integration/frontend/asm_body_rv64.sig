// A raw @asm op body on RISC-V (book 15.8): a0 holds self.
// targets: rv64
// expect-out: raw asm write
// expect-exit: 14
store sys_raw {
    op write[self: sys_raw, fd: i64, buf: noescape ptr[u8], len: i64] return[i64] = @asm riscv64 {
        li a7, 64       // write
        mv a0, a1       // fd
        mv a1, a2       // buf
        mv a2, a3       // len
        ecall
    };
}
func main[] return[i64] {
    expr s = "raw asm write\n";
    expr n = sys_raw.write[1, s.data, s.len as i64];
    return n;
}
