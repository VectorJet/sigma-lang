// test_store_dispatch_5_param.sig — verifies store dispatch with 3, 4, and 5 parameters
// Tests @asm ops (register-to-BSS spilling) and pure-Sigma block ops (stack prologue).
// NO_BUNDLE: defines sys_write, conflicts with std/io.sig
// Expected output: "ABCDEFGHIJK\nLMNOPQ\n"
// expect-out-raw: ABCDEFGHIJK\nLMNOPQ\n

use[fives];

store[fives] {
    // ─── Low-level syscall helper ───────────────────────────────────────
    declare op[sys_write(fd, buf, len)] = @asm {
        mov rax, 1
        syscall
        ret
    };

    // ─── @asm ops (register-to-BSS spilling) ───────────────────────────
    // Each param is stored in var_fives_<name> by the codegen prologue.

    declare op[write3_asm(a, b, c)] = @asm {
        mov rdi, 1
        lea rsi, [var_fives_a]
        mov rdx, 1
        mov rax, 1
        syscall
        mov rdi, 1
        lea rsi, [var_fives_b]
        mov rdx, 1
        mov rax, 1
        syscall
        mov rdi, 1
        lea rsi, [var_fives_c]
        mov rdx, 1
        mov rax, 1
        syscall
        ret
    };

    declare op[write4_asm(a, b, c, d)] = @asm {
        mov rdi, 1
        lea rsi, [var_fives_a]
        mov rdx, 1
        mov rax, 1
        syscall
        mov rdi, 1
        lea rsi, [var_fives_b]
        mov rdx, 1
        mov rax, 1
        syscall
        mov rdi, 1
        lea rsi, [var_fives_c]
        mov rdx, 1
        mov rax, 1
        syscall
        mov rdi, 1
        lea rsi, [var_fives_d]
        mov rdx, 1
        mov rax, 1
        syscall
        ret
    };

    declare op[write5_asm(a, b, c, d, e)] = @asm {
        mov rdi, 1
        lea rsi, [var_fives_a]
        mov rdx, 1
        mov rax, 1
        syscall
        mov rdi, 1
        lea rsi, [var_fives_b]
        mov rdx, 1
        mov rax, 1
        syscall
        mov rdi, 1
        lea rsi, [var_fives_c]
        mov rdx, 1
        mov rax, 1
        syscall
        mov rdi, 1
        lea rsi, [var_fives_d]
        mov rdx, 1
        mov rax, 1
        syscall
        mov rdi, 1
        lea rsi, [var_fives_e]
        mov rdx, 1
        mov rax, 1
        syscall
        ret
    };

    // ─── Pure-Sigma block ops (stack prologue spilling) ────────────────
    // Params are spilled to stack-local slots by emit_stack_prologue.
    // The block body references params by name — resolved via local_sym_table.

    declare op[write3_sigma(a, b, c)] {
        expr[bp_a] = addr[a];
        eval sys_write[1, bp_a, 1];
        expr[bp_b] = addr[b];
        eval sys_write[1, bp_b, 1];
        expr[bp_c] = addr[c];
        eval sys_write[1, bp_c, 1];
    };

    declare op[write4_sigma(a, b, c, d)] {
        expr[bp_a] = addr[a];
        eval sys_write[1, bp_a, 1];
        expr[bp_b] = addr[b];
        eval sys_write[1, bp_b, 1];
        expr[bp_c] = addr[c];
        eval sys_write[1, bp_c, 1];
        expr[bp_d] = addr[d];
        eval sys_write[1, bp_d, 1];
    };
}

declare func[main] {
    // ─── @asm ops ──────────────────────────────────────────────────────
    op fives.write3_asm[65, 66, 67];       // 'ABC'
    op fives.write4_asm[68, 69, 70, 71];   // 'DEFG'
    op fives.write5_asm[72, 73, 74, 75, 10]; // 'HIJK\n'

    // ─── Pure-Sigma block ops ──────────────────────────────────────────
    op fives.write3_sigma[76, 77, 78];     // 'LMN'
    op fives.write4_sigma[79, 80, 81, 10]; // 'OPQ\n'
}
