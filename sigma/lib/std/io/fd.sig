/*
 * std/io/fd — the raw descriptor calls: io::write and io::read (book 25.5.2),
 * the write(2) and read(2) system calls of whichever target is being built.
 * The body is std/platform/syscall's portable call, so the backend supplies the
 * number and register convention (amd64 rax/rdi.., arm64 x8/x0.., rv64 a7/a0..).
 * The result is the byte count, or -errno (core/errors.check_syscall turns that
 * into a typed error). Everything else in io/ is built on these two.
 *
 * This is a leaf module: std::io re-exports it, and the rest of io/ imports it
 * here rather than std::io, so there is no import cycle.
 */

mode[functional];

use[std::platform::syscall::calls];

const STDIN_FILENO: i64  = 0;
const STDOUT_FILENO: i64 = 1;
const STDERR_FILENO: i64 = 2;

// write buf's bytes; the count written, or -errno
isolated func write[fd: i64, buf: slice[u8]] return[i64] {
    if[buf.len == 0] {
        return 0;
    };
    @unsafe {
        return calls::sys_write[fd, bitcast[addr[buf[0]], i64], buf.len as i64];
    };
}

// read up to buf.len bytes into buf; the count read (0 at end), or -errno
isolated func read[fd: i64, buf: mut slice[u8]] return[i64] {
    if[buf.len == 0] {
        return 0;
    };
    @unsafe {
        return calls::sys_read[fd, bitcast[addr[buf[0]], i64], buf.len as i64];
    };
}

// the pointer-plus-length forms the rest of io/ is built on
// unsafe: pointer with an independent length: the caller must keep them consistent
internal isolated @unsafe func write_addr[fd: i64, buf: noescape ptr[u8], len: i64] return[i64] {
    return calls::sys_write[fd, bitcast[buf, i64], len];
}

// unsafe: pointer with an independent length: the caller must keep them consistent
internal isolated @unsafe func read_addr[fd: i64, buf: noescape ptr[u8], len: i64] return[i64] {
    return calls::sys_read[fd, bitcast[buf, i64], len];
}
