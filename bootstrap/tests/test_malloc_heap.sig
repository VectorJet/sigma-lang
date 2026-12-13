// test_malloc_heap.sig — Tests the @asm-backed mmap heap allocator
// Uses inline store definition (same as std/malloc.sig)
// Tests: init, alloc returns address, qword[ptr] write/read, non-overlap
use[std.io];

store[malloc] {
    var[heap];
    var[pos];
    var[end];
    var[res];

    declare op[sys_init(n)] = @asm {
        mov rdi, 0
        mov rsi, [var_malloc_n]
        mov rdx, 3
        mov r10, 0x22
        mov r8, -1
        xor r9, r9
        mov rax, 9
        syscall
        mov [var_malloc_heap], rax
        mov [var_malloc_pos], rax
        add rsi, rax
        mov [var_malloc_end], rsi
    };

    declare op[sys_alloc(n)] = @asm {
        mov rax, [var_malloc_pos]
        mov rcx, [var_malloc_n]
        add rcx, rax
        xor rdx, rdx
        cmp rcx, [var_malloc_end]
        cmovbe rdx, rax
        mov [var_malloc_res], rdx
        cmovbe rax, rcx
        mov [var_malloc_pos], rax
    };

    declare op[init(n)] {
        eval sys_init[n];
    };

    declare op[alloc(n)] {
        eval sys_alloc[n];
        res
    };
}

declare func[main]() return[void] {
    // Initialize heap with 64KB
    eval malloc.init[65536];

    // Allocate block A (24 bytes — 3 qwords)
    expr[a] = malloc.alloc[24];
    op io.out[str]["a=0x"];
    op io.out[int][a];
    op io.out[str]["\n"];

    // Write 3 qword values via raw pointer
    op set[qword[a]] = 42;
    op set[qword[a + 8]] = 99;
    op set[qword[a + 16]] = 7;

    // Read back and verify
    expr[v0] = qword[a];
    expr[v1] = qword[a + 8];
    expr[v2] = qword[a + 16];

    op io.out[int][v0];
    op io.out[str][" "];
    op io.out[int][v1];
    op io.out[str][" "];
    op io.out[int][v2];
    op io.out[str]["\n"];

    // Allocate block B (16 bytes) — should be at a+24
    expr[b] = malloc.alloc[16];
    op io.out[str]["b=0x"];
    op io.out[int][b];
    op io.out[str]["\n"];

    // Verify A's data is still intact (no overlap with B)
    expr[v3] = qword[a];
    op io.out[int][v3];
    op io.out[str]["\n"];
}
