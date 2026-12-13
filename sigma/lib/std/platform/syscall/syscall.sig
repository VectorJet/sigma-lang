/*
 * std/platform/syscall/syscall — system calls by number (libsig platform),
 * after musl's arch/<arch>/syscall_arch.h. The convention per target:
 *
 *   amd64   rax = number, args rdi rsi rdx r10 r8 r9, `syscall`   (rcx, r11 clobbered)
 *   arm64   x8  = number, args x0..x5,               `svc #0`
 *   rv64    a7  = number, args a0..a5,               `ecall`
 *
 * and the result comes back in rax / x0 / a0: the value, or -errno in
 * [-4095, -1] (errno.sig). syscall0 .. syscall6 take the number at run time;
 * the number comes from std/platform/linux/<arch>/syscalls.sig (which differ
 * between targets), or from a table you load. When the number is known at
 * compile time prefer the named wrappers (calls.sig): the backend resolves
 * those for the target.
 *
 * One @asm body per target; the compiler picks the one for the target.
 * Everything is `isolated`, so spawned threads may use it.
 */

mode[functional];

use[std::core::errors];
use[std::platform::syscall::errno];

// the 6-argument form; fewer arguments are passed as zero
isolated func syscall6[nr: i64, a1: i64, a2: i64, a3: i64, a4: i64, a5: i64, a6: i64] return[i64] = @asm x86_64 {
    mov rax, rdi
    mov rdi, rsi
    mov rsi, rdx
    mov rdx, rcx
    mov r10, r8
    mov r8, r9
    mov r9, [rsp+8]
    syscall
};

isolated func syscall6[nr: i64, a1: i64, a2: i64, a3: i64, a4: i64, a5: i64, a6: i64] return[i64] = @asm aarch64 {
    mov x8, x0
    mov x0, x1
    mov x1, x2
    mov x2, x3
    mov x3, x4
    mov x4, x5
    mov x5, x6
    svc #0
};

isolated func syscall6[nr: i64, a1: i64, a2: i64, a3: i64, a4: i64, a5: i64, a6: i64] return[i64] = @asm riscv64 {
    mv a7, a0
    mv a0, a1
    mv a1, a2
    mv a2, a3
    mv a3, a4
    mv a4, a5
    mv a5, a6
    ecall
};

isolated func syscall0[nr: i64] return[i64] {
    return syscall6[nr, 0, 0, 0, 0, 0, 0];
}

isolated func syscall1[nr: i64, a1: i64] return[i64] {
    return syscall6[nr, a1, 0, 0, 0, 0, 0];
}

isolated func syscall2[nr: i64, a1: i64, a2: i64] return[i64] {
    return syscall6[nr, a1, a2, 0, 0, 0, 0];
}

isolated func syscall3[nr: i64, a1: i64, a2: i64, a3: i64] return[i64] {
    return syscall6[nr, a1, a2, a3, 0, 0, 0];
}

isolated func syscall4[nr: i64, a1: i64, a2: i64, a3: i64, a4: i64] return[i64] {
    return syscall6[nr, a1, a2, a3, a4, 0, 0];
}

isolated func syscall5[nr: i64, a1: i64, a2: i64, a3: i64, a4: i64, a5: i64] return[i64] {
    return syscall6[nr, a1, a2, a3, a4, a5, 0];
}

// ---- results -------------------------------------------------------------------------------------

// a raw result as a value or a CoreError (errno.sig has the exact errno)
func result[r: i64] return[i64!errors::CoreError] {
    return errors::check_syscall[r];
}

// the result with EINTR retried: for calls that restart cleanly (read, write, accept ...)
// is not done here — the caller owns the retry policy; this only classifies
isolated func interrupted[r: i64] return[bool] {
    return r == 0 - errno::EINTR;
}

isolated func would_block[r: i64] return[bool] {
    return r == 0 - errno::EAGAIN;
}
