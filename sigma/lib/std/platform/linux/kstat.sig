/*
 * std/platform/linux/kstat — the kernel's struct stat, portably (libsig
 * platform). Its layout differs: amd64 has st_nlink before st_mode and an
 * 8-byte nlink / blksize; arm64 and rv64 use the asm-generic order with
 * 4-byte ones (musl's arch/<arch>/kstat.h). These accessors read a field at
 * the offset select::KSTAT_* gives for the target, so one source works on
 * all three.
 *
 *   mut st: array[u8, 144];                 // KSTAT_BYTES is at most 144
 *   kstat::stat[path, bitcast[addr[st[0]], i64]];
 *   kstat::st_size[buf]  kstat::is_dir[kstat::st_mode[buf]]
 *
 * (The portable, fixed-layout alternative is statx; its buffer is the same
 * on every architecture.)
 */

mode[functional];

use[std::platform::linux::consts];
use[std::platform::linux::select];
use[std::platform::syscall::calls];
use[std::platform::syscall::posix];

// the largest struct stat of the three targets
const KSTAT_MAX: i64 = 144;

private isolated @unsafe func field32[buf: i64, off: i64] return[i64] {
    return deref[bitcast[buf + off, rawptr], u32] as i64;
}

private isolated @unsafe func field64[buf: i64, off: i64] return[i64] {
    return deref[bitcast[buf + off, rawptr], i64];
}

// a field of 4 or 8 bytes
private isolated @unsafe func field_n[buf: i64, off: i64, bytes_n: i64] return[i64] {
    if[bytes_n == 8] {
        return field64[buf, off];
    };
    return field32[buf, off];
}

// unsafe: integer address parameter 'buf' has no typed provenance
internal isolated @unsafe func st_ino[buf: i64] return[i64] { return field64[buf, select::KSTAT_ST_INO[]]; }
// unsafe: integer address parameter 'buf' has no typed provenance
internal isolated @unsafe func st_mode[buf: i64] return[i64] { return field32[buf, select::KSTAT_ST_MODE[]]; }
// unsafe: integer address parameter 'buf' has no typed provenance
internal isolated @unsafe func st_nlink[buf: i64] return[i64] { return field_n[
    buf,
    select::KSTAT_ST_NLINK[],
    select::KSTAT_ST_NLINK_BYTES[],
]; }

// unsafe: integer address parameter 'buf' has no typed provenance
internal isolated @unsafe func st_uid[buf: i64] return[i64] { return field32[buf, select::KSTAT_ST_UID[]]; }
// unsafe: integer address parameter 'buf' has no typed provenance
internal isolated @unsafe func st_gid[buf: i64] return[i64] { return field32[buf, select::KSTAT_ST_GID[]]; }
// unsafe: integer address parameter 'buf' has no typed provenance
internal isolated @unsafe func st_rdev[buf: i64] return[i64] { return field64[buf, select::KSTAT_ST_RDEV[]]; }
// unsafe: integer address parameter 'buf' has no typed provenance
internal isolated @unsafe func st_size[buf: i64] return[i64] { return field64[buf, select::KSTAT_ST_SIZE[]]; }
// unsafe: integer address parameter 'buf' has no typed provenance
internal isolated @unsafe func st_blksize[buf: i64] return[i64] { return field_n[
    buf,
    select::KSTAT_ST_BLKSIZE[],
    select::KSTAT_ST_BLKSIZE_BYTES[],
]; }

// unsafe: integer address parameter 'buf' has no typed provenance
internal isolated @unsafe func st_blocks[buf: i64] return[i64] { return field64[buf, select::KSTAT_ST_BLOCKS[]]; }
// unsafe: integer address parameter 'buf' has no typed provenance
internal isolated @unsafe func st_atime[buf: i64] return[i64] { return field64[buf, select::KSTAT_ST_ATIME[]]; }
// unsafe: integer address parameter 'buf' has no typed provenance
internal isolated @unsafe func st_mtime[buf: i64] return[i64] { return field64[buf, select::KSTAT_ST_MTIME[]]; }
// unsafe: integer address parameter 'buf' has no typed provenance
internal isolated @unsafe func st_mtime_nsec[buf: i64] return[i64] { return field64[
    buf,
    select::KSTAT_ST_MTIME_NSEC[],
]; }

// unsafe: integer address parameter 'buf' has no typed provenance
internal isolated @unsafe func st_ctime[buf: i64] return[i64] { return field64[buf, select::KSTAT_ST_CTIME[]]; }
// ---- file types from st_mode -------------------------------------------------------------------

isolated func file_type[mode_bits: i64] return[i64] {
    return mode_bits & consts::S_IFMT;
}

isolated func is_reg[mode_bits: i64] return[bool] { return file_type[mode_bits] == consts::S_IFREG; }
isolated func is_dir[mode_bits: i64] return[bool] { return file_type[mode_bits] == consts::S_IFDIR; }
isolated func is_lnk[mode_bits: i64] return[bool] { return file_type[mode_bits] == consts::S_IFLNK; }
isolated func is_chr[mode_bits: i64] return[bool] { return file_type[mode_bits] == consts::S_IFCHR; }
isolated func is_blk[mode_bits: i64] return[bool] { return file_type[mode_bits] == consts::S_IFBLK; }
isolated func is_fifo[mode_bits: i64] return[bool] { return file_type[mode_bits] == consts::S_IFIFO; }
isolated func is_sock[mode_bits: i64] return[bool] { return file_type[mode_bits] == consts::S_IFSOCK; }

// the permission bits (07777)
isolated func permissions[mode_bits: i64] return[i64] {
    return mode_bits & 4095;
}

// ---- calls ------------------------------------------------------------------------------------------

// fill buf (KSTAT_MAX bytes) for a path / descriptor; 0 or -errno
isolated func stat[path: i64, buf: i64] return[i64] {
    return posix::stat[path, buf];
}

isolated func lstat[path: i64, buf: i64] return[i64] {
    return posix::lstat[path, buf];
}

isolated func fstat[fd: i64, buf: i64] return[i64] {
    return calls::sys_fstat[fd, buf];
}
