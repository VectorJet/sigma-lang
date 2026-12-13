/*
 * std/platform/linux/arch — the machine-dependent primitives of a Linux
 * target (libsig platform), one @asm body per architecture, after musl's
 * arch/<arch>/pthread_arch.h, src/setjmp/<arch>/ and src/signal/<arch>/.
 *
 *   thread pointer   x86-64 %fs base (arch_prctl), arm64 tpidr_el0, rv64 tp
 *   context          the callee-saved registers, stack pointer and return
 *                    address (setjmp/longjmp)
 *   sigreturn        the stub a signal handler returns through
 *
 * The compiler picks the body for the target being built. All isolated.
 */

mode[functional];

// ---- thread pointer ------------------------------------------------------------------------------

// the thread pointer register's value (0 until something sets it)
isolated func tp_get[] return[i64] = @asm x86_64 {
    push 0
    mov edi, 0x1003         // ARCH_GET_FS
    mov rsi, rsp
    mov eax, 158            // arch_prctl
    syscall
    pop rax
};

isolated func tp_get[] return[i64] = @asm aarch64 {
    mrs x0, tpidr_el0
};

isolated func tp_get[] return[i64] = @asm riscv64 {
    mv a0, tp
};

// set it; 0 on success (x86-64: -errno if the kernel refuses)
isolated func tp_set[v: i64] return[i64] = @asm x86_64 {
    mov rsi, rdi
    mov edi, 0x1002         // ARCH_SET_FS
    mov eax, 158            // arch_prctl
    syscall
};

isolated func tp_set[v: i64] return[i64] = @asm aarch64 {
    msr tpidr_el0, x0
    mov x0, #0
};

isolated func tp_set[v: i64] return[i64] = @asm riscv64 {
    mv tp, a0
    li a0, 0
};

/*
 * ---- context save / restore ------------------------------------------------------------------------
 * The buffer is JMPBUF_WORDS 64-bit words (select::JMPBUF_WORDS[]: 8 on
 * amd64, 22 on arm64, 26 on rv64). context_save returns 0 the first time and
 * the value passed to context_restore (never 0) when control comes back.
 * Like C's setjmp: the function that called context_save must still be
 * active when context_restore runs, and locals it changed after the save
 * that live in registers are unspecified.
 */

isolated func context_save[buf: i64] return[i64] = @asm x86_64 {
    mov [rdi], rbx
    mov [rdi+8], rbp
    mov [rdi+16], r12
    mov [rdi+24], r13
    mov [rdi+32], r14
    mov [rdi+40], r15
    lea rdx, [rsp+8]        // our rsp without the return address
    mov [rdi+48], rdx
    mov rdx, [rsp]          // the return address, our new rip
    mov [rdi+56], rdx
    xor eax, eax
};

isolated func context_save[buf: i64] return[i64] = @asm aarch64 {
    stp x19, x20, [x0, #0]
    stp x21, x22, [x0, #16]
    stp x23, x24, [x0, #32]
    stp x25, x26, [x0, #48]
    stp x27, x28, [x0, #64]
    stp x29, x30, [x0, #80]
    mov x2, sp
    str x2, [x0, #104]
    stp d8, d9, [x0, #112]
    stp d10, d11, [x0, #128]
    stp d12, d13, [x0, #144]
    stp d14, d15, [x0, #160]
    mov x0, #0
};

isolated func context_save[buf: i64] return[i64] = @asm riscv64 {
    sd s0, 0(a0)
    sd s1, 8(a0)
    sd s2, 16(a0)
    sd s3, 24(a0)
    sd s4, 32(a0)
    sd s5, 40(a0)
    sd s6, 48(a0)
    sd s7, 56(a0)
    sd s8, 64(a0)
    sd s9, 72(a0)
    sd s10, 80(a0)
    sd s11, 88(a0)
    sd sp, 96(a0)
    sd ra, 104(a0)
    fsd fs0, 112(a0)
    fsd fs1, 120(a0)
    fsd fs2, 128(a0)
    fsd fs3, 136(a0)
    fsd fs4, 144(a0)
    fsd fs5, 152(a0)
    fsd fs6, 160(a0)
    fsd fs7, 168(a0)
    fsd fs8, 176(a0)
    fsd fs9, 184(a0)
    fsd fs10, 192(a0)
    fsd fs11, 200(a0)
    li a0, 0
};

// resume at the matching context_save, which then returns val (1 if val is 0)
isolated func context_restore[buf: i64, val: i64] = @asm x86_64 {
    xor eax, eax
    cmp esi, 1              // CF = val ? 0 : 1
    adc eax, esi            // eax = val + !val
    mov rbx, [rdi]
    mov rbp, [rdi+8]
    mov r12, [rdi+16]
    mov r13, [rdi+24]
    mov r14, [rdi+32]
    mov r15, [rdi+40]
    mov rsp, [rdi+48]
    jmp [rdi+56]
};

isolated func context_restore[buf: i64, val: i64] = @asm aarch64 {
    ldp x19, x20, [x0, #0]
    ldp x21, x22, [x0, #16]
    ldp x23, x24, [x0, #32]
    ldp x25, x26, [x0, #48]
    ldp x27, x28, [x0, #64]
    ldp x29, x30, [x0, #80]
    ldr x2, [x0, #104]
    mov sp, x2
    ldp d8, d9, [x0, #112]
    ldp d10, d11, [x0, #128]
    ldp d12, d13, [x0, #144]
    ldp d14, d15, [x0, #160]
    cmp w1, 0
    csinc w0, w1, wzr, ne
    br x30
};

isolated func context_restore[buf: i64, val: i64] = @asm riscv64 {
    ld s0, 0(a0)
    ld s1, 8(a0)
    ld s2, 16(a0)
    ld s3, 24(a0)
    ld s4, 32(a0)
    ld s5, 40(a0)
    ld s6, 48(a0)
    ld s7, 56(a0)
    ld s8, 64(a0)
    ld s9, 72(a0)
    ld s10, 80(a0)
    ld s11, 88(a0)
    ld sp, 96(a0)
    ld ra, 104(a0)
    fld fs0, 112(a0)
    fld fs1, 120(a0)
    fld fs2, 128(a0)
    fld fs3, 136(a0)
    fld fs4, 144(a0)
    fld fs5, 152(a0)
    fld fs6, 160(a0)
    fld fs7, 168(a0)
    fld fs8, 176(a0)
    fld fs9, 184(a0)
    fld fs10, 192(a0)
    fld fs11, 200(a0)
    seqz a0, a1
    add a0, a0, a1
    ret
};

// ---- signal return ------------------------------------------------------------------------------------------

/*
 * Where a handler returns to when the kernel needs a user-space restorer
 * (SA_RESTORER; amd64 and arm64): it issues rt_sigreturn. rv64 has none (the
 * kernel supplies one), so the body just returns. Its address is
 * bitcast[sigreturn_stub, i64].
 */
isolated func sigreturn_stub[] = @asm x86_64 {
    mov eax, 15             // rt_sigreturn
    syscall
};

isolated func sigreturn_stub[] = @asm aarch64 {
    mov x8, #139            // rt_sigreturn
    svc #0
};

isolated func sigreturn_stub[] = @asm riscv64 {
    li a7, 139              // rt_sigreturn (unused on rv64: the vdso trampoline returns)
    ecall
};

// ---- instruction cache ---------------------------------------------------------------------------------------

/*
 * Make the len bytes at start, just written as code, visible to instruction
 * fetch (what a JIT calls before running what it generated). amd64's caches
 * are coherent: nothing to do. arm64 cleans the data cache and invalidates
 * the instruction cache line by line (sizes from CTR_EL0). rv64 asks the
 * kernel (riscv_flush_icache, a hart-wide fence.i).
 */
isolated func flush_icache[start: i64, len: i64] = @asm x86_64 {
    nop
};

isolated func flush_icache[start: i64, len: i64] = @asm aarch64 {
    add x1, x0, x1
    mrs x2, ctr_el0
    and x3, x2, #15
    mov x4, #4
    lsl x3, x4, x3
    ubfx x2, x2, #16, #4
    lsl x2, x4, x2
    sub x5, x2, #1
    bic x6, x0, x5
1:
    dc cvau, x6
    add x6, x6, x2
    cmp x6, x1
    b.lo 1b
    dsb ish
    sub x5, x3, #1
    bic x6, x0, x5
2:
    ic ivau, x6
    add x6, x6, x3
    cmp x6, x1
    b.lo 2b
    dsb ish
    isb
};

isolated func flush_icache[start: i64, len: i64] = @asm riscv64 {
    add a1, a0, a1
    li a2, 0
    li a7, 259              // riscv_flush_icache(start, end, flags)
    ecall
};

// ---- spin hint and cache line -----------------------------------------------------------------------------------

// tell the CPU this is a spin-wait loop (pause / yield / the Zihintpause hint)
isolated func cpu_relax[] = @asm x86_64 {
    pause
};

isolated func cpu_relax[] = @asm aarch64 {
    yield
};

isolated func cpu_relax[] = @asm riscv64 {
    .word 0x0100000f        // pause (fence w,0): a plain nop where Zihintpause is absent
};
