// Sigma Standard Library: std.filesystem
// Provides file I/O primitives on top of the composable syscall submodule
// std.sys (use[sys]). The raw syscalls (sys_open, sys_fstat, sys_mmap, ...)
// live in sys and return their results in rax; fs keeps its own state
// fields (fd, file_size, file_ptr, ...) and stores the results there.
//
// Read-only helpers (mmap-based):
//   fs.open[path]          — open file read-only, stores fd
//   fs.load[path]          — open + fstat + mmap in one shot
//   fs.unload[]            — munmap + close
//   fs.close[]             — close the currently open file
//
// Write/seek helpers (fd-based):
//   fs.fopen[path, flags, mode]  — open with explicit flags/mode
//   fs.fwrite[buf, len]          — write to the currently open file
//   fs.fread[buf, len]           — read into buf, bytes_read = count
//   fs.fseek[off, whence]        — seek (0=SET, 1=CUR, 2=END), pos = result
//   fs.truncate[len]             — ftruncate the currently open file
//   fs.write_file[path, buf, len] — open (O_WRONLY|O_CREAT|O_TRUNC) + write + close
//
// Common open flags: O_RDONLY=0, O_WRONLY=1, O_RDWR=2, O_CREAT=64,
// O_TRUNC=512, O_APPEND=1024. Mode 0644 = 420.

use[sys];

store[fs] {

    // ─── State Fields ───────────────────────────────────────────────────

    field[fd];            // file descriptor from open
    field[file_size];     // file size from fstat (st_size at offset 48)
    field[file_ptr];      // mapped memory pointer from mmap
    field[bytes_written]; // bytes written by last fwrite
    field[bytes_read];    // bytes read by last fread
    field[pos];           // file offset from last sys_lseek

    // ─── High-level operations (pure Sigma) ─────────────────────────────

    // open(path) — open file read-only, store fd
    declare op[open(path)] {
        expr[fdv] = sys.sys_open[path, 0, 0];
        op set[fd] = fdv;
    };

    // close() — close the currently open file
    declare op[close()] {
        eval sys.sys_close[fd];
    };

    // load(path) — open + fstat + mmap in one shot
    declare op[load(path)] {
        expr[fdv] = sys.sys_open[path, 0, 0];
        op set[fd] = fdv;

        vec[byte][statbuf] size[144];
        expr[statbuf_ptr] = addr[statbuf];
        eval sys.sys_fstat[fd, statbuf_ptr];

        // st_size is at offset 48 in struct stat (x86-64)
        // Use statbuf_ptr (which holds addr[statbuf]) + 48 to get &st_size
        expr[sz] = qword[statbuf_ptr + 48];
        op set[file_size] = sz;

        // mmap(NULL, file_size, PROT_READ=1, MAP_PRIVATE=2, fd, 0)
        expr[mp] = sys.sys_mmap[0, file_size, 1, 2, fd, 0];
        op set[file_ptr] = mp;
    };

    // unload() — munmap + close
    declare op[unload()] {
        eval sys.sys_munmap[file_ptr, file_size];
        eval sys.sys_close[fd];
    };

    // ─── fd-based read/write/seek (file cursor) ─────────────────────────

    // fopen(path, flags, mode) — open with explicit flags and mode
    declare op[fopen(path, flags, mode)] {
        expr[fdv] = sys.sys_open[path, flags, mode];
        op set[fd] = fdv;
    };

    // fwrite(buf, len) — write len bytes to the currently open file.
    // bytes_written = number of bytes written.
    declare op[fwrite(buf, len)] = @asm {
        mov rdi, [var_fs_fd]
        mov rsi, [var_fs_buf]
        mov rdx, [var_fs_len]
        call sys_sys_write
        mov [var_fs_bytes_written], rax
    };

    // fread(buf, len) — read up to len bytes into buf from the current
    // position. bytes_read = actual count (0 at EOF). The byte at buf[n]
    // is null-terminated so the buffer can be used as a string.
    declare op[fread(buf, len)] = @asm {
        mov rdi, [var_fs_fd]
        mov rsi, [var_fs_buf]
        mov rdx, [var_fs_len]
        call sys_sys_read
        mov [var_fs_bytes_read], rax
        // null-terminate buf[bytes_read] only if a byte was read and
        // the read did not fill the buffer exactly (avoids OOB write)
        test rax, rax
        jle .fs_fread_skip
        cmp rax, [var_fs_len]
        jge .fs_fread_skip
        mov rdi, [var_fs_buf]
        add rdi, rax
        mov byte [rdi], 0
.fs_fread_skip:
    };

    // fseek(offset, whence) — reposition file cursor
    // whence: 0 = SEEK_SET, 1 = SEEK_CUR, 2 = SEEK_END
    declare op[fseek(offset, whence)] {
        expr[ofs] = sys.sys_lseek[fd, offset, whence];
        op set[pos] = ofs;
    };

    // truncate(len) — truncate the currently open file to len bytes
    declare op[truncate(len)] {
        eval sys.sys_ftruncate[fd, len];
    };

    // write_file(path, buf, len) — create/overwrite file, write all bytes
    //
    // Opens with O_WRONLY|O_CREAT|O_TRUNC (577), mode 0644 (420), then
    // writes len bytes and closes. The extra ftruncate(0) after open
    // guarantees a clean slate even where O_TRUNC is unreliable
    // (e.g. under QEMU user-mode emulation, which ignores O_TRUNC).
    declare op[write_file(path, buf, len)] {
        eval fopen[path, 577, 420];
        eval sys.sys_ftruncate[fd, 0];
        eval fwrite[buf, len];
        eval close[];
    };
}
