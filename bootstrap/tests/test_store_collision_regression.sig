// Regression test: top-level variable named 'm_val' must not collide
// with store[m]'s prefixed var 'val' (which becomes var_m_val in BSS).
// Without cross-table dedup in .bss_register_name, the top-level
// expr[m_val] would emit a second var_m_val resq 1, causing NASM error:
//   "label `var_m_val' inconsistently redefined"
//
// The fix: .bss_register_name checks store_var_reg_table before
// registering a new name. If the name matches any <store>_<var> pattern
// (e.g., "m_val" matches store[m]'s var "val"), the registration is
// rejected, preventing the duplicate BSS label.
// NO_BUNDLE: defines putchar, sys_write — conflicts with std/io.sig
// expect-halt
// expect-out-raw: A\n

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

    // sys_write(fd, buf, len) — bare label usable from eval[]
    declare op[sys_write(fd, buf, len)] = @asm {
        mov rax, 1      ; sys_write
        syscall
        ret
    };

    // Pure-Sigma op with param 'val' — produces var_m_val in BSS
    declare op[echo(val)] {
        op m.putchar[val];
    };
}

declare func[main] {
    // Top-level var 'm_val' — would collide with store[m]'s var_m_val
    // if the collision check weren't in place.
    expr[m_val] = 65;          // 'A'

    // This call uses echo(val) which references var_m_val
    op m.echo[65];             // prints 'A'

    // Write newline via shared BSS slot
    expr[m_val] = 10;
    expr[bp] = addr[m_val];
    eval sys_write[1, bp, 1]; // prints newline (10)

    halt;
}
