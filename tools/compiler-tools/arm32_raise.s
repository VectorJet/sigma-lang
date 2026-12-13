// tools/compiler-tools/arm32_raise.s
// Test-only weak fallback for Linux cross-libgcc's __aeabi_ldiv0 reference.
// The ARM32 fixtures never divide by zero; normal CI prefers arm-none-eabi
// libgcc, which does not need this symbol.

.syntax unified
.arm
.text
.align 2
.weak raise
.type raise, %function
raise:
    mov r0, #0
    bx lr
.size raise, .-raise

.section .note.GNU-stack,"",%progbits
