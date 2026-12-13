/*
 * std/core/errors — the error vocabulary shared by libsig layers (libsig
 * core; freestanding), plus the Linux raw-syscall error convention and
 * assertion helpers.
 *
 * Layers keep their own specific errsets (alloc::AllocError,
 * strings::ParseError); CoreError names the failures that cut across them,
 * so a function that can fail in several of those ways has one set to return.
 */

mode[functional];

errset CoreError {
    OutOfMemory;
    InvalidArgument;
    OutOfBounds;
    Overflow;
    Unsupported;
    EndOfStream;
    NotFound;
    AccessDenied;
    Busy;
    Io;
}

func describe[e: CoreError] return[str] {
    return match e {
        OutOfMemory => "out of memory",
        InvalidArgument => "invalid argument",
        OutOfBounds => "index out of bounds",
        Overflow => "arithmetic overflow",
        Unsupported => "unsupported operation",
        EndOfStream => "end of stream",
        NotFound => "not found",
        AccessDenied => "access denied",
        Busy => "resource busy",
        Io => "i/o error",
    };
}

// ---- raw Linux syscall results ---------------------------------------------------------------
// The kernel returns -errno in [-4095, -1] on failure and the value
// otherwise (the convention on amd64, arm64 and rv64).

const EPERM: i64  = 1;
const ENOENT: i64 = 2;
const EINTR: i64  = 4;
const EIO: i64    = 5;
const EBADF: i64  = 9;
const EAGAIN: i64 = 11;
const ENOMEM: i64 = 12;
const EACCES: i64 = 13;
const EBUSY: i64  = 16;
const EEXIST: i64 = 17;
const EINVAL: i64 = 22;
const ENOSYS: i64 = 38;

func is_errno_result[r: i64] return[bool] {
    return r < 0 && r >= 0 - 4095;
}

// the errno of a failed result (positive), or 0 when r is not a failure
func errno_of[r: i64] return[i64] {
    if[is_errno_result[r]] {
        return 0 - r;
    };
    return 0;
}

// the closest CoreError to an errno
func from_errno[n: i64] return[CoreError] {
    if[n == ENOMEM] {
        return CoreError.OutOfMemory;
    };
    if[n == EINVAL || n == EBADF] {
        return CoreError.InvalidArgument;
    };
    if[n == ENOENT] {
        return CoreError.NotFound;
    };
    if[n == EACCES || n == EPERM] {
        return CoreError.AccessDenied;
    };
    if[n == EBUSY || n == EAGAIN] {
        return CoreError.Busy;
    };
    if[n == ENOSYS] {
        return CoreError.Unsupported;
    };
    return CoreError.Io;
}

// a syscall result as a value or a CoreError
func check_syscall[r: i64] return[i64!CoreError] {
    if[is_errno_result[r]] {
        return Err[from_errno[0 - r]];
    };
    return Ok[r];
}

// ---- assertions ----------------------------------------------------------------------------------

// stop the program (R012) with msg when cond is false; the report points
// at the call (book 23.9)
#[track_caller]
func require[cond: bool, msg: str] {
    if[!cond] {
        panic[msg];
    };
}

#[track_caller]
func unreachable[msg: str] {
    panic[msg];
}
