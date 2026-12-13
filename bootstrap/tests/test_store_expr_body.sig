// Test store-scope name mangling for expression-body store ops.
// Expression-body ops like declare op[add_one(x)] = x + 1 must
// store-prefix their param references (var_math_x) so they don't
// collide with user variables (var_x).
// If prefixing failed, NASM would error with "symbol `var_x' undefined"
// since only var_math_x is declared in BSS.
// NO_BUNDLE: defines sys_write/putchar, conflicts with std/io.sig
// expect-halt
// expect-out-raw: A\n

use[math];

store[math] {
    declare op[putchar(c)] = @asm {
        mov rdi, 1
        lea rsi, [var_math_c]
        mov rdx, 1
        mov rax, 1
        syscall
        ret
    };

    // Expression-body ops: each param gets store-prefixed
    declare op[add_one(x)] = x + 1;     // var_math_x
    declare op[double(n)] = n * 2;       // var_math_n
    declare op[same(v)] = v;            // var_math_v
}

declare func[main] {
    // Call expression-body ops — if prefixing failed, NASM would
    // error with "symbol `var_x' undefined"
    op math.add_one[41];       // uses var_math_x
    op math.double[21];        // uses var_math_n
    op math.same[65];          // uses var_math_v — returns 65 = 'A'

    // Write 'A' via putchar (store-prefixed var_math_c)
    op math.putchar[65];
    op math.putchar[10];
    halt;
}
