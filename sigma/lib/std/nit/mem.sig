/*
 * std/nit/mem — the mem lints: memory and safety: explicit memory, C calls and @asm (warn).
 *
 * Each def[] is a lint's table entry: name, code, group, a one-line
 * description, and the card `sigc explain` prints (why, how to fix, a bad
 * and an idiomatic example). Its check is in check.sig's walk.
 */

use[def from std::nit::table];

export func mem_lints[] {
    def[
        "shadowed-pointer",
        "N021",
        1,
        "A binding that hides an outer pointer, slice or address of the same name",
        "Below the inner binding the outer pointer is out of reach, though reads look like they use it.",
        "Give the inner binding its own name.",
        "func copy_out[p: ptr[u8], n: i64] {\n    expr p = scratch[];\n    fill[p, n];\n}",
        "func copy_out[p: ptr[u8], n: i64] {\n    expr tmp = scratch[];\n    fill[tmp, n];\n}",
    ];
    def[
        "ffi-unchecked-ret",
        "N022",
        1,
        "The result of a C function (sigcc, a C header) thrown away",
        "C functions report failure through their result; dropping it hides the failure.",
        "Test the result (if[r < 0]), or bind it and say why it can be ignored.",
        "close[fd];",
        "if[close[fd] != 0] {\n    return Err[errors::CoreError.Io];\n};",
    ];
    def[
        "unfreed-alloc",
        "N023",
        1,
        "An allocation bound to a local that is never freed, returned, stored or passed on",
        "Nothing ever gives the memory back, so every call leaks it.",
        "Free it before the function ends (defer free[...]), or return or store it.",
        "expr p = heap::alloc_addr[64, 8];\nset deref[bitcast[p, ptr[i64]]] = 1;",
        "expr p = heap::alloc_addr[64, 8];\ndefer heap::free_addr[p, 64, 8];\nset deref[bitcast[p, ptr[i64]]] = 1;",
    ];
    def[
        "null-unguarded",
        "N024",
        1,
        "An address from an allocation used before it is compared with 0 or null",
        "An allocation fails with 0; arithmetic or deref on it then touches address 0.",
        "Test it first: if[p == 0], return or fail before using it.",
        "expr p = malloc[64];\nset deref[bitcast[p + 8, ptr[i64]]] = 1;",
        "expr p = malloc[64];\nif[p == 0] {\n    return 0;\n};\nset deref[bitcast[p + 8, ptr[i64]]] = 1;",
    ];
    def[
        "asm-callee-saved",
        "N025",
        1,
        "An '@asm' body that returns ('ret') after writing a callee-saved register it did not save",
        "The caller expects callee-saved registers unchanged across the call; the body clobbers one.",
        "Save the register first and restore it before returning (push/pop, stp/ldp, sd/ld).",
        "func f[] return[i64] = @asm x86_64 {\n    mov rbx, 1\n    mov rax, rbx\n    ret\n};",
        "func f[] return[i64] = @asm x86_64 {\n    push rbx\n    mov rbx, 1\n    mov rax, rbx\n    pop rbx\n    ret\n};",
    ];
}
