/*
 * compiler/core/rt.sig — runtime support for the Sigma frontend (book 32.4).
 *
 * The frontend is written in current Sigma and compiled by build/sigc (stage 0,
 * the frozen compiler in bootstrap/frozen/production, builds that). This module is the
 * runtime and the services every other module uses:
 *   - the syscall/mmap/memcpy/memset primitives (portable; the null-access handler is @asm per target);
 *   - a bump arena (fe_alloc), zero-filled, never freed;
 *   - growable byte buffers (buf_*) for output and string building;
 *   - whole-file read/write, stderr printing, and string comparisons.
 *
 * Byte buffer record (24 bytes): +0 data, +8 length, +16 capacity.
 *
 * Seed-dialect notes: only byte (deref) and qword access exist; a
 * comparison is a bool and cannot be returned from return[int]; reserved
 * words (str, ptr, size, base, ...) cannot name variables.
 */

use[
    O_DIRECTORY,
    O_NOFOLLOW,
    SYS_ACCESS,
    SYS_ALARM,
    SYS_CHDIR,
    SYS_CLOCK_GETTIME,
    SYS_CLOSE,
    SYS_DUP2,
    SYS_EXECVE,
    SYS_EXIT,
    SYS_FLOCK,
    SYS_FORK,
    SYS_GETCWD,
    SYS_GETDENTS64,
    SYS_GETPID,
    SYS_GETPPID,
    SYS_GETRUSAGE,
    SYS_IOCTL,
    SYS_KILL,
    SYS_LSTAT,
    SYS_MKDIR,
    SYS_NANOSLEEP,
    SYS_OPEN,
    SYS_OPENAT,
    SYS_PIPE2,
    SYS_PPOLL,
    SYS_PRCTL,
    SYS_READ,
    SYS_READLINK,
    SYS_RENAME,
    SYS_RMDIR,
    SYS_SCHED_GETAFFINITY,
    SYS_STAT,
    SYS_SYMLINK,
    SYS_UNLINK,
    SYS_UNLINKAT,
    SYS_UTIMENSAT,
    SYS_WAIT4,
    SYS_WRITE,
    from defs
];

use[std::platform::syscall::calls];
use[std::platform::syscall::posix];
use[std::platform::linux::select];
use[std::platform::linux::signal];

// the byte at address p + i
public func byte_at[p: i64, i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p +% i, rawptr], u8] as i64;
    };
}

// the n bytes at address p as a str (to match on)
public func str_of[p: i64, n: i64] return[str] {
    @unsafe {
        return view[bitcast[p, ptr[u8]], n] as str;
    };
}

// the i64 at address p
public func word_of[p: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p, rawptr], i64];
    };
}

// the byte at address p
public func byte_of[p: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p, rawptr], u8] as i64;
    };
}

// address -> raw pointer; the frontend keeps every pointer as an i64 address
public func _ra[a: i64] return[rawptr] {
    @unsafe {
        return bitcast[a, rawptr];
    };
}

// a cstr (a literal, or a cstr parameter) as the address the frontend computes with
public func cstr_addr[s: cstr] return[i64] {
    @unsafe {
        return bitcast[s, i64];
    };
}

// a computed address passed where a cstr parameter is expected
public func cstr_at[p: i64] return[cstr] {
    @unsafe {
        return bitcast[p, cstr];
    };
}

/*
 * ── system calls ────────────────────────────────────────────────────────
 *
 * The frontend names Linux system calls by their amd64 numbers (SYS_* in this
 * file and core/defs.sig, fe_syscall in the driver). rt_sys5 runs one on any host
 * by turning the number into the portable call of std::platform::syscall: the
 * *at forms, clone and friends that arm64 and rv64 have instead of open, stat,
 * fork, dup2, rename ...
 */

// anonymous read/write mapping (MAP_PRIVATE|MAP_ANONYMOUS); -errno on failure
public func rt_mmap[len: i64] return[i64] {
    return calls::sys_mmap[0, len, 3, 34, 0 -% 1, 0];
}

// alarm(secs) as setitimer(ITIMER_REAL), which every target has
func rt_alarm[secs: i64] return[i64] {
    @unsafe {
        expr it                                   = fe_alloc[32];
        set deref[bitcast[it +% 16, rawptr], i64] = secs;
        return calls::sys_setitimer[0, it, 0];
    };
}

// callers spell open flags in the x86_64 numbering: O_DIRECTORY and
// O_NOFOLLOW become this machine's
func rt_open_flags[f: i64] return[i64] {
    mut out: i64 = f;
    if[(f & O_DIRECTORY) != 0] {
        set out = (out & ~O_DIRECTORY) | select::O_DIRECTORY[];
    };
    if[(f & O_NOFOLLOW) != 0] {
        set out = (out & ~O_NOFOLLOW) | select::O_NOFOLLOW[];
    };
    return out;
}

public func rt_sys5[n: i64, a: i64, b: i64, c: i64, d: i64, e: i64] return[i64] {
    if[n == SYS_READ] { return calls::sys_read[a, b, c]; };
    if[n == SYS_WRITE] { return calls::sys_write[a, b, c]; };
    if[n == SYS_OPEN] { return posix::open[a, rt_open_flags[b], c]; };
    if[n == SYS_OPENAT] { return calls::sys_openat[a, b, rt_open_flags[c], d]; };
    if[n == SYS_UNLINKAT] { return calls::sys_unlinkat[a, b, c]; };
    if[n == SYS_PRCTL] { return calls::sys_prctl[a, b, c, d, e]; };
    if[n == SYS_GETPPID] { return calls::sys_getppid[]; };
    if[n == SYS_CLOSE] { return calls::sys_close[a]; };
    if[n == SYS_STAT] { return posix::stat[a, b]; };
    if[n == SYS_LSTAT] { return posix::lstat[a, b]; };
    if[n == SYS_IOCTL] { return calls::sys_ioctl[a, b, c]; };
    if[n == SYS_ACCESS] { return posix::access[a, b]; };
    if[n == SYS_DUP2] { return posix::dup2[a, b]; };
    if[n == SYS_NANOSLEEP] { return calls::sys_nanosleep[a, b]; };
    if[n == SYS_ALARM] { return rt_alarm[a]; };
    if[n == SYS_GETPID] { return calls::sys_getpid[]; };
    if[n == SYS_FORK] { return posix::fork[]; };
    if[n == SYS_EXECVE] { return calls::sys_execve[a, b, c]; };
    if[n == SYS_EXIT] { return calls::sys_exit_group[a]; };
    if[n == SYS_WAIT4] { return calls::sys_wait4[a, b, c, d]; };
    if[n == SYS_KILL] { return calls::sys_kill[a, b]; };
    if[n == SYS_FLOCK] { return calls::sys_flock[a, b]; };
    if[n == SYS_GETCWD] { return calls::sys_getcwd[a, b]; };
    if[n == SYS_CHDIR] { return calls::sys_chdir[a]; };
    if[n == SYS_RENAME] { return posix::rename[a, b]; };
    if[n == SYS_MKDIR] { return posix::mkdir[a, b]; };
    if[n == SYS_RMDIR] { return posix::rmdir[a]; };
    if[n == SYS_UNLINK] { return posix::unlink[a]; };
    if[n == SYS_SYMLINK] { return posix::symlink[a, b]; };
    if[n == SYS_READLINK] { return posix::readlink[a, b, c]; };
    if[n == SYS_SCHED_GETAFFINITY] { return calls::sys_sched_getaffinity[a, b, c]; };
    if[n == SYS_CLOCK_GETTIME] { return calls::sys_clock_gettime[a, b]; };
    if[n == SYS_PIPE2] { return calls::sys_pipe2[a, b]; };
    if[n == SYS_PPOLL] { return calls::sys_ppoll[a, b, c, d, e]; };
    if[n == SYS_GETRUSAGE] { return calls::sys_getrusage[a, b]; };
    if[n == SYS_GETDENTS64] { return calls::sys_getdents64[a, b, c]; };
    // utimensat(AT_FDCWD, path, NULL, 0): both times now (the module cache's LRU)
    if[n == SYS_UTIMENSAT] { return posix::utimensat_now[b]; };
    return 0 -% 38;
}

public func rt_sys3[n: i64, a: i64, b: i64, c: i64] return[i64] {
    return rt_sys5[n, a, b, c, 0, 0];
}

/*
 * ── the terminal cursor (progress display) ─────────────────────────────
 * A live progress display hides the cursor; an interrupt must not leave it
 * hidden. While it is hidden SIGINT/SIGTERM run rt_on_interrupt, which shows
 * it again and then dies of the signal as if unhandled, so callers (make,
 * the shell) still see an interrupt.
 */

isolated func rt_on_interrupt[sig: i64] {
    @unsafe {
        mut esc: i64 = 114577685568283; // ESC [ ? 2 5 h
        calls::sys_write[1, bitcast[addr[esc] as rawptr, i64], 6];
        // the progress footer (driver/progress) hid it on stderr
        calls::sys_write[2, bitcast[addr[esc] as rawptr, i64], 6];
        signal::set_default[sig];
        signal::raise[sig];
    };
}

// hidden = 1: the cursor is hidden from now on; 0: it is shown again
public func rt_cursor_hidden[hidden: i64] {
    if[hidden == 1] {
        signal::set_handler[2, rt_on_interrupt, 0, 0];  // SIGINT
        signal::set_handler[15, rt_on_interrupt, 0, 0]; // SIGTERM
    } else {
        signal::set_default[2];
        signal::set_default[15];
    };
}

// ── memory ──────────────────────────────────────────────────────────────

// forward copy, a word at a time (callers never overlap dst after src)
public func rt_memcpy[dst: i64, src: i64, n: i64] {
    @unsafe {
        mut i: i64 = 0;
        limit[i +% 8 <= n][i +%= 8] {
            set deref[bitcast[dst +% i, rawptr], i64] = deref[bitcast[src +% i, rawptr], i64];
        };
        limit[i < n][i +%= 1] {
            set deref[bitcast[dst +% i, rawptr], u8] = deref[bitcast[src +% i, rawptr], u8];
        };
    };
}

public func rt_memset[dst: i64, c: i64, n: i64] {
    @unsafe {
        expr bv    = c & 255;
        expr w     = bv *% 72340172838076673;
        mut i: i64 = 0;
        limit[i +% 8 <= n][i +%= 8] {
            set deref[bitcast[dst +% i, rawptr], i64] = w;
        };
        limit[i < n][i +%= 1] {
            set deref[bitcast[dst +% i, rawptr], u8] = (bv) as u8;
        };
    };
}

/*
 * ── null accesses ───────────────────────────────────────────────────────
 *
 * A fault below 64 KiB is a null access (or null plus a field offset): report it
 * the way the seed's check did and exit 1. Any other fault takes the default
 * action (the handler is reset and the access faults again). The handler runs on
 * an alternate stack so a stack overflow is reported too. stack = 64 KiB of memory.
 */

public isolated func rt_install_segv[stack: i64] = @asm x86_64 {
    sub rsp, 40
    mov [rsp], rdi
    mov qword ptr [rsp + 8], 0
    mov qword ptr [rsp + 16], 65536
    mov eax, 131
    mov rdi, rsp
    xor esi, esi
    syscall
    lea rax, [rip + rt_segv]
    mov [rsp], rax
    mov rax, 0x0C000004
    mov [rsp + 8], rax
    lea rax, [rip + rt_sigret]
    mov [rsp + 16], rax
    mov qword ptr [rsp + 24], 0
    mov eax, 13
    mov edi, 11
    mov rsi, rsp
    xor edx, edx
    mov r10d, 8
    syscall
    add rsp, 40
    ret
rt_segv:
    mov rax, [rsi + 16]
    cmp rax, 65536
    jae rt_segv_other
    mov eax, 1
    mov edi, 2
    lea rsi, [rip + rt_segv_msg]
    mov edx, 25
    syscall
    mov eax, 60
    mov edi, 1
    syscall
rt_segv_other:
    sub rsp, 40
    mov qword ptr [rsp], 0
    mov qword ptr [rsp + 8], 0
    mov qword ptr [rsp + 16], 0
    mov qword ptr [rsp + 24], 0
    mov eax, 13
    mov edi, 11
    mov rsi, rsp
    xor edx, edx
    mov r10d, 8
    syscall
    add rsp, 40
    ret
rt_sigret:
    mov eax, 15
    syscall
rt_segv_msg:
    .ascii "Null pointer dereference\n"
};

public isolated func rt_install_segv[stack: i64] = @asm aarch64 {
    sub sp, sp, #48
    str x0, [sp]
    str xzr, [sp, #8]
    mov x1, #65536
    str x1, [sp, #16]
    mov x0, sp
    mov x1, #0
    mov x8, #132
    svc #0
    adr x1, rt_segv
    str x1, [sp]
    mov x1, #4
    movk x1, #0x0800, lsl #16
    str x1, [sp, #8]
    str xzr, [sp, #16]
    mov x0, #11
    mov x1, sp
    mov x2, #0
    mov x3, #8
    mov x8, #134
    svc #0
    add sp, sp, #48
    ret
rt_segv:
    ldr x2, [x1, #16]
    cmp x2, #16, lsl #12
    b.hs rt_segv_other
    mov x0, #2
    adr x1, rt_segv_msg
    mov x2, #25
    mov x8, #64
    svc #0
    mov x0, #1
    mov x8, #94
    svc #0
rt_segv_other:
    sub sp, sp, #32
    stp xzr, xzr, [sp]
    stp xzr, xzr, [sp, #16]
    mov x0, #11
    mov x1, sp
    mov x2, #0
    mov x3, #8
    mov x8, #134
    svc #0
    add sp, sp, #32
    ret
rt_segv_msg:
    .ascii "Null pointer dereference\n"
    .balign 4
};

public isolated func rt_install_segv[stack: i64] = @asm riscv64 {
    addi sp, sp, -48
    sd a0, 0(sp)
    sd zero, 8(sp)
    li t0, 65536
    sd t0, 16(sp)
    mv a0, sp
    li a1, 0
    li a7, 132
    ecall
    la t0, rt_segv
    sd t0, 0(sp)
    li t0, 0x08000004
    sd t0, 8(sp)
    sd zero, 16(sp)
    li a0, 11
    mv a1, sp
    li a2, 0
    li a3, 8
    li a7, 134
    ecall
    addi sp, sp, 48
    ret
rt_segv:
    ld t0, 16(a1)
    li t1, 65536
    bgeu t0, t1, rt_segv_other
    li a0, 2
    la a1, rt_segv_msg
    li a2, 25
    li a7, 64
    ecall
    li a0, 1
    li a7, 94
    ecall
rt_segv_other:
    addi sp, sp, -32
    sd zero, 0(sp)
    sd zero, 8(sp)
    sd zero, 16(sp)
    sd zero, 24(sp)
    li a0, 11
    mv a1, sp
    li a2, 0
    li a3, 8
    li a7, 134
    ecall
    addi sp, sp, 32
    ret
rt_segv_msg:
    .ascii "Null pointer dereference\n"
    .balign 4
};

const ARENA_CHUNK: i64 = 67108864;

// arena state
mut G_arena: i64     = 0;
mut G_arena_end: i64 = 0;
mut G_arena_all: i64 = 0; // bytes fe_alloc has handed out (SIGMA_MEMSTAT)

mut G_arena_in: i64  = 0;
mut G_arena_log: i64 = 0; // SIGMA_MEMSTAT=2: report each big request

/*
 * ── regions ─────────────────────────────────────────────────────────────
 *
 * fe_alloc serves the current region. The process region (0) holds what
 * lives as long as sigc: options, the driver's lists, Zork's tables. The
 * compile region (1) holds one compile's sources, tokens, trees, types and
 * sigIL. Once the sigIL is written, fe_region_release[] unmaps the compile
 * region whole, so sigil and the link do not run beside a frontend heap of
 * hundreds of MB. Each mapping the compile region takes starts with a
 * [previous mapping, its length, REGION_MAGIC, 0] header; a big buffer
 * freed early in it only gives its pages back (buf_store_free).
 */
const REGION_MAGIC: i64 = 5927119683140691539;
mut G_region: i64       = 0;
mut G_other_at: i64     = 0; // the other region's cursor and end
mut G_other_end: i64    = 0;
mut G_cmaps: i64        = 0; // the compile region's newest mapping, 0 for none
mut G_released: i64     = 0; // bytes fe_region_release gave back (SIGMA_MEMSTAT)

// make r the current region; the region that was current
public func fe_region_set[r: i64] return[i64] {
    expr was = G_region;
    if[r != was] {
        expr at         = G_arena;
        expr end        = G_arena_end;
        set G_arena     = G_other_at;
        set G_arena_end = G_other_end;
        set G_other_at  = at;
        set G_other_end = end;
        set G_region    = r;
    };
    return was;
}

// a mapping of len bytes for the compile region, past its header
func region_map[len: i64] return[i64] {
    expr m = rt_mmap[len +% 32];
    if[m < 0] {
        return m;
    };
    @unsafe {
        set deref[bitcast[m, rawptr], i64]       = G_cmaps;
        set deref[bitcast[m +% 8, rawptr], i64]  = len +% 32;
        set deref[bitcast[m +% 16, rawptr], i64] = REGION_MAGIC;
    };
    set G_cmaps = m;
    return m +% 32;
}

// give the compile region's memory back; the process region is current after
public func fe_region_release[] {
    fe_region_set[0];
    mut m: i64 = G_cmaps;
    limit[m != 0] {
        @unsafe {
            expr prev = deref[bitcast[m, rawptr], i64];
            expr len  = deref[bitcast[m +% 8, rawptr], i64];
            set G_released += len;
            calls::sys_munmap[m, len];
            set m = prev;
        };
    };
    set G_cmaps     = 0;
    set G_other_at  = 0;
    set G_other_end = 0;
}

// allocations that live as long as the process, wherever they are made
// (a lazily filled cache): `expr k = fe_keep_begin[]; ... fe_keep_end[k];`
public func fe_keep_begin[] return[i64] {
    fe_perm_begin[];
    return fe_region_set[0];
}

public func fe_keep_end[was: i64] {
    fe_region_set[was];
    fe_perm_end[];
}

public func fe_region_released[] return[i64] {
    return G_released;
}

public func fe_alloc_total[] return[i64] {
    return G_arena_all;
}

public func fe_alloc_logging[] return[i64] {
    return G_arena_log;
}

public func fe_alloc_log[on: i64] {
    set G_arena_log  = on;
    set G_alloc_slow = G_fa_depth +% G_arena_log;
}

// nonzero sends every fe_alloc down its full path: a function arena is
// open, or SIGMA_MEMSTAT logs requests
mut G_alloc_slow: i64 = 0;

// ── process ─────────────────────────────────────────────────────────────

public func fe_exit[code: i64] {
    rt_sys3[SYS_EXIT, code, 0, 0];
}

// ── arena ───────────────────────────────────────────────────────────────

/*
 * a reusable scratch block of at least n zero bytes, given back zeroed by
 * the caller (fe_scratch_done): one per process, mapped again only when a
 * request outgrows it, so a worst-case buffer (the lexer's, one token per
 * source byte) costs the pages its largest use touches, once
 */
mut G_scr: i64     = 0;
mut G_scr_cap: i64 = 0;

public func fe_scratch[n: i64] return[i64] {
    if[n > G_scr_cap] {
        if[G_scr != 0] {
            calls::sys_munmap[G_scr, G_scr_cap];
        };
        set G_scr_cap = (n +% 65535) & (0 -% 65536);
        set G_scr     = rt_mmap[G_scr_cap];
        if[G_scr < 0] {
            err_cstr["sigma: out of memory\n"];
            fe_exit[3];
        };
    };
    return G_scr;
}

// the first n bytes of the scratch block were used: zero them again
// n bytes of zeroed memory of their own (fe_unmap gives them back)
public func fe_map[n: i64] return[i64] {
    expr m = rt_mmap[n];
    if[m < 0] {
        err_cstr["sigma: out of memory\n"];
        fe_exit[3];
    };
    return m;
}

public func fe_unmap[p: i64, n: i64] {
    calls::sys_munmap[p, n];
}

public func fe_scratch_done[n: i64] {
    rt_memset[G_scr, 0, n];
}

// fe_alloc(n): n zero bytes, 8-byte aligned. Large requests get their own
// mapping so the chunk is not wasted.
/*
 * ── the function arena ──────────────────────────────────────────────────
 *
 * Code generation makes a function's text and throws away everything else
 * it built (book 32.4): between fe_fn_begin[] and fe_fn_end[] fe_alloc
 * serves a region of its own, emptied at the end, so a whole program's
 * code generation costs its largest function, not their sum (Zig's
 * per-function Air, Go's ssa.Cache). What outlives the function is
 * made between fe_perm_begin/end, and the containers (buf, vec, smap) grow
 * in the arena that holds their header (fe_alloc_like).
 * SIGMA_FA_CHECK=1 poisons emptied memory instead of reusing it, and stops
 * when a lasting container is handed a pointer into the region.
 */
const FA_SIZE: i64 = 1073741824; // reserved, not committed (MAP_NORESERVE)
const FA_KEEP: i64 = 262144;     // stays resident across functions

mut G_fa_base: i64  = 0;
mut G_fa_top: i64   = 0;
mut G_fa_depth: i64 = 0; // fe_fn_begin nesting
mut G_fa_perm: i64  = 0; // fe_perm_begin nesting
mut G_fa_check: i64 = 0;
mut G_fa_peak: i64  = 0; // the largest function's bytes (SIGMA_MEMSTAT)

public func fe_fa_check_set[on: i64] {
    set G_fa_check = on;
}

public func fe_fa_peak[] return[i64] {
    return G_fa_peak;
}

// p lies in the function region
public func fe_in_fa[p: i64] return[i64] {
    if[G_fa_base != 0 && p >= G_fa_base && p < G_fa_base +% FA_SIZE] {
        return 1;
    };
    return 0;
}

public func fe_fn_begin[] {
    if[G_fa_depth == 0] {
        if[G_fa_base == 0] {
            // MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE
            expr m = calls::sys_mmap[0, FA_SIZE, 3, 16418, 0 -% 1, 0];
            if[m < 0] {
                return;
            };
            set G_fa_base = m;
            set G_fa_top  = m;
        };
        if[G_fa_check == 0] {
            set G_fa_top = G_fa_base;
        };
    };
    set G_fa_depth += 1;
    set G_alloc_slow = G_fa_depth +% G_arena_log;
}

public func fe_fn_end[] {
    if[G_fa_depth == 0] {
        return;
    };
    set G_fa_depth -= 1;
    set G_alloc_slow = G_fa_depth +% G_arena_log;
    if[G_fa_depth > 0 || G_fa_base == 0] {
        return;
    };
    if[G_fa_check == 1] {
        // never reused: a stale pointer reads 0xAB bytes
        rt_memset[G_fa_base, 171, G_fa_top -% G_fa_base];
        return;
    };
    expr used = G_fa_top -% G_fa_base;
    if[used > G_fa_peak] {
        set G_fa_peak = used;
    };
    // the first pages are zeroed for the next function, the rest given back
    // (they read as zero again when touched)
    if[used <= FA_KEEP] {
        rt_memset[G_fa_base, 0, used];
    } else {
        rt_memset[G_fa_base, 0, FA_KEEP];
        calls::sys_madvise[G_fa_base +% FA_KEEP, (used -% FA_KEEP +% 4095) & (0 -% 4096), 4];
    };
    set G_fa_top = G_fa_base;
}

public func fe_perm_begin[] {
    set G_fa_perm += 1;
}

public func fe_perm_end[] {
    set G_fa_perm -= 1;
}

// n zero bytes in the arena that holds like (a container's header)
public func fe_alloc_like[like: i64, n: i64] return[i64] {
    if[G_fa_depth > 0 && fe_in_fa[like] == 0] {
        set G_fa_perm += 1;
        expr p = fe_alloc[n];
        set G_fa_perm -= 1;
        return p;
    };
    return fe_alloc[n];
}

// SIGMA_FA_CHECK: a lasting container c is handed value x
public func fe_fa_store[c: i64, x: i64] {
    if[G_fa_check == 1 && G_fa_depth > 0 && fe_in_fa[c] == 0 && fe_in_fa[x] == 1] {
        err_cstr["sigma: a function-arena pointer is kept past its function\n"];
        @unsafe {
            // fault here: the null-access handler gives the trace
            set deref[bitcast[8, rawptr], i64] = 0;
        };
    };
}

public func fe_alloc[n: i64] return[i64] {
    expr need = (n +% 7) & (0 -% 8);
    // the common case, in a few instructions and no frame: a small request
    // served from the current chunk, outside a function arena, no memstat log
    expr p0 = G_arena;
    expr e0 = p0 +% need;
    if[(G_alloc_slow | (need >> 10)) == 0 && e0 <= G_arena_end] {
        set G_arena     = e0;
        set G_arena_all = G_arena_all +% need;
        return p0;
    };
    return fe_alloc_full[need];
}

func fe_alloc_full[need: i64] return[i64] {
    if[G_fa_depth > 0 && G_fa_perm == 0 && G_fa_base != 0] {
        expr p       = G_fa_top;
        set G_fa_top = G_fa_top +% need;
        if[G_fa_top -% G_fa_base > FA_SIZE] {
            err_cstr["sigma: out of memory (function arena)\n"];
            fe_exit[3];
        };
        return p;
    };
    set G_arena_all += need;
    if[G_arena_in == 0 && (G_arena_log >= 4 || (G_arena_log >= 2 && need >= 262144))] {
        set G_arena_in = 1;
        err_cstr["memstat big "];
        err_int[need];
        err_cstr["\n"];
        set G_arena_in = 0;
    };
    if[need > ARENA_CHUNK / 4] {
        mut big: i64 = 0;
        if[G_region == 1] {
            set big = region_map[need];
        } else {
            set big = rt_mmap[need];
        };
        if[big < 0] {
            err_cstr["sigma: out of memory\n"];
            fe_exit[3];
        };
        return big;
    };
    if[G_arena +% need > G_arena_end] {
        mut chunk: i64 = 0;
        if[G_region == 1] {
            set chunk = region_map[ARENA_CHUNK -% 32];
        } else {
            set chunk = rt_mmap[ARENA_CHUNK];
        };
        if[chunk < 0] {
            err_cstr["sigma: out of memory\n"];
            fe_exit[3];
        };
        set G_arena     = chunk;
        set G_arena_end = chunk +% ARENA_CHUNK;
        if[G_region == 1] {
            set G_arena_end = chunk +% ARENA_CHUNK -% 32;
        };
    };
    expr p      = G_arena;
    set G_arena = G_arena +% need;
    return p;
}

/*
 * ── scratch arena ───────────────────────────────────────────────────────
 *
 * Temporaries that die with the operation that made them (bigint's
 * division scratch, squarings, two's-complement copies). fe_tmp_mark[]
 * names the current top; fe_tmp_release[m] frees everything allocated
 * since, unmapping whole chunks. A chunk is [prev chunk, its end, data...];
 * a request too big for a fresh chunk gets a chunk of its own size.
 */

const TMP_CHUNK: i64 = 4194304;

mut G_tmp_chunk: i64 = 0; // newest chunk, 0 before the first
mut G_tmp_top: i64   = 0; // next free byte in it

public func fe_tmp_alloc[n: i64] return[i64] {
    @unsafe {
        expr need = (n +% 7) & (0 -% 8);
        if[G_tmp_chunk == 0 || G_tmp_top +% need > deref[bitcast[G_tmp_chunk +% 8, rawptr], i64]] {
            mut csz: i64 = TMP_CHUNK;
            if[need +% 16 > csz] {
                set csz = (need +% 16 +% 4095) & (0 -% 4096);
            };
            expr c = rt_mmap[csz];
            if[c < 0] {
                err_cstr["sigma: out of memory\n"];
                fe_exit[3];
            };
            set deref[bitcast[c, rawptr], i64]      = G_tmp_chunk;
            set deref[bitcast[c +% 8, rawptr], i64] = c +% csz;
            set G_tmp_chunk                         = c;
            set G_tmp_top                           = c +% 16;
        };
        expr p        = G_tmp_top;
        set G_tmp_top = G_tmp_top +% need;
        rt_memset[p, 0, need];
        return p;
    };
}

// the scratch top, for fe_tmp_release
public func fe_tmp_mark[] return[i64] {
    return G_tmp_top;
}

// free every scratch allocation made since mark m
public func fe_tmp_release[m: i64] {
    @unsafe {
        // unmap chunks newer than the one holding m (m == 0: all of them)
        limit[G_tmp_chunk != 0 && (m < G_tmp_chunk || m > deref[bitcast[G_tmp_chunk +% 8, rawptr], i64])] {
            expr c          = G_tmp_chunk;
            expr end        = deref[bitcast[c +% 8, rawptr], i64];
            set G_tmp_chunk = deref[bitcast[c, rawptr], i64];
            calls::sys_munmap[c, end -% c];
        };
        set G_tmp_top = m;
        if[G_tmp_chunk == 0] {
            set G_tmp_top = 0;
        };
    };
}

public func fe_copy[dst: i64, src: i64, n: i64] {
    if[n > 0] {
        rt_memcpy[dst, src, n];
    };
}

// a full table of cap bytes, copied into one with twice the room; the
// caller doubles its own capacity count
mut G_waste_grow: i64 = 0; // SIGMA_MEMSTAT: bytes left behind by growth
mut G_waste_buf: i64  = 0;

public func fe_waste_grow[] return[i64] {
    return G_waste_grow;
}

public func fe_waste_buf[] return[i64] {
    return G_waste_buf;
}

// room for n bytes at p to become m, when p was the arena's last request:
// what follows it is still zero and nobody's. 1 when done
func grown_in_place[p: i64, n: i64, m: i64] return[i64] {
    expr end = p +% ((n +% 7) & (0 -% 8));
    expr top = p +% ((m +% 7) & (0 -% 8));
    if[end != G_arena || top > G_arena_end] {
        return 0;
    };
    set G_arena = top;
    set G_arena_all += top -% end;
    return 1;
}

public func fe_grow[p: i64, cap: i64] return[i64] {
    if[grown_in_place[p, cap, cap *% 2] == 1] {
        return p;
    };
    set G_waste_grow += cap;
    expr q = fe_alloc_like[p, cap *% 2];
    fe_copy[q, p, cap];
    return q;
}

// a NUL-terminated copy of n bytes at p
public func fe_cstr_of[p: i64, n: i64] return[i64] {
    expr d = fe_alloc[n +% 1];
    fe_copy[d, p, n];
    return d;
}

// ── C strings and byte ranges ───────────────────────────────────────────

public func cstr_len[s_text: cstr] return[i64] {
    expr s = cstr_addr[s_text];
    @unsafe {
        mut n: i64 = 0;
        limit[(deref[bitcast[s +% n, rawptr], u8] as i64) != 0][n +%= 1] {};
        return n;
    };
}

public func cstr_eq[a: i64, b_text: cstr] return[i64] {
    expr b = cstr_addr[b_text];
    @unsafe {
        mut k: i64 = 0;
        limit[][k +%= 1] {
            expr ca = (deref[bitcast[a +% k, rawptr], u8] as i64);
            if[ca != (deref[bitcast[b +% k, rawptr], u8] as i64)] {
                return 0;
            };
            if[ca == 0] {
                return 1;
            };
        };
        return 0;
    };
}

// mem_eq(p, n, q, m): the byte ranges p[0..n) and q[0..m) are equal
// the first offset of the m bytes at q in the n bytes at p, or -1: a
// first-byte test inline, the whole compare only where that byte matches
public func mem_find[p: i64, n: i64, q_text: cstr, m: i64] return[i64] {
    expr q = cstr_addr[q_text];
    @unsafe {
        if[m == 0] {
            return 0;
        };
        expr c = deref[bitcast[q, rawptr], u8] as i64;
        // eight places at a time while none can hold the first byte (the
        // zero-byte test on the word ^^ c...c): the callers scan whole
        // sources for a word that is rarely there
        expr ones  = 72340172838076673; // 0x0101010101010101
        expr high  = ones *% 128;
        expr bc    = ones *% c;
        mut i: i64 = 0;
        limit[i +% m <= n] {
            if[i +% 8 +% m <= n +% 1] {
                expr t = deref[bitcast[p +% i, rawptr], i64] ^^ bc;
                if[((t -% ones) & ~t & high) == 0] {
                    set i +%= 8;
                    continue;
                };
            };
            if[(deref[bitcast[p +% i, rawptr], u8] as i64) == c] {
                mut k: i64 = 1;
                limit[k < m && (deref[bitcast[p +% i +% k, rawptr], u8] as i64) == (deref[bitcast[q +% k, rawptr], u8] as i64)][k +%= 1] {};
                if[k == m] {
                    return i;
                };
            };
            set i +%= 1;
        };
        return 0 -% 1;
    };
}

public func mem_eq[p: i64, n: i64, q_text: cstr, m: i64] return[i64] {
    expr q = cstr_addr[q_text];
    @unsafe {
        if[n != m] {
            return 0;
        };
        mut k: i64 = 0;
        limit[k < n][k +%= 1] {
            if[(deref[bitcast[p +% k, rawptr], u8] as i64) != (deref[bitcast[q +% k, rawptr], u8] as i64)] {
                return 0;
            };
        };
        return 1;
    };
}

// range_is(p, n, c): the range equals the C string c
public func range_is[p: i64, n: i64, c_text: cstr] return[i64] {
    expr c = cstr_addr[c_text];
    @unsafe {
        mut k: i64 = 0;
        limit[k < n][k +%= 1] {
            expr ch = (deref[bitcast[c +% k, rawptr], u8] as i64);
            if[ch == 0] {
                return 0;
            };
            if[ch != (deref[bitcast[p +% k, rawptr], u8] as i64)] {
                return 0;
            };
        };
        if[(deref[bitcast[c +% n, rawptr], u8] as i64) == 0] {
            return 1;
        };
        return 0;
    };
}

// FNV-1a hash of a byte range (for symbol tables)
public func mem_hash[p: i64, n: i64] return[i64] {
    @unsafe {
        mut h: i64 = 1469598103934665603;
        mut k: i64 = 0;
        limit[k < n][k +%= 1] {
            set h = (h ^^ (deref[bitcast[p +% k, rawptr], u8] as i64)) *% 1099511628211;
        };
        return h & 9223372036854775807;
    };
}

// ── byte buffers ────────────────────────────────────────────────────────

/*
 * a buffer's storage: from the arena, or for BUF_BIG bytes and more a
 * mapping of its own, given back when the buffer outgrows it (the sigIL
 * text of a whole program is tens of MB; its doublings would stay behind
 * in the arena). A stale pointer into an outgrown big buffer faults.
 */
const BUF_BIG: i64 = 1048576;

func buf_store_new_like[b: i64, c: i64] return[i64] {
    if[c < BUF_BIG] {
        return fe_alloc_like[b, c];
    };
    return buf_store_new[c];
}

func buf_store_new[c: i64] return[i64] {
    if[c < BUF_BIG] {
        return fe_alloc[c];
    };
    mut m: i64 = 0;
    if[G_region == 1] {
        set m = region_map[(c +% 4095) & (0 -% 4096)];
    } else {
        set m = rt_mmap[(c +% 4095) & (0 -% 4096)];
    };
    if[m < 0] {
        err_cstr["sigma: out of memory\n"];
        fe_exit[3];
    };
    return m;
}

func buf_store_free[d: i64, c: i64] {
    if[c >= BUF_BIG] {
        expr len = (c +% 4095) & (0 -% 4096);
        @unsafe {
            // a compile-region mapping stays on the region's list until
            // fe_region_release: its pages only (MADV_DONTNEED)
            // (a process mapping is page-aligned: its d -% 16 is not read)
            if[(d & 4095) == 32 && deref[bitcast[d -% 16, rawptr], i64] == REGION_MAGIC] {
                if[len > 4096] {
                    calls::sys_madvise[d -% 32 +% 4096, len -% 4096, 4];
                };
                return;
            };
        };
        calls::sys_munmap[d, len];
    };
}

// give back b's storage (a big buffer's mapping); b is empty afterwards
public func buf_release[b: i64] {
    @unsafe {
        buf_store_free[deref[bitcast[b, rawptr], i64], deref[bitcast[b +% 16, rawptr], i64]];
        set deref[bitcast[b, rawptr], i64]       = fe_alloc[16];
        set deref[bitcast[b +% 8, rawptr], i64]  = 0;
        set deref[bitcast[b +% 16, rawptr], i64] = 16;
    };
}

// put n bytes at p in front of b's contents (one move, no second copy)
public func buf_prepend[b: i64, p: i64, n: i64] {
    @unsafe {
        expr len = deref[bitcast[b +% 8, rawptr], i64];
        buf_reserve[b, n];
        expr d     = deref[bitcast[b, rawptr], i64];
        mut i: i64 = len;
        limit[i >= 8][i -%= 8] {
            set deref[bitcast[d +% n +% i -% 8, rawptr], i64] = deref[bitcast[d +% i -% 8, rawptr], i64];
        };
        limit[i > 0][i -%= 1] {
            set deref[bitcast[d +% n +% i -% 1, rawptr], u8] = deref[bitcast[d +% i -% 1, rawptr], u8];
        };
        fe_copy[d, p, n];
        set deref[bitcast[b +% 8, rawptr], i64] = len +% n;
    };
}

public func buf_new[cap0: i64] return[i64] {
    @unsafe {
        mut c: i64 = cap0;
        if[c < 16] {
            set c = 16;
        };
        expr b                                   = fe_alloc[24];
        set deref[bitcast[b, rawptr], i64]       = buf_store_new[c];
        set deref[bitcast[b +% 8, rawptr], i64]  = 0;
        set deref[bitcast[b +% 16, rawptr], i64] = c;
        return b;
    };
}

public func buf_reserve[b: i64, extra: i64] {
    @unsafe {
        expr n     = deref[bitcast[b +% 8, rawptr], i64];
        mut c: i64 = deref[bitcast[b +% 16, rawptr], i64];
        if[n +% extra <= c] {
            return;
        };
        limit[n +% extra > c] {
            set c = c *% 2;
        };
        if[c >= BUF_BIG] {
            // a big buffer has a mapping of its own: the old one goes at once
            expr d2 = buf_store_new_like[b, c];
            fe_copy[d2, deref[bitcast[b, rawptr], i64], n];
            buf_store_free[deref[bitcast[b, rawptr], i64], deref[bitcast[b +% 16, rawptr], i64]];
            set deref[bitcast[b, rawptr], i64]       = d2;
            set deref[bitcast[b +% 16, rawptr], i64] = c;
            return;
        };
        if[grown_in_place[deref[bitcast[b, rawptr], i64], deref[bitcast[b +% 16, rawptr], i64], c] == 1] {
            set deref[bitcast[b +% 16, rawptr], i64] = c;
            return;
        };
        set G_waste_buf += deref[bitcast[b +% 16, rawptr], i64];
        if[G_arena_log >= 3] {
            err_cstr["memstat bufgrow "];
            err_int[deref[bitcast[b +% 16, rawptr], i64]];
            err_cstr["\n"];
        };
        expr d = fe_alloc_like[b, c];
        fe_copy[d, deref[bitcast[b, rawptr], i64], n];
        set deref[bitcast[b, rawptr], i64]       = d;
        set deref[bitcast[b +% 16, rawptr], i64] = c;
    };
}

public func buf_byte[b: i64, c: i64] {
    @unsafe {
        buf_reserve[b, 1];
        expr n                                                              = deref[bitcast[b +% 8, rawptr], i64];
        set deref[bitcast[deref[bitcast[b, rawptr], i64] +% n, rawptr], u8] = (c) as u8;
        set deref[bitcast[b +% 8, rawptr], i64]                             = n +% 1;
    };
}

public func buf_mem[b: i64, p: i64, n: i64] {
    @unsafe {
        buf_reserve[b, n];
        fe_copy[deref[bitcast[b, rawptr], i64] +% deref[bitcast[b +% 8, rawptr], i64], p, n];
        set deref[bitcast[b +% 8, rawptr], i64] = deref[bitcast[b +% 8, rawptr], i64] +% n;
    };
}

public func buf_cstr[b: i64, s_text: cstr] {
    expr s = cstr_addr[s_text];
    buf_mem[b, s, cstr_len[s_text]];
}

// signed decimal
public func buf_int[b: i64, v: i64] {
    if[v < 0] {
        buf_byte[b, 45];
        if[v == 0 -% 9223372036854775807 -% 1] {
            buf_cstr[b, "9223372036854775808"];
            return;
        };
        buf_uint[b, 0 -% v];
        return;
    };
    buf_uint[b, v];
}

// unsigned decimal of a non-negative value
public func buf_uint[b: i64, v: i64] {
    @unsafe {
        expr tmp   = fe_alloc[32];
        mut k: i64 = 0;
        mut x: i64 = v;
        if[x == 0] {
            buf_byte[b, 48];
            return;
        };
        limit[x > 0] {
            set deref[bitcast[tmp +% k, rawptr], u8] = (48 +% x % 10) as u8;
            set x                                    = x / 10;
            set k += 1;
        };
        limit[k > 0] {
            set k -= 1;
            buf_byte[b, (deref[bitcast[tmp +% k, rawptr], u8] as i64)];
        };
    };
}

/*
 * the n bytes at p as sigIL data items, each followed by ", ": quoted
 * `b "..."` runs of at most 512 bytes (sigil's string token holds 4 KB),
 * printable ASCII as itself, every other byte a 3-digit octal escape (the
 * assembler reads \x greedily). One item per byte made a 600 KB literal
 * 3.8 MB of sigIL, half of sigil's time on it.
 */
public func buf_sigil_bytes[b: i64, p: i64, n: i64] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < n] {
            mut e: i64 = i +% 512;
            if[e > n] {
                set e = n;
            };
            buf_cstr[b, "b \""];
            limit[i < e][i +%= 1] {
                expr c = deref[bitcast[p +% i, rawptr], u8] as i64;
                if[c >= 32 && c < 127 && c != 34 && c != 92] {
                    buf_byte[b, c];
                } else {
                    buf_byte[b, 92];
                    buf_byte[b, 48 +% (c >> 6)];
                    buf_byte[b, 48 +% ((c >> 3) & 7)];
                    buf_byte[b, 48 +% (c & 7)];
                };
            };
            buf_cstr[b, "\", "];
        };
    };
}

public func buf_data[b: i64] return[i64] {
    @unsafe {
        return deref[bitcast[b, rawptr], i64];
    };
}

public func buf_len[b: i64] return[i64] {
    @unsafe {
        return deref[bitcast[b +% 8, rawptr], i64];
    };
}

public func buf_clear[b: i64] {
    @unsafe {
        set deref[bitcast[b +% 8, rawptr], i64] = 0;
    };
}

// the buffer's bytes as a fresh NUL-terminated string
public func buf_cstr_copy[b: i64] return[i64] {
    @unsafe {
        return fe_cstr_of[deref[bitcast[b, rawptr], i64], deref[bitcast[b +% 8, rawptr], i64]];
    };
}

// ── files and standard streams ──────────────────────────────────────────

/*
 * the live progress footer (driver/progress): how many lines it has on
 * stderr. Anything else written to stdout or stderr takes it off the screen
 * first (ESC [ n A ESC [ J), so a diagnostic never lands inside it; the
 * renderer draws it again at its next tick.
 */
mut G_rt_footer: i64 = 0;

public func rt_footer_set[lines: i64] {
    set G_rt_footer = lines;
}

public func rt_footer[] return[i64] {
    return G_rt_footer;
}

public func rt_footer_erase[] {
    if[G_rt_footer <= 0] {
        return;
    };
    @unsafe {
        mut e: array[u8, 24];
        mut k: i64 = 0;
        set e[0]   = (27) as u8;
        set e[1]   = (91) as u8;
        set k      = 2;
        if[G_rt_footer >= 10] {
            set e[k] = (48 +% G_rt_footer / 10 % 10) as u8;
            set k +%= 1;
        };
        set e[k]        = (48 +% G_rt_footer % 10) as u8;
        set e[k +% 1]   = (65) as u8;
        set e[k +% 2]   = (27) as u8;
        set e[k +% 3]   = (91) as u8;
        set e[k +% 4]   = (74) as u8;
        set G_rt_footer = 0;
        rt_sys3[SYS_WRITE, 2, bitcast[addr[e[0]], i64], k +% 5];
    };
}

public func fd_write_all[fd: i64, p: i64, n: i64] return[i64] {
    if[G_rt_footer > 0 && (fd == 1 || fd == 2)] {
        rt_footer_erase[];
    };
    mut off: i64 = 0;
    limit[off < n] {
        expr w = rt_sys3[SYS_WRITE, fd, p +% off, n -% off];
        if[w <= 0] {
            return 0 -% 1;
        };
        set off += w;
    };
    return 0;
}

public func err_cstr[s_text: cstr] {
    expr s = cstr_addr[s_text];
    fd_write_all[2, s, cstr_len[s_text]];
}

public func err_mem[p: i64, n: i64] {
    fd_write_all[2, p, n];
}

public func err_int[v: i64] {
    @unsafe {
        expr b = buf_new[32];
        buf_int[b, v];
        fd_write_all[2, deref[bitcast[b, rawptr], i64], deref[bitcast[b +% 8, rawptr], i64]];
    };
}

// ── text styling ─────────────────────────────────────────────────────────
// Bold / dim / underline only (no color yet). Bit fd of G_sgr_fds is set
// when that stream is styled; the driver decides (drv_style_init).

mut G_sgr_fds: i64 = 0;

public func rt_set_styled[fds: i64] {
    set G_sgr_fds = fds;
}

public func rt_styled[fd: i64] return[i64] {
    return (G_sgr_fds >> fd) & 1;
}

// ESC [ code m into b, when fd is styled (0 resets, 1 bold, 2 dim, 4 underline)
public func buf_sgr[b: i64, fd: i64, code: i64] {
    if[rt_styled[fd] == 0] {
        return;
    };
    buf_byte[b, 27];
    buf_byte[b, 91];
    buf_int[b, code];
    buf_byte[b, 109];
}

public func out_buf[fd: i64, b: i64] return[i64] {
    @unsafe {
        return fd_write_all[fd, deref[bitcast[b, rawptr], i64], deref[bitcast[b +% 8, rawptr], i64]];
    };
}

mut G_rf_stat: i64 = 0; // read_file's stat buffer

/*
 * A library package keeps its modules' interfaces in one bundle, libN.iface
 * (sigc build --lib): its manifest names a module's as "libN.iface#OFF:LEN:ILEN",
 * the interface at OFF, LEN bytes, and its inline bodies right after it, ILEN
 * bytes. read_file and path_exists take such a name for a path that does not
 * exist: the slice of the file before '#'. rt_member parses one: the index of
 * its '#', or -1, with OFF and LEN in G_mo and G_ml.
 */
mut G_mo: i64     = 0;
mut G_ml: i64     = 0;
mut G_mbpath: i64 = 0; // the last bundle read whole, and its buffer
mut G_mbbuf: i64  = 0;

func rt_member[path: i64] return[i64] {
    mut h: i64 = 0 -% 1;
    mut i: i64 = 0;
    limit[byte_at[path, i] != 0][i +%= 1] {
        if[byte_at[path, i] == '#' as i64] {
            set h = i;
        };
    };
    if[h < 0] {
        return h;
    };
    mut v: i64    = 0;
    mut f: i64    = 0;
    mut seen: i64 = 0;
    set i         = h +% 1;
    limit[byte_at[path, i] != 0][i +%= 1] {
        expr c = byte_at[path, i];
        if[c == ':' as i64] {
            if[f == 0] {
                set G_mo = v;
            } elif[f == 1] {
                set G_ml = v;
            };
            set f += 1;
            set v = 0;
        } elif[c >= '0' as i64 && c <= '9' as i64] {
            set v    = v *% 10 +% (c -% '0' as i64);
            set seen = 1;
        } else {
            return 0 -% 1;
        };
    };
    if[f == 1] {
        set G_ml = v;
    };
    if[seen == 0 || f < 1] {
        return 0 -% 1;
    };
    return h;
}

// a bundle member's bytes (rt_member's slice), or 0
func rt_read_member[path: i64, h: i64] return[i64] {
    @unsafe {
        expr bpath = fe_cstr_of[path, h];
        expr off   = G_mo;
        expr len   = G_ml;
        if[G_mbpath == 0 || cstr_eq[G_mbpath, cstr_at[bpath]] == 0] {
            expr whole = read_file[bpath];
            if[whole == 0] {
                return 0;
            };
            set G_mbpath = bpath;
            set G_mbbuf  = whole;
        };
        if[off < 0 || len < 0 || off +% len > buf_len[G_mbbuf]] {
            return 0;
        };
        expr b = buf_new[len +% 1];
        buf_mem[b, buf_data[G_mbbuf] +% off, len];
        buf_reserve[b, 1];
        set deref[bitcast[buf_data[b] +% len, rawptr], u8] = (0) as u8;
        return b;
    };
}

// read_file(path) -> buffer with the whole file, or 0 when it cannot be read
public func read_file[path: i64] return[i64] {
    @unsafe {
        expr fd = rt_sys3[SYS_OPEN, path, 0, 0];
        if[fd < 0] {
            expr h = rt_member[path];
            if[h >= 0] {
                return rt_read_member[path, h];
            };
            return 0;
        };
        // sized by stat (plus the NUL below), so that a source file costs
        // its own size, not 64 KB and its growth; a file that grows or a
        // pipe reads on in 64 KB steps
        if[G_rf_stat == 0] {
            set G_rf_stat = fe_alloc[160];
        };
        mut want: i64 = 65536;
        if[rt_sys3[SYS_STAT, path, G_rf_stat, 0] == 0] {
            expr sz = deref[bitcast[G_rf_stat +% 48, rawptr], i64];
            if[sz > 0] {
                set want = sz +% 1;
            };
        };
        expr b = buf_new[want];
        limit {
            mut room: i64 = deref[bitcast[b +% 16, rawptr], i64] -% deref[bitcast[b +% 8, rawptr], i64];
            if[room < 1] {
                buf_reserve[b, 65536];
                set room = deref[bitcast[b +% 16, rawptr], i64] -% deref[bitcast[b +% 8, rawptr], i64];
            };
            expr n = rt_sys3[
                SYS_READ,
                fd,
                deref[bitcast[b, rawptr], i64] +% deref[bitcast[b +% 8, rawptr], i64],
                room,
            ];
            if[n < 0] {
                rt_sys3[SYS_CLOSE, fd, 0, 0];
                return 0;
            };
            if[n == SYS_READ] {
                break;
            };
            set deref[bitcast[b +% 8, rawptr], i64] = deref[bitcast[b +% 8, rawptr], i64] +% n;
        };
        rt_sys3[SYS_CLOSE, fd, 0, 0];
        // a terminating NUL past the end, so scanners can peek safely
        buf_reserve[b, 1];
        set deref[
            bitcast[deref[bitcast[b, rawptr], i64] +% deref[bitcast[b +% 8, rawptr], i64], rawptr],
            u8,
        ] = (0) as u8;
        return b;
    };
}

// any syscall with up to five arguments (the driver: fork, execve, wait4)
public func fe_syscall[n: i64, a_text: cstr, b: i64, c: i64, d: i64, e: i64] return[i64] {
    expr a = cstr_addr[a_text];
    return rt_sys5[n, a, b, c, d, e];
}

// the working directory as a C string (getcwd), "" if unknown
public func fe_getcwd[] return[i64] {
    @unsafe {
        expr b = fe_alloc[4096];
        if[rt_sys3[SYS_GETCWD, b, 4096, 0] < 0] {
            set deref[bitcast[b, rawptr], u8] = (0) as u8;
        };
        return b;
    };
}

// path_exists(path) -> 1 when the file or directory exists (access F_OK)
public func path_exists[path: i64] return[i64] {
    if[rt_sys3[SYS_ACCESS, path, 0, 0] == 0] {
        return 1;
    };
    // a bundle member (rt_member): there when its slice is
    expr h = rt_member[path];
    if[h >= 0 && G_ml > 0 && rt_read_member[path, h] != 0] {
        return 1;
    };
    return 0;
}

// dir_exists(path) -> 1 when path names a directory (O_RDONLY|O_DIRECTORY)
public func dir_exists[path: i64] return[i64] {
    expr fd = rt_sys3[SYS_OPEN, path, O_DIRECTORY, 0];
    if[fd < 0] {
        return 0;
    };
    rt_sys3[SYS_CLOSE, fd, 0, 0];
    return 1;
}

// write_file(path, buffer) -> 0, or -1 on failure (O_WRONLY|O_CREAT|O_TRUNC)
public func write_file[path_text: cstr, b: i64] return[i64] {
    expr path = cstr_addr[path_text];
    @unsafe {
        expr fd = rt_sys3[SYS_OPEN, path, 577, 420];
        if[fd < 0] {
            return 0 -% 1;
        };
        expr r = fd_write_all[fd, deref[bitcast[b, rawptr], i64], deref[bitcast[b +% 8, rawptr], i64]];
        rt_sys3[SYS_CLOSE, fd, 0, 0];
        return r;
    };
}

// ── build options (-Z contract-off, -C bounds-check=off, ...) ──────────

mut G_opts: i64 = 0;

public func opt_set[bit_: i64] {
    set G_opts = G_opts | bit_;
}

// a per-file setting can turn an option back off (book 24.19)
public func opt_clear[bit_: i64] {
    set G_opts = G_opts ^ (G_opts & bit_);
}

public func opt_on[bit_: i64] return[i64] {
    if[(G_opts & bit_) != 0] {
        return 1;
    };
    return 0;
}
