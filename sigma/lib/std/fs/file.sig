/*
 * std/fs/file — open files (book 25.5.4), on std/platform/syscall. Every
 * operation that can fail returns T!IOError. Paths are str; they are copied
 * with a terminating NUL for the kernel. Whole-file helpers return `own str`
 * from the process heap (free them with heap::free[s.data]).
 */

mode[functional];

use[std::alloc::heap];
use[std::core::bytes];
use[std::platform::linux::consts];
use[std::platform::syscall::calls];
use[std::platform::syscall::posix];
use[std::platform::linux::kstat];
use[std::fs::error];
use[std::io::concurrency];

// a path as the kernel takes it: NUL-terminated, at most 4095 bytes
func cpath[path: str, out: noescape ptr[u8]] return[bool] {
    @unsafe {
        if[path.len >= 4096] {
            return false;
        };
        bytes::copy[bitcast[out, i64], bitcast[path.data, i64], path.len as i64];
        set deref[bitcast[bitcast[out, i64] + path.len as i64, rawptr], u8] = 0;
        return true;
    };
}

func open[path: str, flags: i64] return[i64!error::IOError] {
    @unsafe {
        mut buf: array[u8, 4096];
        if[!cpath[path, addr[buf[0]]]] {
            return Err[error::IOError.Other];
        };
        expr fd = posix::open[bitcast[addr[buf[0]], i64], flags, 420];
        if[fd < 0] {
            return Err[error::path_error[0 - fd, path]];
        };
        return Ok[fd];
    };
}

// create (or truncate) a file for writing
func create[path: str] return[i64!error::IOError] {
    return open[path, consts::O_WRONLY + consts::O_CREAT + consts::O_TRUNC];
}

func close[fd: i64] {
    calls::sys_close[fd];
}

func read[fd: i64, buf: mut slice[u8]] return[i64!error::IOError] {
    if[buf.len == 0] {
        return Ok[0];
    };
    @unsafe {
        expr n = calls::sys_read[fd, bitcast[addr[buf[0]], i64], buf.len as i64];
        if[n < 0] {
            return Err[error::io_error[0 - n]];
        };
        return Ok[n];
    };
}

func write[fd: i64, buf: slice[u8]] return[i64!error::IOError] {
    if[buf.len == 0] {
        return Ok[0];
    };
    @unsafe {
        expr n = calls::sys_write[fd, bitcast[addr[buf[0]], i64], buf.len as i64];
        if[n < 0] {
            return Err[error::io_error[0 - n]];
        };
        return Ok[n];
    };
}

/*
 * read through the runtime rt (colourless I/O): on io::tasks / io::pool the
 * calling task waits for fd without blocking its thread; a cancel request
 * ends the wait with Canceled. A regular file is always ready, so this only
 * helps descriptors that can block: pipes, FIFOs, terminals, sockets.
 */
func read_on[rt: noescape concurrency::runtime, fd: i64, buf: mut slice[u8]] return[i64!error::IOError] {
    expr n = concurrency::read_on[rt, fd, buf];
    if[n < 0] {
        return Err[error::io_error[0 - n]];
    };
    return Ok[n];
}

// one write through the runtime rt (see read_on)
func write_on[rt: noescape concurrency::runtime, fd: i64, buf: slice[u8]] return[i64!error::IOError] {
    expr n = concurrency::write_on[rt, fd, buf];
    if[n < 0] {
        return Err[error::io_error[0 - n]];
    };
    return Ok[n];
}

// all of buf through the runtime rt, looping over short writes
func write_all_on[rt: noescape concurrency::runtime, fd: i64, buf: slice[u8]] return[i64!error::IOError] {
    mut done: i64 = 0;
    expr total    = buf.len as i64;
    limit[done < total] {
        expr n = write_on[rt, fd, buf[done until (total as u64)]]?;
        if[n == 0] {
            return Err[error::IOError.WriteZero];
        };
        set done += n;
    };
    return Ok[done];
}

// all of s, however many writes it takes
func write_all[fd: i64, s: str] return[i64!error::IOError] {
    @unsafe {
        mut done: i64 = 0;
        expr total    = s.len as i64;
        limit[done < total] {
            expr n = calls::sys_write[fd, bitcast[s.data, i64] + done, total - done];
            if[n < 0] {
                return Err[error::io_error[0 - n]];
            };
            set done += n;
        };
        return Ok[total];
    };
}

func lseek[fd: i64, offset: i64, whence: i64] return[i64!error::IOError] {
    expr r = calls::sys_lseek[fd, offset, whence];
    if[r < 0] {
        return Err[error::io_error[0 - r]];
    };
    return Ok[r];
}

// the rest of an open file
func read_all[fd: i64] return[own str!error::IOError] {
    @unsafe {
        mut data: i64 = 0;
        mut len: i64  = 0;
        mut cap: i64  = 0;
        // room for the file and one more read, which finds the end; growing
        // copies, and a file with no length to tell (a pipe, /proc) starts small
        match file_len[fd] {
            Ok[whole] => {
                if[whole > 0 && whole < (1 << 40)] {
                    match heap::malloc[whole + 4096] {
                        Ok[p] => {
                            set data = bitcast[p, i64];
                            set cap  = whole + 4096;
                        },
                        Err[e] => {},
                    };
                };
            },
            Err[e] => {},
        };
        limit {
            if[len + 4096 > cap] {
                mut ncap = cap * 2;
                if[ncap < len + 4096] {
                    set ncap = len + 4096;
                };
                match heap::malloc[ncap] {
                    Ok[np] => {
                        expr na = bitcast[np, i64];
                        bytes::copy[na, data, len];
                        if[data != 0] {
                            heap::free[bitcast[data, voidptr]];
                        };
                        set data = na;
                        set cap  = ncap;
                    },
                    Err[e] => {
                        return Err[error::IOError.OutOfMemory];
                    },
                };
            };
            expr n = calls::sys_read[fd, data + len, cap - len];
            if[n < 0] {
                return Err[error::io_error[0 - n]];
            };
            if[n == 0] {
                break;
            };
            set len += n;
        };
        if[data == 0] {
            return Ok[""];
        };
        return Ok[view[bitcast[data, ptr[u8]], len] as str];
    };
}

// open, read_all, close
func load[path: str] return[own str!error::IOError] {
    expr fd = open[path, consts::O_RDONLY]?;
    expr r  = read_all[fd];
    calls::sys_close[fd];
    return r;
}

/*
 * ---- open options (Rust's OpenOptions) ---------------------------------------------------------------------
 *
 *   mut o = file::open_options[];
 *   o.write[true];  o.create_new[true];  o.permissions[384];
 *   expr fd = file::open_with["/tmp/x", o]?;
 *
 * Like Rust: read / write / append choose the access mode; create makes the
 * file when missing, create_new insists it is new (O_EXCL), truncate empties it
 * (needs write); a combination with no access, or truncate / create without
 * write, is InvalidInput. Descriptors are close-on-exec.
 */

store OpenOptions {
    mut want_read:       bool;
    mut want_write:      bool;
    mut want_append:     bool;
    mut want_truncate:   bool;
    mut want_create:     bool;
    mut want_create_new: bool;
    mut perm_bits:       i64; // the mode for a created file (before umask), default 0o666
    mut extra_flags:     i64; // OR-ed into the open flags (O_DIRECT, O_NOFOLLOW ...)

    op read[self: OpenOptions, yes: bool] { set self.want_read = yes; }
    op write[self: OpenOptions, yes: bool] { set self.want_write = yes; }
    op append[self: OpenOptions, yes: bool] { set self.want_append = yes; }
    op truncate[self: OpenOptions, yes: bool] { set self.want_truncate = yes; }
    op create[self: OpenOptions, yes: bool] { set self.want_create = yes; }
    op create_new[self: OpenOptions, yes: bool] { set self.want_create_new = yes; }
    op permissions[self: OpenOptions, bits: i64] { set self.perm_bits = bits; }
    op custom_flags[self: OpenOptions, flags: i64] { set self.extra_flags = flags; }
}

func open_options[] return[OpenOptions] {
    return OpenOptions[
        want_read = false,
        want_write = false,
        want_append = false,
        want_truncate = false,
        want_create = false,
        want_create_new = false,
        perm_bits = 438,
        extra_flags = 0,
    ];
}

func open_with[path: str, o: OpenOptions] return[i64!error::IOError] {
    @unsafe {
        mut flags: i64 = 0;
        if[o.want_read && !o.want_write && !o.want_append] {
            set flags = consts::O_RDONLY;
        } elif[!o.want_read && (o.want_write || o.want_append)] {
            set flags = consts::O_WRONLY;
        } elif[o.want_read && (o.want_write || o.want_append)] {
            set flags = consts::O_RDWR;
        } else {
            return Err[error::IOError.InvalidInput];
        };
        if[o.want_append] {
            set flags = flags | consts::O_APPEND;
        };
        if[(!o.want_write && !o.want_append && (o.want_truncate || o.want_create || o.want_create_new)) || (o.want_append && o.want_truncate && !o.want_create_new)] {
            return Err[error::IOError.InvalidInput];
        };
        if[o.want_create_new] {
            set flags = flags | consts::O_CREAT | consts::O_EXCL;
        } elif[o.want_create] {
            set flags = flags | consts::O_CREAT;
        };
        if[o.want_truncate] {
            set flags = flags | consts::O_TRUNC;
        };
        mut buf: array[u8, 4096];
        if[!cpath[path, addr[buf[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        expr fd = posix::open[bitcast[addr[buf[0]], i64], flags | consts::O_CLOEXEC | o.extra_flags, o.perm_bits];
        if[fd < 0] {
            return Err[error::path_error[0 - fd, path]];
        };
        return Ok[fd];
    };
}

// a new file that must not exist already (Rust's File::create_new)
func create_new[path: str] return[i64!error::IOError] {
    mut o = open_options[];
    o.write[true];
    o.create_new[true];
    return open_with[path, o];
}

// ---- positions and sizes ----------------------------------------------------------------------------------------

const SEEK_SET: i64 = 0;
const SEEK_CUR: i64 = 1;
const SEEK_END: i64 = 2;

func tell[fd: i64] return[i64!error::IOError] {
    return lseek[fd, 0, SEEK_CUR];
}

func rewind[fd: i64] return[i64!error::IOError] {
    return lseek[fd, 0, SEEK_SET];
}

// the length of an open file, leaving the position where it was
func file_len[fd: i64] return[i64!error::IOError] {
    expr here = lseek[fd, 0, SEEK_CUR]?;
    expr end  = lseek[fd, 0, SEEK_END]?;
    lseek[fd, here, SEEK_SET]?;
    return Ok[end];
}

// truncate or extend to len bytes (Rust's File::set_len)
func set_len[fd: i64, len: i64] return[i64!error::IOError] {
    expr r = calls::sys_ftruncate[fd, len];
    if[r < 0] {
        return Err[error::io_error[0 - r]];
    };
    return Ok[0];
}

// reserve disk space (fallocate with mode 0)
func allocate[fd: i64, offset: i64, len: i64] return[i64!error::IOError] {
    expr r = calls::sys_fallocate[fd, 0, offset, len];
    if[r < 0] {
        return Err[error::io_error[0 - r]];
    };
    return Ok[0];
}

// POSIX_FADV_* hint (NORMAL 0, RANDOM 1, SEQUENTIAL 2, WILLNEED 3, DONTNEED 4, NOREUSE 5)
func advise[fd: i64, offset: i64, len: i64, advice: i64] return[i64!error::IOError] {
    expr r = calls::sys_fadvise64[fd, offset, len, advice];
    if[r < 0] {
        return Err[error::io_error[0 - r]];
    };
    return Ok[0];
}

// ---- durability --------------------------------------------------------------------------------------------------------

// data and metadata to disk (fsync)
func sync_all[fd: i64] return[i64!error::IOError] {
    expr r = calls::sys_fsync[fd];
    if[r < 0] {
        return Err[error::io_error[0 - r]];
    };
    return Ok[0];
}

// data only (fdatasync)
func sync_data[fd: i64] return[i64!error::IOError] {
    expr r = calls::sys_fdatasync[fd];
    if[r < 0] {
        return Err[error::io_error[0 - r]];
    };
    return Ok[0];
}

// every file on the filesystem of fd (syncfs)
func sync_fs[fd: i64] return[i64!error::IOError] {
    expr r = calls::sys_syncfs[fd];
    if[r < 0] {
        return Err[error::io_error[0 - r]];
    };
    return Ok[0];
}

// ---- descriptors and locks ------------------------------------------------------------------------------------------------

// another descriptor for the same open file, close-on-exec (Rust's try_clone)
func try_clone[fd: i64] return[i64!error::IOError] {
    expr r = calls::sys_fcntl[fd, consts::F_DUPFD_CLOEXEC, 0];
    if[r < 0] {
        return Err[error::io_error[0 - r]];
    };
    return Ok[r];
}

func flock_op[fd: i64, op_bits: i64] return[i64!error::IOError] {
    expr r = calls::sys_flock[fd, op_bits];
    if[r < 0] {
        return Err[error::io_error[0 - r]];
    };
    return Ok[0];
}

// advisory whole-file locks (flock). The try_ forms return WouldBlock instead of waiting.
func lock_shared[fd: i64] return[i64!error::IOError] { return flock_op[fd, consts::LOCK_SH]; }
func lock_exclusive[fd: i64] return[i64!error::IOError] { return flock_op[fd, consts::LOCK_EX]; }
func try_lock_shared[fd: i64] return[i64!error::IOError] { return flock_op[fd, consts::LOCK_SH | consts::LOCK_NB]; }

func try_lock_exclusive[fd: i64] return[i64!error::IOError] { return flock_op[fd, consts::LOCK_EX | consts::LOCK_NB]; }

func unlock[fd: i64] return[i64!error::IOError] { return flock_op[fd, consts::LOCK_UN]; }

// ---- positioned and exact I/O -------------------------------------------------------------------------------------------------

// read / write at an offset without moving the file position (pread / pwrite)
func pread[fd: i64, buf: mut slice[u8], offset: i64] return[i64!error::IOError] {
    if[buf.len == 0] {
        return Ok[0];
    };
    @unsafe {
        expr n = calls::sys_pread64[fd, bitcast[addr[buf[0]], i64], buf.len as i64, offset];
        if[n < 0] {
            return Err[error::io_error[0 - n]];
        };
        return Ok[n];
    };
}

func pwrite[fd: i64, buf: slice[u8], offset: i64] return[i64!error::IOError] {
    if[buf.len == 0] {
        return Ok[0];
    };
    @unsafe {
        expr n = calls::sys_pwrite64[fd, bitcast[addr[buf[0]], i64], buf.len as i64, offset];
        if[n < 0] {
            return Err[error::io_error[0 - n]];
        };
        return Ok[n];
    };
}

// exactly count bytes, or UnexpectedEof (Rust's read_exact); EINTR is retried
func read_exact[fd: i64, buf: mut slice[u8]] return[i64!error::IOError] {
    expr count = buf.len as i64;
    if[count == 0] {
        return Ok[0];
    };
    @unsafe {
        mut done: i64 = 0;
        limit[done < count] {
            expr n = calls::sys_read[fd, bitcast[addr[buf[0]], i64] + done, count - done];
            if[n == 0] {
                return Err[error::IOError.UnexpectedEof];
            };
            if[n > 0] {
                set done += n;
            } elif[n != 0 - 4] {
                return Err[error::io_error[0 - n]];
            };
        };
        return Ok[count];
    };
}

// all of s at an offset (write_all_at)
func write_all_at[fd: i64, s: str, offset: i64] return[i64!error::IOError] {
    @unsafe {
        mut done: i64 = 0;
        expr total    = s.len as i64;
        limit[done < total] {
            expr n = calls::sys_pwrite64[fd, bitcast[s.data, i64] + done, total - done, offset + done];
            if[n < 0] {
                return Err[error::io_error[0 - n]];
            };
            if[n == 0] {
                return Err[error::IOError.WriteZero];
            };
            set done += n;
        };
        return Ok[total];
    };
}

// ---- whole files by path (Rust's fs::write, fs::copy ...) -----------------------------------------------------------------

// create or truncate path and write s to it (Rust's fs::write)
func save[path: str, s: str] return[i64!error::IOError] {
    expr fd = create[path]?;
    match write_all[fd, s] {
        Ok[n] => { calls::sys_close[fd]; return Ok[n]; },
        Err[e] => { calls::sys_close[fd]; return Err[e]; },
    };
}

// append s to path, creating it if need be
func append_to[path: str, s: str] return[i64!error::IOError] {
    mut o = open_options[];
    o.append[true];
    o.create[true];
    expr fd = open_with[path, o]?;
    match write_all[fd, s] {
        Ok[n] => { calls::sys_close[fd]; return Ok[n]; },
        Err[e] => { calls::sys_close[fd]; return Err[e]; },
    };
}

// move up to len bytes between descriptors in the kernel; the bytes moved (0 at the end of in_fd)
func copy_range[in_fd: i64, out_fd: i64, len: i64] return[i64!error::IOError] {
    expr n = calls::sys_copy_file_range[in_fd, 0, out_fd, 0, len, 0];
    if[n < 0] {
        return Err[error::io_error[0 - n]];
    };
    return Ok[n];
}

// copy everything from in_fd to out_fd; the byte count. The kernel does it when it can (copy_file_range),
// otherwise through a 16 KiB buffer.
func copy_fd_buffered[in_fd: i64, out_fd: i64, buf: i64] return[i64!error::IOError] {
    expr got = calls::sys_read[in_fd, buf, 16384];
    if[got < 0] {
        return Err[error::io_error[0 - got]];
    };
    if[got == 0] {
        return Ok[0];
    };
    mut off: i64 = 0;
    limit[off < got] {
        expr w = calls::sys_write[out_fd, buf + off, got - off];
        if[w < 0] {
            return Err[error::io_error[0 - w]];
        };
        set off += w;
    };
    return Ok[got];
}

func copy_fd_kernel_step[in_fd: i64, out_fd: i64] return[i64] {
    return calls::sys_copy_file_range[in_fd, 0, out_fd, 0, 1073741824, 0];
}

func copy_fd[in_fd: i64, out_fd: i64] return[i64!error::IOError] {
    @unsafe {
        mut total: i64 = 0;
        mut kernel     = true;
        mut done       = false;
        mut buf: array[u8, 16384];
        limit[!done] {
            if[kernel] {
                expr n = copy_fd_kernel_step[in_fd, out_fd];
                if[n == 0] {
                    set done = true;
                } elif[n > 0] {
                    set total += n;
                } else {
                    // EXDEV / EINVAL / ENOSYS / EOPNOTSUPP ...: fall back to read + write
                    set kernel = false;
                };
            };
            if[!kernel] {
                expr got = copy_fd_buffered[in_fd, out_fd, bitcast[addr[buf[0]], i64]]?;
                if[got == 0] {
                    set done = true;
                } else {
                    set total += got;
                };
            };
        };
        return Ok[total];
    };
}

// copy a file's contents and permission bits (Rust's fs::copy); the byte count
func copy[from_path: str, to_path: str] return[i64!error::IOError] {
    @unsafe {
        expr src = open[from_path, consts::O_RDONLY | consts::O_CLOEXEC]?;
        mut st: array[i64, 18];
        expr sb = bitcast[addr[st[0]], i64];
        if[calls::sys_fstat[src, sb] < 0] {
            calls::sys_close[src];
            return Err[error::IOError.Other];
        };
        expr perm = kstat::permissions[kstat::st_mode[sb]];
        mut o     = open_options[];
        o.write[true];
        o.create[true];
        o.truncate[true];
        o.permissions[perm];
        match open_with[to_path, o] {
            Err[e] => {
                calls::sys_close[src];
                return Err[e];
            },
            Ok[dst] => {
                expr r = copy_fd[src, dst];
                calls::sys_close[src];
                calls::sys_close[dst];
                return r;
            },
        };
    };
}

/*
 * ---- the typed handle ----------------------------------------------------------------------------------------
 *
 * A File owns its descriptor. The descriptor is a private field, so a File
 * can only come from open_file / create_file / create_new_file /
 * open_file_with; `close` consumes it, and using a closed File is a use
 * after move (S017). The integer-descriptor functions above stay for code
 * that deals in raw descriptors (fork/exec, dup, poll).
 */

private func f_read[fd: i64, buf: mut slice[u8]] return[i64!error::IOError] { return read[fd, buf]; }
private func f_write[fd: i64, buf: slice[u8]] return[i64!error::IOError] { return write[fd, buf]; }
private func f_write_all[fd: i64, s: str] return[i64!error::IOError] { return write_all[fd, s]; }
private func f_read_all[fd: i64] return[own str!error::IOError] { return read_all[fd]; }
private func f_seek[fd: i64, off: i64, whence: i64] return[i64!error::IOError] { return lseek[fd, off, whence]; }
private func f_tell[fd: i64] return[i64!error::IOError] { return tell[fd]; }
private func f_len[fd: i64] return[i64!error::IOError] { return file_len[fd]; }
private func f_set_len[fd: i64, n: i64] return[i64!error::IOError] { return set_len[fd, n]; }
private func f_sync[fd: i64] return[i64!error::IOError] { return sync_all[fd]; }

private func f_pread[fd: i64, buf: mut slice[u8], off: i64] return[i64!error::IOError] { return pread[fd, buf, off]; }
private func f_pwrite[fd: i64, buf: slice[u8], off: i64] return[i64!error::IOError] { return pwrite[fd, buf, off]; }
private func f_read_exact[fd: i64, buf: mut slice[u8]] return[i64!error::IOError] { return read_exact[fd, buf]; }
private func f_write_all_at[fd: i64, s: str, off: i64] return[i64!error::IOError] { return write_all_at[fd, s, off]; }
private func f_sync_data[fd: i64] return[i64!error::IOError] { return sync_data[fd]; }
private func f_allocate[fd: i64, off: i64, len: i64] return[i64!error::IOError] { return allocate[fd, off, len]; }
private func f_advise[
    fd: i64,
    off: i64,
    len: i64,
    a: i64,
] return[i64!error::IOError] { return advise[fd, off, len, a]; }
private func f_clone[fd: i64] return[i64!error::IOError] { return try_clone[fd]; }
private func f_lock_shared[fd: i64] return[i64!error::IOError] { return lock_shared[fd]; }
private func f_lock_exclusive[fd: i64] return[i64!error::IOError] { return lock_exclusive[fd]; }
private func f_try_lock_shared[fd: i64] return[i64!error::IOError] { return try_lock_shared[fd]; }
private func f_try_lock_exclusive[fd: i64] return[i64!error::IOError] { return try_lock_exclusive[fd]; }
private func f_unlock[fd: i64] return[i64!error::IOError] { return unlock[fd]; }
private func f_copy_fd[a: i64, b: i64] return[i64!error::IOError] { return copy_fd[a, b]; }
private func f_copy_range[a: i64, b: i64, n: i64] return[i64!error::IOError] { return copy_range[a, b, n]; }

store File {
    private fd: i64;

    // read / write through a runtime (see file::read_on)
    op read_on[self: File, rt: noescape concurrency::runtime, buf: mut slice[u8]] return[i64!error::IOError] {
        return read_on[rt, self.fd, buf];
    }
    op write_on[self: File, rt: noescape concurrency::runtime, buf: slice[u8]] return[i64!error::IOError] {
        return write_on[rt, self.fd, buf];
    }
    op write_all_on[self: File, rt: noescape concurrency::runtime, buf: slice[u8]] return[i64!error::IOError] {
        return write_all_on[rt, self.fd, buf];
    }
    op read[self: File, buf: mut slice[u8]] return[i64!error::IOError] {
        return f_read[self.fd, buf];
    }
    op write[self: File, buf: slice[u8]] return[i64!error::IOError] {
        return f_write[self.fd, buf];
    }
    op write_all[self: File, s: str] return[i64!error::IOError] {
        return f_write_all[self.fd, s];
    }
    op read_all[self: File] return[own str!error::IOError] {
        return f_read_all[self.fd];
    }
    op seek[self: File, off: i64, whence: i64] return[i64!error::IOError] {
        return f_seek[self.fd, off, whence];
    }
    op tell[self: File] return[i64!error::IOError] {
        return f_tell[self.fd];
    }
    op len[self: File] return[i64!error::IOError] {
        return f_len[self.fd];
    }
    op set_len[self: File, n: i64] return[i64!error::IOError] {
        return f_set_len[self.fd, n];
    }
    op sync[self: File] return[i64!error::IOError] {
        return f_sync[self.fd];
    }
    // read or write at an offset without moving the position
    op pread[self: File, buf: mut slice[u8], off: i64] return[i64!error::IOError] { return f_pread[self.fd, buf, off]; }
    op pwrite[self: File, buf: slice[u8], off: i64] return[i64!error::IOError] { return f_pwrite[self.fd, buf, off]; }
    op write_all_at[self: File, s: str, off: i64] return[i64!error::IOError] { return f_write_all_at[self.fd, s, off]; }
    // exactly buf.len bytes, or UnexpectedEof
    op read_exact[self: File, buf: mut slice[u8]] return[i64!error::IOError] { return f_read_exact[self.fd, buf]; }
    op sync_data[self: File] return[i64!error::IOError] { return f_sync_data[self.fd]; }
    op allocate[self: File, off: i64, len: i64] return[i64!error::IOError] { return f_allocate[self.fd, off, len]; }
    op advise[
        self: File,
        off: i64,
        len: i64,
        advice: i64,
    ] return[i64!error::IOError] { return f_advise[self.fd, off, len, advice]; }
    // another File for the same open file (close-on-exec)
    op try_clone[self: File] return[own File!error::IOError] {
        expr n = f_clone[self.fd]?;
        return Ok[File[fd = n]];
    }
    // advisory whole-file locks (flock)
    op lock_shared[self: File] return[i64!error::IOError] { return f_lock_shared[self.fd]; }
    op lock_exclusive[self: File] return[i64!error::IOError] { return f_lock_exclusive[self.fd]; }
    op try_lock_shared[self: File] return[i64!error::IOError] { return f_try_lock_shared[self.fd]; }
    op try_lock_exclusive[self: File] return[i64!error::IOError] { return f_try_lock_exclusive[self.fd]; }
    op unlock[self: File] return[i64!error::IOError] { return f_unlock[self.fd]; }
    // copy everything remaining in self into out
    op copy_to[self: File, out: File] return[i64!error::IOError] { return f_copy_fd[self.fd, out.fd]; }
    op copy_range_to[
        self: File,
        out: File,
        n: i64,
    ] return[i64!error::IOError] { return f_copy_range[self.fd, out.fd, n]; }

    // the raw descriptor, for the integer-descriptor APIs; the File still owns it
    op raw_fd[self: File] return[i64] {
        return self.fd;
    }
    // release the descriptor; the File is consumed
    op close[self: own File] {
        calls::sys_close[self.fd];
    }
}

func open_file[path: str, flags: i64] return[own File!error::IOError] {
    expr fd = open[path, flags]?;
    return Ok[File[fd = fd]];
}

func create_file[path: str] return[own File!error::IOError] {
    expr fd = create[path]?;
    return Ok[File[fd = fd]];
}

func create_new_file[path: str] return[own File!error::IOError] {
    expr fd = create_new[path]?;
    return Ok[File[fd = fd]];
}

func open_file_with[path: str, o: OpenOptions] return[own File!error::IOError] {
    expr fd = open_with[path, o]?;
    return Ok[File[fd = fd]];
}
