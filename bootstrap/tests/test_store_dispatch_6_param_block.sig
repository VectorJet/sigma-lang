// test_store_dispatch_6_param_block.sig — verifies store dispatch with 6 parameters
// to a pure-Sigma block body op (not @asm). Tests the maximum register count
// (rdi, rsi, rdx, rcx, r8, r9) through the .gen_store_op_block_puresigma path,
// where params are spilled to stack-local slots by emit_stack_prologue and
// referenced by name via local_sym_lookup.
// NO_BUNDLE: defines sys_write, conflicts with std/io.sig
// Expected output: "ABCDE\n"
// expect-out-raw: ABCDE\n

use[maxb];

store[maxb] {
    declare op[sys_write(fd, buf, len)] = @asm {
        mov rax, 1
        syscall
        ret
    };

    // Pure-Sigma block op with 6 params (max register count)
    // Each param is spilled to a stack-local slot by emit_stack_prologue,
    // then referenced by name in the block body.
    declare op[writehex(a, b, c, d, e, f)] {
        expr[bp_a] = addr[a];
        eval sys_write[1, bp_a, 1];
        expr[bp_b] = addr[b];
        eval sys_write[1, bp_b, 1];
        expr[bp_c] = addr[c];
        eval sys_write[1, bp_c, 1];
        expr[bp_d] = addr[d];
        eval sys_write[1, bp_d, 1];
        expr[bp_e] = addr[e];
        eval sys_write[1, bp_e, 1];
        expr[bp_f] = addr[f];
        eval sys_write[1, bp_f, 1];
    };
}

declare func[main] {
    // 6 args: 'A'(65) in rdi, 'B'(66) in rsi, 'C'(67) in rdx,
    //         'D'(68) in rcx, 'E'(69) in r8, newline(10) in r9
    op maxb.writehex[65, 66, 67, 68, 69, 10];   // 'ABCDE\n'
}
