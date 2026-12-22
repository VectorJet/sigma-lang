/*
 * std/platform/concurrency/context — switching between stacks on one thread
 * (libsig platform): the machine part of stackful tasks, one @asm body per
 * target. It depends on the CPU only, not the OS, so it is not a backend.
 *
 * A saved context is one word: the stack pointer of a stack whose top holds
 * the callee-saved registers (and the return address). Both functions push
 * the same block, so a context saved by either is resumed by ctx_swap.
 *
 *   ctx_swap[save, to]       save the current context into *save, resume `to`
 *   ctx_start[save, top, code, env, fcode, fenv]
 *                            save the current context into *save, then on the
 *                            stack whose top is `top` call code(env), then
 *                            fcode(fenv), fenv passed both in the closure
 *                            register and as the first argument (so fcode
 *                            may be a plain function of one i64, which needs
 *                            no closure environment). fcode must never return (it switches
 *                            away for good); if it does, the task traps.
 *
 * Closures are called the way sigil calls them: no arguments, the
 * environment in the closure register (rax on amd64, x9 on arm64, t5 on rv64).
 * Callee-saved registers, after each ABI: amd64 rbx rbp r12-r15; arm64
 * x19-x30 and d8-d15; rv64 ra s0-s11 fs0-fs11; arm32 (ARMv4T, AAPCS, no
 * FPU) r4-r11 and lr, the closure register being ip (r12). On arm32 an i64
 * argument takes an even register pair (to, top in r2:r3) and arguments past
 * r3 are on the stack.
 */

mode[functional];

// unsafe: replaces the running stack; `to` must be a saved context not resumed since
internal isolated @unsafe effect[none] func ctx_swap[save: noescape rawptr, to: i64] = @asm x86_64 {
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov [rdi], rsp
    mov rsp, rsi
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
};

// unsafe: replaces the running stack; `to` must be a saved context not resumed since
internal isolated @unsafe effect[none] func ctx_swap[save: noescape rawptr, to: i64] = @asm aarch64 {
    sub sp, sp, #160
    stp x19, x20, [sp, #0]
    stp x21, x22, [sp, #16]
    stp x23, x24, [sp, #32]
    stp x25, x26, [sp, #48]
    stp x27, x28, [sp, #64]
    stp x29, x30, [sp, #80]
    stp d8, d9, [sp, #96]
    stp d10, d11, [sp, #112]
    stp d12, d13, [sp, #128]
    stp d14, d15, [sp, #144]
    mov x2, sp
    str x2, [x0]
    mov sp, x1
    ldp x19, x20, [sp, #0]
    ldp x21, x22, [sp, #16]
    ldp x23, x24, [sp, #32]
    ldp x25, x26, [sp, #48]
    ldp x27, x28, [sp, #64]
    ldp x29, x30, [sp, #80]
    ldp d8, d9, [sp, #96]
    ldp d10, d11, [sp, #112]
    ldp d12, d13, [sp, #128]
    ldp d14, d15, [sp, #144]
    add sp, sp, #160
};

// unsafe: replaces the running stack; `to` must be a saved context not resumed since
internal isolated @unsafe effect[none] func ctx_swap[save: noescape rawptr, to: i64] = @asm riscv64 {
    addi sp, sp, -208
    sd ra, 0(sp)
    sd s0, 8(sp)
    sd s1, 16(sp)
    sd s2, 24(sp)
    sd s3, 32(sp)
    sd s4, 40(sp)
    sd s5, 48(sp)
    sd s6, 56(sp)
    sd s7, 64(sp)
    sd s8, 72(sp)
    sd s9, 80(sp)
    sd s10, 88(sp)
    sd s11, 96(sp)
    fsd fs0, 104(sp)
    fsd fs1, 112(sp)
    fsd fs2, 120(sp)
    fsd fs3, 128(sp)
    fsd fs4, 136(sp)
    fsd fs5, 144(sp)
    fsd fs6, 152(sp)
    fsd fs7, 160(sp)
    fsd fs8, 168(sp)
    fsd fs9, 176(sp)
    fsd fs10, 184(sp)
    fsd fs11, 192(sp)
    sd sp, 0(a0)
    mv sp, a1
    ld ra, 0(sp)
    ld s0, 8(sp)
    ld s1, 16(sp)
    ld s2, 24(sp)
    ld s3, 32(sp)
    ld s4, 40(sp)
    ld s5, 48(sp)
    ld s6, 56(sp)
    ld s7, 64(sp)
    ld s8, 72(sp)
    ld s9, 80(sp)
    ld s10, 88(sp)
    ld s11, 96(sp)
    fld fs0, 104(sp)
    fld fs1, 112(sp)
    fld fs2, 120(sp)
    fld fs3, 128(sp)
    fld fs4, 136(sp)
    fld fs5, 144(sp)
    fld fs6, 152(sp)
    fld fs7, 160(sp)
    fld fs8, 168(sp)
    fld fs9, 176(sp)
    fld fs10, 184(sp)
    fld fs11, 192(sp)
    addi sp, sp, 208
};

// unsafe: runs raw code on a caller-owned stack that must outlive the task
internal isolated @unsafe effect[none] func ctx_start[
    save: noescape rawptr,
    top: i64,
    code: rawptr,
    env: rawptr,
    fcode: rawptr,
    fenv: rawptr,
] = @asm x86_64 {
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov [rdi], rsp
    mov rsp, rsi
    sub rsp, 16
    mov [rsp], r8           // the finisher, kept across the task
    mov [rsp+8], r9
    xor ebp, ebp            // the bottom of the task's frame chain
    mov rax, rcx
    call rdx
    mov rcx, [rsp]
    mov rax, [rsp+8]
    mov rdi, rax            // fenv also as the first argument
    call rcx
    ud2
};

// unsafe: runs raw code on a caller-owned stack that must outlive the task
internal isolated @unsafe effect[none] func ctx_start[
    save: noescape rawptr,
    top: i64,
    code: rawptr,
    env: rawptr,
    fcode: rawptr,
    fenv: rawptr,
] = @asm aarch64 {
    sub sp, sp, #160
    stp x19, x20, [sp, #0]
    stp x21, x22, [sp, #16]
    stp x23, x24, [sp, #32]
    stp x25, x26, [sp, #48]
    stp x27, x28, [sp, #64]
    stp x29, x30, [sp, #80]
    stp d8, d9, [sp, #96]
    stp d10, d11, [sp, #112]
    stp d12, d13, [sp, #128]
    stp d14, d15, [sp, #144]
    mov x6, sp
    str x6, [x0]
    mov sp, x1
    stp x4, x5, [sp, #-16]!  // the finisher, kept across the task
    mov x29, xzr            // the bottom of the task's frame chain
    mov x30, xzr
    mov x9, x3
    blr x2
    ldp x10, x9, [sp]
    mov x0, x9              // fenv also as the first argument
    blr x10
    brk #0
};

// unsafe: runs raw code on a caller-owned stack that must outlive the task
internal isolated @unsafe effect[none] func ctx_start[
    save: noescape rawptr,
    top: i64,
    code: rawptr,
    env: rawptr,
    fcode: rawptr,
    fenv: rawptr,
] = @asm riscv64 {
    addi sp, sp, -208
    sd ra, 0(sp)
    sd s0, 8(sp)
    sd s1, 16(sp)
    sd s2, 24(sp)
    sd s3, 32(sp)
    sd s4, 40(sp)
    sd s5, 48(sp)
    sd s6, 56(sp)
    sd s7, 64(sp)
    sd s8, 72(sp)
    sd s9, 80(sp)
    sd s10, 88(sp)
    sd s11, 96(sp)
    fsd fs0, 104(sp)
    fsd fs1, 112(sp)
    fsd fs2, 120(sp)
    fsd fs3, 128(sp)
    fsd fs4, 136(sp)
    fsd fs5, 144(sp)
    fsd fs6, 152(sp)
    fsd fs7, 160(sp)
    fsd fs8, 168(sp)
    fsd fs9, 176(sp)
    fsd fs10, 184(sp)
    fsd fs11, 192(sp)
    sd sp, 0(a0)
    mv sp, a1
    addi sp, sp, -16
    sd a4, 0(sp)            // the finisher, kept across the task
    sd a5, 8(sp)
    li s0, 0                // the bottom of the task's frame chain
    li ra, 0
    mv t5, a3
    jalr a2
    ld t0, 0(sp)
    ld t5, 8(sp)
    mv a0, t5               // fenv also as the first argument
    jalr t0
    ebreak
};

// call code(env) on the running stack, as sigil calls a closure (a tail jump:
// the closure returns straight to ctx_call's caller)
// unsafe: runs raw code; the caller vouches for its effects
internal isolated @unsafe effect[none] func ctx_call[code: rawptr, env: rawptr] = @asm x86_64 {
    mov rax, rsi
    jmp rdi
};

// unsafe: runs raw code; the caller vouches for its effects
internal isolated @unsafe effect[none] func ctx_call[code: rawptr, env: rawptr] = @asm aarch64 {
    mov x9, x1
    br x0
};

// unsafe: runs raw code; the caller vouches for its effects
internal isolated @unsafe effect[none] func ctx_call[code: rawptr, env: rawptr] = @asm riscv64 {
    mv t5, a1
    jr a0
};

// ---- arm32 (ARMv4T, ARM state: the GBA) ------------------------------------------------------------

// unsafe: replaces the running stack; `to` must be a saved context not resumed since
internal isolated @unsafe effect[none] func ctx_swap[save: noescape rawptr, to: i64] = @asm arm32 {
    push {r4, r5, r6, r7, r8, r9, r10, r11, lr}
    sub sp, sp, #4          // 40 bytes: the stack stays 8-byte aligned
    str sp, [r0]
    mov sp, r2
    add sp, sp, #4
    pop {r4, r5, r6, r7, r8, r9, r10, r11, lr}
};

// unsafe: runs raw code on a caller-owned stack that must outlive the task
internal isolated @unsafe effect[none] func ctx_start[
    save: noescape rawptr,
    top: i64,
    code: rawptr,
    env: rawptr,
    fcode: rawptr,
    fenv: rawptr,
] = @asm arm32 {
    ldr r1, [sp, #0]        // code, env, fcode, fenv arrive on the stack
    ldr ip, [sp, #4]
    ldr r3, [sp, #8]
    push {r4, r5, r6, r7, r8, r9, r10, r11, lr}
    ldr r4, [sp, #48]       // fenv (36 bytes pushed above the arguments)
    sub sp, sp, #4
    str sp, [r0]
    bic r2, r2, #7          // the task's stack, 8-byte aligned
    mov sp, r2
    sub sp, sp, #8
    str r3, [sp, #0]        // the finisher, kept across the task
    str r4, [sp, #4]
    mov fp, #0              // the bottom of the task's frame chain
    mov lr, pc
    bx r1
    ldr r1, [sp, #0]
    ldr ip, [sp, #4]
    mov r0, ip              // fenv also as the first argument
    mov lr, pc
    bx r1
    udf #0
};

// unsafe: runs raw code; the caller vouches for its effects
internal isolated @unsafe effect[none] func ctx_call[code: rawptr, env: rawptr] = @asm arm32 {
    mov ip, r1
    bx r0
};
