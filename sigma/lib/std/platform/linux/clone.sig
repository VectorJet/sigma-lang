/*
 * std/platform/linux/clone — starting a thread (libsig platform), one @asm
 * body per target, after musl's src/thread/<arch>/clone.s. The child must
 * switch to its new stack before it runs any compiled code, so this cannot be
 * written in the language: clone_start does the system call, and in the child
 * pops the code and environment words it left on the new stack, calls the
 * closure with its environment in sigil's closure register (rax on amd64,
 * x9 on arm64, t5 on rv64), then exits the thread (not the process).
 *
 * flags are the CLONE_* bits (THREAD_FLAGS below), stack the top of the new
 * stack, tid the address of the thread-id word the kernel fills in at the
 * start and clears (waking futex waiters) at exit, tls the new thread's
 * thread pointer (used with CLONE_SETTLS). std/sync/thread is the
 * user-facing spawn / join.
 */

mode[functional];

// CLONE_VM | FS | FILES | SIGHAND | THREAD | SYSVSEM | PARENT_SETTID | CHILD_CLEARTID
const THREAD_FLAGS: i64 = 3477248;
// with a thread pointer for the new thread's thread-local storage
const SETTLS: i64 = 524288;

// clone onto `stack`; the child calls code(env) and exits, the parent gets the
// new thread's id (or -errno)
isolated effect[thread] func clone_start[
    flags: i64,
    stack: noescape rawptr,
    tid: noescape rawptr,
    tls: i64,
    code: noescape rawptr,
    env: noescape rawptr,
] return[i64] = @asm x86_64 {
    sub rsi, 16
    mov [rsi], r8           // code and env, popped by the child
    mov [rsi+8], r9
    mov r10, rdx            // ctid: the same word, clone's fourth argument
    mov r8, rcx             // tls: clone's fifth
    mov eax, 56             // clone
    syscall
    test rax, rax
    jnz 1f
    pop rcx
    pop rax                 // the closure environment register
    and rsp, -16
    call rcx
    mov eax, 60             // exit (this thread only)
    xor edi, edi
    syscall
1:
};

isolated effect[thread] func clone_start[
    flags: i64,
    stack: noescape rawptr,
    tid: noescape rawptr,
    tls: i64,
    code: noescape rawptr,
    env: noescape rawptr,
] return[i64] = @asm aarch64 {
    sub x1, x1, #16
    stp x4, x5, [x1]        // code and env, loaded by the child
    mov x4, x2              // ctid: the same word, clone's fifth argument here
                            // tls is already x3
    mov x8, #220            // clone
    svc #0
    cbnz x0, 1f
    ldp x10, x9, [sp]       // x9: the closure environment register
    add sp, sp, #16
    blr x10
    mov x8, #93             // exit (this thread only)
    mov x0, xzr
    svc #0
1:
};

isolated effect[thread] func clone_start[
    flags: i64,
    stack: noescape rawptr,
    tid: noescape rawptr,
    tls: i64,
    code: noescape rawptr,
    env: noescape rawptr,
] return[i64] = @asm riscv64 {
    addi a1, a1, -16
    sd a4, 0(a1)            // code and env, loaded by the child
    sd a5, 8(a1)
    mv a4, a2               // ctid: the same word, clone's fifth argument here
                            // tls is already a3
    li a7, 220              // clone
    ecall
    bnez a0, 1f
    ld t0, 0(sp)
    ld t5, 8(sp)            // t5: the closure environment register
    addi sp, sp, 16
    jalr t0
    li a7, 93               // exit (this thread only)
    li a0, 0
    ecall
1:
};

// every other target (arm32 / GBA): no Linux threads
isolated effect[thread] func clone_start[
    flags: i64,
    stack: noescape rawptr,
    tid: noescape rawptr,
    tls: i64,
    code: noescape rawptr,
    env: noescape rawptr,
] return[i64] {
    return 0 - 38; // ENOSYS
}
