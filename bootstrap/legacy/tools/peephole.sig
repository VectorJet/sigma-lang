// peephole.sig <in.s> <out.s> [--keep-null-checks] — build-time peephole for
// sigc's own modules and the Sigma frontend.
//
// The seed codegen is a stack machine: every subexpression goes through
// `push rax` / `pop rX`, temporaries pass through rbx, and every comparison
// materializes a 0/1. That makes the ported modules several times larger
// than the hand-written seed, and under qemu-user the cost of a small compile
// is dominated by translating code that runs once: it scales with the
// instructions translated, about 2us each on the development host. build.sh
// runs this pass on the ported modules' .s before nasm. It never touches
// sigc's output for user programs.
//
// Written in the seed's dialect (SIGMA.md) as one self-contained module, so
// the stage0 compiler builds it with no other tool (bootstrap/legacy/build.sh).
//
// Every rewrite is local and exactly equivalent, except the first:
//
//   cmp rax, 0 / je L_null_deref_fail        -> (nothing)
//       The null check the seed emits before every deref/qword access. The
//       asm seed had none, and sigc's own code never dereferences null on a
//       correct run, so this changes only how an internal compiler bug fails
//       (a segfault instead of the "Null pointer dereference" message). It
//       applies only when the next instruction is the access itself (a load
//       through [rax], or the `pop rbx` of a store), none of which read the
//       flags.
//
//   push rax / pop rax                       -> (nothing)
//   push rax / mov rax, X / push rax / pop rbx / pop rax
//                                            -> mov rbx, X   (X not rsp-relative)
//   push rax / pop rX                        -> mov rX, rax
//   jmp L / L:                               -> L:
//   mov [rbp N], rax / mov rax, [rbp N]      -> mov [rbp N], rax
//   push rax / mov rax, X / mov rbx, rax / pop rax
//                                            -> mov rbx, X   (X not rsp-relative)
//   mov rax, I / add|sub [rbp N], rax / mov rax, [rbp N]
//                                            -> add|sub qword [rbp N], I / mov rax, [rbp N]
//
// and, where a liveness scan proves the replaced register (and, where noted,
// the flags) dead afterwards:
//
//   setCC al / movzx rax, al / cmp rax, 0 / je L
//                                            -> jNCC L      (rax, flags)
//   mov rbx, I / OP rax, rbx                 -> OP rax, I   (rbx)
//   mov rbx, [rbp N] / OP rax, rbx           -> OP rax, [rbp N]   (rbx)
//   mov rax, I / mov [rbp N], rax            -> mov qword [rbp N], I   (rax)
//   mov rax, [rbp N] / cmp rax, I            -> cmp qword [rbp N], I   (rax)
//   mov|movzx|lea rax|rbx, X                 -> (nothing)   (that register)
//   push rax / mov rax, X / mov R2, rax / pop R1
//                                            -> mov R1, rax / mov R2, X   (rax;
//                                               X not reading R1 or rsp)
//   add rax, N / mov|movzx rax, [rax]        -> mov|movzx rax, [rax + N]   (flags)
//   mov rbx, 0xFFFFFFFF / and rax, rbx       -> mov eax, eax   (rbx, flags)
//   mov rax, X / mov R, rax                  -> mov R, X   (rax; X not reading R)
//   add rax, N / mov [rax], R                -> mov [rax + N], R   (rax, flags)
//
// and, exactly:
//
//   push rax / S / pop rbx                   -> mov rbx, rax / S
//       for a straight stretch S (up to 8 instructions, no labels, calls or
//       jumps) that never mentions rbx, rsp or the stack
//   the extern-call alignment around `call L` -> call L    (rcx, flags; L
//                                               defined in this file)
//
// and two whole-file passes, also exact:
//
//   instructions after an unconditional ret/jmp up to the next label
//                                            -> (nothing)   (unreachable)
//   OP rax|rbx, [var_X]                      -> OP rax|rbx, N   when var_X
//       is a const slot (initialized N, never written, address never taken)
//
// OP is cmp/add/sub/and/or/xor; I is an immediate that fits in imm32. The
// liveness scan (dead_after) walks forward from the rewrite, following jmp,
// and succeeds only when the register is fully overwritten before any read
// (and the flags are written before any read, when they matter). It gives up
// (no rewrite) on calls, returns, syscalls, and conditional branches it would
// have to look past. No pattern window spans a label, so no jump lands inside
// a rewritten sequence. Comment lines are dropped from the output; they carry
// no semantics.
//
// Text matching follows Python's str rules (the pass was first written in
// Python, and its output is the reference): strip/split use Python's ASCII
// whitespace, a "word" is [A-Za-z0-9_] or any non-ASCII byte.

declare op[pp_abi] = @asm {
global _start
extern pp_main

section .bss
alignb 8
ffi_align_slot resq 1

section .text
_start:
    mov rdi, [rsp]
    lea rsi, [rsp + 8]
    and rsp, -16
    call pp_main
    mov rdi, rax
    mov eax, 60
    syscall

// pp_sys3(n, a, b, c) -> raw syscall result
pp_sys3:
    mov rax, rdi
    mov rdi, rsi
    mov rsi, rdx
    mov rdx, rcx
    syscall
    ret

// pp_mmap(len) -> anonymous read/write mapping
pp_mmap:
    mov rsi, rdi
    xor edi, edi
    mov edx, 3
    mov r10d, 0x22
    mov r8, -1
    xor r9d, r9d
    mov eax, 9
    syscall
    ret

// pp_memcpy(dst, src, n)
pp_memcpy:
    mov rcx, rdx
    cld
    rep movsb
    ret
section .text
};

extern func[pp_sys3(n[int], a[int], b[int], c[int])] return[int];
extern func[pp_mmap(len[int])] return[ptr];
extern func[pp_memcpy(dst[ptr], src[ptr], n[int])] return[void];

const[int][ARENA_CHUNK] = 67108864;

// a line: the text as read, plus its parse (all fields are C strings)
const[int][LN_ORIG] = 0;    // the line as read (or as rewritten, indented)
const[int][LN_S] = 8;       // stripped
const[int][LN_OP] = 16;     // s.partition(' ')[0]
const[int][LN_DST] = 24;    // the operand before the first ',', stripped
const[int][LN_SRC] = 32;    // the operand after it, stripped ("" if none)
const[int][LN_W0] = 40;     // s.split()[0] ("" if none)
const[int][LN_W1] = 48;     // s.split()[1] ("" if none)
const[int][LN_NW] = 56;     // len(s.split()), capped at 3
const[int][LN_LABEL] = 64;  // 1 when s is a label (ends in ':', no space)
const[int][LN_MNEM] = 72;   // 1 when s starts with an instruction mnemonic
const[int][LN_SIZE] = 80;

// registers the liveness scan tracks
const[int][R_AX] = 0;
const[int][R_BX] = 1;
const[int][R_CX] = 2;

const[int][SEEN_CAP] = 4096;

expr[G_arena] = 0;
expr[G_arena_end] = 0;
expr[G_keep_null] = 0;
// the current rewrite input: a vec of lines, its label table
expr[G_lines] = 0;
expr[G_n] = 0;
expr[G_empty] = 0;
expr[G_labels] = 0;
// the liveness scan's visited set (keys tagged with a generation) and budget
expr[G_seen] = 0;
expr[G_gen] = 0;
expr[G_budget] = 0;

// ── memory ──────────────────────────────────────────────────────────────

declare func[pp_exit(code[int])] return[void] {
    eval pp_sys3[60, code, 0, 0];
}

declare func[err_write(p[ptr], n[int])] return[void] {
    eval pp_sys3[1, 2, p, n];
}

declare func[err_cstr(s[ptr])] return[void] {
    eval err_write[s, cstr_len[s]];
}

declare func[pp_alloc(n[int])] return[ptr] {
    expr[need] = (n + 7) & (0 - 8);
    if[need > ARENA_CHUNK / 4] {
        expr[big] = pp_mmap[need];
        if[big < 0] {
            eval err_cstr["peephole: out of memory\n"];
            eval pp_exit[3];
        };
        return big;
    };
    if[G_arena + need > G_arena_end] {
        expr[chunk] = pp_mmap[ARENA_CHUNK];
        if[chunk < 0] {
            eval err_cstr["peephole: out of memory\n"];
            eval pp_exit[3];
        };
        op set[G_arena] = chunk;
        op set[G_arena_end] = chunk + ARENA_CHUNK;
    };
    expr[p] = G_arena;
    op set[G_arena] = G_arena + need;
    return p;
}

declare func[pp_copy(d[ptr], s[ptr], n[int])] return[void] {
    if[n > 0] {
        eval pp_memcpy[d, s, n];
    };
}

// ── strings ─────────────────────────────────────────────────────────────

declare func[cstr_len(s[ptr])] return[int] {
    mut expr[n] = 0;
    limit[][deref[s + n] != 0][n += 1] { };
    return n;
}

declare func[cstr_of(p[ptr], n[int])] return[ptr] {
    expr[d] = pp_alloc[n + 1];
    eval pp_copy[d, p, n];
    return d;
}

declare func[cstr_eq(a[ptr], b[ptr])] return[int] {
    if[a == b] {
        return 1;
    };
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

// range_is(p, n, c): the n bytes at p equal the C string c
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

declare func[starts(s[ptr], w[ptr])] return[int] {
    mut expr[k] = 0;
    limit[][deref[w + k] != 0][k += 1] {
        if[deref[s + k] != deref[w + k]] {
            return 0;
        };
    };
    return 1;
}

declare func[ends(s[ptr], w[ptr])] return[int] {
    expr[n] = cstr_len[s];
    expr[m] = cstr_len[w];
    if[m > n] {
        return 0;
    };
    return range_is[s + n - m, m, w];
}

// contains(s, w): w occurs in s
declare func[contains(s[ptr], w[ptr])] return[int] {
    expr[m] = cstr_len[w];
    mut expr[k] = 0;
    limit[][deref[s + k] != 0][k += 1] {
        if[deref[s + k] == deref[w]] {
            if[range_is[s + k, m, w] == 1] {
                return 1;
            };
        };
    };
    return 0;
}

// a string literal as a plain pointer (the seed passes no str to an int)
declare func[as_ptr(s[ptr])] return[ptr] {
    return s;
}

declare func[cat2(a[ptr], b[ptr])] return[ptr] {
    expr[n] = cstr_len[a];
    expr[m] = cstr_len[b];
    expr[d] = pp_alloc[n + m + 1];
    eval pp_copy[d, a, n];
    eval pp_copy[d + n, b, m];
    return d;
}

declare func[cat3(a[ptr], b[ptr], c[ptr])] return[ptr] {
    return cat2[cat2[a, b], c];
}

declare func[cat4(a[ptr], b[ptr], c[ptr], d[ptr])] return[ptr] {
    return cat2[cat3[a, b, c], d];
}

declare func[cat5(a[ptr], b[ptr], c[ptr], d[ptr], e[ptr])] return[ptr] {
    return cat2[cat4[a, b, c, d], e];
}

declare func[cat6(a[ptr], b[ptr], c[ptr], d[ptr], e[ptr], f[ptr])] return[ptr] {
    return cat2[cat5[a, b, c, d, e], f];
}

// Python's str.strip()/split() whitespace (ASCII)
declare func[is_ws(c[int])] return[int] {
    if[c == 32 || (c >= 9 && c <= 13) || (c >= 28 && c <= 31)] {
        return 1;
    };
    return 0;
}

// a \w character: [A-Za-z0-9_], or a byte of a non-ASCII character
declare func[is_wordc(c[int])] return[int] {
    if[(c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95 || c >= 128] {
        return 1;
    };
    return 0;
}

declare func[is_digit(c[int])] return[int] {
    if[c >= 48 && c <= 57] {
        return 1;
    };
    return 0;
}

// strip(p, n): a fresh copy of the range without surrounding whitespace
declare func[strip_range(p[ptr], n[int])] return[ptr] {
    mut expr[a] = 0;
    mut expr[b] = n;
    limit[][a < b && is_ws[deref[p + a]] == 1][a += 1] { };
    limit[][b > a && is_ws[deref[p + b - 1]] == 1][b -= 1] { };
    return cstr_of[p + a, b - a];
}

// the index of byte c in s, or -1
declare func[index_of(s[ptr], c[int])] return[int] {
    mut expr[k] = 0;
    limit[][deref[s + k] != 0][k += 1] {
        if[deref[s + k] == c] {
            return k;
        };
    };
    return 0 - 1;
}

// has_word(s, w): some maximal run of word characters in s equals w (the
// regex \bw\b for a w made of word characters)
declare func[has_word(s[ptr], w[ptr])] return[int] {
    mut expr[k] = 0;
    limit[][deref[s + k] != 0][] {
        if[is_wordc[deref[s + k]] == 1] {
            mut expr[j] = k;
            limit[][deref[s + j] != 0 && is_wordc[deref[s + j]] == 1][j += 1] { };
            if[range_is[s + k, j - k, w] == 1] {
                return 1;
            };
            op set[k] = j;
        } else {
            op set[k] += 1;
        };
    };
    return 0;
}

declare func[reg_name(r[int])] return[ptr] {
    if[r == R_AX] {
        return "rax";
    };
    if[r == R_BX] {
        return "rbx";
    };
    return "rcx";
}

// the run p[0..n) names part of register r (REG_NAMES: rax eax ax al ah)
declare func[run_is_reg(p[ptr], n[int], r[int])] return[int] {
    if[r == R_AX] {
        if[range_is[p, n, "rax"] == 1 || range_is[p, n, "eax"] == 1 || range_is[p, n, "ax"] == 1 || range_is[p, n, "al"] == 1 || range_is[p, n, "ah"] == 1] {
            return 1;
        };
        return 0;
    };
    if[r == R_BX] {
        if[range_is[p, n, "rbx"] == 1 || range_is[p, n, "ebx"] == 1 || range_is[p, n, "bx"] == 1 || range_is[p, n, "bl"] == 1 || range_is[p, n, "bh"] == 1] {
            return 1;
        };
        return 0;
    };
    if[range_is[p, n, "rcx"] == 1 || range_is[p, n, "ecx"] == 1 || range_is[p, n, "cx"] == 1 || range_is[p, n, "cl"] == 1 || range_is[p, n, "ch"] == 1] {
        return 1;
    };
    return 0;
}

// has_reg(s, r): REG_NAMES[r].search(s)
declare func[has_reg(s[ptr], r[int])] return[int] {
    mut expr[k] = 0;
    limit[][deref[s + k] != 0][] {
        if[is_wordc[deref[s + k]] == 1] {
            mut expr[j] = k;
            limit[][deref[s + j] != 0 && is_wordc[deref[s + j]] == 1][j += 1] { };
            if[run_is_reg[s + k, j - k, r] == 1] {
                return 1;
            };
            op set[k] = j;
        } else {
            op set[k] += 1;
        };
    };
    return 0;
}

// the register (R_AX, R_BX) a destination names exactly, or -1
declare func[reg_of(d[ptr])] return[int] {
    if[cstr_eq[d, "rax"] == 1] {
        return R_AX;
    };
    if[cstr_eq[d, "rbx"] == 1] {
        return R_BX;
    };
    return 0 - 1;
}

// imm32(x): x is -?\d+ and fits in a signed 32-bit immediate
declare func[imm32(x[ptr])] return[int] {
    mut expr[k] = 0;
    mut expr[neg] = 0;
    if[deref[x] == 45] {
        op set[neg] = 1;
        op set[k] = 1;
    };
    if[is_digit[deref[x + k]] == 0] {
        return 0;
    };
    limit[][deref[x + k] == 48][k += 1] { };
    mut expr[v] = 0;
    mut expr[nd] = 0;
    limit[][deref[x + k] != 0][k += 1] {
        if[is_digit[deref[x + k]] == 0] {
            return 0;
        };
        op set[nd] += 1;
        if[nd > 11] {
            return 0;
        };
        op set[v] = v * 10 + deref[x + k] - 48;
    };
    if[neg == 1] {
        if[v <= 2147483648] {
            return 1;
        };
        return 0;
    };
    if[v < 2147483648] {
        return 1;
    };
    return 0;
}

// RBP_MEM: x is [rbp [-+]?\d+] or [var_\w+] (a stack or global slot)
declare func[rbp_mem(x[ptr])] return[int] {
    expr[n] = cstr_len[x];
    if[n < 3 || deref[x] != 91 || deref[x + n - 1] != 93] {
        return 0;
    };
    mut expr[k] = 0;
    if[range_is[x + 1, 4, "rbp "] == 1] {
        op set[k] = 5;
        if[deref[x + k] == 45 || deref[x + k] == 43] {
            op set[k] += 1;
        };
        if[k >= n - 1] {
            return 0;
        };
        limit[][k < n - 1][k += 1] {
            if[is_digit[deref[x + k]] == 0] {
                return 0;
            };
        };
        return 1;
    };
    if[range_is[x + 1, 4, "var_"] == 1] {
        op set[k] = 5;
        if[k >= n - 1] {
            return 0;
        };
        limit[][k < n - 1][k += 1] {
            if[is_wordc[deref[x + k]] == 0] {
                return 0;
            };
        };
        return 1;
    };
    return 0;
}

// var_word(p, n): p[0..n) is var_\w+ in full
declare func[var_word(p[ptr], n[int])] return[int] {
    if[n < 5 || range_is[p, 4, "var_"] == 0] {
        return 0;
    };
    mut expr[k] = 4;
    limit[][k < n][k += 1] {
        if[is_wordc[deref[p + k]] == 0] {
            return 0;
        };
    };
    return 1;
}

// MNEMONIC.match(s): s's leading word is an instruction the passes know
declare func[mnem_match(s[ptr])] return[int] {
    mut expr[n] = 0;
    limit[][deref[s + n] != 0 && is_wordc[deref[s + n]] == 1][n += 1] { };
    if[n == 0] {
        return 0;
    };
    if[deref[s] == 106 && n >= 2] {
        return 1;
    };
    if[n > 3 && range_is[s, 3, "set"] == 1] {
        return 1;
    };
    if[range_is[s, n, "mov"] == 1 || range_is[s, n, "movzx"] == 1 || range_is[s, n, "movsx"] == 1 || range_is[s, n, "movsxd"] == 1 || range_is[s, n, "lea"] == 1 || range_is[s, n, "push"] == 1 || range_is[s, n, "pop"] == 1 || range_is[s, n, "add"] == 1 || range_is[s, n, "sub"] == 1 || range_is[s, n, "imul"] == 1] {
        return 1;
    };
    if[range_is[s, n, "idiv"] == 1 || range_is[s, n, "div"] == 1 || range_is[s, n, "mul"] == 1 || range_is[s, n, "cqo"] == 1 || range_is[s, n, "cmp"] == 1 || range_is[s, n, "test"] == 1 || range_is[s, n, "and"] == 1 || range_is[s, n, "or"] == 1 || range_is[s, n, "xor"] == 1 || range_is[s, n, "not"] == 1 || range_is[s, n, "neg"] == 1 || range_is[s, n, "shl"] == 1 || range_is[s, n, "shr"] == 1] {
        return 1;
    };
    if[range_is[s, n, "sar"] == 1 || range_is[s, n, "inc"] == 1 || range_is[s, n, "dec"] == 1 || range_is[s, n, "call"] == 1 || range_is[s, n, "ret"] == 1 || range_is[s, n, "syscall"] == 1 || range_is[s, n, "leave"] == 1 || range_is[s, n, "rep"] == 1 || range_is[s, n, "movsb"] == 1 || range_is[s, n, "cld"] == 1] {
        return 1;
    };
    return 0;
}

// ── lines ───────────────────────────────────────────────────────────────

// a line record for the text t (kept as the line's output text)
declare func[ln_new(t[ptr])] return[ptr] {
    expr[l] = pp_alloc[LN_SIZE];
    op set[qword[l + LN_ORIG]] = t;
    expr[s] = strip_range[t, cstr_len[t]];
    op set[qword[l + LN_S]] = s;
    expr[n] = cstr_len[s];
    // operands: 'op dst, src'
    expr[sp] = index_of[s, 32];
    if[sp < 0] {
        op set[qword[l + LN_OP]] = s;
        op set[qword[l + LN_DST]] = "";
        op set[qword[l + LN_SRC]] = "";
    } else {
        op set[qword[l + LN_OP]] = cstr_of[s, sp];
        expr[rest] = s + sp + 1;
        expr[cm] = index_of[rest, 44];
        if[cm < 0] {
            op set[qword[l + LN_DST]] = strip_range[rest, cstr_len[rest]];
            op set[qword[l + LN_SRC]] = "";
        } else {
            op set[qword[l + LN_DST]] = strip_range[rest, cm];
            op set[qword[l + LN_SRC]] = strip_range[rest + cm + 1, cstr_len[rest + cm + 1]];
        };
    };
    // the first two whitespace-separated words, and how many there are
    op set[qword[l + LN_W0]] = "";
    op set[qword[l + LN_W1]] = "";
    mut expr[nw] = 0;
    mut expr[k] = 0;
    limit[][k < n && nw < 3][] {
        if[is_ws[deref[s + k]] == 1] {
            op set[k] += 1;
        } else {
            mut expr[j] = k;
            limit[][j < n && is_ws[deref[s + j]] == 0][j += 1] { };
            if[nw == 0] {
                op set[qword[l + LN_W0]] = cstr_of[s + k, j - k];
            } elif[nw == 1] {
                op set[qword[l + LN_W1]] = cstr_of[s + k, j - k];
            };
            op set[nw] += 1;
            op set[k] = j;
        };
    };
    op set[qword[l + LN_NW]] = nw;
    op set[qword[l + LN_LABEL]] = 0;
    if[n > 0 && deref[s + n - 1] == 58 && index_of[s, 32] < 0] {
        op set[qword[l + LN_LABEL]] = 1;
    };
    op set[qword[l + LN_MNEM]] = mnem_match[s];
    return l;
}

declare func[ln_s(l[ptr])] return[ptr] {
    return qword[l + LN_S];
}

// growable vector of pointers: +0 data, +8 length, +16 capacity
declare func[pv_new(cap0[int])] return[ptr] {
    mut expr[c] = cap0;
    if[c < 16] {
        op set[c] = 16;
    };
    expr[v] = pp_alloc[24];
    op set[qword[v]] = pp_alloc[c * 8];
    op set[qword[v + 8]] = 0;
    op set[qword[v + 16]] = c;
    return v;
}

declare func[pv_push(v[ptr], x[ptr])] return[void] {
    expr[n] = qword[v + 8];
    if[n == qword[v + 16]] {
        expr[d] = pp_alloc[n * 16];
        eval pp_copy[d, qword[v], n * 8];
        op set[qword[v]] = d;
        op set[qword[v + 16]] = n * 2;
    };
    op set[qword[qword[v] + n * 8]] = x;
    op set[qword[v + 8]] = n + 1;
}

declare func[pv_len(v[ptr])] return[int] {
    return qword[v + 8];
}

declare func[pv_at(v[ptr], i[int])] return[ptr] {
    return qword[qword[v] + i * 8];
}

// the lines of two vectors have the same text
declare func[lines_equal(a[ptr], b[ptr])] return[int] {
    expr[n] = pv_len[a];
    if[n != pv_len[b]] {
        return 0;
    };
    mut expr[k] = 0;
    limit[][k < n][k += 1] {
        if[cstr_eq[qword[pv_at[a, k] + LN_ORIG], qword[pv_at[b, k] + LN_ORIG]] == 0] {
            return 0;
        };
    };
    return 1;
}

// ── string-keyed hash map (labels, const slots) ─────────────────────────
// +0 table, +8 capacity (a power of two); an entry is key, value (16 bytes)

declare func[str_hash(s[ptr])] return[int] {
    mut expr[h] = 1469598103934665603;
    mut expr[k] = 0;
    limit[][deref[s + k] != 0][k += 1] {
        op set[h] = (h ^ deref[s + k]) * 1099511628211;
    };
    return h & 9223372036854775807;
}

declare func[map_new(count[int])] return[ptr] {
    mut expr[c] = 64;
    limit[][c < count * 2][] {
        op set[c] = c * 2;
    };
    expr[m] = pp_alloc[16];
    op set[qword[m]] = pp_alloc[c * 16];
    op set[qword[m + 8]] = c;
    return m;
}

// the entry for key k: the matching one, or the empty one where it belongs
declare func[map_slot(m[ptr], k[ptr])] return[ptr] {
    expr[mask] = qword[m + 8] - 1;
    mut expr[i] = str_hash[k] & mask;
    limit[][][] {
        expr[e] = qword[m] + i * 16;
        if[qword[e] == 0] {
            return e;
        };
        if[cstr_eq[qword[e], k] == 1] {
            return e;
        };
        op set[i] = (i + 1) & mask;
    };
    return 0;
}

// map_put: insert or overwrite (the map was sized for every key up front)
declare func[map_put(m[ptr], k[ptr], v[int])] return[void] {
    expr[e] = map_slot[m, k];
    op set[qword[e]] = k;
    op set[qword[e + 8]] = v;
}

declare func[map_has(m[ptr], k[ptr])] return[int] {
    if[qword[map_slot[m, k]] == 0] {
        return 0;
    };
    return 1;
}

// the value for k, or dflt when k is absent
declare func[map_get(m[ptr], k[ptr], dflt[int])] return[int] {
    expr[e] = map_slot[m, k];
    if[qword[e] == 0] {
        return dflt;
    };
    return qword[e + 8];
}

// ── the liveness scan ───────────────────────────────────────────────────

declare func[line_at(k[int])] return[ptr] {
    if[k < G_n] {
        return pv_at[G_lines, k];
    };
    return G_empty;
}

// the line index of label name t, or -1
declare func[lab_find(t[ptr])] return[int] {
    return map_get[G_labels, t, 0 - 1];
}

declare func[seen_has(key[int])] return[int] {
    mut expr[i] = (key * 40503) & (SEEN_CAP - 1);
    limit[][][] {
        expr[e] = G_seen + i * 16;
        if[qword[e + 8] != G_gen] {
            return 0;
        };
        if[qword[e] == key] {
            return 1;
        };
        op set[i] = (i + 1) & (SEEN_CAP - 1);
    };
    return 0;
}

declare func[seen_add(key[int])] return[void] {
    mut expr[i] = (key * 40503) & (SEEN_CAP - 1);
    limit[][][] {
        expr[e] = G_seen + i * 16;
        if[qword[e + 8] != G_gen] {
            op set[qword[e]] = key;
            op set[qword[e + 8]] = G_gen;
            return;
        };
        if[qword[e] == key] {
            return;
        };
        op set[i] = (i + 1) & (SEEN_CAP - 1);
    };
}

// a fresh scan: an empty visited set and a budget of 400 steps
declare func[scan_reset()] return[void] {
    op set[G_gen] += 1;
    op set[G_budget] = 400;
}

declare func[flag_reader(s[ptr])] return[int] {
    if[deref[s] == 106 || starts[s, "set"] == 1 || starts[s, "cmov"] == 1 || starts[s, "adc "] == 1 || starts[s, "sbb "] == 1] {
        return 1;
    };
    return 0;
}

declare func[flag_writer(s[ptr])] return[int] {
    if[starts[s, "cmp "] == 1 || starts[s, "test "] == 1 || starts[s, "add "] == 1 || starts[s, "sub "] == 1 || starts[s, "and "] == 1 || starts[s, "or "] == 1 || starts[s, "xor "] == 1] {
        return 1;
    };
    if[starts[s, "imul "] == 1 || starts[s, "inc "] == 1 || starts[s, "dec "] == 1 || starts[s, "neg "] == 1 || starts[s, "shl "] == 1 || starts[s, "shr "] == 1 || starts[s, "sar "] == 1] {
        return 1;
    };
    return 0;
}

// reads_implicitly(line, r): the instruction reads r without naming it
declare func[reads_implicitly(l[ptr], r[int])] return[int] {
    expr[o] = qword[l + LN_OP];
    if[r == R_CX] {
        if[cstr_eq[o, "rep"] == 1 || cstr_eq[o, "repe"] == 1 || cstr_eq[o, "repne"] == 1 || cstr_eq[o, "loop"] == 1 || cstr_eq[o, "loope"] == 1 || cstr_eq[o, "loopne"] == 1 || cstr_eq[o, "jrcxz"] == 1 || cstr_eq[o, "jecxz"] == 1 || cstr_eq[o, "cpuid"] == 1] {
            return 1;
        };
        return 0;
    };
    if[r != R_AX] {
        if[cstr_eq[o, "cpuid"] == 1 || cstr_eq[o, "xlat"] == 1 || cstr_eq[o, "xlatb"] == 1] {
            return 1;
        };
        return 0;
    };
    if[cstr_eq[o, "cqo"] == 1 || cstr_eq[o, "cdq"] == 1 || cstr_eq[o, "cdqe"] == 1 || cstr_eq[o, "cwde"] == 1 || cstr_eq[o, "cwd"] == 1 || cstr_eq[o, "idiv"] == 1 || cstr_eq[o, "div"] == 1 || cstr_eq[o, "mul"] == 1 || cstr_eq[o, "lahf"] == 1 || cstr_eq[o, "sahf"] == 1 || cstr_eq[o, "cpuid"] == 1 || cstr_eq[o, "syscall"] == 1] {
        return 1;
    };
    if[cstr_eq[o, "xlat"] == 1 || cstr_eq[o, "xlatb"] == 1 || cstr_eq[o, "rep"] == 1 || cstr_eq[o, "repe"] == 1 || cstr_eq[o, "repne"] == 1 || cstr_eq[o, "stosb"] == 1 || cstr_eq[o, "stosw"] == 1 || cstr_eq[o, "stosd"] == 1 || cstr_eq[o, "stosq"] == 1 || cstr_eq[o, "scasb"] == 1 || cstr_eq[o, "scasq"] == 1 || cstr_eq[o, "in"] == 1 || cstr_eq[o, "out"] == 1 || cstr_eq[o, "cmpxchg"] == 1] {
        return 1;
    };
    // the one-operand imul
    if[cstr_eq[o, "imul"] == 1 && deref[qword[l + LN_SRC]] == 0] {
        return 1;
    };
    return 0;
}

// writes_fully(line, r): the instruction overwrites all of r without reading it
declare func[writes_fully(l[ptr], r[int])] return[int] {
    expr[o] = qword[l + LN_OP];
    expr[d] = qword[l + LN_DST];
    expr[sr] = qword[l + LN_SRC];
    expr[rn] = reg_name[r];
    if[cstr_eq[o, "mov"] == 1 || cstr_eq[o, "lea"] == 1 || cstr_eq[o, "movzx"] == 1 || cstr_eq[o, "movsx"] == 1 || cstr_eq[o, "movsxd"] == 1 || cstr_eq[o, "pop"] == 1] {
        if[cstr_eq[d, rn] == 1 && has_reg[sr, r] == 0] {
            return 1;
        };
        return 0;
    };
    if[cstr_eq[o, "xor"] == 1] {
        if[has_reg[d, r] == 1 && cstr_eq[d, sr] == 1] {
            if[cstr_eq[d, rn] == 1 || cstr_eq[d, cat2["e", rn + 1]] == 1] {
                return 1;
            };
        };
        return 0;
    };
    return 0;
}

// dead_after(i, r, flags): on every path from line i, r is fully written
// before it is read and (when flags) the flags are written before they are
// read. Conditional branches are explored on both sides (depth-first, with
// the visited set and the step budget of the current scan). A call writes
// rax (its result) and reads neither rax nor rbx: Sigma passes arguments in
// rdi/rsi/rdx/rcx/r8/r9 only, and extern calls clear eax themselves first.
// rbx may or may not survive the call, so the scan continues past it. ret
// reads rax (the result); rbx is dead there (no caller of Sigma code relies
// on it, and the shims' exported entry points restore it themselves).
declare func[dead_after(i[int], r[int], flags[int])] return[int] {
    mut expr[reg_done] = 0;
    mut expr[flags_done] = 1;
    if[flags == 1] {
        op set[flags_done] = 0;
    };
    mut expr[k] = i;
    limit[][k < G_n][] {
        op set[G_budget] -= 1;
        if[G_budget < 0] {
            return 0;
        };
        expr[l] = pv_at[G_lines, k];
        expr[s] = qword[l + LN_S];
        op set[k] += 1;
        if[deref[s] == 0 || qword[l + LN_LABEL] == 1] {
            // a blank line or a label: nothing happens
        } else {
            expr[o] = qword[l + LN_W0];
            if[cstr_eq[o, "jmp"] == 1] {
                expr[t] = lab_find[qword[l + LN_W1]];
                if[t < 0] {
                    return 0;
                };
                expr[key] = t * 8 + reg_done * 2 + flags_done;
                if[seen_has[key] == 1] {
                    // already being proven on this path
                    return 1;
                };
                eval seen_add[key];
                op set[k] = t;
            } elif[flags_done == 0 && flag_reader[s] == 1] {
                return 0;
            } elif[deref[o] == 106] {
                // conditional branch: both successors must agree
                expr[t2] = lab_find[qword[l + LN_W1]];
                if[t2 < 0] {
                    return 0;
                };
                if[reg_done == 1 && flags_done == 1] {
                    return 1;
                };
                expr[key2] = t2 * 8 + reg_done * 2 + flags_done;
                if[seen_has[key2] == 0] {
                    eval seen_add[key2];
                    if[dead_from[t2, r, flags, reg_done, flags_done] == 0] {
                        return 0;
                    };
                };
            } elif[cstr_eq[o, "ret"] == 1] {
                if[reg_done == 1 || r != R_AX] {
                    return 1;
                };
                return 0;
            } elif[cstr_eq[o, "syscall"] == 1 || cstr_eq[o, "leave"] == 1] {
                return 0;
            } elif[cstr_eq[o, "call"] == 1] {
                if[r == R_AX && reg_done == 0] {
                    // the call's result
                    op set[reg_done] = 1;
                };
                // callees clobber the flags
                op set[flags_done] = 1;
                if[reg_done == 1] {
                    return 1;
                };
            } else {
                if[reg_done == 0] {
                    if[reads_implicitly[l, r] == 1] {
                        return 0;
                    };
                    if[writes_fully[l, r] == 1] {
                        op set[reg_done] = 1;
                    } elif[has_reg[s, r] == 1] {
                        return 0;
                    };
                };
                if[flags_done == 0 && flag_writer[s] == 1] {
                    op set[flags_done] = 1;
                };
                if[reg_done == 1 && flags_done == 1] {
                    return 1;
                };
            };
        };
    };
    return 0;
}

// dead_after for a branch target, given what is already proven
declare func[dead_from(i[int], r[int], flags[int], reg_done[int], flags_done[int])] return[int] {
    if[reg_done == 1 && flags_done == 1] {
        return 1;
    };
    if[reg_done == 1] {
        return flags_dead[i];
    };
    if[flags == 1 && flags_done == 0] {
        return dead_after[i, r, 1];
    };
    return dead_after[i, r, 0];
}

// flags_dead(i): on every path from line i the flags are written before read
declare func[flags_dead(i[int])] return[int] {
    mut expr[k] = i;
    limit[][k < G_n][] {
        op set[G_budget] -= 1;
        if[G_budget < 0] {
            return 0;
        };
        expr[l] = pv_at[G_lines, k];
        expr[s] = qword[l + LN_S];
        op set[k] += 1;
        if[deref[s] == 0 || qword[l + LN_LABEL] == 1] {
            // nothing happens
        } else {
            expr[o] = qword[l + LN_W0];
            if[cstr_eq[o, "jmp"] == 1] {
                expr[t] = lab_find[qword[l + LN_W1]];
                if[t < 0] {
                    return 0;
                };
                if[seen_has[t * 8 + 4] == 1] {
                    return 1;
                };
                eval seen_add[t * 8 + 4];
                op set[k] = t;
            } elif[flag_reader[s] == 1] {
                return 0;
            } elif[cstr_eq[o, "call"] == 1 || flag_writer[s] == 1] {
                return 1;
            } elif[cstr_eq[o, "ret"] == 1 || cstr_eq[o, "syscall"] == 1 || cstr_eq[o, "leave"] == 1] {
                return 0;
            };
        };
    };
    return 0;
}

// a fresh dead_after / flags_dead scan
declare func[dead(i[int], r[int], flags[int])] return[int] {
    eval scan_reset[];
    return dead_after[i, r, flags];
}

declare func[flags_dead0(i[int])] return[int] {
    eval scan_reset[];
    return flags_dead[i];
}

// ── rewrite ─────────────────────────────────────────────────────────────

declare func[inverse_cc(c[ptr])] return[ptr] {
    if[cstr_eq[c, "e"] == 1] { return "ne"; };
    if[cstr_eq[c, "ne"] == 1] { return "e"; };
    if[cstr_eq[c, "l"] == 1] { return "ge"; };
    if[cstr_eq[c, "ge"] == 1] { return "l"; };
    if[cstr_eq[c, "g"] == 1] { return "le"; };
    if[cstr_eq[c, "le"] == 1] { return "g"; };
    if[cstr_eq[c, "b"] == 1] { return "ae"; };
    if[cstr_eq[c, "ae"] == 1] { return "b"; };
    if[cstr_eq[c, "a"] == 1] { return "be"; };
    if[cstr_eq[c, "be"] == 1] { return "a"; };
    return 0;
}

declare func[is_arg_reg(r[ptr])] return[int] {
    if[cstr_eq[r, "rdi"] == 1 || cstr_eq[r, "rsi"] == 1 || cstr_eq[r, "rdx"] == 1 || cstr_eq[r, "rcx"] == 1 || cstr_eq[r, "r8"] == 1 || cstr_eq[r, "r9"] == 1 || cstr_eq[r, "rbx"] == 1] {
        return 1;
    };
    return 0;
}

declare func[is_alu(o[ptr])] return[int] {
    if[cstr_eq[o, "cmp"] == 1 || cstr_eq[o, "add"] == 1 || cstr_eq[o, "sub"] == 1 || cstr_eq[o, "and"] == 1 || cstr_eq[o, "or"] == 1 || cstr_eq[o, "xor"] == 1] {
        return 1;
    };
    return 0;
}

// the access a null check guards (NULL_CHECKED_ACCESS)
declare func[null_access(s[ptr])] return[int] {
    if[cstr_eq[s, "mov rax, [rax]"] == 1 || cstr_eq[s, "movzx rax, byte [rax]"] == 1 || cstr_eq[s, "pop rbx"] == 1] {
        return 1;
    };
    return 0;
}

// a line that ends the straight stretch S of `push rax / S / pop rbx`
declare func[stretch_stop(l[ptr])] return[int] {
    expr[x] = qword[l + LN_S];
    if[deref[x] == 0 || qword[l + LN_LABEL] == 1] {
        return 1;
    };
    if[starts[x, "push"] == 1 || starts[x, "pop"] == 1 || starts[x, "call"] == 1 || starts[x, "ret"] == 1 || deref[x] == 106 || starts[x, "syscall"] == 1 || starts[x, "leave"] == 1 || starts[x, "section"] == 1 || starts[x, "global"] == 1] {
        return 1;
    };
    if[contains[x, "rsp"] == 1 || has_reg[x, R_BX] == 1 || qword[l + LN_MNEM] == 0] {
        return 1;
    };
    return 0;
}

declare func[emit(outv[ptr], t[ptr])] return[void] {
    eval pv_push[outv, ln_new[t]];
}

// the rewrite at line i: appends its output to outv, returns the next line
declare func[rw_at(i[int], outv[ptr])] return[int] {
    expr[l] = line_at[i];
    expr[s] = qword[l + LN_S];
    expr[o] = qword[l + LN_OP];
    expr[d] = qword[l + LN_DST];
    expr[sr] = qword[l + LN_SRC];
    expr[l1] = line_at[i + 1];
    expr[s1] = qword[l1 + LN_S];

    // null check before an access
    if[G_keep_null == 0 && cstr_eq[s, "cmp rax, 0"] == 1 && cstr_eq[s1, "je L_null_deref_fail"] == 1 && null_access[ln_s[line_at[i + 2]]] == 1] {
        return i + 2;
    };

    // materialized comparison feeding a branch
    if[starts[s, "set"] == 1 && ends[s, " al"] == 1] {
        expr[inv] = inverse_cc[o + 3];
        if[inv != 0 && cstr_eq[s1, "movzx rax, al"] == 1 && cstr_eq[ln_s[line_at[i + 2]], "cmp rax, 0"] == 1 && starts[ln_s[line_at[i + 3]], "je "] == 1] {
            expr[tgt] = qword[line_at[i + 3] + LN_W1];
            expr[t] = lab_find[tgt];
            if[t >= 0 && dead[t, R_AX, 1] == 1 && dead[i + 4, R_AX, 1] == 1] {
                eval emit[outv, cat4["    j", inv, " ", tgt]];
                return i + 4;
            };
        };
    };

    // stack-machine push/pop traffic
    if[cstr_eq[s, "push rax"] == 1] {
        expr[w0] = s1;
        expr[w1] = ln_s[line_at[i + 2]];
        expr[w2] = ln_s[line_at[i + 3]];
        expr[w3] = ln_s[line_at[i + 4]];
        if[cstr_eq[w0, "pop rax"] == 1] {
            return i + 2;
        };
        if[starts[w0, "mov rax, "] == 1 && contains[w0, "rsp"] == 0 && cstr_eq[w1, "mov rbx, rax"] == 1 && cstr_eq[w2, "pop rax"] == 1] {
            eval emit[outv, cat2["    mov rbx, ", w0 + 9]];
            return i + 4;
        };
        // two-operand setup (call arguments): push a / b -> R2 / pop R1
        if[starts[w0, "mov rax, "] == 1 && contains[w0, "rsp"] == 0] {
            expr[x] = w0 + 9;
            expr[la] = line_at[i + 2];
            expr[lb] = line_at[i + 3];
            expr[r2] = qword[la + LN_DST];
            expr[r1] = qword[lb + LN_DST];
            if[cstr_eq[qword[la + LN_OP], "mov"] == 1 && cstr_eq[qword[la + LN_SRC], "rax"] == 1 && cstr_eq[qword[lb + LN_OP], "pop"] == 1 && deref[qword[lb + LN_SRC]] == 0 && is_arg_reg[r1] == 1 && is_arg_reg[r2] == 1 && cstr_eq[r1, r2] == 0 && has_word[x, r1] == 0 && dead[i + 4, R_AX, 0] == 1] {
                eval emit[outv, cat3["    mov ", r1, ", rax"]];
                eval emit[outv, cat4["    mov ", r2, ", ", x]];
                return i + 4;
            };
        };
        if[starts[w0, "mov rax, "] == 1 && cstr_eq[w1, "push rax"] == 1 && cstr_eq[w2, "pop rbx"] == 1 && cstr_eq[w3, "pop rax"] == 1 && contains[w0, "rsp"] == 0] {
            eval emit[outv, cat2["    mov rbx, ", w0 + 9]];
            return i + 5;
        };
        if[starts[w0, "pop r"] == 1 && qword[l1 + LN_NW] == 2] {
            eval emit[outv, cat3["    mov ", qword[l1 + LN_W1], ", rax"]];
            return i + 2;
        };
    };

    // jmp L / L:
    if[starts[s, "jmp "] == 1] {
        expr[n1] = cstr_len[s1];
        if[n1 == cstr_len[s] - 3 && deref[s1 + n1 - 1] == 58 && range_is[s1, n1 - 1, s + 4] == 1] {
            return i + 1;
        };
    };

    // displacement folded into the load
    if[cstr_eq[o, "add"] == 1 && cstr_eq[d, "rax"] == 1 && imm32[sr] == 1] {
        if[cstr_eq[s1, "mov rax, [rax]"] == 1 && flags_dead0[i + 2] == 1] {
            eval emit[outv, cat3["    mov rax, [rax + ", sr, "]"]];
            return i + 2;
        };
        if[cstr_eq[s1, "movzx rax, byte [rax]"] == 1 && flags_dead0[i + 2] == 1] {
            eval emit[outv, cat3["    movzx rax, byte [rax + ", sr, "]"]];
            return i + 2;
        };
    };

    // the dword mask x & 0xFFFFFFFF
    if[cstr_eq[s, "mov rbx, 4294967295"] == 1 && cstr_eq[s1, "and rax, rbx"] == 1 && dead[i + 2, R_BX, 0] == 1 && flags_dead0[i + 2] == 1] {
        eval emit[outv, "    mov eax, eax"];
        return i + 2;
    };

    // push rax / S / pop rbx  ->  mov rbx, rax / S, for a short straight
    // stretch S that never touches rbx or the stack
    if[cstr_eq[s, "push rax"] == 1] {
        mut expr[k] = i + 1;
        limit[][k < G_n && k <= i + 8 && stretch_stop[line_at[k]] == 0][k += 1] { };
        if[k > i + 1 && cstr_eq[ln_s[line_at[k]], "pop rbx"] == 1] {
            eval emit[outv, "    mov rbx, rax"];
            mut expr[j] = i + 1;
            limit[][j < k][j += 1] {
                eval pv_push[outv, pv_at[G_lines, j]];
            };
            return k + 1;
        };
    };

    // displacement folded into a store through rax
    if[cstr_eq[o, "add"] == 1 && cstr_eq[d, "rax"] == 1 && imm32[sr] == 1] {
        expr[nd] = qword[l1 + LN_DST];
        expr[ns] = qword[l1 + LN_SRC];
        if[cstr_eq[qword[l1 + LN_OP], "mov"] == 1 && (cstr_eq[nd, "[rax]"] == 1 || cstr_eq[nd, "byte [rax]"] == 1 || cstr_eq[nd, "qword [rax]"] == 1) && deref[ns] != 0 && has_reg[ns, R_AX] == 0 && dead[i + 2, R_AX, 1] == 1] {
            // nd with its "[rax]" (always at the end) widened
            expr[pre] = cstr_of[nd, cstr_len[nd] - 5];
            eval emit[outv, cat6["    mov ", pre, "[rax + ", sr, "], ", ns]];
            return i + 2;
        };
    };

    // a value loaded into rax only to be copied to another register
    if[cstr_eq[o, "mov"] == 1 && cstr_eq[d, "rax"] == 1 && deref[sr] != 0 && contains[sr, "rsp"] == 0] {
        expr[nd2] = qword[l1 + LN_DST];
        if[cstr_eq[qword[l1 + LN_OP], "mov"] == 1 && cstr_eq[qword[l1 + LN_SRC], "rax"] == 1 && is_arg_reg[nd2] == 1 && has_word[sr, nd2] == 0 && dead[i + 2, R_AX, 0] == 1] {
            eval emit[outv, cat4["    mov ", nd2, ", ", sr]];
            return i + 2;
        };
    };

    // store then reload of the same slot
    if[cstr_eq[o, "mov"] == 1 && rbp_mem[d] == 1 && cstr_eq[sr, "rax"] == 1 && cstr_eq[s1, cat2["mov rax, ", d]] == 1] {
        eval pv_push[outv, l];
        return i + 2;
    };

    if[cstr_eq[o, "mov"] == 1 && cstr_eq[d, "rax"] == 1 && imm32[sr] == 1] {
        expr[no] = qword[l1 + LN_OP];
        expr[nd3] = qword[l1 + LN_DST];
        expr[ns3] = qword[l1 + LN_SRC];
        // compound update of a slot whose value is reloaded right after
        if[(cstr_eq[no, "add"] == 1 || cstr_eq[no, "sub"] == 1) && rbp_mem[nd3] == 1 && cstr_eq[ns3, "rax"] == 1 && cstr_eq[ln_s[line_at[i + 2]], cat2["mov rax, ", nd3]] == 1] {
            eval emit[outv, cat6["    ", no, " qword ", nd3, ", ", sr]];
            return i + 2;
        };
        // immediate store
        if[cstr_eq[no, "mov"] == 1 && rbp_mem[nd3] == 1 && cstr_eq[ns3, "rax"] == 1 && dead[i + 2, R_AX, 0] == 1] {
            eval emit[outv, cat4["    mov qword ", nd3, ", ", sr]];
            return i + 2;
        };
    };

    // immediate / slot operand routed through rbx
    if[cstr_eq[o, "mov"] == 1 && cstr_eq[d, "rbx"] == 1 && (imm32[sr] == 1 || rbp_mem[sr] == 1)] {
        expr[no4] = qword[l1 + LN_OP];
        if[is_alu[no4] == 1 && cstr_eq[qword[l1 + LN_DST], "rax"] == 1 && cstr_eq[qword[l1 + LN_SRC], "rbx"] == 1 && dead[i + 2, R_BX, 0] == 1] {
            eval emit[outv, cat4["    ", no4, " rax, ", sr]];
            return i + 2;
        };
        if[cstr_eq[no4, "imul"] == 1 && cstr_eq[qword[l1 + LN_DST], "rax"] == 1 && cstr_eq[qword[l1 + LN_SRC], "rbx"] == 1 && imm32[sr] == 1 && dead[i + 2, R_BX, 0] == 1] {
            eval emit[outv, cat2["    imul rax, rax, ", sr]];
            return i + 2;
        };
    };

    // the extern-call stack alignment, for a callee defined in this file
    // (Sigma functions and shim thunks need no 16-byte alignment and take
    // no argument in rax)
    if[cstr_eq[s, "mov rax, rsp"] == 1 && cstr_eq[s1, "and rax, 15"] == 1 && cstr_eq[ln_s[line_at[i + 2]], "sub rsp, rax"] == 1 && cstr_eq[ln_s[line_at[i + 3]], "mov [ffi_align_slot], rax"] == 1 && cstr_eq[ln_s[line_at[i + 4]], "xor eax, eax"] == 1] {
        expr[cl] = ln_s[line_at[i + 5]];
        if[starts[cl, "call "] == 1 && lab_find[cl + 5] >= 0 && cstr_eq[ln_s[line_at[i + 6]], "mov rcx, [ffi_align_slot]"] == 1 && cstr_eq[ln_s[line_at[i + 7]], "add rsp, rcx"] == 1 && dead[i + 8, R_CX, 1] == 1] {
            eval emit[outv, cat2["    ", cl]];
            return i + 8;
        };
    };

    // compare a slot against an immediate without loading it
    if[cstr_eq[o, "mov"] == 1 && cstr_eq[d, "rax"] == 1 && rbp_mem[sr] == 1] {
        expr[ns5] = qword[l1 + LN_SRC];
        if[cstr_eq[qword[l1 + LN_OP], "cmp"] == 1 && cstr_eq[qword[l1 + LN_DST], "rax"] == 1 && imm32[ns5] == 1 && dead[i + 2, R_AX, 0] == 1] {
            eval emit[outv, cat4["    cmp qword ", sr, ", ", ns5]];
            return i + 2;
        };
    };

    // a load whose value is never used
    if[cstr_eq[o, "mov"] == 1 || cstr_eq[o, "movzx"] == 1 || cstr_eq[o, "lea"] == 1] {
        expr[rd] = reg_of[d];
        if[rd >= 0 && deref[sr] != 0 && has_reg[sr, rd] == 0 && dead[i + 1, rd, 0] == 1] {
            return i + 1;
        };
    };

    eval pv_push[outv, l];
    return i + 1;
}

declare func[rewrite(lines[ptr])] return[ptr] {
    op set[G_lines] = lines;
    op set[G_n] = pv_len[lines];
    mut expr[nl] = 0;
    mut expr[k] = 0;
    limit[][k < G_n][k += 1] {
        if[qword[pv_at[lines, k] + LN_LABEL] == 1] {
            op set[nl] += 1;
        };
    };
    op set[G_labels] = map_new[nl];
    op set[k] = 0;
    limit[][k < G_n][k += 1] {
        expr[l] = pv_at[lines, k];
        if[qword[l + LN_LABEL] == 1] {
            expr[s] = qword[l + LN_S];
            eval map_put[G_labels, cstr_of[s, cstr_len[s] - 1], k];
        };
    };
    expr[outv] = pv_new[G_n];
    mut expr[i] = 0;
    limit[][i < G_n][] {
        op set[i] = rw_at[i, outv];
    };
    return outv;
}

// ── whole-file passes ───────────────────────────────────────────────────

// Instructions in .text after an unconditional ret/jmp, up to the next
// label, can never run (no label means no jump lands there). Directives
// and data in that stretch (string literals, section switches) stay.
declare func[drop_unreachable(lines[ptr])] return[ptr] {
    expr[outv] = pv_new[pv_len[lines]];
    mut expr[dead_code] = 0;
    mut expr[text] = 1;
    mut expr[k] = 0;
    limit[][k < pv_len[lines]][k += 1] {
        expr[l] = pv_at[lines, k];
        expr[s] = qword[l + LN_S];
        if[starts[s, "section "] == 1] {
            op set[text] = 0;
            if[cstr_eq[qword[l + LN_W1], ".text"] == 1] {
                op set[text] = 1;
            };
            eval pv_push[outv, l];
        } elif[qword[l + LN_LABEL] == 1] {
            op set[dead_code] = 0;
            eval pv_push[outv, l];
        } elif[text == 1 && qword[l + LN_MNEM] == 1] {
            if[dead_code == 0] {
                if[cstr_eq[s, "ret"] == 1 || starts[s, "jmp "] == 1] {
                    op set[dead_code] = 1;
                };
                eval pv_push[outv, l];
            };
        } else {
            eval pv_push[outv, l];
        };
    };
    return outv;
}

// var_X resq 1  ->  "var_X", else 0
declare func[resq_slot(s[ptr])] return[ptr] {
    expr[n] = cstr_len[s];
    if[n < 12 || range_is[s + n - 7, 7, " resq 1"] == 0] {
        return 0;
    };
    if[var_word[s, n - 7] == 0] {
        return 0;
    };
    return cstr_of[s, n - 7];
}

// var_X:  ->  "var_X", else 0
declare func[label_slot(s[ptr])] return[ptr] {
    expr[n] = cstr_len[s];
    if[n < 6 || deref[s + n - 1] != 58 || var_word[s, n - 1] == 0] {
        return 0;
    };
    return cstr_of[s, n - 1];
}

// dq N (N = -?\d+)  ->  "N", else 0
declare func[dq_value(s[ptr])] return[ptr] {
    if[starts[s, "dq "] == 0] {
        return 0;
    };
    expr[v] = s + 3;
    mut expr[k] = 0;
    if[deref[v] == 45] {
        op set[k] = 1;
    };
    if[is_digit[deref[v + k]] == 0] {
        return 0;
    };
    limit[][deref[v + k] != 0][k += 1] {
        if[is_digit[deref[v + k]] == 0] {
            return 0;
        };
    };
    return v;
}

// A var_X slot that is never written and whose address is never taken
// holds its initial value forever: replace its loads with that value
// (`var_X:` + `dq N` in .data, or `var_X resq 1` = 0 in .bss).
declare func[fold_constant_slots(lines[ptr])] return[ptr] {
    expr[n] = pv_len[lines];
    expr[values] = map_new[n];
    mut expr[k] = 0;
    limit[][k < n][k += 1] {
        expr[s] = qword[pv_at[lines, k] + LN_S];
        expr[r] = resq_slot[s];
        if[r != 0] {
            eval map_put[values, r, as_ptr["0"]];
        };
        expr[lb] = label_slot[s];
        if[lb != 0 && k + 1 < n] {
            expr[dv] = dq_value[qword[pv_at[lines, k + 1] + LN_S]];
            if[dv != 0] {
                eval map_put[values, lb, dv];
            };
        };
    };
    // uses: 1 while every use of the slot is a plain read
    expr[uses] = map_new[n];
    op set[k] = 0;
    limit[][k < n][k += 1] {
        expr[l] = pv_at[lines, k];
        if[qword[l + LN_MNEM] == 1] {
            expr[s2] = qword[l + LN_S];
            mut expr[p] = 0;
            limit[][deref[s2 + p] != 0][] {
                if[is_wordc[deref[s2 + p]] == 1] {
                    mut expr[j] = p;
                    limit[][deref[s2 + j] != 0 && is_wordc[deref[s2 + j]] == 1][j += 1] { };
                    if[var_word[s2 + p, j - p] == 1] {
                        expr[name] = cstr_of[s2 + p, j - p];
                        if[map_has[values, name] == 1] {
                            expr[o] = qword[l + LN_OP];
                            expr[d] = qword[l + LN_DST];
                            mut expr[ok] = 0;
                            if[cstr_eq[qword[l + LN_SRC], cat3["[", name, "]"]] == 1 && (cstr_eq[d, "rax"] == 1 || cstr_eq[d, "rbx"] == 1) && (cstr_eq[o, "mov"] == 1 || is_alu[o] == 1)] {
                                op set[ok] = 1;
                            };
                            if[map_get[uses, name, 1] == 0] {
                                op set[ok] = 0;
                            };
                            eval map_put[uses, name, ok];
                        };
                    };
                    op set[p] = j;
                } else {
                    op set[p] += 1;
                };
            };
        };
    };
    expr[outv] = pv_new[n];
    op set[k] = 0;
    limit[][k < n][k += 1] {
        expr[l2] = pv_at[lines, k];
        mut expr[res] = l2;
        if[qword[l2 + LN_MNEM] == 1] {
            expr[sr] = qword[l2 + LN_SRC];
            expr[sn] = cstr_len[sr];
            if[sn > 2 && deref[sr] == 91 && deref[sr + sn - 1] == 93 && var_word[sr + 1, sn - 2] == 1] {
                expr[nm] = cstr_of[sr + 1, sn - 2];
                if[map_get[uses, nm, 0] == 1] {
                    expr[v] = map_get[values, nm, 0];
                    if[cstr_eq[qword[l2 + LN_OP], "mov"] == 1 || imm32[v] == 1] {
                        op set[res] = ln_new[cat6["    ", qword[l2 + LN_OP], " ", qword[l2 + LN_DST], ", ", v]];
                    };
                };
            };
        };
        eval pv_push[outv, res];
    };
    return outv;
}

// ── main ────────────────────────────────────────────────────────────────

// the file's lines (universal newlines, as Python reads text), or 0
declare func[read_lines(path[ptr])] return[ptr] {
    expr[fd] = pp_sys3[2, path, 0, 0];
    if[fd < 0] {
        return 0;
    };
    mut expr[cap] = 1048576;
    mut expr[b] = pp_alloc[cap];
    mut expr[n] = 0;
    limit[][][] {
        if[n == cap] {
            expr[nb] = pp_alloc[cap * 2];
            eval pp_copy[nb, b, n];
            op set[b] = nb;
            op set[cap] = cap * 2;
        };
        expr[got] = pp_sys3[0, fd, b + n, cap - n];
        if[got < 0] {
            return 0;
        };
        if[got == 0] {
            break;
        };
        op set[n] += got;
    };
    eval pp_sys3[3, fd, 0, 0];
    expr[v] = pv_new[n / 16];
    mut expr[k] = 0;
    mut expr[st] = 0;
    limit[][k < n][] {
        expr[c] = deref[b + k];
        if[c == 10 || c == 13] {
            eval pv_push[v, cstr_of[b + st, k - st]];
            op set[k] += 1;
            if[c == 13 && k < n && deref[b + k] == 10] {
                op set[k] += 1;
            };
            op set[st] = k;
        } else {
            op set[k] += 1;
        };
    };
    if[st < n] {
        eval pv_push[v, cstr_of[b + st, n - st]];
    };
    return v;
}

declare func[write_lines(path[ptr], lines[ptr])] return[int] {
    mut expr[total] = 1;
    mut expr[k] = 0;
    limit[][k < pv_len[lines]][k += 1] {
        op set[total] += cstr_len[qword[pv_at[lines, k] + LN_ORIG]] + 1;
    };
    expr[b] = pp_alloc[total];
    mut expr[n] = 0;
    op set[k] = 0;
    limit[][k < pv_len[lines]][k += 1] {
        expr[t] = qword[pv_at[lines, k] + LN_ORIG];
        expr[tn] = cstr_len[t];
        if[k > 0] {
            op set[deref[b + n]] = 10;
            op set[n] += 1;
        };
        eval pp_copy[b + n, t, tn];
        op set[n] += tn;
    };
    op set[deref[b + n]] = 10;
    op set[n] += 1;
    expr[fd] = pp_sys3[2, path, 577, 420];
    if[fd < 0] {
        return 0 - 1;
    };
    mut expr[off] = 0;
    limit[][off < n][] {
        expr[w] = pp_sys3[1, fd, b + off, n - off];
        if[w <= 0] {
            return 0 - 1;
        };
        op set[off] += w;
    };
    eval pp_sys3[3, fd, 0, 0];
    return 0;
}

declare func[pp_main(argc[int], argv[ptr])] return[int] {
    if[argc < 3] {
        eval err_cstr["usage: peephole <in.s> <out.s> [--keep-null-checks]\n"];
        return 2;
    };
    mut expr[a] = 3;
    limit[][a < argc][a += 1] {
        if[cstr_eq[qword[argv + a * 8], "--keep-null-checks"] == 1] {
            op set[G_keep_null] = 1;
        };
    };
    op set[G_empty] = ln_new[""];
    op set[G_seen] = pp_alloc[SEEN_CAP * 16];
    expr[inp] = qword[argv + 8];
    expr[raw] = read_lines[inp];
    if[raw == 0] {
        eval err_cstr["peephole: cannot read "];
        eval err_cstr[inp];
        eval err_cstr["\n"];
        return 1;
    };
    // comment lines carry no semantics
    mut expr[cur] = pv_new[pv_len[raw]];
    mut expr[k] = 0;
    limit[][k < pv_len[raw]][k += 1] {
        expr[l] = ln_new[pv_at[raw, k]];
        if[deref[qword[l + LN_S]] != 59] {
            eval pv_push[cur, l];
        };
    };
    op set[cur] = fold_constant_slots[drop_unreachable[cur]];
    limit[][][] {
        expr[nxt] = drop_unreachable[rewrite[cur]];
        if[lines_equal[nxt, cur] == 1] {
            break;
        };
        op set[cur] = nxt;
    };
    expr[outp] = qword[argv + 16];
    if[write_lines[outp, cur] < 0] {
        eval err_cstr["peephole: cannot write "];
        eval err_cstr[outp];
        eval err_cstr["\n"];
        return 1;
    };
    return 0;
}
