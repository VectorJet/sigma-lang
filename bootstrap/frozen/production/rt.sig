// compiler/production/rt.sig — runtime support for the Sigma frontend (book 32.4).
//
// The frontend is written in the seed's dialect (SIGMA.md) and compiled by
// bootstrap/legacy/build/sigc in module-object mode; build.sig links the modules. This module is the process entry and the services every other
// module uses:
//   - the syscall/mmap/memcpy/memset primitives (the @asm shim below);
//   - a bump arena (fe_alloc), zero-filled, never freed;
//   - growable byte buffers (buf_*) for output and string building;
//   - whole-file read/write, stderr printing, and string comparisons.
//
// Byte buffer record (24 bytes): +0 data, +8 length, +16 capacity.
//
// Seed-dialect notes: only byte (deref) and qword access exist; a
// comparison is a bool and cannot be returned from return[int]; reserved
// words (str, ptr, size, base, ...) cannot name variables.

declare op[rt_abi] = @asm {
global _start
extern fe_main

section .bss
alignb 8
ffi_align_slot resq 1
alignb 16
fe_altstack resb 65536

section .text
// Implicit null checks: the peephole's default (full) drops the
// seed's `cmp rax, 0 / je L_null_deref_fail` before each access. Without it
// a null access still cannot touch memory: the kernel never maps below
// vm.mmap_min_addr (at least 4096), so it faults, and fe_segv reports it
// exactly as the seed did. The guard also covers null plus a field offset,
// which the seed's check (of the final address against 0) let through.
_start:
    mov r12, rsp
    sub rsp, 32
    and rsp, -16
    // sigaltstack: fe_segv runs even when the fault is a stack overflow
    lea rax, [fe_altstack]
    mov [rsp], rax
    mov qword [rsp + 8], 0
    mov qword [rsp + 16], 65536
    mov eax, 131
    mov rdi, rsp
    xor esi, esi
    syscall
    // rt_sigaction(SIGSEGV, { fe_segv, SA_SIGINFO|SA_ONSTACK|SA_RESTORER })
    lea rax, [fe_segv]
    mov [rsp], rax
    mov rax, 0x0C000004
    mov [rsp + 8], rax
    lea rax, [fe_sigreturn]
    mov [rsp + 16], rax
    mov qword [rsp + 24], 0
    mov eax, 13
    mov edi, 11
    mov rsi, rsp
    xor edx, edx
    mov r10d, 8
    syscall
    mov rsp, r12
    mov rdi, [rsp]
    lea rsi, [rsp + 8]
    and rsp, -16
    call fe_main
    mov rdi, rax
    mov eax, 60
    syscall

// fe_segv(sig, siginfo, ucontext): a fault below 64 KiB is a null access,
// reported as the seed's check reports it; any other fault takes the
// default action as before (the handler is reset, the access re-faults)
fe_segv:
    mov rax, [rsi + 16]
    cmp rax, 65536
    jae fe_segv_other
    mov eax, 1
    mov edi, 2
    lea rsi, [fe_null_msg]
    mov edx, 25
    syscall
    mov eax, 60
    mov edi, 1
    syscall
fe_segv_other:
    sub rsp, 40
    mov qword [rsp], 0
    mov qword [rsp + 8], 0
    mov qword [rsp + 16], 0
    mov qword [rsp + 24], 0
    mov eax, 13
    mov edi, 11
    mov rsi, rsp
    xor edx, edx
    mov r10d, 8
    syscall
    add rsp, 40
    ret
fe_sigreturn:
    mov eax, 15
    syscall
fe_null_msg: db 'Null pointer dereference', 10

// rt_sys3(n, a, b, c) -> raw syscall result
rt_sys3:
    mov rax, rdi
    mov rdi, rsi
    mov rsi, rdx
    mov rdx, rcx
    syscall
    ret

// rt_sys5(n, a, b, c, d, e) -> raw syscall result (the 4th argument in r10)
rt_sys5:
    mov rax, rdi
    mov rdi, rsi
    mov rsi, rdx
    mov rdx, rcx
    mov r10, r8
    mov r8, r9
    syscall
    ret

// rt_mmap(len) -> anonymous read/write mapping (MAP_PRIVATE|MAP_ANONYMOUS)
rt_mmap:
    mov rsi, rdi
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    mov eax, 9
    syscall
    ret

// rt_memcpy(dst, src, n)
rt_memcpy:
    mov rcx, rdx
    cld
    rep movsb
    ret

// rt_memset(dst, byte, n)
rt_memset:
    mov rax, rsi
    mov rcx, rdx
    cld
    rep stosb
    ret
};

extern func[rt_sys3(n[int], a[int], b[int], c[int])] return[int];
extern func[rt_sys5(n[int], a[int], b[int], c[int], d[int], e[int])] return[int];
extern func[rt_mmap(len[int])] return[ptr];
extern func[rt_memcpy(dst[ptr], src[ptr], n[int])] return[void];
extern func[rt_memset(dst[ptr], c[int], n[int])] return[void];

const[int][SYS_READ] = 0;
const[int][SYS_WRITE] = 1;
const[int][SYS_OPEN] = 2;
const[int][SYS_CLOSE] = 3;
const[int][SYS_EXIT] = 60;
const[int][ARENA_CHUNK] = 67108864;

// arena state
expr[G_arena] = 0;
expr[G_arena_end] = 0;

// ── process ─────────────────────────────────────────────────────────────

declare func[fe_exit(code[int])] return[void] {
    eval rt_sys3[SYS_EXIT, code, 0, 0];
}

// ── arena ───────────────────────────────────────────────────────────────

// fe_alloc(n): n zero bytes, 8-byte aligned. Large requests get their own
// mapping so the chunk is not wasted.
declare func[fe_alloc(n[int])] return[ptr] {
    expr[need] = (n + 7) & (0 - 8);
    if[need > ARENA_CHUNK / 4] {
        expr[big] = rt_mmap[need];
        if[big < 0] {
            eval err_cstr["sigma: out of memory\n"];
            eval fe_exit[3];
        };
        return big;
    };
    if[G_arena + need > G_arena_end] {
        expr[chunk] = rt_mmap[ARENA_CHUNK];
        if[chunk < 0] {
            eval err_cstr["sigma: out of memory\n"];
            eval fe_exit[3];
        };
        op set[G_arena] = chunk;
        op set[G_arena_end] = chunk + ARENA_CHUNK;
    };
    expr[p] = G_arena;
    op set[G_arena] = G_arena + need;
    return p;
}

declare func[fe_copy(dst[ptr], src[ptr], n[int])] return[void] {
    if[n > 0] {
        eval rt_memcpy[dst, src, n];
    };
}

// a full table of cap bytes, copied into one with twice the room; the
// caller doubles its own capacity count
declare func[fe_grow(p[ptr], cap[int])] return[ptr] {
    expr[q] = fe_alloc[cap * 2];
    eval fe_copy[q, p, cap];
    return q;
}

// a NUL-terminated copy of n bytes at p
declare func[fe_cstr_of(p[ptr], n[int])] return[ptr] {
    expr[d] = fe_alloc[n + 1];
    eval fe_copy[d, p, n];
    return d;
}

// ── C strings and byte ranges ───────────────────────────────────────────

declare func[cstr_len(s[ptr])] return[int] {
    mut expr[n] = 0;
    limit[][deref[s + n] != 0][n += 1] { };
    return n;
}

declare func[cstr_eq(a[ptr], b[ptr])] return[int] {
    mut expr[k] = 0;
    limit[][][k += 1] {
        expr[ca] = deref[a + k];
        if[ca != deref[b + k]] {
            return 0;
        };
        if[ca == 0] {
            return 1;
        };
    };
    return 0;
}

// mem_eq(p, n, q, m): the byte ranges p[0..n) and q[0..m) are equal
declare func[mem_eq(p[ptr], n[int], q[ptr], m[int])] return[int] {
    if[n != m] {
        return 0;
    };
    mut expr[k] = 0;
    limit[][k < n][k += 1] {
        if[deref[p + k] != deref[q + k]] {
            return 0;
        };
    };
    return 1;
}

// range_is(p, n, c): the range equals the C string c
declare func[range_is(p[ptr], n[int], c[ptr])] return[int] {
    mut expr[k] = 0;
    limit[][k < n][k += 1] {
        expr[ch] = deref[c + k];
        if[ch == 0] {
            return 0;
        };
        if[ch != deref[p + k]] {
            return 0;
        };
    };
    if[deref[c + n] == 0] {
        return 1;
    };
    return 0;
}

// FNV-1a hash of a byte range (for symbol tables)
declare func[mem_hash(p[ptr], n[int])] return[int] {
    mut expr[h] = 1469598103934665603;
    mut expr[k] = 0;
    limit[][k < n][k += 1] {
        op set[h] = (h ^ deref[p + k]) * 1099511628211;
    };
    return h & 9223372036854775807;
}

// ── byte buffers ────────────────────────────────────────────────────────

declare func[buf_new(cap0[int])] return[ptr] {
    mut expr[c] = cap0;
    if[c < 16] {
        op set[c] = 16;
    };
    expr[b] = fe_alloc[24];
    op set[qword[b]] = fe_alloc[c];
    op set[qword[b + 8]] = 0;
    op set[qword[b + 16]] = c;
    return b;
}

declare func[buf_reserve(b[ptr], extra[int])] return[void] {
    expr[n] = qword[b + 8];
    mut expr[c] = qword[b + 16];
    if[n + extra <= c] {
        return;
    };
    limit[][n + extra > c][] {
        op set[c] = c * 2;
    };
    expr[d] = fe_alloc[c];
    eval fe_copy[d, qword[b], n];
    op set[qword[b]] = d;
    op set[qword[b + 16]] = c;
}

declare func[buf_byte(b[ptr], c[int])] return[void] {
    eval buf_reserve[b, 1];
    expr[n] = qword[b + 8];
    op set[deref[qword[b] + n]] = c;
    op set[qword[b + 8]] = n + 1;
}

declare func[buf_mem(b[ptr], p[ptr], n[int])] return[void] {
    eval buf_reserve[b, n];
    eval fe_copy[qword[b] + qword[b + 8], p, n];
    op set[qword[b + 8]] = qword[b + 8] + n;
}

declare func[buf_cstr(b[ptr], s[ptr])] return[void] {
    eval buf_mem[b, s, cstr_len[s]];
}

// signed decimal
declare func[buf_int(b[ptr], v[int])] return[void] {
    if[v < 0] {
        eval buf_byte[b, 45];
        if[v == 0 - 9223372036854775807 - 1] {
            eval buf_cstr[b, "9223372036854775808"];
            return;
        };
        eval buf_uint[b, 0 - v];
        return;
    };
    eval buf_uint[b, v];
}

// unsigned decimal of a non-negative value
declare func[buf_uint(b[ptr], v[int])] return[void] {
    expr[tmp] = fe_alloc[32];
    mut expr[k] = 0;
    mut expr[x] = v;
    if[x == 0] {
        eval buf_byte[b, 48];
        return;
    };
    limit[][x > 0][] {
        op set[deref[tmp + k]] = 48 + x % 10;
        op set[x] = x / 10;
        op set[k] += 1;
    };
    limit[][k > 0][] {
        op set[k] -= 1;
        eval buf_byte[b, deref[tmp + k]];
    };
}

declare func[buf_data(b[ptr])] return[ptr] {
    return qword[b];
}

declare func[buf_len(b[ptr])] return[int] {
    return qword[b + 8];
}

declare func[buf_clear(b[ptr])] return[void] {
    op set[qword[b + 8]] = 0;
}

// the buffer's bytes as a fresh NUL-terminated string
declare func[buf_cstr_copy(b[ptr])] return[ptr] {
    return fe_cstr_of[qword[b], qword[b + 8]];
}

// ── files and standard streams ──────────────────────────────────────────

declare func[fd_write_all(fd[int], p[ptr], n[int])] return[int] {
    mut expr[off] = 0;
    limit[][off < n][] {
        expr[w] = rt_sys3[SYS_WRITE, fd, p + off, n - off];
        if[w <= 0] {
            return 0 - 1;
        };
        op set[off] += w;
    };
    return 0;
}

declare func[err_cstr(s[ptr])] return[void] {
    eval fd_write_all[2, s, cstr_len[s]];
}

declare func[err_mem(p[ptr], n[int])] return[void] {
    eval fd_write_all[2, p, n];
}

declare func[err_int(v[int])] return[void] {
    expr[b] = buf_new[32];
    eval buf_int[b, v];
    eval fd_write_all[2, qword[b], qword[b + 8]];
}

declare func[out_buf(fd[int], b[ptr])] return[int] {
    return fd_write_all[fd, qword[b], qword[b + 8]];
}

// read_file(path) -> buffer with the whole file, or 0 when it cannot be read
declare func[read_file(path[ptr])] return[ptr] {
    expr[fd] = rt_sys3[SYS_OPEN, path, 0, 0];
    if[fd < 0] {
        return 0;
    };
    expr[b] = buf_new[65536];
    limit[][][] {
        eval buf_reserve[b, 65536];
        expr[n] = rt_sys3[SYS_READ, fd, qword[b] + qword[b + 8], 65536];
        if[n < 0] {
            eval rt_sys3[SYS_CLOSE, fd, 0, 0];
            return 0;
        };
        if[n == 0] {
            break;
        };
        op set[qword[b + 8]] = qword[b + 8] + n;
    };
    eval rt_sys3[SYS_CLOSE, fd, 0, 0];
    // a terminating NUL past the end, so scanners can peek safely
    eval buf_reserve[b, 1];
    op set[deref[qword[b] + qword[b + 8]]] = 0;
    return b;
}

// any syscall with up to five arguments (the driver: fork, execve, wait4)
declare func[fe_syscall(n[int], a[int], b[int], c[int], d[int], e[int])] return[int] {
    return rt_sys5[n, a, b, c, d, e];
}

// the working directory as a C string (getcwd), "" if unknown
declare func[fe_getcwd()] return[ptr] {
    expr[b] = fe_alloc[4096];
    if[rt_sys3[79, b, 4096, 0] < 0] {
        op set[deref[b]] = 0;
    };
    return b;
}

// path_exists(path) -> 1 when the file or directory exists (access F_OK)
declare func[path_exists(path[ptr])] return[int] {
    if[rt_sys3[21, path, 0, 0] == 0] {
        return 1;
    };
    return 0;
}

// dir_exists(path) -> 1 when path names a directory (O_RDONLY|O_DIRECTORY)
declare func[dir_exists(path[ptr])] return[int] {
    expr[fd] = rt_sys3[SYS_OPEN, path, 65536, 0];
    if[fd < 0] {
        return 0;
    };
    eval rt_sys3[SYS_CLOSE, fd, 0, 0];
    return 1;
}

// write_file(path, buffer) -> 0, or -1 on failure (O_WRONLY|O_CREAT|O_TRUNC)
declare func[write_file(path[ptr], b[ptr])] return[int] {
    expr[fd] = rt_sys3[SYS_OPEN, path, 577, 420];
    if[fd < 0] {
        return 0 - 1;
    };
    expr[r] = fd_write_all[fd, qword[b], qword[b + 8]];
    eval rt_sys3[SYS_CLOSE, fd, 0, 0];
    return r;
}

// ── build options (-Z contract-off, -C bounds-check=off, ...) ──────────

expr[G_opts] = 0;

declare func[opt_set(bit[int])] return[void] {
    op set[G_opts] = G_opts | bit;
}

declare func[opt_on(bit[int])] return[int] {
    if[(G_opts & bit) != 0] {
        return 1;
    };
    return 0;
}
