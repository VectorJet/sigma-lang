/*
 * std/fs/stat — file metadata (book 25.5.4, Rust's std::fs::Metadata), through
 * statx, whose buffer has the same layout on every target (platform/linux/kstat
 * reads the per-arch struct stat instead, where the kernel's own is wanted).
 *
 *   expr m = stat::metadata["/etc/passwd"]?;
 *   m.len  m.is_file  m.permissions  m.modified_secs  m.created_secs
 *
 * metadata follows symlinks, symlink_metadata does not, fd_metadata takes an
 * open descriptor. Times are (seconds, nanoseconds); created (birth) time is
 * 0 where the filesystem has none. Also here: set_permissions, set_owner,
 * set_times, truncate / set_len by path, and filesystem statistics (statfs).
 */

mode[functional];

use[std::platform::linux::consts];
use[std::platform::syscall::calls];
use[std::platform::syscall::posix];
use[std::fs::error];
use[std::fs::file];

// Rust's FileType
store[enum] FileType {
    File;
    Directory;
    Symlink;
    CharDevice;
    BlockDevice;
    Fifo;
    Socket;
    Unknown;
}

store Metadata {
    len:            i64;
    type_bits:      i64; // st_mode: file type and permission bits
    permissions:    i64; // the permission bits (07777)
    uid:            i64;
    gid:            i64;
    nlink:          i64;
    ino:            i64;
    dev:            i64; // major << 32 | minor
    rdev:           i64;
    blksize:        i64;
    blocks:         i64; // 512-byte units
    accessed_secs:  i64;
    accessed_nanos: i64;
    modified_secs:  i64;
    modified_nanos: i64;
    changed_secs:   i64;
    changed_nanos:  i64;
    created_secs:   i64; // 0 when unknown
    created_nanos:  i64;
    is_file:        bool;
    is_dir:         bool;
    is_symlink:     bool;
}

// the compact record the first version of this module returned
store FileInfo {
    file_size: i64;
    perm:      i64;
    is_dir:    bool;
}

func file_type_of[mode_bits: i64] return[FileType] {
    expr t = mode_bits & consts::S_IFMT;
    if[t == consts::S_IFREG] { return FileType.File; };
    if[t == consts::S_IFDIR] { return FileType.Directory; };
    if[t == consts::S_IFLNK] { return FileType.Symlink; };
    if[t == consts::S_IFCHR] { return FileType.CharDevice; };
    if[t == consts::S_IFBLK] { return FileType.BlockDevice; };
    if[t == consts::S_IFIFO] { return FileType.Fifo; };
    if[t == consts::S_IFSOCK] { return FileType.Socket; };
    return FileType.Unknown;
}

// "file", "directory", "symlink", "char device", "block device", "fifo", "socket" or "unknown"
func file_type_name[t: FileType] return[str] {
    return match t {
        File => "file",
        Directory => "directory",
        Symlink => "symlink",
        CharDevice => "char device",
        BlockDevice => "block device",
        Fifo => "fifo",
        Socket => "socket",
        Unknown => "unknown",
    };
}

private @unsafe func sx_u32[sx: i64, off: i64] return[i64] {
    return deref[bitcast[sx + off, rawptr], u32] as i64;
}

private @unsafe func sx_i64[sx: i64, off: i64] return[i64] {
    return deref[bitcast[sx + off, rawptr], i64];
}

// a Metadata from a statx buffer (256 bytes)
private @unsafe func from_statx[sx: i64] return[Metadata] {
    expr m = deref[bitcast[sx + 28, rawptr], u16] as i64;
    expr t = m & consts::S_IFMT;
    return Metadata[
        len = sx_i64[sx, 40],
        type_bits = m,
        permissions = m & 4095,
        uid = sx_u32[sx, 20],
        gid = sx_u32[sx, 24],
        nlink = sx_u32[sx, 16],
        ino = sx_i64[sx, 32],
        dev = (sx_u32[sx, 136] << 32) | sx_u32[sx, 140],
        rdev = (sx_u32[sx, 128] << 32) | sx_u32[sx, 132],
        blksize = sx_u32[sx, 4],
        blocks = sx_i64[sx, 48],
        accessed_secs = sx_i64[sx, 64],
        accessed_nanos = sx_u32[sx, 72],
        modified_secs = sx_i64[sx, 112],
        modified_nanos = sx_u32[sx, 120],
        changed_secs = sx_i64[sx, 96],
        changed_nanos = sx_u32[sx, 104],
        created_secs = sx_i64[sx, 80],
        created_nanos = sx_u32[sx, 88],
        is_file = t == consts::S_IFREG,
        is_dir = t == consts::S_IFDIR,
        is_symlink = t == consts::S_IFLNK,
    ];
}

// statx for dirfd / path with flags (AT_SYMLINK_NOFOLLOW, AT_EMPTY_PATH)
private @unsafe func statx_at[dirfd: i64, cpath_addr: i64, flags: i64] return[Metadata!error::IOError] {
    mut sx: array[u8, 256];
    expr r = calls::sys_statx[
        dirfd,
        cpath_addr,
        flags,
        consts::STATX_BASIC_STATS | consts::STATX_BTIME,
        bitcast[addr[sx[0]], i64],
    ];
    if[r < 0] {
        return Err[error::io_error[0 - r]];
    };
    return Ok[from_statx[bitcast[addr[sx[0]], i64]]];
}

func metadata[path: str] return[Metadata!error::IOError] {
    @unsafe {
        mut cbuf: array[u8, 4096];
        if[!file::cpath[path, addr[cbuf[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        return statx_at[posix::AT_FDCWD, bitcast[addr[cbuf[0]], i64], 0];
    };
}

func symlink_metadata[path: str] return[Metadata!error::IOError] {
    @unsafe {
        mut cbuf: array[u8, 4096];
        if[!file::cpath[path, addr[cbuf[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        return statx_at[posix::AT_FDCWD, bitcast[addr[cbuf[0]], i64], posix::AT_SYMLINK_NOFOLLOW];
    };
}

func fd_metadata[fd: i64] return[Metadata!error::IOError] {
    @unsafe {
        return statx_at[fd, bitcast["\0".data, i64], posix::AT_EMPTY_PATH];
    };
}

// the first version's compact stat
func stat[path: str] return[FileInfo!error::IOError] {
    expr m = metadata[path]?;
    return Ok[FileInfo[file_size = m.len, perm = m.permissions, is_dir = m.is_dir]];
}

// does the path exist (following symlinks)? false on any error but not a
// permission one; see try_exists
func exists[path: str] return[bool] {
    match metadata[path] {
        Ok[m] => { return true; },
        Err[e] => { return false; },
    };
}

func is_file[path: str] return[bool] {
    match metadata[path] {
        Ok[m] => { return m.is_file; },
        Err[e] => { return false; },
    };
}

func is_dir[path: str] return[bool] {
    match metadata[path] {
        Ok[m] => { return m.is_dir; },
        Err[e] => { return false; },
    };
}

func is_symlink[path: str] return[bool] {
    match symlink_metadata[path] {
        Ok[m] => { return m.is_symlink; },
        Err[e] => { return false; },
    };
}

// Ok(true/false) for exists / not, an error only when it cannot be told
// (permission denied on a parent, ...): Rust's try_exists
func try_exists[path: str] return[bool!error::IOError] {
    match metadata[path] {
        Ok[m] => { return Ok[true]; },
        Err[e] => {
            match e {
                NotFound => { return Ok[false]; },
                _ => { return Err[e]; },
            };
        },
    };
}

// ---- changing metadata -------------------------------------------------------------------------------------

// the permission bits of a path (chmod)
func set_permissions[path: str, perm: i64] return[i64!error::IOError] {
    @unsafe {
        mut cbuf: array[u8, 4096];
        if[!file::cpath[path, addr[cbuf[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        expr r = posix::chmod[bitcast[addr[cbuf[0]], i64], perm & 4095];
        if[r < 0] {
            return Err[error::path_error[0 - r, path]];
        };
        return Ok[0];
    };
}

func set_fd_permissions[fd: i64, perm: i64] return[i64!error::IOError] {
    expr r = calls::sys_fchmod[fd, perm & 4095];
    if[r < 0] {
        return Err[error::io_error[0 - r]];
    };
    return Ok[0];
}

// chown; -1 leaves the uid or gid as it is
func set_owner[path: str, uid: i64, gid: i64] return[i64!error::IOError] {
    @unsafe {
        mut cbuf: array[u8, 4096];
        if[!file::cpath[path, addr[cbuf[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        expr r = posix::chown[bitcast[addr[cbuf[0]], i64], uid, gid];
        if[r < 0] {
            return Err[error::path_error[0 - r, path]];
        };
        return Ok[0];
    };
}

const UTIME_NOW: i64  = 1073741823;
const UTIME_OMIT: i64 = 1073741822;

// access / modification times in (seconds, nanoseconds); UTIME_NOW for the
// current time and UTIME_OMIT to leave one alone, in the nanoseconds field
func set_times[path: str, atime_s: i64, atime_ns: i64, mtime_s: i64, mtime_ns: i64] return[i64!error::IOError] {
    @unsafe {
        mut cbuf: array[u8, 4096];
        if[!file::cpath[path, addr[cbuf[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        mut ts: array[i64, 4];
        set ts[0] = atime_s;
        set ts[1] = atime_ns;
        set ts[2] = mtime_s;
        set ts[3] = mtime_ns;
        expr r    = calls::sys_utimensat[posix::AT_FDCWD, bitcast[addr[cbuf[0]], i64], bitcast[addr[ts[0]], i64], 0];
        if[r < 0] {
            return Err[error::path_error[0 - r, path]];
        };
        return Ok[0];
    };
}

// both times set to now (touch an existing file)
func touch[path: str] return[i64!error::IOError] {
    return set_times[path, 0, UTIME_NOW, 0, UTIME_NOW];
}

// shrink or extend a file by path to len bytes
func set_len_path[path: str, len: i64] return[i64!error::IOError] {
    @unsafe {
        mut cbuf: array[u8, 4096];
        if[!file::cpath[path, addr[cbuf[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        expr r = calls::sys_truncate[bitcast[addr[cbuf[0]], i64], len];
        if[r < 0] {
            return Err[error::path_error[0 - r, path]];
        };
        return Ok[0];
    };
}

// ---- filesystem statistics (statvfs) ---------------------------------------------------------------------------

store FsStats {
    fs_type:          i64; // the f_type magic
    block_size:       i64;
    blocks:           i64; // in block_size units
    blocks_free:      i64;
    blocks_available: i64; // to unprivileged users
    files:            i64;
    files_free:       i64;
    name_max:         i64;
    fragment_size:    i64;
    flags:            i64;
}

// struct statfs is the same 64-bit layout on amd64, arm64 and rv64
func fs_stats[path: str] return[FsStats!error::IOError] {
    @unsafe {
        mut cbuf: array[u8, 4096];
        if[!file::cpath[path, addr[cbuf[0]]]] {
            return Err[error::IOError.NameTooLong];
        };
        mut sf: array[i64, 15];
        expr r = calls::sys_statfs[bitcast[addr[cbuf[0]], i64], bitcast[addr[sf[0]], i64]];
        if[r < 0] {
            return Err[error::path_error[0 - r, path]];
        };
        return Ok[FsStats[
            fs_type = sf[0],
            block_size = sf[1],
            blocks = sf[2],
            blocks_free = sf[3],
            blocks_available = sf[4],
            files = sf[5],
            files_free = sf[6],
            name_max = sf[8],
            fragment_size = sf[9],
            flags = sf[10],
        ]];
    };
}

// ---- typed-handle forms ---------------------------------------------------------------------------------------

func file_metadata[f: file::File] return[Metadata!error::IOError] {
    return fd_metadata[f.raw_fd[]];
}

func file_set_permissions[f: file::File, perm: i64] return[i64!error::IOError] {
    return set_fd_permissions[f.raw_fd[], perm];
}
