// Braces inside an @asm body's comments do not end it (book 28.7).
// expect-exit: 7
isolated func seven[] return[i64] = @asm x86_64 {
    mov rax, 7      // } a brace in a comment
    /* { and another */
};
isolated func seven[] return[i64] = @asm aarch64 {
    movz x0, #7     // } a brace in a comment
    /* { and another */
};
isolated func seven[] return[i64] = @asm riscv64 {
    li a0, 7        // } a brace in a comment
    /* { and another */
};
func main[] return[i64] {
    return seven[];
}
