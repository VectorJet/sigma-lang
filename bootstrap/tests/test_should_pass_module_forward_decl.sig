// test_should_pass_module_forward_decl.sig — the same-file forward
// declaration behavior is preserved: when a file declares a store whose
// name matches a use[...] clause, the use is treated as that store's
// forward namespace declaration (not a file import), even though no
// module file with that name exists. This is the historical same-file
// semantics that E039 (module not found) must not break.
//
// Expected output: "A" (from store[fwd]'s op[emit] via fwd.emit[65]).
use[fwd];

store[fwd] {
    declare op[emit(ch)] = @asm {
        sub rsp, 8
        mov byte [rsp], dil
        mov rax, 1
        mov rdi, 1
        mov rsi, rsp
        mov rdx, 1
        syscall
        add rsp, 8
        ret
    };
}

declare func[main] {
    op fwd.emit[65];
}
