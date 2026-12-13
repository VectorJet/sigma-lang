// A raw @asm op body on AArch64 (book 15.8): x0 holds self.
// targets: arm64
// expect-out: raw asm write
// expect-exit: 14
store sys_raw {
    op write[self: sys_raw, fd: i64, buf: noescape ptr[u8], len: i64] return[i64] = @asm aarch64 {
        mov x8, #64     // write
        mov x0, x1      // fd
        mov x1, x2      // buf
        mov x2, x3      // len
        svc #0
    };
}
func main[] return[i64] {
    expr s = "raw asm write\n";
    expr n = sys_raw.write[1, s.data, s.len as i64];
    return n;
}
