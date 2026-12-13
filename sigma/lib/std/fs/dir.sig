// std/fs/dir — directories and removal (book 25.5.4), on std/platform/syscall.
// read_dir returns the entry names of a directory, one per line, without
// "." and "..". remove / rmdir / mkdir take a path.

mode[functional];

use[std::alloc::heap];
use[std::core::bytes];
use[std::platform::linux::kstat];
use[std::platform::syscall::errno];
use[std::platform::linux::consts];
use[std::platform::linux::select];
use[std::platform::syscall::calls];
use[std::platform::syscall::posix];
use[std::fs::error];
use[std::fs::file];

// open a directory for read_dir (O_DIRECTORY makes a plain file fail with ENOTDIR;
// its value differs by target)
func open_dir[path: str] return[i64!error::IOError] {
    return file::open[path, consts::O_RDONLY | select::O_DIRECTORY[]];
}

// the entry names of an open directory, one per line ("." and ".." left out)
func read_dir[fd: i64] return[own str!error::IOError] {
    @unsafe {
        mut names: i64 = 0;
        mut len: i64   = 0;
        expr cap: i64  = 65536;
        match heap::malloc[cap] {
            Ok[np] => { set names = bitcast[np, i64]; },
            Err[e] => { return Err[error::IOError.OutOfMemory]; },
        };
        mut buf: array[u8, 4096];
        limit {
            expr n = calls::sys_getdents64[fd, bitcast[addr[buf[0]], i64], 4096];
            if[n < 0] {
                return Err[error::io_error[0 - n]];
            };
            if[n == 0] {
                break;
            };
            mut off: i64 = 0;
            limit[off < n] {
                // linux_dirent64: ino(8) off(8) reclen(2) type(1) name
                expr reclen = buf[off + 16] as i64 + buf[off + 17] as i64 * 256;
                mut k: i64  = off + 19;
                if[buf[k] != 46 || (buf[k + 1] != 0 && (buf[k + 1] != 46 || buf[k + 2] != 0))] {
                    limit[buf[k] != 0 && len < cap - 1][k += 1] {
                        set deref[bitcast[names + len, rawptr], u8] = buf[k];
                        set len += 1;
                    };
                    set deref[bitcast[names + len, rawptr], u8] = 10;
                    set len += 1;
                };
                set off += reclen;
            };
        };
        return Ok[view[bitcast[names, ptr[u8]], len] as str];
    };
}

func remove[path: str] return[i64!error::IOError] {
    @unsafe {
        mut cbuf: array[u8, 4096];
        if[!file::cpath[path, addr[cbuf[0]]]] {
            return Err[error::IOError.Other];
        };
        expr r = posix::unlink[bitcast[addr[cbuf[0]], i64]];
        if[r < 0] {
            return Err[error::path_error[0 - r, path]];
        };
        return Ok[0];
    };
}

func mkdir[path: str] return[i64!error::IOError] {
    @unsafe {
        mut cbuf: array[u8, 4096];
        if[!file::cpath[path, addr[cbuf[0]]]] {
            return Err[error::IOError.Other];
        };
        expr r = posix::mkdir[bitcast[addr[cbuf[0]], i64], 493];
        if[r < 0] {
            return Err[error::path_error[0 - r, path]];
        };
        return Ok[0];
    };
}

func rmdir[path: str] return[i64!error::IOError] {
    @unsafe {
        mut cbuf: array[u8, 4096];
        if[!file::cpath[path, addr[cbuf[0]]]] {
            return Err[error::IOError.Other];
        };
        expr r = posix::rmdir[bitcast[addr[cbuf[0]], i64]];
        if[r < 0] {
            return Err[error::path_error[0 - r, path]];
        };
        return Ok[0];
    };
}

/*
 * ---- directory streams (musl's opendir / readdir / rewinddir / closedir) -----------------------------------
 *
 *   mut d = dir::open_stream["/tmp"]?;
 *   limit[d.next[]] { ... d.kind[]  d.ino[]  d.name_eq["x"] ... };
 *   d.close[];
 *
 * next advances to the next entry (including "." and ".."; is_dot tells them
 * apart) and says whether there was one; the accessors describe the current
 * entry until the next call. Entries come from getdents64 into a 4 KiB buffer
 * inside the stream. kind is the d_type (DT_DIR 4, DT_REG 8, DT_LNK 10 ... ;
 * DT_UNKNOWN 0 on a filesystem that does not say).
 */

store dir_stream {
    mut fd:     i64;
    mut pos:    i64; // next unread byte in buf
    mut len:    i64; // bytes valid in buf
    mut cur:    i64; // offset of the current entry, -1 before the first next
    mut failed: i64; // the errno that ended the stream, 0 if it ended cleanly
    mut buf:    array[u8, 4096];

    // advance; false at the end of the directory (or on an error: see failed)
    op next[self: dir_stream] return[bool] {
        @unsafe {
            if[self.pos >= self.len] {
                expr n = calls::sys_getdents64[self.fd, bitcast[addr[self.buf[0]], i64], 4096];
                if[n < 0] {
                    set self.failed = 0 - n;
                    set self.cur    = 0 - 1;
                    return false;
                };
                if[n == 0] {
                    set self.cur = 0 - 1;
                    return false;
                };
                set self.pos = 0;
                set self.len = n;
            };
            set self.cur = self.pos;
            // linux_dirent64: ino(8) off(8) reclen(2) type(1) name
            set self.pos += self.buf[self.cur + 16] as i64 + self.buf[self.cur + 17] as i64 * 256;
            return true;
        };
    }

    op ino[self: dir_stream] return[i64] {
        @unsafe {
            return deref[bitcast[bitcast[addr[self.buf[0]], i64] + self.cur, rawptr], i64];
        };
    }

    op kind[self: dir_stream] return[i64] {
        return self.buf[self.cur + 18] as i64;
    }

    // the address and length of the current name (NUL-terminated in the buffer); valid until the next call
    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op name_addr[self: dir_stream] return[i64] {
        return bitcast[addr[self.buf[0]], i64] + self.cur + 19;
    }

    // unsafe: returns or consumes a raw address/handle into the object's storage
    internal @unsafe op name_len[self: dir_stream] return[i64] {
        mut k: i64 = self.cur + 19;
        limit[self.buf[k] != 0][k += 1] {};
        return k - self.cur - 19;
    }

    op is_dot[self: dir_stream] return[bool] {
        expr k = self.cur + 19;
        return self.buf[k] == 46 && (self.buf[k + 1] == 0 || (self.buf[k + 1] == 46 && self.buf[k + 2] == 0));
    }

    op name_eq[self: dir_stream, s: str] return[bool] {
        @unsafe {
            if[self.name_len[] != s.len as i64] {
                return false;
            };
            return bytes::equal[self.name_addr[], bitcast[s.data, i64], s.len as i64];
        };
    }

    // start again from the first entry (rewinddir)
    op rewind[self: dir_stream] {
        calls::sys_lseek[self.fd, 0, 0];
        set self.pos    = 0;
        set self.len    = 0;
        set self.cur    = 0 - 1;
        set self.failed = 0;
    }

    op close[self: dir_stream] {
        calls::sys_close[self.fd];
        set self.fd = 0 - 1;
    }
}

// a stream over an open directory descriptor (fdopendir); the stream owns the descriptor
func stream_of_fd[fd: i64] return[dir_stream] {
    return dir_stream[fd = fd, pos = 0, len = 0, cur = 0 - 1, failed = 0];
}

func open_stream[path: str] return[dir_stream!error::IOError] {
    expr fd = open_dir[path]?;
    return Ok[stream_of_fd[fd]];
}

// ---- making and removing trees (Rust's create_dir_all / remove_dir_all) ------------------------------------------

func mkdir_with[path: str, perm: i64] return[i64!error::IOError] {
    @unsafe {
        mut cbuf: array[u8, 4096];
        if[!file::cpath[path, addr[cbuf[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        expr r = posix::mkdir[bitcast[addr[cbuf[0]], i64], perm];
        if[r < 0] {
            return Err[error::path_error[0 - r, path]];
        };
        return Ok[0];
    };
}

// mkdir -p: every missing directory on the way, none an error if it already is a directory
func create_dir_all[path: str] return[i64!error::IOError] {
    @unsafe {
        if[path.len >= 4096 || path.len == 0] {
            return Err[error::IOError.InvalidInput];
        };
        mut cbuf: array[u8, 4096];
        bytes::copy[bitcast[addr[cbuf[0]], i64], bitcast[path.data, i64], path.len as i64];
        set cbuf[path.len as i64] = 0;
        expr base_at              = bitcast[addr[cbuf[0]], i64];
        mut i: i64                = 1;
        limit[i <= path.len as i64][i += 1] {
            if[cbuf[i] == 47 || cbuf[i] == 0] {
                expr saved  = cbuf[i];
                set cbuf[i] = 0;
                expr r      = posix::mkdir[base_at, 493];
                set cbuf[i] = saved;
                if[r < 0 && r != 0 - errno::EEXIST] {
                    return Err[error::path_error[0 - r, path]];
                };
                if[r == 0 - errno::EEXIST && saved == 0] {
                    // the final component exists: fine if it is a directory
                    mut st: array[i64, 18];
                    if[posix::stat[
                        base_at,
                        bitcast[
                            addr[st[0]],
                            i64,
                        ],
                    ] < 0 || (kstat::st_mode[bitcast[addr[st[0]], i64]] & consts::S_IFMT) != consts::S_IFDIR] {
                        return Err[error::IOError.AlreadyExists];
                    };
                };
            };
        };
        return Ok[0];
    };
}

// remove everything below the directory open as dirfd, then nothing else
private @unsafe func empty_dir_fd[dirfd: i64] return[i64!error::IOError] {
    mut d = stream_of_fd[calls::sys_dup[dirfd]];
    limit[d.next[]] {
        guard[!d.is_dot[]] else { continue; };
        mut is_dir = d.kind[] == consts::DT_DIR;
        if[d.kind[] == consts::DT_UNKNOWN] {
            mut st: array[i64, 18];
            expr sb = bitcast[addr[st[0]], i64];
            if[calls::sys_newfstatat[dirfd, d.name_addr[], sb, posix::AT_SYMLINK_NOFOLLOW] == 0] {
                set is_dir = (kstat::st_mode[sb] & consts::S_IFMT) == consts::S_IFDIR;
            };
        };
        mut unlink_flags: i64 = 0;
        if[is_dir] {
            expr sub = calls::sys_openat[
                dirfd,
                d.name_addr[],
                consts::O_RDONLY | select::O_DIRECTORY[] | select::O_NOFOLLOW[] | consts::O_CLOEXEC,
                0,
            ];
            if[sub < 0] {
                d.close[];
                return Err[error::io_error[0 - sub]];
            };
            match empty_dir_fd[sub] {
                Err[e] => { calls::sys_close[sub]; d.close[]; return Err[e]; },
                Ok[z] => {},
            };
            calls::sys_close[sub];
            set unlink_flags = posix::AT_REMOVEDIR;
        };
        expr rr = calls::sys_unlinkat[dirfd, d.name_addr[], unlink_flags];
        if[rr < 0] {
            d.close[];
            return Err[error::io_error[0 - rr]];
        };
    };
    expr failed = d.failed;
    d.close[];
    if[failed != 0] {
        return Err[error::io_error[failed]];
    };
    return Ok[0];
}

// rm -rf of a directory tree; does not follow symlinks (a symlink is removed itself)
func remove_dir_all[path: str] return[i64!error::IOError] {
    @unsafe {
        mut cbuf: array[u8, 4096];
        if[!file::cpath[path, addr[cbuf[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        expr fd = posix::open[
            bitcast[
                addr[cbuf[0]],
                i64,
            ],
            consts::O_RDONLY | select::O_DIRECTORY[] | select::O_NOFOLLOW[] | consts::O_CLOEXEC,
            0,
        ];
        if[fd < 0] {
            return Err[error::path_error[0 - fd, path]];
        };
        match empty_dir_fd[fd] {
            Err[e] => { calls::sys_close[fd]; return Err[e]; },
            Ok[z] => {},
        };
        calls::sys_close[fd];
        expr r = posix::rmdir[bitcast[addr[cbuf[0]], i64]];
        if[r < 0] {
            return Err[error::path_error[0 - r, path]];
        };
        return Ok[0];
    };
}

// ---- Rust-named aliases -------------------------------------------------------------------------------------------

func remove_file[path: str] return[i64!error::IOError] {
    return remove[path];
}

func remove_dir[path: str] return[i64!error::IOError] {
    return rmdir[path];
}

// the entry names of a directory by path, one per line ("." and ".." left out)
func list[path: str] return[own str!error::IOError] {
    expr fd = open_dir[path]?;
    expr r  = read_dir[fd];
    calls::sys_close[fd];
    return r;
}

// is the directory empty (no entries besides "." and "..")?
func is_empty[path: str] return[bool!error::IOError] {
    mut d     = open_stream[path]?;
    mut found = false;
    limit[!found && d.next[]] {
        if[!d.is_dot[]] {
            set found = true;
        };
    };
    d.close[];
    return Ok[!found];
}

// ---- the current directory (getcwd / chdir) --------------------------------------------------------------------------------

func current_dir[] return[own str!error::IOError] {
    @unsafe {
        mut buf: array[u8, 4096];
        expr n = calls::sys_getcwd[bitcast[addr[buf[0]], i64], 4096];
        if[n < 0] {
            return Err[error::io_error[0 - n]];
        };
        // the kernel returns the length including the NUL
        expr len = n - 1;
        match heap::malloc[len + 1] {
            Ok[p] => {
                bytes::copy[bitcast[p, i64], bitcast[addr[buf[0]], i64], len];
                return Ok[view[bitcast[bitcast[p, i64], ptr[u8]], len] as str];
            },
            Err[e] => { return Err[error::IOError.OutOfMemory]; },
        };
    };
}

func set_current_dir[path: str] return[i64!error::IOError] {
    @unsafe {
        mut cbuf: array[u8, 4096];
        if[!file::cpath[path, addr[cbuf[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        expr r = calls::sys_chdir[bitcast[addr[cbuf[0]], i64]];
        if[r < 0] {
            return Err[error::path_error[0 - r, path]];
        };
        return Ok[0];
    };
}

/*
 * ---- walking a tree (musl's nftw, without the flags) ---------------------------------------------------------------------------
 *
 * The visitor is called for every entry below root, a directory before its contents:
 *   visit[impl, path_addr, path_len, kind, depth]  ->  0 to go on, non-zero to stop (that value is returned)
 * kind is the d_type; symlinks are reported, not followed. depth is 1 for the entries directly in root.
 */

private @unsafe func walk_in[
    dirfd: i64,
    buf: i64,
    len: i64,
    depth: i64,
    visit: func[i64, i64, i64, i64, i64] return[i64],
    impl: i64,
] return[i64!error::IOError] {
    mut d         = stream_of_fd[calls::sys_dup[dirfd]];
    mut stop: i64 = 0;
    limit[stop == 0 && d.next[]] {
        guard[!d.is_dot[]] else { continue; };
        // append "/name" to the shared path buffer
        expr nl = d.name_len[];
        if[len + nl + 2 >= 4096] {
            d.close[];
            return Err[error::IOError.NameTooLong];
        };
        mut plen = len;
        if[plen > 0 && deref[bitcast[buf + plen - 1, rawptr], u8] != 47] {
            set deref[bitcast[buf + plen, rawptr], u8] = 47;
            set plen += 1;
        };
        bytes::copy[buf + plen, d.name_addr[], nl];
        set plen += nl;
        set deref[bitcast[buf + plen, rawptr], u8] = 0;
        mut kind                                   = d.kind[];
        if[kind == consts::DT_UNKNOWN] {
            mut st: array[i64, 18];
            expr sb = bitcast[addr[st[0]], i64];
            if[calls::sys_newfstatat[dirfd, d.name_addr[], sb, posix::AT_SYMLINK_NOFOLLOW] == 0] {
                expr t = kstat::st_mode[sb] & consts::S_IFMT;
                if[t == consts::S_IFDIR] { set kind = consts::DT_DIR; };
                if[t == consts::S_IFREG] { set kind = consts::DT_REG; };
                if[t == consts::S_IFLNK] { set kind = consts::DT_LNK; };
            };
        };
        set stop = visit[impl, buf, plen, kind, depth];
        if[stop == 0 && kind == consts::DT_DIR] {
            expr sub = calls::sys_openat[
                dirfd,
                d.name_addr[],
                consts::O_RDONLY | select::O_DIRECTORY[] | select::O_NOFOLLOW[] | consts::O_CLOEXEC,
                0,
            ];
            if[sub >= 0] {
                match walk_in[sub, buf, plen, depth + 1, visit, impl] {
                    Ok[s] => { set stop = s; },
                    Err[e] => { calls::sys_close[sub]; d.close[]; return Err[e]; },
                };
                calls::sys_close[sub];
            };
        };
        set deref[bitcast[buf + len, rawptr], u8] = 0;
    };
    d.close[];
    return Ok[stop];
}

// unsafe: integer address parameter 'impl' has no typed provenance
internal @unsafe func walk[
    root: str,
    visit: func[i64, i64, i64, i64, i64] return[i64],
    impl: i64,
] return[i64!error::IOError] {
    if[root.len >= 4000] {
        return Err[error::IOError.NameTooLong];
    };
    mut pbuf: array[u8, 4096];
    bytes::copy[bitcast[addr[pbuf[0]], i64], bitcast[root.data, i64], root.len as i64];
    set pbuf[root.len as i64] = 0;
    expr fd                   = open_dir[root]?;
    match walk_in[fd, bitcast[addr[pbuf[0]], i64], root.len as i64, 1, visit, impl] {
        Ok[s] => { calls::sys_close[fd]; return Ok[s]; },
        Err[e] => { calls::sys_close[fd]; return Err[e]; },
    };
}
