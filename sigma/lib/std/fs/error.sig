/*
 * std/fs/error — the filesystem's error set (book 23.4, 25.5.4). A raw
 * syscall's negative errno becomes a variant; the kinds follow Rust's
 * std::io::ErrorKind, mapped from the errno table of std/platform/syscall/errno.
 * An errno with no kind of its own is Other (the number is still the raw
 * result, for callers that need it).
 */

mode[functional];

use[std::platform::syscall::errno];
use[std::zork];

errset IOError {
    NotFound;
    PermissionDenied;
    Timeout;
    OutOfMemory;
    DiskFull;
    Other;
    AlreadyExists;
    NotADirectory;
    IsADirectory;
    DirectoryNotEmpty;
    InvalidInput;
    Interrupted;
    WouldBlock;
    BrokenPipe;
    ReadOnlyFilesystem;
    CrossesDevices;
    NameTooLong;
    TooManyOpenFiles;
    FileTooLarge;
    TooManyLinks;
    SymlinkLoop;
    BadDescriptor;
    Unsupported;
    Busy;
    UnexpectedEof;
    WriteZero;
    Canceled;
}

// io_error[e] for an operation on path, with the path as a Zork row for
// the error about to be returned (book 23.7.3), so a report that reaches
// main names the file ("IOError.NotFound" alone does not)
func path_error[e: i64, path: str] return[IOError] {
    zork::attach_note_with["path: ", path];
    return io_error[e];
}

// the IOError for a (positive) errno
func io_error[e: i64] return[IOError] {
    if[e == errno::ENOENT] { return IOError.NotFound; };
    if[e == errno::EPERM || e == errno::EACCES] { return IOError.PermissionDenied; };
    if[e == errno::ETIMEDOUT] { return IOError.Timeout; };
    if[e == errno::ENOMEM] { return IOError.OutOfMemory; };
    if[e == errno::ENOSPC || e == errno::EDQUOT] { return IOError.DiskFull; };
    if[e == errno::EEXIST] { return IOError.AlreadyExists; };
    if[e == errno::ENOTDIR] { return IOError.NotADirectory; };
    if[e == errno::EISDIR] { return IOError.IsADirectory; };
    if[e == errno::ENOTEMPTY] { return IOError.DirectoryNotEmpty; };
    if[e == errno::EINVAL] { return IOError.InvalidInput; };
    if[e == errno::EINTR] { return IOError.Interrupted; };
    if[e == errno::EAGAIN] { return IOError.WouldBlock; };
    if[e == errno::EPIPE] { return IOError.BrokenPipe; };
    if[e == errno::EROFS] { return IOError.ReadOnlyFilesystem; };
    if[e == errno::EXDEV] { return IOError.CrossesDevices; };
    if[e == errno::ENAMETOOLONG] { return IOError.NameTooLong; };
    if[e == errno::EMFILE || e == errno::ENFILE] { return IOError.TooManyOpenFiles; };
    if[e == errno::EFBIG] { return IOError.FileTooLarge; };
    if[e == errno::EMLINK] { return IOError.TooManyLinks; };
    if[e == errno::ELOOP] { return IOError.SymlinkLoop; };
    if[e == errno::EBADF] { return IOError.BadDescriptor; };
    if[e == errno::ENOSYS || e == errno::EOPNOTSUPP || e == errno::ENOTSUP] { return IOError.Unsupported; };
    if[e == errno::EBUSY || e == errno::ETXTBSY] { return IOError.Busy; };
    if[e == errno::ECANCELED] { return IOError.Canceled; };
    return IOError.Other;
}

// a short description, as Rust's Display for ErrorKind
func describe[e: IOError] return[str] {
    return match e {
        NotFound => "entity not found",
        PermissionDenied => "permission denied",
        Timeout => "timed out",
        OutOfMemory => "out of memory",
        DiskFull => "no space left on device",
        Other => "other error",
        AlreadyExists => "entity already exists",
        NotADirectory => "not a directory",
        IsADirectory => "is a directory",
        DirectoryNotEmpty => "directory not empty",
        InvalidInput => "invalid input parameter",
        Interrupted => "operation interrupted",
        WouldBlock => "operation would block",
        BrokenPipe => "broken pipe",
        ReadOnlyFilesystem => "read-only filesystem or storage medium",
        CrossesDevices => "cross-device link or rename",
        NameTooLong => "file name too long",
        TooManyOpenFiles => "too many open files",
        FileTooLarge => "file too large",
        TooManyLinks => "too many links",
        SymlinkLoop => "too many levels of symbolic links",
        BadDescriptor => "bad file descriptor",
        Unsupported => "unsupported",
        Busy => "resource busy",
        UnexpectedEof => "unexpected end of file",
        WriteZero => "failed to write whole buffer",
        Canceled => "operation canceled",
    };
}

// A representative errno for a kind (the inverse of io_error, for printing the C
// library's message with std/platform/syscall/errno::message). Kinds that
// several errnos map to give the commonest one.
func errno_of[e: IOError] return[i64] {
    return match e {
        NotFound => errno::ENOENT,
        PermissionDenied => errno::EACCES,
        Timeout => errno::ETIMEDOUT,
        OutOfMemory => errno::ENOMEM,
        DiskFull => errno::ENOSPC,
        Other => errno::EIO,
        AlreadyExists => errno::EEXIST,
        NotADirectory => errno::ENOTDIR,
        IsADirectory => errno::EISDIR,
        DirectoryNotEmpty => errno::ENOTEMPTY,
        InvalidInput => errno::EINVAL,
        Interrupted => errno::EINTR,
        WouldBlock => errno::EAGAIN,
        BrokenPipe => errno::EPIPE,
        ReadOnlyFilesystem => errno::EROFS,
        CrossesDevices => errno::EXDEV,
        NameTooLong => errno::ENAMETOOLONG,
        TooManyOpenFiles => errno::EMFILE,
        FileTooLarge => errno::EFBIG,
        TooManyLinks => errno::EMLINK,
        SymlinkLoop => errno::ELOOP,
        BadDescriptor => errno::EBADF,
        Unsupported => errno::ENOSYS,
        Busy => errno::EBUSY,
        UnexpectedEof => errno::EIO,
        WriteZero => errno::EIO,
        Canceled => errno::ECANCELED,
    };
}
