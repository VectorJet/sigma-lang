// test_halt_in_store_op.sig — verifies standalone halt; inside a pure-Sigma store op block body
// The store op emit_with_halt prints a char, then halts. The second putchar never executes.
// This exercises the .gen_store_op_block_puresigma codegen path with halt inside the block.
// NO_BUNDLE: defines putchar, conflicts with std/io.sig
// Expected output: "A" (exit code 1)
// expect-halt
// expect-out-raw: A

use[hs];

store[hs] {
    declare op[putchar(c)] = @asm {
        mov rdi, 1
        lea rsi, [var_hs_c]
        mov rdx, 1
        mov rax, 1
        syscall
        ret
    };

    // Pure-Sigma block body op with halt inside
    declare op[emit_with_halt(ch)] {
        op hs.putchar[ch];
        halt;
        op hs.putchar[ch];    // should never execute — halt exits first
    };
}

declare func[main] {
    op hs.emit_with_halt[65];   // prints 'A', then halts (exit code 1)
    op hs.emit_with_halt[10];   // never reached — already halted
}
