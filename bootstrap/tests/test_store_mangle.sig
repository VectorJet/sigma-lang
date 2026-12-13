// Tests store-scope-aware name mangling for pure-Sigma store ops.
// Pure-Sigma ops inside stores should prefix all variable names
// (params, local expr bindings) with the store name to prevent
// collision with top-level user variables.
// expect-halt
// expect-out-raw: Hi\n

use[m];

store[m] {
    declare op[putchar(c)] = @asm {
        mov rdi, 1
        lea rsi, [var_m_c]
        mov rdx, 1
        mov rax, 1
        syscall
        ret
    };

    // Pure-Sigma block op: params c1,c2 get store-prefixed to var_m_c1,var_m_c2
    // Local buf gets store-prefixed to var_m_buf — no collision with user's buf
    declare op[emit_two(c1, c2)] {
        // buf gets the VALUE of c1 (stored in var_m_c1 by prologue)
        expr[buf] = c1;
        op m.putchar[buf];
        expr[buf] = c2;
        op m.putchar[buf];
    };
}

declare func[main] {
    // Top-level vars with same names as store params — no collision
    // because store uses var_m_c1, var_m_c2, var_m_buf
    // while top-level uses var_c1, var_c2, var_buf
    expr[c1] = 72;   // 'H'
    expr[c2] = 105;  // 'i'
    op m.emit_two[c1, c2];

    expr[c1] = 10;   // newline
    op m.putchar[c1];
    halt;
}
