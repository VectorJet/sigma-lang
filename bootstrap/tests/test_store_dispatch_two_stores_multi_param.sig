// test_store_dispatch_two_stores_multi_param.sig — verifies 3-parameter store dispatch
// to ops in two different stores, called interleaved from main.
// Tests that register-to-BSS spilling for store[A] doesn't contaminate store[B]'s
// BSS variables, and that the store dispatch lookup correctly finds the right op
// in each store when switching between them.
// NO_BUNDLE: defines sys_write, conflicts with std/io.sig
// Expected output: "ABCDEFGH\n"
// expect-out-raw: ABCDEFGH\n

use[A];
use[B];

store[A] {
    declare op[emit3(x, y, z)] = @asm {
        mov rdi, 1
        lea rsi, [var_A_x]
        mov rdx, 1
        mov rax, 1
        syscall
        mov rdi, 1
        lea rsi, [var_A_y]
        mov rdx, 1
        mov rax, 1
        syscall
        mov rdi, 1
        lea rsi, [var_A_z]
        mov rdx, 1
        mov rax, 1
        syscall
        ret
    };
}

store[B] {
    declare op[write3(p, q, r)] = @asm {
        mov rdi, 1
        lea rsi, [var_B_p]
        mov rdx, 1
        mov rax, 1
        syscall
        mov rdi, 1
        lea rsi, [var_B_q]
        mov rdx, 1
        mov rax, 1
        syscall
        mov rdi, 1
        lea rsi, [var_B_r]
        mov rdx, 1
        mov rax, 1
        syscall
        ret
    };
}

declare func[main] {
    // Interleave 3-param calls to both stores
    op A.emit3[65, 66, 67];    // 'A', 'B', 'C' via store A's BSS (var_A_x/y/z)
    op B.write3[68, 69, 70];   // 'D', 'E', 'F' via store B's BSS (var_B_p/q/r)
    op A.emit3[71, 72, 10];    // 'G', 'H', '\n' via store A's BSS
}
