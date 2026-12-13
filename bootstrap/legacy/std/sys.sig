// ═════════════════════════════════════════════════════════════════════════════
// std/sys.sig — composable syscall submodule
// ═════════════════════════════════════════════════════════════════════════════
//
// Stateless Linux syscall wrappers. Every op passes its arguments straight
// through to the kernel in SysV registers (rdi, rsi, rdx, rcx, r8, r9) and
// returns the syscall's result in rax, so callers bind it with
// `expr[x] = sys.sys_open[...]`. No state lives here — the stores that need
// results (io, fs, malloc, term) keep their own fields and store rax there.
//
// Import: use[std.sys];      (or use[sys] from inside std/)
//
//   expr[fd]  = sys.sys_open[path, flags, mode];
//   expr[n]   = sys.sys_read[fd, buf, len];
//   eval sys.sys_write[fd, buf, len];
//   eval sys.sys_close[fd];
//   expr[st]  = sys.sys_fstat[fd, statbuf];
//   expr[map] = sys.sys_mmap[0, len, 3, 0x22, -1, 0];
//   eval sys.sys_munmap[ptr, len];
//   expr[pos] = sys.sys_lseek[fd, off, whence];
//   eval sys.sys_ftruncate[fd, len];
//   eval sys.sys_ioctl[fd, req, arg];
//
// Common open flags: O_RDONLY=0, O_WRONLY=1, O_RDWR=2, O_CREAT=64,
// O_TRUNC=512, O_APPEND=1024. Mode 0644 = 420. mmap: PROT_READ=1,
// PROT_WRITE=2, MAP_PRIVATE=2, MAP_ANONYMOUS=0x20, fd=-1.
//
// ═════════════════════════════════════════════════════════════════════════════

store[sys] {

    // ─── write(fd, buf, len) — syscall 1 ────────────────────────────────
    // Returns bytes written (or negative errno). A no-op result can be
    // discarded with `eval`.

    declare op[sys_write(fd, buf, len)] = @asm {
        // rdi = fd, rsi = buf, rdx = len
        mov rax, 1
        syscall
    };

    // ─── read(fd, buf, len) — syscall 0; returns byte count (0 = EOF) ───

    declare op[sys_read(fd, buf, len)] = @asm {
        // rdi = fd, rsi = buf, rdx = len
        mov rax, 0
        syscall
    };

    // ─── open(path, flags, mode) — syscall 2; returns fd or -errno ──────

    declare op[sys_open(path, flags, mode)] = @asm {
        // rdi = path, rsi = flags, rdx = mode
        mov rax, 2
        syscall
    };

    // ─── close(fd) — syscall 3 ──────────────────────────────────────────

    declare op[sys_close(fd)] = @asm {
        // rdi = fd
        mov rax, 3
        syscall
    };

    // ─── fstat(fd, buf) — syscall 5; fills a 144-byte struct stat ───────
    // st_size lives at offset 48 in struct stat on x86-64.

    declare op[sys_fstat(fd, buf)] = @asm {
        // rdi = fd, rsi = buf
        mov rax, 5
        syscall
    };

    // ─── mmap(base, len, prot, flags, fd, off) — syscall 9 ──────────────
    // The 4th syscall arg goes in r10 (syscall clobbers rcx).

    declare op[sys_mmap(mm_base, len, prot, flags, fd_in, off)] = @asm {
        // rdi = base, rsi = len, rdx = prot, rcx = flags, r8 = fd, r9 = off
        mov r10, rcx
        mov rax, 9
        syscall
    };

    // ─── munmap(ptr, len) — syscall 11 ──────────────────────────────────

    declare op[sys_munmap(map_ptr, len)] = @asm {
        // rdi = ptr, rsi = len
        mov rax, 11
        syscall
    };

    // ─── lseek(fd, offset, whence) — syscall 8; returns new offset ──────
    // whence: 0 = SEEK_SET, 1 = SEEK_CUR, 2 = SEEK_END.

    declare op[sys_lseek(fd, offset, whence)] = @asm {
        // rdi = fd, rsi = offset, rdx = whence
        mov rax, 8
        syscall
    };

    // ─── ftruncate(fd, length) — syscall 77 ─────────────────────────────

    declare op[sys_ftruncate(fd, length)] = @asm {
        // rdi = fd, rsi = length
        mov rax, 77
        syscall
    };

    // ─── ioctl(fd, req, arg) — syscall 16 ───────────────────────────────
    // termios constants: TCGETS=0x5401, TCSETS=0x5402, TIOCGWINSZ=0x5413.

    declare op[sys_ioctl(fd, req, arg)] = @asm {
        // rdi = fd, rsi = req, rdx = arg
        mov rax, 16
        syscall
    };
}
