/*
 * std/fs/link — links, renames and special files (Rust's std::fs, musl's
 * unistd/stdlib): symlink, hard_link, read_link, canonicalize (realpath),
 * rename and its flags, mkfifo / mknod, and temporary names (mkstemp,
 * mkdtemp). Built on std/platform/syscall; paths are str, copied with a NUL.
 */

mode[functional];

use[std::alloc::heap];
use[std::core::bytes];
use[std::platform::linux::consts];
use[std::platform::linux::select];
use[std::platform::syscall::calls];
use[std::platform::syscall::posix];
use[std::platform::syscall::errno];
use[std::fs::error];
use[std::fs::file];

func check_zero[r: i64] return[i64!error::IOError] {
    if[r < 0] {
        return Err[error::io_error[0 - r]];
    };
    return Ok[0];
}

// a new hard link `to` to the existing file `from`
func hard_link[from_path: str, to_path: str] return[i64!error::IOError] {
    @unsafe {
        mut a: array[u8, 4096];
        mut b: array[u8, 4096];
        if[!file::cpath[from_path, addr[a[0]]] || !file::cpath[to_path, addr[b[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        return check_zero[posix::link[bitcast[addr[a[0]], i64], bitcast[addr[b[0]], i64]]];
    };
}

// a symbolic link at `link_path` containing `target` (which need not exist)
func symlink[target: str, link_path: str] return[i64!error::IOError] {
    @unsafe {
        mut a: array[u8, 4096];
        mut b: array[u8, 4096];
        if[!file::cpath[target, addr[a[0]]] || !file::cpath[link_path, addr[b[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        return check_zero[posix::symlink[bitcast[addr[a[0]], i64], bitcast[addr[b[0]], i64]]];
    };
}

// what a symlink points to
func read_link[path: str] return[own str!error::IOError] {
    @unsafe {
        mut a: array[u8, 4096];
        mut out: array[u8, 4096];
        if[!file::cpath[path, addr[a[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        expr n = posix::readlink[bitcast[addr[a[0]], i64], bitcast[addr[out[0]], i64], 4096];
        if[n < 0] {
            return Err[error::path_error[0 - n, path]];
        };
        match heap::malloc[n + 1] {
            Ok[p] => {
                bytes::copy[bitcast[p, i64], bitcast[addr[out[0]], i64], n];
                return Ok[view[bitcast[bitcast[p, i64], ptr[u8]], n] as str];
            },
            Err[e] => { return Err[error::IOError.OutOfMemory]; },
        };
    };
}

// the absolute path with every symlink resolved and "." / ".." folded (realpath).
// Like musl: open the path with O_PATH, then read /proc/self/fd/<fd>.
func canonicalize[path: str] return[own str!error::IOError] {
    @unsafe {
        mut a: array[u8, 4096];
        if[!file::cpath[path, addr[a[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        expr fd = posix::open[bitcast[addr[a[0]], i64], consts::O_PATH | consts::O_CLOEXEC, 0];
        if[fd < 0] {
            return Err[error::path_error[0 - fd, path]];
        };
        // "/proc/self/fd/" + decimal fd
        mut proc_path: array[u8, 40];
        bytes::copy[bitcast[addr[proc_path[0]], i64], bitcast["/proc/self/fd/".data, i64], 14];
        mut digits: array[u8, 20];
        mut nd: i64 = 0;
        mut v       = fd;
        limit[v > 0 || nd == 0] {
            set digits[nd] = (48 + v % 10) as u8;
            set v          = v / 10;
            set nd += 1;
        };
        mut k: i64 = 0;
        limit[k < nd][k += 1] {
            set proc_path[14 + k] = digits[nd - 1 - k];
        };
        set proc_path[14 + nd] = 0;
        mut out: array[u8, 4096];
        expr n = posix::readlink[bitcast[addr[proc_path[0]], i64], bitcast[addr[out[0]], i64], 4096];
        calls::sys_close[fd];
        if[n < 0] {
            return Err[error::path_error[0 - n, path]];
        };
        match heap::malloc[n + 1] {
            Ok[p] => {
                bytes::copy[bitcast[p, i64], bitcast[addr[out[0]], i64], n];
                return Ok[view[bitcast[bitcast[p, i64], ptr[u8]], n] as str];
            },
            Err[e] => { return Err[error::IOError.OutOfMemory]; },
        };
    };
}

// ---- renaming ---------------------------------------------------------------------------------------------------------

const RENAME_NOREPLACE: i64 = 1;
const RENAME_EXCHANGE: i64  = 2;

func rename_flags[from_path: str, to_path: str, flags: i64] return[i64!error::IOError] {
    @unsafe {
        mut a: array[u8, 4096];
        mut b: array[u8, 4096];
        if[!file::cpath[from_path, addr[a[0]]] || !file::cpath[to_path, addr[b[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        return check_zero[calls::sys_renameat2[
            posix::AT_FDCWD,
            bitcast[addr[a[0]], i64],
            posix::AT_FDCWD,
            bitcast[addr[b[0]], i64],
            flags,
        ]];
    };
}

// move / rename, replacing an existing target (Rust's fs::rename)
func rename[from_path: str, to_path: str] return[i64!error::IOError] {
    return rename_flags[from_path, to_path, 0];
}

// fail with AlreadyExists instead of replacing
func rename_noreplace[from_path: str, to_path: str] return[i64!error::IOError] {
    return rename_flags[from_path, to_path, RENAME_NOREPLACE];
}

// atomically swap two paths
func exchange[a_path: str, b_path: str] return[i64!error::IOError] {
    return rename_flags[a_path, b_path, RENAME_EXCHANGE];
}

// ---- special files -------------------------------------------------------------------------------------------------------

func mkfifo[path: str, perm: i64] return[i64!error::IOError] {
    @unsafe {
        mut a: array[u8, 4096];
        if[!file::cpath[path, addr[a[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        return check_zero[posix::mknod[bitcast[addr[a[0]], i64], consts::S_IFIFO | (perm & 4095), 0]];
    };
}

// mknod with a file type in `type_bits` (S_IFREG, S_IFCHR, S_IFBLK, S_IFIFO, S_IFSOCK) | permissions
func mknod[path: str, type_bits: i64, dev: i64] return[i64!error::IOError] {
    @unsafe {
        mut a: array[u8, 4096];
        if[!file::cpath[path, addr[a[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        return check_zero[posix::mknod[bitcast[addr[a[0]], i64], type_bits, dev]];
    };
}

// ---- temporary files and directories (musl's mkstemp / mkdtemp) ----------------------------------------------------------------

// replace the six X's that end the NUL-terminated name at `tmpl` with random
// letters and digits
private @unsafe func fill_x[tmpl: i64, len: i64] return[bool] {
    if[len < 6] {
        return false;
    };
    mut rnd: array[u8, 6];
    if[calls::sys_getrandom[bitcast[addr[rnd[0]], i64], 6, 0] != 6] {
        return false;
    };
    mut i: i64 = 0;
    limit[i < 6][i += 1] {
        expr c      = (rnd[i] as i64) % 62;
        mut ch: i64 = 48 + c;
        if[c >= 10] { set ch = 65 + c - 10; };
        if[c >= 36] { set ch = 97 + c - 36; };
        set deref[bitcast[tmpl + len - 6 + i, rawptr], u8] = ch as u8;
    };
    return true;
}

private @unsafe func has_x_suffix[tmpl: i64, len: i64] return[bool] {
    mut i: i64 = 0;
    limit[i < 6][i += 1] {
        if[len < 6 || deref[bitcast[tmpl + len - 6 + i, rawptr], u8] != 88] {
            return false;
        };
    };
    return true;
}

// tmpl: a NUL-terminated name ending in XXXXXX, rewritten in place; the new file
// is opened read/write, mode 0600, and its descriptor returned
// unsafe: integer address parameter 'tmpl' has no typed provenance
internal @unsafe func mkstemp[tmpl: i64, len: i64] return[i64!error::IOError] {
    if[!has_x_suffix[tmpl, len]] {
        return Err[error::IOError.InvalidInput];
    };
    mut tries: i64 = 0;
    limit[tries < 100][tries += 1] {
        if[!fill_x[tmpl, len]] {
            return Err[error::IOError.Other];
        };
        expr fd = posix::open[tmpl, consts::O_RDWR | consts::O_CREAT | consts::O_EXCL | consts::O_CLOEXEC, 384];
        if[fd >= 0] {
            return Ok[fd];
        };
        if[fd != 0 - errno::EEXIST] {
            return Err[error::io_error[0 - fd]];
        };
    };
    return Err[error::IOError.AlreadyExists];
}

// same, but a directory (mode 0700); the name in place
// unsafe: integer address parameter 'tmpl' has no typed provenance
internal @unsafe func mkdtemp[tmpl: i64, len: i64] return[i64!error::IOError] {
    if[!has_x_suffix[tmpl, len]] {
        return Err[error::IOError.InvalidInput];
    };
    mut tries: i64 = 0;
    limit[tries < 100][tries += 1] {
        if[!fill_x[tmpl, len]] {
            return Err[error::IOError.Other];
        };
        expr r = posix::mkdir[tmpl, 448];
        if[r == 0] {
            return Ok[0];
        };
        if[r != 0 - errno::EEXIST] {
            return Err[error::io_error[0 - r]];
        };
    };
    return Err[error::IOError.AlreadyExists];
}

// a new directory in dir named prefix and six random letters and digits,
// mode 0700: its path, owned by the caller (text::free). temp_dir["/tmp",
// "build-"] might make /tmp/build-q3Zk9a.
func temp_dir[dir: str, prefix: str] return[own str!error::IOError] {
    @unsafe {
        expr nd     = dir.len as i64;
        expr np     = prefix.len as i64;
        expr n      = nd + 1 + np + 6;
        mut at: i64 = 0;
        match heap::malloc[n + 1] {
            Ok[p] => { set at = bitcast[p, i64]; },
            Err[e] => { return Err[error::IOError.OutOfMemory]; },
        };
        bytes::copy[at, bitcast[dir.data, i64], nd];
        set deref[bitcast[at + nd, rawptr], u8] = 47;
        bytes::copy[at + nd + 1, bitcast[prefix.data, i64], np];
        bytes::fill[at + nd + 1 + np, 88, 6];
        set deref[bitcast[at + n, rawptr], u8] = 0;
        match mkdtemp[at, n] {
            Ok[_] => { return Ok[view[bitcast[at, ptr[u8]], n] as str]; },
            Err[e] => { return Err[e]; },
        };
    };
}

// an unnamed temporary file in dir (O_TMPFILE: it never has a name, and is
// gone when closed); EOPNOTSUPP on a filesystem without support
func tmpfile_in[dir_path: str] return[i64!error::IOError] {
    @unsafe {
        mut a: array[u8, 4096];
        if[!file::cpath[dir_path, addr[a[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        expr fd = posix::open[bitcast[addr[a[0]], i64], consts::O_RDWR | select::O_TMPFILE[] | consts::O_CLOEXEC, 384];
        if[fd < 0] {
            return Err[error::io_error[0 - fd]];
        };
        return Ok[fd];
    };
}
