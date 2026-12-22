/*
 * std/platform/syscall/posix — the classic POSIX calls on every target
 * (libsig platform). amd64 still has open, stat, pipe, dup2, unlink, fork,
 * poll ... as system calls; arm64 and rv64 only have the *at / *2 / clone
 * forms. Like musl's syscall layer, these are written once on top of the
 * common set (calls.sig), so code that wants `open` gets it everywhere.
 *
 * Paths are the address of a NUL-terminated byte string (i64); results are
 * the raw value or -errno. All functions are `isolated`.
 */

mode[functional];

use[std::platform::syscall::calls];

const AT_FDCWD: i64            = 0 - 100;
const AT_SYMLINK_NOFOLLOW: i64 = 256;
const AT_REMOVEDIR: i64        = 512;
const AT_SYMLINK_FOLLOW: i64   = 1024;
const AT_EACCESS: i64          = 512;
const AT_EMPTY_PATH: i64       = 4096;

const F_GETFD: i64        = 1;
const SIGCHLD: i64        = 17;
const CLOCK_REALTIME: i64 = 0;

// ---- files ---------------------------------------------------------------------------------

isolated func open[path: i64, flags: i64, perm: i64] return[i64] {
    return calls::sys_openat[AT_FDCWD, path, flags, perm];
}

// open for writing, create, truncate (O_WRONLY|O_CREAT|O_TRUNC)
isolated func creat[path: i64, perm: i64] return[i64] {
    return calls::sys_openat[AT_FDCWD, path, 577, perm];
}

isolated func stat[path: i64, buf: i64] return[i64] {
    return calls::sys_newfstatat[AT_FDCWD, path, buf, 0];
}

isolated func lstat[path: i64, buf: i64] return[i64] {
    return calls::sys_newfstatat[AT_FDCWD, path, buf, AT_SYMLINK_NOFOLLOW];
}

isolated func access[path: i64, amode: i64] return[i64] {
    return calls::sys_faccessat[AT_FDCWD, path, amode];
}

isolated func chmod[path: i64, perm: i64] return[i64] {
    return calls::sys_fchmodat[AT_FDCWD, path, perm];
}

isolated func chown[path: i64, uid: i64, gid: i64] return[i64] {
    return calls::sys_fchownat[AT_FDCWD, path, uid, gid, 0];
}

isolated func lchown[path: i64, uid: i64, gid: i64] return[i64] {
    return calls::sys_fchownat[AT_FDCWD, path, uid, gid, AT_SYMLINK_NOFOLLOW];
}

isolated func mkdir[path: i64, perm: i64] return[i64] {
    return calls::sys_mkdirat[AT_FDCWD, path, perm];
}

isolated func rmdir[path: i64] return[i64] {
    return calls::sys_unlinkat[AT_FDCWD, path, AT_REMOVEDIR];
}

isolated func unlink[path: i64] return[i64] {
    return calls::sys_unlinkat[AT_FDCWD, path, 0];
}

isolated func link[old: i64, new: i64] return[i64] {
    return calls::sys_linkat[AT_FDCWD, old, AT_FDCWD, new, 0];
}

isolated func symlink[target: i64, path: i64] return[i64] {
    return calls::sys_symlinkat[target, AT_FDCWD, path, 0];
}

isolated func readlink[path: i64, buf: i64, cap: i64] return[i64] {
    return calls::sys_readlinkat[AT_FDCWD, path, buf, cap];
}

isolated func rename[old: i64, new: i64] return[i64] {
    return calls::sys_renameat2[AT_FDCWD, old, AT_FDCWD, new, 0];
}

isolated func mknod[path: i64, perm: i64, dev: i64] return[i64] {
    return calls::sys_mknodat[AT_FDCWD, path, perm, dev];
}

isolated func utimensat_now[path: i64] return[i64] {
    // both timestamps UTIME_NOW (the current time)
    return calls::sys_utimensat[AT_FDCWD, path, 0, 0];
}

isolated func getdents[fd: i64, buf: i64, cap: i64] return[i64] {
    return calls::sys_getdents64[fd, buf, cap];
}

// ---- descriptors ----------------------------------------------------------------------------

isolated func pipe[fds: i64] return[i64] {
    return calls::sys_pipe2[fds, 0];
}

// dup2: dup3, except that old == new only checks that the descriptor is open
isolated func dup2[old: i64, new: i64] return[i64] {
    if[old == new] {
        expr r = calls::sys_fcntl[old, F_GETFD, 0];
        if[r < 0] {
            return r;
        };
        return new;
    };
    return calls::sys_dup3[old, new, 0];
}

isolated func eventfd[initval: i64, flags: i64] return[i64] {
    return calls::sys_eventfd2[initval, flags];
}

isolated func epoll_create[] return[i64] {
    return calls::sys_epoll_create1[0];
}

// epoll_wait: epoll_pwait with no signal mask
isolated func epoll_wait[epfd: i64, events: i64, maxevents: i64, timeout_ms: i64] return[i64] {
    return calls::sys_epoll_pwait[epfd, events, maxevents, timeout_ms, 0, 8];
}

isolated func inotify_init[] return[i64] {
    return calls::sys_inotify_init1[0];
}

isolated func signalfd[fd: i64, mask: i64, flags: i64] return[i64] {
    return calls::sys_signalfd4[fd, mask, 8, flags];
}

// ---- waiting --------------------------------------------------------------------------------

// poll with a timeout in milliseconds (-1: forever)
// unsafe: platform boundary: raw syscall, ABI or kernel structure layout
internal isolated @unsafe func poll[fds: i64, nfds: i64, timeout_ms: i64] return[i64] {
    if[timeout_ms < 0] {
        return calls::sys_ppoll[fds, nfds, 0, 0, 8];
    };
    mut ts: array[i64, 2];
    set ts[0] = timeout_ms / 1000;
    set ts[1] = (timeout_ms % 1000) * 1000000;
    return calls::sys_ppoll[fds, nfds, bitcast[addr[ts[0]], i64], 0, 8];
}

// sleep until a signal arrives
isolated func pause[] return[i64] {
    return calls::sys_ppoll[0, 0, 0, 0, 8];
}

isolated func wait[status: i64] return[i64] {
    return calls::sys_wait4[0 - 1, status, 0, 0];
}

isolated func waitpid[pid: i64, status: i64, options: i64] return[i64] {
    return calls::sys_wait4[pid, status, options, 0];
}

// ---- processes ------------------------------------------------------------------------------

// fork: clone(SIGCHLD) with the parent's stack and no thread flags; the
// child gets 0. (On x86-64 the argument order is flags, stack, ptid, ctid,
// tls; arm64 and rv64 swap the last two; all are zero here.)
isolated effect[proc] func fork[] return[i64] {
    @unsafe {
        // clone without thread flags makes a process, not a thread
        return calls::sys_clone[SIGCHLD, 0, 0, 0, 0];
    };
}

isolated func getpgrp[] return[i64] {
    return calls::sys_getpgid[0];
}

// arrange SIGALRM after `seconds` (0 cancels); the seconds left on the
// previous alarm
// unsafe: platform boundary: raw syscall, ABI or kernel structure layout
internal isolated @unsafe func alarm[seconds: i64] return[i64] {
    mut nv: array[i64, 4]; // itimerval: interval {sec, usec}, value {sec, usec}
    mut old: array[i64, 4];
    set nv[0] = 0;
    set nv[1] = 0;
    set nv[2] = seconds;
    set nv[3] = 0;
    expr r    = calls::sys_setitimer[0, bitcast[addr[nv[0]], i64], bitcast[addr[old[0]], i64]];
    if[r < 0] {
        return r;
    };
    if[old[2] != 0 && old[3] != 0] {
        return old[2] + 1;
    };
    return old[2];
}

// seconds since the epoch
// unsafe: platform boundary: raw syscall, ABI or kernel structure layout
internal isolated @unsafe func time[] return[i64] {
    mut ts: array[i64, 2];
    expr r = calls::sys_clock_gettime[CLOCK_REALTIME, bitcast[addr[ts[0]], i64]];
    if[r < 0] {
        return r;
    };
    return ts[0];
}
